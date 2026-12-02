import Foundation

/// Runs an extension's command: the request on stdin, its answer read from stdout as it comes,
/// and given up on at the deadline, whether the command or a child it left holding stdout is
/// what's still running. Blocks; call it off the main thread.
public enum ExtensionRunner {
  public enum Failure: Error, Equatable {
    case cantRun(String)
    case timedOut
    /// Exited with this status, and the last line it wrote to stderr.
    case failed(Int32, String?)
    case badAnswer
    /// Stopped through its `Cancel`; the caller left, and shows nothing.
    case cancelled

    /// For the HUD.
    public var message: String {
      switch self {
      case .cantRun(let reason): "Couldn't run it: \(reason)"
      case .timedOut: "It didn't answer in time"
      case .failed(let status, let line): line ?? "It exited with status \(status)"
      case .badAnswer: "Ripcord can't read its answer"
      case .cancelled: "It was stopped"
      }
    }
  }

  /// docs/design/extensions.md's default for a run.
  public static let timeout: TimeInterval = 2
  /// An answer is kept to this much; past it, it can't be read whole.
  static let limit = 16 * 1024 * 1024

  /// `path` is the PATH it runs with, the login shell's as Script Commands get.
  public static func list(
    _ command: ExtensionCommand, query: String, preferences: [String: String] = [:], path: String,
    timeout: TimeInterval? = nil
  ) -> Result<ExtensionList, Failure> {
    let input = command.request(query: query, preferences: preferences)
    return answer(command, input: input, path: path, timeout: timeout ?? command.timeout)
      .flatMap { data in
        (try? JSONDecoder().decode(ExtensionList.self, from: data)).map { .success($0) }
          ?? .failure(.badAnswer)
      }
  }

  /// Runs a `run` command with its fields' values; its answer is nothing, a line to show over
  /// the screen (`{"hud": "Copied"}`), text to paste into the app you were in, or both.
  /// `cancel` stops it from another thread: it fails as `cancelled` then.
  public static func run(
    _ command: ExtensionCommand, arguments: [String: String],
    preferences: [String: String] = [:], alternate: Bool = false, path: String,
    timeout: TimeInterval? = nil, cancel: Cancel? = nil
  ) -> Result<RunAnswer, Failure> {
    let input = command.request(
      query: "", arguments: arguments, preferences: preferences,
      action: alternate ? "alternate" : nil)
    return answer(
      command, input: input, path: path, timeout: timeout ?? command.timeout, cancel: cancel
    ).flatMap { data in
      if String(decoding: data, as: UTF8.self).allSatisfy(\.isWhitespace) {
        return .success(RunAnswer())
      }
      return (try? JSONDecoder().decode(RunAnswer.self, from: data)).map { .success($0) }
        ?? .failure(.badAnswer)
    }
  }

  /// Runs a `form` command for the form it shows, filled from `draft` when one was kept.
  public static func form(
    _ command: ExtensionCommand, draft: [String: String] = [:],
    preferences: [String: String] = [:], path: String, timeout: TimeInterval? = nil
  ) -> Result<ExtensionForm, Failure> {
    struct Answer: Decodable { let form: ExtensionForm }
    // A draft goes as the fields' values would on a submit, for the command to fill them from.
    let input = command.request(query: "", arguments: draft, preferences: preferences)
    return answer(command, input: input, path: path, timeout: timeout ?? command.timeout)
      .flatMap { data in
        (try? JSONDecoder().decode(Answer.self, from: data)).map { .success($0.form) }
          ?? .failure(.badAnswer)
      }
  }

  /// docs/design/extensions.md's default for a form's submit.
  public static let submitTimeout: TimeInterval = 10

  /// Submits a form: the same command again, with `submit` as its action, what the fields hold
  /// as its arguments, and the form's data.
  public static func submit(
    _ command: ExtensionCommand, values: [String: String], data: JSONValue? = nil,
    preferences: [String: String] = [:], path: String, timeout: TimeInterval? = nil
  ) -> Result<SubmitAnswer, Failure> {
    let input = command.request(
      query: "", arguments: values, preferences: preferences, action: "submit", data: data)
    let time = timeout ?? (command.command.timeout == nil ? submitTimeout : command.timeout)
    return answer(command, input: input, path: path, timeout: time).flatMap(submitAnswer)
  }

