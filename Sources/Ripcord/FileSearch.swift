import Foundation

/// Search Files' Spotlight query: files in the home folder whose name holds what's typed, lately
/// used first; with nothing typed, the ones used in the last two weeks. Results come back later,
/// on the main thread, and only for the latest text.
@MainActor
final class FileSearch {
  /// Enough for the list; Spotlight can find thousands for a letter.
  static let limit = 60

  private let query = NSMetadataQuery()
  private(set) var text: String?
  private(set) var results: [URL] = []
  private var observer: NSObjectProtocol?

  init() {
    query.searchScopes = [NSMetadataQueryUserHomeScope]
    query.sortDescriptors = [
      NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)
    ]
  }

  /// Starts looking for `text`, unless that's what was looked for last; `found` runs once the
  /// first results are in.
  func search(_ text: String, found: @escaping @MainActor () -> Void) {
    let text = text.trimmingCharacters(in: .whitespaces)
    guard text != self.text else { return }
    self.text = text
    query.stop()
    if let observer { NotificationCenter.default.removeObserver(observer) }
    query.predicate = Self.predicate(for: text)
    observer = NotificationCenter.default.addObserver(
      forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.query.disableUpdates()
        self.results = (0..<min(self.query.resultCount, Self.limit)).compactMap {
          (self.query.result(at: $0) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey)
            as? String
        }
        .map { URL(fileURLWithPath: $0) }
        self.query.enableUpdates()
        found()
      }
    }
    query.start()
  }

  /// Stops looking, as the list closes; the next search starts afresh.
  func stop() {
    query.stop()
    text = nil
    results = []
  }

  /// A name holding `text`, case and accents aside; Spotlight's own wildcards in it are taken
  /// as they are.
  static func predicate(for text: String) -> NSPredicate {
    guard !text.isEmpty else {
      return NSPredicate(
        format: "%K >= %@", NSMetadataItemLastUsedDateKey,
        Date.now.addingTimeInterval(-14 * 24 * 60 * 60) as NSDate)
    }
    let escaped = text.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "?", with: "\\?")
    return NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(escaped)*")
  }
}
