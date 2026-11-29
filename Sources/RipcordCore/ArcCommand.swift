import Foundation

/// Arc's commands, as Raycast's Arc extension has them: Open New Window and Open New Incognito
/// Window through Arc's AppleScript, Open New Blank Window through its File menu, and Search
/// History, a list of what Arc's history file holds.
public enum ArcCommand: String, CaseIterable, Sendable {
  // Raw values are the settings keys' stable part, spelled out so a rename never strands them.
  case newWindow = "new-window"
  case newBlankWindow = "new-blank-window"
  case newIncognitoWindow = "new-incognito-window"
  case searchHistory = "search-history"

  /// Arc's bundle ID, for finding the app and hiding the commands without it.
  public static let bundleID = "company.thebrowser.Browser"

  /// The File menu item Open New Blank Window presses: Arc has no script for it, and its menus
  /// keep this identifier whatever the language.
  public static let blankWindowMenuItem = "newBlankWindow"

  public var title: String {
    switch self {
    // Raycast's Arc extension's titles.
    case .newWindow: "Open New Window"
    case .newBlankWindow: "Open New Blank Window"
    case .newIncognitoWindow: "Open New Incognito Window"
    case .searchHistory: "Search History"
    }
  }

  public var settingsKey: String { "arc:\(rawValue)" }

  /// The error number Open New Window's script stops with when Arc has no Space by that name.
  public static let noSuchSpace = 1000

  /// Its field beside the search bar, as Raycast's: the Space to show, or the page to open.
  public var arguments: [ScriptCommand.Argument]? {
    switch self {
    case .newWindow: [ScriptCommand.Argument(type: .text, placeholder: "Space", optional: true)]
    case .newIncognitoWindow:
      [ScriptCommand.Argument(type: .text, placeholder: "URL", optional: true)]
    case .newBlankWindow, .searchHistory: nil
    }
  }

  /// The AppleScript opening the window, with `argument` as its Space or page; nil for Open New
  /// Blank Window, which presses a menu item instead.
  public func script(argument: String) -> String? {
    let argument = argument.trimmingCharacters(in: .whitespacesAndNewlines)
    let then: String
    switch self {
    case .newBlankWindow, .searchHistory: return nil
    case .newWindow:
      let space = Self.quoted(argument)
      // A Space Arc doesn't have (-1728, no such object) takes back the window just made, and
      // says so. Arc's scripting has no `exists`.
      then =
        argument.isEmpty
        ? ""
        : """
        tell front window
          try
            tell space \(space) to focus
          on error number -1728
            close
            error number \(Self.noSuchSpace)
          end try
        end tell
        """
    case .newIncognitoWindow:
      then =
        Self.page(for: argument).map {
          "tell front window to make new tab with properties {URL:\(Self.quoted($0))}"
        } ?? ""
    }
    return """
      tell application id "\(Self.bundleID)"
        make new window with properties {incognito:\(self == .newIncognitoWindow)}
        activate
        \(then)
      end tell
      """
  }

  /// What Open New Incognito Window opens for its field: a URL as typed (https:// added when it
  /// has no scheme), anything else searched on Google, as Raycast's does by default.
  static func page(for text: String) -> String? {
    guard !text.isEmpty else { return nil }
    if text.contains("://") { return text }
    let looksLikeHost =
      text.range(
        of: #"^(?:[\w-]+\.)+[a-z]{2,}(?:[:/?#]\S*)?$|^localhost(?::\d+)?(?:/\S*)?$"#,
        options: [.regularExpression, .caseInsensitive]) != nil
    if looksLikeHost { return "https://" + text }
    var components = URLComponents(string: "https://www.google.com/search")
    components?.queryItems = [URLQueryItem(name: "q", value: text)]
    return components?.url?.absoluteString
  }

  /// `text` as an AppleScript string literal.
  static func quoted(_ text: String) -> String {
    "\""
      + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
        of: "\"", with: "\\\"")
      + "\""
  }
}
