import os

/// Case-insensitive subsequence matching that favours word starts and runs of characters.
public enum Fuzzy {
  /// Returns nil when `query` is not a subsequence of `text`. Higher is better. For the lists
  /// other than the root search, which ranks with `match`.
  /// Tries every place the first character occurs, so "settings" scores "System Settings" on its
  /// second word instead of scattering across "System".
  // shortcut: greedy after the first character ("vsc" still takes the "s" in "Visual"); switch to
  // `match` if these lists rank badly.
  public static func score(_ query: String, in text: String) -> Int? {
    let needle = lowered(query)
    let (original, haystack, _) = prepared(text)
    guard let first = needle.first else { return 0 }
    return haystack.indices.lazy.filter { haystack[$0] == first }
      .compactMap { greedyScore(needle, haystack, original, from: $0) }.max()
  }

  // dupin's weights (crates/dupin-core/src/fuzzy.rs), which `Ranking`'s boost is measured
  // against.
  private static let matched = 16
  private static let prefix = 64
  private static let wordStart = 32
  private static let consecutive = 24
  private static let gap = 3
  private static let gapStart = 6
  /// Shorter names win ties: "Safari" over "Safari Technology Preview" for "saf".
  private static let length = 1
  /// What initials lose for each word they skip: `am` skips AdGuard Mini's Guard.
  private static let skippedWord = wordStart
  /// What initials lose for each word after their last: typing more initials reaches it.
  private static let trailingWord = 4
  /// The distance between two classes of match: more than `Ranking.maxBoost` plus the widest
  /// gap between two scores within a class, so use orders a class but never lifts a match into
  /// a better one: an item the user can't see can't be picked.
  static let classWidth = 2048
  /// Scattered letters 0, then: the query's runs start the name's words in order from the first
  /// ("vsc" for Visual Studio Code); the query runs unbroken from a word start ("ch" in Chess and
  /// in Google Chrome); the query is the whole name ("line" for LINE, whatever use Linear has).
  static let initialsClass = classWidth
  static let runClass = 2 * classWidth
  static let exactClass = 3 * classWidth

  /// How well `query` matches `text` for the root search, as dupin ranks it: its class of match,
  /// then the best alignment of its characters, word starts and runs scoring most. Nil when
  /// `query` is not a subsequence of `text`; whitespace in `query` is ignored.
  public static func match(_ query: String, in text: String) -> Int? {
    match(needle(query), in: text)
  }

  /// `query` as `match` compares it, worked out once for the many names a keystroke matches.
  static func needle(_ query: String) -> [Character] {
    lowered(query).filter { !$0.isWhitespace }
  }

  static func match(_ needle: [Character], in text: String) -> Int? {
    let (chars, lower, starts) = prepared(text)
    guard let first = needle.first, isSubsequence(needle, of: lower) else { return nil }
    let n = lower.count
    // best[j]: the best score with the query so far matched and its last character at j. A
    // gap's cost grows with its length, so the best earlier position is a running maximum.
    let none = Int.min / 2
    var best = [Int](repeating: none, count: n)
    var next = best
    for (i, q) in needle.enumerated() {
      var gapped = none
      for j in 0..<n {
        if j >= 2, best[j - 2] > none { gapped = max(gapped, best[j - 2] + gap * (j - 1)) }
        guard lower[j] == q else {
          next[j] = none
          continue
        }
        let bonus = matched + (starts[j] ? wordStart : 0)
        if i == 0 {
          next[j] = bonus + (j == 0 ? prefix : -gapStart - min(j, 12))
          continue
        }
        let far = gapped > none ? gapped - gapStart - gap * j : none
        let near = j >= 1 && best[j - 1] > none ? best[j - 1] + consecutive : none
        let chosen = max(far, near)
        next[j] = chosen > none ? chosen + bonus : none
      }
      swap(&best, &next)
    }
    let total = best.max() ?? 0
    // The whole name and its initials both begin with its first letter or digit: one comparison
    // rules both out for most names, on every keystroke.
    let mayLead = !(chars[0].isLetter || chars[0].isNumber) || lower[0] == first
    let score: Int
    if mayLead, lower.lazy.filter({ !$0.isWhitespace }).elementsEqual(needle) {
      score = exactClass + total
    } else if runsFromWordStart(needle, lower, starts) {
      score = runClass + total
    } else if mayLead, let initials = initials(needle, chars, lower, starts) {
      // How far apart initials are says nothing about how well they match; which words they
      // start does.
      score = initialsClass + initials
    } else {
      score = total
    }
    return score - length * n
  }

