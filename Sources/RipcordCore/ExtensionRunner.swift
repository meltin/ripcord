import Foundation
import os

/// Runs an extension's command: the request on stdin, its answer read from stdout as it comes,
/// and given up on at the deadline, whether the command or a child it left holding stdout is
/// what's still running. Blocks; call it off the main thread.
///
/// A list command, and a row's `run` action, may answer more than once while it runs
/// (`AnswerLines`), as Clean Keyboard counts down in its list: given `onAnswer`, each answer goes
/// to it as it comes, on another thread and in the order written, and the last is the result. The
/// deadline counts only to the first: from then on the command is on screen, and runs until it
/// exits or its `cancel` stops it.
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

  /// `path` is the PATH it runs with, the login shell's as Script Commands get. `dates`, the
  /// days picked on a `calendar` command's calendar, which its answer is for.
  public static func list(
    _ command: ExtensionCommand, query: String, dates: ExtensionDates? = nil,
    preferences: [String: String] = [:], path: String,
    timeout: TimeInterval? = nil, cancel: Cancel? = nil,
    onAnswer: (@Sendable (ExtensionList) -> Void)? = nil
  ) -> Result<ExtensionList, Failure> {
    let input = command.request(
      query: query, preferences: preferences, lines: onAnswer != nil, dates: dates)
    return answers(
      command, input: input, path: path, timeout: timeout ?? command.timeout, cancel: cancel,
      onAnswer: onAnswer
    ) { data in
      (try? JSONDecoder().decode(ExtensionList.self, from: data)).map { .success($0) }
        ?? .failure(.badAnswer)
    }
  }

  /// Runs `command` and reads what it wrote with `read`. Given `onAnswer`, what it writes is
  /// read as answers in lines, each handed over as it comes, and the last one read is the
  /// result; one that wrote nothing answered nothing, read as it always was.
  private static func answers<Answer: Sendable>(
    _ command: ExtensionCommand, input: Data, path: String, timeout: TimeInterval,
    cancel: Cancel?, onAnswer: (@Sendable (Answer) -> Void)?,
    read: @escaping @Sendable (Data) -> Result<Answer, Failure>
  ) -> Result<Answer, Failure> {
    guard let onAnswer else {
      return answer(command, input: input, path: path, timeout: timeout, cancel: cancel)
        .flatMap(read)
    }
    let last = OSAllocatedUnfairLock<Result<Answer, Failure>?>(initialState: nil)
    let take: @Sendable (Data) -> Bool = { data in
      let answer = read(data)
      last.withLock { $0 = answer }
      guard case .success(let answer) = answer else { return false }
      onAnswer(answer)
      return true
    }
    return answer(
      command, input: input, path: path, timeout: timeout, cancel: cancel, onAnswer: take
    ).flatMap { _ in
      if last.withLock({ $0 }) == nil { _ = take(Data()) }
      return last.withLock { $0 } ?? .failure(.badAnswer)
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
  ///
  /// Given `onAnswer`, each answer is handed over as written, and so is the result, the last:
  /// one that `asksForList` leaves the asking to the caller, whose list it is to stop.
  public static func act(
    _ command: ExtensionCommand, action: String, data: JSONValue? = nil, query: String = "",
    preferences: [String: String] = [:], path: String, timeout: TimeInterval? = nil,
    cancel: Cancel? = nil, onAnswer: (@Sendable (ActionAnswer) -> Void)? = nil
  ) -> Result<ActionAnswer, Failure> {
    let input = command.request(
      query: "", preferences: preferences, action: action, data: data, lines: onAnswer != nil)
    let written = answers(
      command, input: input, path: path, timeout: timeout ?? command.timeout, cancel: cancel,
      onAnswer: onAnswer, read: actionAnswer)
    guard onAnswer == nil else { return written }
    return written.flatMap { left in
      guard left.asksForList else { return .success(left) }
      let fresh = list(
        command, query: query, preferences: preferences, path: path, timeout: timeout)
      // The action is done and has its line to show: only the list stays as it was.
      if case .failure = fresh, left.hud != nil { return .success(left) }
      return fresh.map {
        ActionAnswer(hud: left.hud, color: left.color, background: left.background, list: $0)
      }
    }
  }

  /// What a `run` action's output says, its list only when that's in it; nothing at all is an
  /// answer with nothing in it.
  static func actionAnswer(_ output: Data) -> Result<ActionAnswer, Failure> {
    struct Answer: Decodable {
      var hud: String?
      @LenientKey var color: String? = nil
      @LenientKey var copy: String? = nil
      @LenientKey var background: ExtensionBackgroundAsk? = nil
      var form: ExtensionForm?
      var menu: ExtensionMenu?
      var confirm: ExtensionConfirm?
    }
    if String(decoding: output, as: UTF8.self).allSatisfy(\.isWhitespace) {
      return .success(ActionAnswer(list: nil))
    }
    guard let answer = try? JSONDecoder().decode(Answer.self, from: output) else {
      return .failure(.badAnswer)
    }
    if let form = answer.form {
      return .success(
        ActionAnswer(
          hud: answer.hud, color: answer.color, background: answer.background, list: nil, form: form
        ))
    }
    if let menu = answer.menu {
      return .success(
        ActionAnswer(
          hud: answer.hud, color: answer.color, background: answer.background, list: nil, menu: menu
        ))
    }
    if let confirm = answer.confirm {
      return .success(
        ActionAnswer(
          hud: answer.hud, color: answer.color, background: answer.background, list: nil,
          confirm: confirm))
    }
    return .success(
      ActionAnswer(
        hud: answer.hud, color: answer.color, background: answer.background,
        list: try? JSONDecoder().decode(ExtensionList.self, from: output), copy: answer.copy))
  }

  /// What a `run` action leaves: a line to show over the screen, and the list as it is now.
  public struct ActionAnswer: Equatable, Sendable {
    public var hud: String? = nil
    /// The line's color, `#RRGGBB`: a swatch of it leads the line.
    public var color: String? = nil
    /// A background command of its extension to start or stop.
    public var background: ExtensionBackgroundAsk? = nil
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

    /// Nothing in it takes the list's place or leaves it: the command is asked for its list
    /// again.
    public var asksForList: Bool {
      list == nil && copy == nil && form == nil && menu == nil && confirm == nil
    }
  }

  public struct RunAnswer: Decodable, Equatable, Sendable {
    public var hud: String? = nil
    /// The line's color, `#RRGGBB`: a swatch of it leads the line.
    @LenientKey public var color: String? = nil
    public var paste: String? = nil
    /// Text for the clipboard.
    public var copy: String? = nil
    /// A background command of its extension to start or stop.
    @LenientKey public var background: ExtensionBackgroundAsk? = nil

    public init(
      hud: String? = nil, color: String? = nil, paste: String? = nil, copy: String? = nil
    ) {
      self.hud = hud
      self.color = color
      self.paste = paste
      self.copy = copy
    }
  }

  /// Starts a `background` command's process and waits for its end, however long that takes:
  /// each line it writes goes to `onAnswer` as it comes, on another thread. `cancel` is what
  /// stops it, and it fails as `cancelled` then. `resume` is in the request when Ripcord starts
  /// again what was on as it last went.
  public static func background(
    _ command: ExtensionCommand, arguments: [String: String],
    preferences: [String: String] = [:], resume: ExtensionResume? = nil, path: String,
    cancel: Cancel, onAnswer: @escaping @Sendable (BackgroundAnswer) -> Void
  ) -> Result<Void, Failure> {
    let input = command.request(
      query: "", arguments: arguments, preferences: preferences, resume: resume,
      running: others(of: command))
    return answer(
      command, input: input, path: path, timeout: timeout, cancel: cancel, hasNoDeadline: true
    ) { data in
      (try? JSONDecoder().decode(BackgroundAnswer.self, from: data)).map(onAnswer) != nil
    }.map { _ in }
  }

  /// What a cleanup may take: it runs as Ripcord quits too.
  public static let cleanupTimeout: TimeInterval = 5

  /// Runs a `background` command's `cleanup`, with the request its process had; nothing it
  /// writes is read. A command without one has nothing to run.
  public static func cleanup(
    _ command: ExtensionCommand, arguments: [String: String],
    preferences: [String: String] = [:], path: String
  ) {
    guard let (url, own) = command.cleanup else { return }
    _ = run(
      url, arguments: own, in: command.folder,
      input: command.request(
        query: "", arguments: arguments, preferences: preferences, running: others(of: command)),
      environment: environment(for: command, path: path), timeout: cleanupTimeout)
  }

  /// What a background command's own request, and its cleanup's, say is on: the extension's
  /// other commands, as its own run is the one starting or just over.
  private static func others(of command: ExtensionCommand) -> [String: ExtensionRunning] {
    ExtensionCommand.running(command.manifest.name).filter { $0.key != command.command.name }
  }

  /// What every run of `command` has around it: Ripcord's own, the login shell's PATH, the
  /// extension's name, and its data folder, there when the run starts.
  static func environment(
    for command: ExtensionCommand, path: String,
    base: [String: String] = ProcessInfo.processInfo.environment
  ) -> [String: String] {
    var environment = base
    environment["PATH"] = path
    environment["RIPCORD_EXTENSION"] = command.manifest.name
    if let data = command.data {
      try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
      environment["RIPCORD_DATA"] = data.path(percentEncoded: false)
    }
    return environment
  }

  private static func answer(
    _ command: ExtensionCommand, input: Data, path: String, timeout: TimeInterval,
    cancel: Cancel? = nil, hasNoDeadline: Bool = false,
    onAnswer: (@Sendable (Data) -> Bool)? = nil
  ) -> Result<Data, Failure> {
    guard let (url, arguments) = command.executable else {
      return .failure(.cantRun("“run” names no file in the extension's folder"))
    }
    return run(
      url, arguments: arguments, in: command.folder, input: input,
      environment: environment(for: command, path: path), timeout: timeout, cancel: cancel,
      hasNoDeadline: hasNoDeadline, onAnswer: onAnswer)
  }

  /// Given `onAnswer`, what it writes goes there an answer at a time, what's left at its exit
  /// too, and nothing comes back but that it ended well. `onAnswer` says whether it could read
  /// one: the first it can is what ends the deadline, as only that has a screen to stop it from.
  /// `hasNoDeadline` is a background command's, which has none from the start: `timeout` is then
  /// only what a child it left may hold its output open after it.
  static func run(
    _ url: URL, arguments: [String], in folder: URL, input: Data, environment: [String: String],
    timeout: TimeInterval, cancel: Cancel? = nil, hasNoDeadline: Bool = false,
    onAnswer: (@Sendable (Data) -> Bool)? = nil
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
    let lines = OSAllocatedUnfairLock(initialState: AnswerLines(passesOver: hasNoDeadline))
    let hasAnswered = OSAllocatedUnfairLock(initialState: hasNoDeadline)
    let errors = Collected()
    let closed = DispatchSemaphore(value: 0)
    let errorsClosed = DispatchSemaphore(value: 0)
    stdout.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        closed.signal()
      } else if let onAnswer {
        // Nothing more of one that was stopped. In the order written: a handle's handler
        // doesn't run twice at once.
        guard cancel?.isCancelled != true else { return }
        for answer in lines.withLock({ $0.take(data, upTo: limit) }) where onAnswer(answer) {
          hasAnswered.withLock { $0 = true }
        }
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
    let ranOn = exited.wait(timeout: deadline) != .success
    if ranOn {
      // One that has answered is on screen and has no deadline: it runs until it exits or is
      // stopped.
      guard hasAnswered.withLock({ $0 }) else {
        process.terminate()
        return finish(.failure(.timedOut))
      }
      exited.wait()
    }
    // Before its output is waited for: a child it left may hold stdout open to the deadline.
    if cancel?.isCancelled == true { return finish(.failure(.cancelled)) }
    // A child it started may still hold stdout open; it gets what's left of the time, or the
    // time again after one that ran on past it.
    let closing = ranOn ? DispatchTime.now() + timeout : deadline
    guard closed.wait(timeout: closing) == .success else { return finish(.failure(.timedOut)) }
    guard process.terminationStatus == 0 else {
      // Its last words, which may still be on their way.
      _ = errorsClosed.wait(timeout: closing)
      return finish(
        .failure(.failed(process.terminationStatus, ScriptCommand.lastLine(of: errors.text))))
    }
    guard let onAnswer else { return finish(.success(output.data)) }
    // What it wrote last with no newline after it, as most that answer once do.
    let rest = lines.withLock { $0.rest }
    if !String(decoding: rest, as: UTF8.self).allSatisfy(\.isWhitespace) { _ = onAnswer(rest) }
    return finish(.success(Data()))
  }

  /// What a command writes, split into its answers. Each is a whole JSON object, and one
  /// printed over several lines is still one: at each newline, what has gathered since the last
  /// answer is an answer when it reads as an object, and gathers on when it doesn't.
  struct AnswerLines: Sendable {
    /// A background command's: a line that is no object, as a tool it runs may print, is passed
    /// over, where it would keep every status after it from being read.
    var passesOver = false
    /// What's gathered since the last answer; at the exit, an answer with no newline after it.
    private(set) var rest = Data()
    /// How deep in braces and brackets `rest` ends, and whether inside a string, after a `\`.
    private var depth = 0
    private var isInString = false
    private var isEscaped = false

    init(passesOver: Bool = false) { self.passesOver = passesOver }

    /// More of the output, and the answers it completes.
    mutating func take(_ more: Data, upTo limit: Int = .max) -> [Data] {
      var answers: [Data] = []
      var left = more[...]
      while let newline = left.firstIndex(of: UInt8(ascii: "\n")) {
        gather(left[...newline].prefix(max(limit - rest.count, 0)))
        left = left[(newline + 1)...]
        if isObject {
          answers.append(rest)
          self = AnswerLines(passesOver: passesOver)
        } else if passesOver, depth <= 0, !isInString {
          self = AnswerLines(passesOver: true)
        }
      }
      gather(left.prefix(max(limit - rest.count, 0)))
      return answers
    }

    private mutating func gather(_ more: Data) {
      rest.append(more)
      for byte in more {
        if isEscaped {
          isEscaped = false
        } else if isInString {
          isEscaped = byte == UInt8(ascii: "\\")
          isInString = byte != UInt8(ascii: "\"")
        } else if byte == UInt8(ascii: "\"") {
          isInString = true
        } else if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") {
          depth += 1
        } else if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
          depth -= 1
        }
      }
    }

    private var isObject: Bool {
      // Read only where every brace is closed: a list printed over thousands of lines would be
      // read again at each of them.
      depth == 0 && !isInString
        && rest.last { !" \t\r\n".utf8.contains($0) } == UInt8(ascii: "}")
        && (try? JSONSerialization.jsonObject(with: rest)) is [String: Any]
    }
  }

  /// Stops a run from another thread, as when the screen that waited on it is left: the command
  /// gets SIGTERM, at once or as it starts.
  public final class Cancel: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    /// Told the process's id as it starts, on the thread that runs it.
    private let onStart: (@Sendable (Int32) -> Void)?

    public init(onStart: (@Sendable (Int32) -> Void)? = nil) { self.onStart = onStart }

    public func cancel() {
      lock.lock()
      defer { lock.unlock() }
      cancelled = true
      if process?.isRunning == true { process?.terminate() }
    }

    /// Whether it was stopped: what its command still wrote isn't the caller's to show.
    public var isCancelled: Bool {
      lock.lock()
      defer { lock.unlock() }
      return cancelled
    }

    /// `process` has started: it's the one to stop, now when that was asked already.
    func watch(_ process: Process) {
      lock.lock()
      defer { lock.unlock() }
      self.process = process
      onStart?(process.processIdentifier)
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
