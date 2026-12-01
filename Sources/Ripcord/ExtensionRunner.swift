import Foundation
import RipcordCore

/// Runs an extension's command off the main thread: the request on stdin, its answer read from
/// stdout to the end, killed at the deadline so a stuck one can't hold the panel.
enum ExtensionRunner {
  enum Failure: Error {
    case cantRun(String)
    case timedOut
    /// Exited with this status, and the last line it wrote to stderr.
    case failed(Int32, String?)
    case badAnswer(String)
  }

  /// docs/design/extensions.md's default for a run.
  static let timeout: TimeInterval = 2

  static func list(
    _ command: ExtensionCommand, query: String,
    completion: @escaping @Sendable (Result<ExtensionList, Failure>) -> Void
  ) {
    DispatchQueue.global(qos: .userInitiated).async {
      completion(
        run(command, input: command.request(query: query)).flatMap { data in
          do {
            return .success(try JSONDecoder().decode(ExtensionList.self, from: data))
          } catch {
            return .failure(.badAnswer(String(describing: error)))
          }
        })
    }
  }

  private static func run(_ command: ExtensionCommand, input: Data) -> Result<Data, Failure> {
    guard let (url, arguments) = command.executable else {
      return .failure(.cantRun("“run” names no file in the extension's folder"))
    }
    let process = Process()
    process.executableURL = url
    process.arguments = arguments
    process.currentDirectoryURL = command.folder
    var environment = ProcessInfo.processInfo.environment
    environment["PATH"] = ScriptRunner.loginPath
    environment["RIPCORD_EXTENSION"] = command.manifest.name
    process.environment = environment
    let stdin = Pipe()
    let stdout = Pipe()
    let stderr = Pipe()
    process.standardInput = stdin
    process.standardOutput = stdout
    process.standardError = stderr
    // Read as it comes, so an answer bigger than the pipe's buffer can't stall the process.
    let errors = Collected()
    stderr.fileHandleForReading.readabilityHandler = { errors.append($0.availableData) }
    // Not waitUntilExit(), which polls its run loop and took about 60 ms longer to notice the
    // end of a process that ran for 5.
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    do {
      try process.run()
    } catch {
      return .failure(.cantRun(error.localizedDescription))
    }
    let timer = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
    // One that exits without reading its input mustn't stop Ripcord with SIGPIPE: the write
    // fails instead, which is ignored.
    _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    try? stdin.fileHandleForWriting.write(contentsOf: input)
    try? stdin.fileHandleForWriting.close()
    // shortcut: a child the command leaves running with stdout open holds this past the
    // deadline; kill its process group if an extension ever does that.
    let output = stdout.fileHandleForReading.readDataToEndOfFile()
    exited.wait()
    timer.cancel()
    stderr.fileHandleForReading.readabilityHandler = nil
    if process.terminationReason == .uncaughtSignal, process.terminationStatus == SIGTERM {
      return .failure(.timedOut)
    }
    guard process.terminationStatus == 0 else {
      return .failure(.failed(process.terminationStatus, ScriptCommand.lastLine(of: errors.text)))
    }
    return .success(output)
  }

  /// stderr, appended from its pipe's handler on its own thread; only the last line is shown.
  private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ more: Data) {
      lock.lock()
      defer { lock.unlock() }
      if data.count < 64 * 1024 { data.append(more) }
    }

    var text: String {
      lock.lock()
      defer { lock.unlock() }
      return String(decoding: data, as: UTF8.self)
    }
  }
}

extension ExtensionRunner.Failure {
  /// For the HUD.
  var message: String {
    switch self {
    case .cantRun(let reason): "Couldn't run it: \(reason)"
    case .timedOut: "It didn't answer within \(Int(ExtensionRunner.timeout)) seconds"
    case .failed(let status, let line): line ?? "It exited with status \(status)"
    case .badAnswer: "Its answer isn't a list Ripcord can read"
    }
  }
}