  /// Where `match`'s best alignment puts `needle`'s characters in `text`, as indices into
  /// `Array(text)`: what a shown row colors. Apart from `match`, which every name runs on every
  /// keystroke without needing them; empty when `needle` doesn't match.
  static func positions(_ needle: [Character], in text: String) -> [Int] {
    let (_, lower, starts) = prepared(text)
    guard !needle.isEmpty, isSubsequence(needle, of: lower) else { return [] }
    let n = lower.count
    let none = Int.min / 2
    var best = [Int](repeating: none, count: n)
    var next = best
    // from[i * n + j]: where the query's character before i matched, with character i at j.
    var from = [Int](repeating: -1, count: needle.count * n)
    for (i, q) in needle.enumerated() {
      var gapped = (score: none, at: -1)
      for j in 0..<n {
        // Ties go to the later character, as dupin's.
        if j >= 2, best[j - 2] > none, best[j - 2] + gap * (j - 1) >= gapped.score {
          gapped = (best[j - 2] + gap * (j - 1), j - 2)
        }
        next[j] = none
        guard lower[j] == q else { continue }
        let bonus = matched + (starts[j] ? wordStart : 0)
        if i == 0 {
          next[j] = bonus + (j == 0 ? prefix : -gapStart - min(j, 12))
          continue
        }
        let far = gapped.score > none ? gapped.score - gapStart - gap * j : none
        let near = j >= 1 && best[j - 1] > none ? best[j - 1] + consecutive : none
        guard max(far, near) > none else { continue }
        // A run wins ties, as dupin's.
        (next[j], from[i * n + j]) = near >= far ? (near + bonus, j - 1) : (far + bonus, gapped.at)
      }
      swap(&best, &next)
    }
    // The best end, the earliest on ties, as dupin's: `max(by:)` keeps the first of equals.
    guard var j = best.indices.max(by: { best[$0] < best[$1] }) else { return [] }
    var positions = [Int](repeating: 0, count: needle.count)
    for i in needle.indices.reversed() {
      positions[i] = j
      j = from[i * n + j]
    }
    return positions
  }

  private static func isSubsequence(_ needle: [Character], of haystack: [Character]) -> Bool {
    var rest = haystack[...]
    return needle.allSatisfy { character in
      guard let index = rest.firstIndex(of: character) else { return false }
      rest = rest[(index + 1)...]
      return true
    }
  }

  private static func runsFromWordStart(
    _ needle: [Character], _ lower: [Character], _ starts: [Bool]
  ) -> Bool {
    guard lower.count >= needle.count else { return false }
    return (0...(lower.count - needle.count)).contains { start in
      starts[start] && lower[start..<(start + needle.count)].elementsEqual(needle)
    }
  }

  /// When the query is the name's initials, minus what the words it skips and leaves after its
  /// last cost, at the least: its characters matched in runs that each begin a word at its first
  /// letter or digit, the first run the name's first word.
  private static func initials(
    _ needle: [Character], _ chars: [Character], _ lower: [Character], _ starts: [Bool]
  ) -> Int? {
    let n = lower.count
    let initial = (0..<n).map { starts[$0] && (chars[$0].isLetter || chars[$0].isNumber) }
    guard let firstWord = initial.firstIndex(of: true), lower[firstWord] == needle[0] else {
      return nil
    }
    // cost[j]: the least the words skipped so far cost, with the query so far matched and its
    // last character at j. A run beginning at j after one ending at k skips the words between:
    // a running minimum of `cost[k] - skippedWord * word(k)`.
    let none = Int.max / 2
    var cost = [Int](repeating: none, count: n)
    for (i, q) in needle.enumerated() {
      var next = [Int](repeating: none, count: n)
      var earlier = none
      var word = 0
      for j in 0..<n {
        if j >= 1, lower[j] != q, cost[j - 1] < none {
          earlier = min(earlier, cost[j - 1] - skippedWord * word)
        }
        if initial[j] { word += 1 }
        guard lower[j] == q else { continue }
        if i == 0 {
          next[j] = initial[j] && word == 1 ? 0 : none
        } else {
          let jump = initial[j] && earlier < none ? earlier + skippedWord * (word - 1) : none
          next[j] = min(j >= 1 ? cost[j - 1] : none, jump)
        }
      }
      cost = next
    }
    let words = initial.filter { $0 }.count
    var word = 0
    var least = none
    for j in 0..<n {
      if initial[j] { word += 1 }
      if cost[j] < none { least = min(least, cost[j] + trailingWord * (words - word)) }
    }
    return least < none ? -least : nil
  }

  /// After a separator, a capital after a lowercase letter ("FaceTime"), or a digit after a
  /// non-digit, as dupin's.
  private static func startsWord(_ text: [Character], at index: Int) -> Bool {
    guard index > 0 else { return true }
    let (previous, here) = (text[index - 1], text[index])
    return !(previous.isLetter || previous.isNumber)
      || (previous.isLowercase && here.isUppercase) || (!previous.isNumber && here.isNumber)
  }

  /// `text`'s characters, their lowercase and which start a word, worked out once per name: the
  /// root search scores the same names on every keystroke.
  private static func prepared(_ text: String) -> Prepared {
    if let known = cache.withLock({ $0[text] }) { return known }
    let original = Array(text)
    let entry = (
      original: original, lowered: lowered(text, as: original),
      starts: original.indices.map { startsWord(original, at: $0) }
    )
    cache.withLock {
      // Names come and go with apps and Quicklinks; start over rather than grow without end.
      if $0.count >= 4096 { $0.removeAll() }
      $0[text] = entry
    }
    return entry
  }

  private typealias Prepared = (original: [Character], lowered: [Character], starts: [Bool])
  private static let cache = OSAllocatedUnfairLock<[String: Prepared]>(initialState: [:])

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
