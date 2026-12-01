import Foundation

/// What the `ripcord` command asks the running app over its socket, one JSON line each way.
/// It can only do what the same user could already do by hand: show the panel with a query,
/// ask them to pick a line, read or write the config file, and list, install, update or remove
/// extensions, each change asked in the panel first.
public enum ControlRequest: Codable, Equatable, Sendable {
  case open(query: String?)
  case pick(items: [String], placeholder: String?)
  case configGet(key: String?)
  case configSet(key: String, json: String)
  case extensionList
  /// An extension's folder, by its absolute path: the app's working folder isn't the caller's.
  case extensionInstall(folder: String)
  case extensionUpdate(name: String)
  case extensionRemove(name: String)
}

public struct ControlResponse: Codable, Equatable, Sendable {
  /// What to print on stdout.
  public var output: String?
  /// What went wrong, for stderr.
  public var error: String?
  /// A pick left without choosing, as Esc does.
  public var cancelled: Bool

  public init(output: String? = nil, error: String? = nil, cancelled: Bool = false) {
    self.output = output
    self.error = error
    self.cancelled = cancelled
  }

  /// 0 done, 1 a pick or question left unanswered, 2 an error, as docs/command-line.md lists.
  public var exitCode: Int32 { error != nil ? 2 : cancelled ? 1 : 0 }
}

public enum Control {
  /// The socket, in this user's own temporary folder: read from the system rather than
  /// `TMPDIR`, which a Nix shell or ssh session may change, so the command always finds the app.
  public static var socketPath: String {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
    let folder =
      length > 0
      ? String(decoding: buffer.prefix(length - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
      : NSTemporaryDirectory()
    return (folder as NSString).appendingPathComponent("ripcord.sock")
  }

  /// The most a pick takes, so a runaway pipe can't fill the panel or the app's memory.
  public static let maxPickItems = 10_000

  public static let usage = """
    usage: ripcord open [--query TEXT]
           ripcord pick [--placeholder TEXT] < lines
           ripcord config get [KEY]
           ripcord config set KEY JSON
           ripcord ext list
           ripcord ext install FOLDER
           ripcord ext update NAME
           ripcord ext remove NAME
           ripcord mcp
    """

  /// What a pick can list: no empty lines, and at most `maxPickItems`.
  public static func pickable(_ items: [String]) -> [String] {
    Array(items.filter { !$0.isEmpty }.prefix(maxPickItems))
  }

  /// The request `arguments` (without the command's own name) ask for; `stdin` gives a pick's
  /// lines. Nil with a usage error when they don't parse.
  public static func request(
    from arguments: [String], stdin: () -> String = { "" },
    directory: String = FileManager.default.currentDirectoryPath
  ) -> Result<ControlRequest, UsageError> {
    switch arguments.first {
    case "open":
      let rest = Array(arguments.dropFirst())
      if rest.isEmpty { return .success(.open(query: nil)) }
      guard rest.count == 2, rest[0] == "--query" else { return .failure(UsageError()) }
      return .success(.open(query: rest[1]))
    case "pick":
      let rest = Array(arguments.dropFirst())
      let placeholder: String?
      if rest.isEmpty {
        placeholder = nil
      } else if rest.count == 2, rest[0] == "--placeholder" {
        placeholder = rest[1]
      } else {
        return .failure(UsageError())
      }
      let lines = stdin().split(separator: "\n").map(String.init)
      return .success(.pick(items: pickable(lines), placeholder: placeholder))
    case "config":
      let rest = Array(arguments.dropFirst())
      switch (rest.first, rest.count) {
      case ("get", 1): return .success(.configGet(key: nil))
      case ("get", 2): return .success(.configGet(key: rest[1]))
      case ("set", 3): return .success(.configSet(key: rest[1], json: rest[2]))
      default: return .failure(UsageError())
      }
    case "ext":
      let rest = Array(arguments.dropFirst())
      switch (rest.first, rest.count) {
      case ("list", 1): return .success(.extensionList)
      case ("install", 2):
        // Relative to where the command was run, which the app can't know.
        let folder = URL(
          fileURLWithPath: rest[1], relativeTo: URL(fileURLWithPath: directory, isDirectory: true))
        return .success(.extensionInstall(folder: folder.standardizedFileURL.path))
      case ("update", 2): return .success(.extensionUpdate(name: rest[1]))
      case ("remove", 2): return .success(.extensionRemove(name: rest[1]))
      default: return .failure(UsageError())
      }
    default:
      return .failure(UsageError())
    }
  }

  public struct UsageError: Error, Equatable {}
}