  /// What a submit's output says; nothing at all is a submit that's done.
  static func submitAnswer(_ output: Data) -> Result<SubmitAnswer, Failure> {
    struct Answer: Decodable {
      var errors: [String: String]?
      var form: ExtensionForm?
      var hud: String?
    }
    if String(decoding: output, as: UTF8.self).allSatisfy(\.isWhitespace) {
      return .success(.done(hud: nil))
    }
    guard let answer = try? JSONDecoder().decode(Answer.self, from: output) else {
      return .failure(.badAnswer)
    }
    if let errors = answer.errors, !errors.isEmpty { return .success(.errors(errors)) }
    if let form = answer.form { return .success(.form(form, hud: answer.hud)) }
    if let list = try? JSONDecoder().decode(ExtensionList.self, from: output) {
      return .success(.list(list, hud: answer.hud))
    }
    return .success(.done(hud: answer.hud))
  }

  /// What a form's submit leaves.
  public enum SubmitAnswer: Equatable, Sendable {
    /// What's wrong with fields, by name: the form stays.
    case errors([String: String])
    /// The form again, as it has to be now that what it was made from changed: it takes the open
    /// one's place, what's typed staying, with a line saying why.
    case form(ExtensionForm, hud: String?)
    /// A list to show in the form's place, and a line to show over the screen.
    case list(ExtensionList, hud: String?)
    /// Nothing more to show but that line; where the panel goes is the caller's.
    case done(hud: String?)
  }

  /// Runs a row's `run` action: the same command again, with the action's name and data. Its
  /// answer is a new list, a line to show, both or nothing, or a form; with neither a list nor a
  /// form in it, the command is asked for its list again, for `query` when it's a live one's.
  /// Text it answers to copy closes the panel, so the list isn't asked for then.
  public static func act(
    _ command: ExtensionCommand, action: String, data: JSONValue? = nil, query: String = "",
    preferences: [String: String] = [:], path: String, timeout: TimeInterval? = nil
  ) -> Result<ActionAnswer, Failure> {
    struct Answer: Decodable {
      var hud: String?
      @LenientKey var color: String? = nil
      @LenientKey var copy: String? = nil
      var form: ExtensionForm?
      var menu: ExtensionMenu?
      var confirm: ExtensionConfirm?
    }
    let input = command.request(query: "", preferences: preferences, action: action, data: data)
    return answer(command, input: input, path: path, timeout: timeout ?? command.timeout)
      .flatMap { output -> Result<(Answer, ExtensionList?), Failure> in
        if String(decoding: output, as: UTF8.self).allSatisfy(\.isWhitespace) {
          return .success((Answer(), nil))
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: output) else {
          return .failure(.badAnswer)
        }
        return .success((answer, try? JSONDecoder().decode(ExtensionList.self, from: output)))
      }
      .flatMap { answer, shown in
        if let form = answer.form {
          return .success(
            ActionAnswer(hud: answer.hud, color: answer.color, list: nil, form: form))
        }
        if let menu = answer.menu {
          return .success(
            ActionAnswer(hud: answer.hud, color: answer.color, list: nil, menu: menu))
        }
        if let confirm = answer.confirm {
          return .success(
            ActionAnswer(hud: answer.hud, color: answer.color, list: nil, confirm: confirm))
        }
        let left = ActionAnswer(
          hud: answer.hud, color: answer.color, list: shown, copy: answer.copy)
        if shown != nil || answer.copy != nil { return .success(left) }
        let fresh = list(
          command, query: query, preferences: preferences, path: path, timeout: timeout)
        // The action is done and has its line to show: only the list stays as it was.
        if case .failure = fresh, answer.hud != nil { return .success(left) }
        return fresh.map { ActionAnswer(hud: answer.hud, color: answer.color, list: $0) }
      }
  }

  /// What a `run` action leaves: a line to show over the screen, and the list as it is now.
  public struct ActionAnswer: Equatable, Sendable {
    public var hud: String? = nil
    /// The line's color, `#RRGGBB`: a swatch of it leads the line.
    public var color: String? = nil
    /// nil leaves the list that's shown: under a form, or when it couldn't be read again.
    public let list: ExtensionList?
    /// Text for the clipboard; the panel closes.
    public var copy: String? = nil
    /// A form to show over the list, which stays as it was.
    public var form: ExtensionForm? = nil
    /// A menu to show in the action menu's place, the list staying as it was.
    public var menu: ExtensionMenu? = nil
    /// A question to ask in the panel's card, the list staying as it was.
    public var confirm: ExtensionConfirm? = nil
  }

  public struct RunAnswer: Decodable, Equatable, Sendable {
    public var hud: String? = nil
    /// The line's color, `#RRGGBB`: a swatch of it leads the line.
    @LenientKey public var color: String? = nil
    public var paste: String? = nil
    /// Text for the clipboard.
    public var copy: String? = nil

