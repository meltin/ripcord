/// An app whose commands Ripcord lists as a group of their own (CleanShot X's, Arc's), and how
/// to find it, so its icon can stand for them, as Raycast shows an extension's icon.
public struct CommandApp: Sendable, Hashable {
  public let bundleID: String
  /// A URL scheme the app opens, to find an edition installed under another bundle ID.
  public let scheme: String?

  public init(bundleID: String, scheme: String? = nil) {
    self.bundleID = bundleID
    self.scheme = scheme
  }

  public static let cleanShot = CommandApp(bundleID: CleanShotCommand.bundleID, scheme: "cleanshot")
  public static let arc = CommandApp(bundleID: ArcBrowser.arc.bundleID)
  public static let cra = CommandApp(bundleID: ArcBrowser.cra.bundleID)
}

extension SearchResult.Action {
  /// The app this action's command belongs to, for its icon.
  public var commandApp: CommandApp? {
    switch self {
    case .cleanShot: .cleanShot
    case .arc(_, let browser): CommandApp(bundleID: browser.bundleID)
    default: nil
    }
  }
}
