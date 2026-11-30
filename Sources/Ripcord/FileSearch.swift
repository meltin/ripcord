import Foundation

/// Search Files' Spotlight query: files in the home folder whose name holds what's typed, or with
/// `inside`, whose text does (Search in Files), lately used first; with nothing typed, the ones
/// used in the last two weeks. Results come back later, on the main thread, and only for the
/// latest text.
@MainActor
final class FileSearch {
  /// Enough for the list; Spotlight can find thousands for a letter.
  static let limit = 60

  private let query = NSMetadataQuery()
  private(set) var text: String?
  private var inside = false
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
  func search(_ text: String, inside: Bool = false, found: @escaping @MainActor () -> Void) {
    let text = text.trimmingCharacters(in: .whitespaces)
    guard text != self.text || inside != self.inside else { return }
    // The other search's files aren't shown while this one's come.
    if inside != self.inside { results = [] }
    self.text = text
    self.inside = inside
    query.stop()
    if let observer { NotificationCenter.default.removeObserver(observer) }
    query.predicate = Self.predicate(for: text, inside: inside)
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

  /// A name holding `text`, or with `inside`, text holding each of its words at a word's start;
  /// case and accents aside, and Spotlight's own wildcards in it taken as they are.
  static func predicate(for text: String, inside: Bool = false) -> NSPredicate {
    guard !text.isEmpty else {
      return NSPredicate(
        format: "%K >= %@", NSMetadataItemLastUsedDateKey,
        Date.now.addingTimeInterval(-14 * 24 * 60 * 60) as NSDate)
    }
    func escaped(_ text: some StringProtocol) -> String {
      text.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "?", with: "\\?")
    }
    guard inside else {
      return NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(escaped(text))*")
    }
    // Word starts, as dupin's: Spotlight answers them from its index in a tenth of a second,
    // where CONTAINS reads every file's text for two.
    let words = text.split(whereSeparator: \.isWhitespace).map {
      NSPredicate(format: "kMDItemTextContent LIKE[cd] %@", "\(escaped($0))*")
    }
    // NSMetadataQuery throws on an AND of one, so a single word goes as it is.
    return words.count == 1 ? words[0] : NSCompoundPredicate(andPredicateWithSubpredicates: words)
  }
}