    public init(
      hud: String? = nil, color: String? = nil, paste: String? = nil, copy: String? = nil
    ) {
      self.hud = hud
      self.color = color
      self.paste = paste
      self.copy = copy
    }
  }

  private static func answer(
    _ command: ExtensionCommand, input: Data, path: String, timeout: TimeInterval,
    cancel: Cancel? = nil
  ) -> Result<Data, Failure> {
    guard let (url, arguments) = command.executable else {
      return .failure(.cantRun("“run” names no file in the extension's folder"))
    }
    var environment = ProcessInfo.processInfo.environment
    environment["PATH"] = path
    environment["RIPCORD_EXTENSION"] = command.manifest.name
    return run(
      url, arguments: arguments, in: command.folder, input: input, environment: environment,
      timeout: timeout, cancel: cancel)
  }

  static func run(
    _ url: URL, arguments: [String], in folder: URL, input: Data, environment: [String: String],
    timeout: TimeInterval, cancel: Cancel? = nil
  ) -> Result<Data, Failure> {
    let deadline = DispatchTime.now() + timeout
    let process = Process()
    process.executableURL = url
    process.arguments = arguments
    process.currentDirectoryURL = folder
    process.environment = environment
    let stdin = Pipe()
    let stdout = Pipe()
    let stderr = Pipe()
    process.standardInput = stdin
    process.standardOutput = stdout
    process.standardError = stderr
    let output = Collected()
    let errors = Collected()
    let closed = DispatchSemaphore(value: 0)
    let errorsClosed = DispatchSemaphore(value: 0)
    stdout.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        closed.signal()
      } else {
        output.append(data, upTo: limit)
      }
    }
    stderr.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        errorsClosed.signal()
      } else {
        errors.append(data, upTo: 64 * 1024)
      }
    }
    // Not waitUntilExit(), which polls its run loop and took about 60 ms longer to notice the
    // end of a process that ran for 5.
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    let finish = { (result: Result<Data, Failure>) -> Result<Data, Failure> in
      stdout.fileHandleForReading.readabilityHandler = nil
      stderr.fileHandleForReading.readabilityHandler = nil
      try? stdout.fileHandleForReading.close()
      try? stderr.fileHandleForReading.close()
      return result
    }
    do {
      try process.run()
    } catch {
      return finish(.failure(.cantRun(error.localizedDescription)))
    }
    cancel?.watch(process)
    // One that exits without reading its input mustn't stop Ripcord with SIGPIPE: the write
    // fails instead, which is ignored.
    _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    try? stdin.fileHandleForWriting.write(contentsOf: input)
    try? stdin.fileHandleForWriting.close()
    guard exited.wait(timeout: deadline) == .success else {
      process.terminate()
      return finish(.failure(.timedOut))
    }
    // Before its output is waited for: a child it left may hold stdout open to the deadline.
    if cancel?.isCancelled == true { return finish(.failure(.cancelled)) }
    // A child it started may still hold stdout open; it gets what's left of the time.
    guard closed.wait(timeout: deadline) == .success else { return finish(.failure(.timedOut)) }
    guard process.terminationStatus == 0 else {
      // Its last words, which may still be on their way.
      _ = errorsClosed.wait(timeout: deadline)
      return finish(
        .failure(.failed(process.terminationStatus, ScriptCommand.lastLine(of: errors.text))))
    }
    return finish(.success(output.data))
  }

  /// Stops a run from another thread, as when the screen that waited on it is left: the command
  /// gets SIGTERM, at once or as it starts.
  public final class Cancel: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    public init() {}

    public func cancel() {
      lock.lock()
      defer { lock.unlock() }
      cancelled = true
      if process?.isRunning == true { process?.terminate() }
    }

    var isCancelled: Bool {
      lock.lock()
      defer { lock.unlock() }
      return cancelled
    }

    /// `process` has started: it's the one to stop, now when that was asked already.
    func watch(_ process: Process) {
      lock.lock()
      defer { lock.unlock() }
      self.process = process
      if cancelled, process.isRunning { process.terminate() }
    }
  }

  /// A stream's bytes, appended from its pipe's handler on its own thread.
  private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()

    func append(_ more: Data, upTo limit: Int) {
      lock.lock()
      defer { lock.unlock() }
      bytes.append(more.prefix(max(limit - bytes.count, 0)))
    }

    var data: Data {
      lock.lock()
      defer { lock.unlock() }
      return bytes
    }

    var text: String { String(decoding: data, as: UTF8.self) }
  }
}
