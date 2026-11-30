import os

/// Case-insensitive subsequence matching that favours word starts and runs of characters.
public enum Fuzzy {
  /// Returns nil when `query` is not a subsequence of `text`. Higher is better.
  /// Tries every place the first character occurs, so "settings" scores "System Settings" on its
  /// second word instead of scattering across "System".
  // shortcut: greedy after the first character ("vsc" still takes the "s" in "Visual"); switch to
  // dynamic programming if rankings feel wrong.
  public static func score(_ query: String, in text: String) -> Int? {
    match(query, in: text)?.score
  }

  /// How `query` starts `text` or one of its words, case-insensitively, best first.
  public enum Start: Int, Comparable {
    case whole, first, laterWord
    public static func < (lhs: Start, rhs: Start) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  /// `score`, and the first word of `text` that `query` starts, if any, in one pass: the root
  /// search wants both for every name on every keystroke.
  public static func match(_ query: String, in text: String) -> (score: Int, start: Start?)? {
    let needle = lowered(query)
    let (original, haystack) = prepared(text)
    guard let first = needle.first else { return (0, nil) }
    var best: Int?
    var start: Start?
    for index in haystack.indices where haystack[index] == first {
      if let score = greedyScore(needle, haystack, original, from: index), score > best ?? .min {
        best = score
      }
      if start == nil, index + needle.count <= haystack.count,
        !needle.indices.contains(where: { haystack[index + $0] != needle[$0] }),
        isWordStart(original, at: index)
      {
        start = index > 0 ? .laterWord : needle.count == haystack.count ? .whole : .first
      }
    }
    return best.map { ($0, start) }
  }

  /// `text`'s characters and their lowercase, worked out once per name: the root search scores
  /// the same names on every keystroke.
  private static func prepared(_ text: String) -> (original: [Character], lowered: [Character]) {
    if let known = cache.withLock({ $0[text] }) { return known }
    let original = Array(text)
    let entry = (original: original, lowered: lowered(text, as: original))
    cache.withLock {
      // Names come and go with apps and Quicklinks; start over rather than grow without end.
      if $0.count >= 4096 { $0.removeAll() }
      $0[text] = entry
    }
    return entry
  }

  private static let cache = OSAllocatedUnfairLock<[String: ([Character], [Character])]>(
    initialState: [:])

  /// Each character lowercased, as Characters rather than a String apiece: this runs for every
  /// item on every keystroke. Lowercased whole when that keeps one character for each, else one
  /// by one.
  private static func lowered(_ text: String, as characters: [Character]? = nil) -> [Character] {
    let characters = characters ?? Array(text)
    let whole = Array(text.lowercased())
    if whole.count == characters.count { return whole }
    return characters.map { character in
      let lower = character.lowercased()
      return lower.count == 1 ? Character(lower) : character
    }
  }

  private static func greedyScore(
    _ needle: [Character], _ haystack: [Character], _ original: [Character], from start: Int
  ) -> Int? {
    var score = 0
    var next = 0
    var previousMatch = -2
    for index in start..<haystack.count where next < needle.count {
      guard haystack[index] == needle[next] else { continue }
      score += 1
      if index == previousMatch + 1 { score += 5 }
      if isWordStart(original, at: index) { score += 8 }
      previousMatch = index
      next += 1
    }
    return next == needle.count ? score : nil
  }

  private static func isWordStart(_ text: [Character], at index: Int) -> Bool {
    guard index > 0 else { return true }
    let previous = text[index - 1]
    return " -_./".contains(previous) || (previous.isLowercase && text[index].isUppercase)
  }
}
