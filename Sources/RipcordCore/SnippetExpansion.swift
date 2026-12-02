import Foundation

/// Keyword expansion's settings, the main ones Raycast's Snippets settings have.
public struct SnippetExpansion: Codable, Equatable, Sendable {
  /// When a typed keyword turns into its snippet, as Raycast's Expansion Mode.
  public enum Mode: String, Codable, CaseIterable, Sendable {
    case immediately
    case afterDelimiterKeeping
    case afterDelimiterDiscarding

    public var title: String {
      switch self {
      case .immediately: "Immediately"
      case .afterDelimiterKeeping: "After Delimiter (keeping)"
      case .afterDelimiterDiscarding: "After Delimiter (discarding)"
      }
    }
  }

  /// How long a typed keyword waits before it expands, as Raycast's Injection Delay; a key typed
  /// meanwhile keeps the keyword as typed, so a longer word that contains it can be finished.
  public enum InjectionDelay: String, Codable, CaseIterable, Sendable {
    case none, short, regular, long, extraLong

    public var title: String {
      switch self {
      case .none: "None"
      case .short: "Short"
      case .regular: "Regular"
      case .long: "Long"
      case .extraLong: "Extra Long"
      }
    }

    /// Raycast doesn't publish its timings; these are Ripcord's own.
    public var seconds: Double {
      switch self {
      case .none: 0
      case .short: 0.1
      case .regular: 0.25
      case .long: 0.5
      case .extraLong: 1
      }
    }
  }

  /// How long the expansion's text stays on the clipboard, as Raycast's Response Time; slower
  /// for apps that paste late, or drop characters.
  public enum ResponseTime: String, Codable, CaseIterable, Sendable {
    case instant, quick, `default`, delayed, extended

    public var title: String {
      switch self {
      case .instant: "Instant"
      case .quick: "Quick"
      case .default: "Default"
      case .delayed: "Delayed"
      case .extended: "Extended"
      }
    }

    /// Seconds before ⌘V, after the keyword's Backspaces, and before the clipboard is put back.
    /// Raycast doesn't publish its timings; Default is what Ripcord always used.
    public var timing: (beforePaste: Double, restoreAfter: Double) {
      switch self {
      case .instant: (0, 0.25)
      case .quick: (0, 0.35)
      case .default: (0, 0.5)
      case .delayed: (0.05, 1)
      case .extended: (0.15, 2)
      }
    }
  }

  public var isEnabled: Bool
  public var mode: Mode
  /// Off, a keyword expands only as a word of its own, not at the end of a longer one.
  public var expandsWithinWords: Bool
  /// Bundle IDs of apps it never runs in.
  public var disabledApps: [String]
  /// Delete Snippet asks first, as Raycast's "Show Warning Before Deleting Snippets"; on by default.
  public var showDeleteWarning: Bool
  public var injectionDelay: InjectionDelay
  /// Seconds a typed keyword waits before it expands. Injection Delay counts only as a keyword is
  /// typed: in the After Delimiter modes the delimiter already said the word ended, and the next
  /// word's first key would cancel it.
  public var expansionDelay: Double { mode == .immediately ? injectionDelay.seconds : 0 }
  public var responseTime: ResponseTime
  /// A sound after each automatic expansion; off by default.
  public var completionSound: Bool
  /// On, keywords that are also macOS text replacements expand too; off, they're left to macOS,
  /// so the two don't both insert. On by default, as Ripcord always expanded them.
  public var overridesSystemSnippets: Bool

  public init(
    isEnabled: Bool = true, mode: Mode = .immediately, expandsWithinWords: Bool = false,
    disabledApps: [String] = SnippetExpansion.defaultDisabledApps, showDeleteWarning: Bool = true,
    injectionDelay: InjectionDelay = .none, responseTime: ResponseTime = .default,
    completionSound: Bool = false, overridesSystemSnippets: Bool = true
  ) {
    self.isEnabled = isEnabled
    self.mode = mode
    self.expandsWithinWords = expandsWithinWords
    self.disabledApps = disabledApps
    self.showDeleteWarning = showDeleteWarning
    self.injectionDelay = injectionDelay
    self.responseTime = responseTime
    self.completionSound = completionSound
    self.overridesSystemSnippets = overridesSystemSnippets
  }

  /// The keywords that expand: all of them when overriding, else those macOS's text replacements
  /// (`systemShortcuts`) don't also use.
  /// While a Japanese input method composes the keys (`composing`), only those whose keys stay a
  /// character each, and only when expanding at once: Space would convert, not delimit.
  public func keywords(
    _ keywords: [String], systemShortcuts: Set<String>, composing: Bool = false
  ) -> [String] {
    guard !composing || mode == .immediately else { return [] }
    return keywords.filter {
      (overridesSystemSnippets || !systemShortcuts.contains($0))
        && (!composing || Self.staysAsTyped($0))
    }
  }

  /// What romaji turns into one character from several keys: a vowel ends a kana, and these few
  /// make ん or a symbol without one.
  private static let composed = [
    "nn", "n'", "xn", "zh", "zj", "zk", "zl", "z.", "z,", "z-", "z/", "z[", "z]",
  ]

  /// Whether a keyword typed in romaji leaves as many characters as keys, so that many
  /// Backspaces take back the keyword and nothing before it. Raycast doesn't check, and takes a
  /// character too many.
  // shortcut: romaji only; JIS kana typing joins a voiced mark to its kana. Upgrade if someone types that way.
  public static func staysAsTyped(_ keyword: String) -> Bool {
    let keys = keyword.lowercased()
    return !keys.contains(where: { "aiueo".contains($0) })
      && !composed.contains(where: keys.contains)
  }

  /// Short keys in config.json, as its other settings have.
  enum CodingKeys: String, CodingKey {
    case isEnabled = "enabled"
    case mode
    case expandsWithinWords = "withinWords"
    case disabledApps
    case showDeleteWarning
    case injectionDelay
    case responseTime
    case completionSound
    case overridesSystemSnippets = "overrideSystemSnippets"
  }

  /// Password managers, as Raycast starts with, so a keyword typed there is never replaced.
  public static let defaultDisabledApps = ["com.1password.1password", "com.apple.keychainaccess"]

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    mode = (try? container.decodeIfPresent(Mode.self, forKey: .mode)) ?? .immediately
    expandsWithinWords =
      try container.decodeIfPresent(Bool.self, forKey: .expandsWithinWords) ?? false
    disabledApps =
      try container.decodeIfPresent([String].self, forKey: .disabledApps)
      ?? Self.defaultDisabledApps
    showDeleteWarning = try container.decodeIfPresent(Bool.self, forKey: .showDeleteWarning) ?? true
    injectionDelay =
      (try? container.decodeIfPresent(InjectionDelay.self, forKey: .injectionDelay))
      ?? InjectionDelay.none
    responseTime =
      (try? container.decodeIfPresent(ResponseTime.self, forKey: .responseTime)) ?? .default
    completionSound =
      (try? container.decodeIfPresent(Bool.self, forKey: .completionSound)) ?? false
    overridesSystemSnippets =
      (try? container.decodeIfPresent(Bool.self, forKey: .overridesSystemSnippets)) ?? true
  }
}

/// What's been typed since the caret last jumped, matched against snippets' keywords.
public struct KeywordMatcher: Sendable {
  public struct Match: Equatable, Sendable {
    public let keyword: String
    /// Characters to take back before pasting: the keyword, and a delimiter typed after it.
    public let deleting: Int
    /// What goes back after the snippet: the delimiter, when it's kept.
    public let trailing: String
  }

  private var typed: [Character] = []
  /// Longer than any keyword needs; kept in memory only.
  private static let limit = 64
  /// What ends a keyword in the After Delimiter modes. Return and Tab aren't among them: they
  /// send or move on, which a Backspace can't take back.
  private static let delimiters: Set<Character> = [" ", ".", ",", "!", "?", ":", ";"]

  public init() {}

  /// Takes one typed character; the match to expand now, if this completes one.
  public mutating func type(
    _ character: Character, keywords: [String], mode: SnippetExpansion.Mode, withinWords: Bool
  ) -> Match? {
    if character.isNewline || character == "\t" {
      reset()
      return nil
    }
    if mode != .immediately, Self.delimiters.contains(character),
      let keyword = matching(keywords, withinWords: withinWords)
    {
      reset()
      return Match(
        keyword: keyword, deleting: keyword.count + 1,
        trailing: mode == .afterDelimiterKeeping ? String(character) : "")
    }
    keep(character)
    guard mode == .immediately, let keyword = matching(keywords, withinWords: withinWords) else {
      return nil
    }
    reset()
    return Match(keyword: keyword, deleting: keyword.count, trailing: "")
  }

  /// Takes a character as typed, without matching: what a match put off by Injection Delay
  /// leaves, so typing on past the keyword still sees it.
  public mutating func keep(_ character: Character) {
    typed.append(character)
    if typed.count > Self.limit { typed.removeFirst(typed.count - Self.limit) }
  }

  public mutating func deleteBackward() {
    _ = typed.popLast()
  }

  /// Forgets what was typed, as when the caret moves somewhere else.
  public mutating func reset() {
    typed.removeAll()
  }

  /// The longest keyword the typed text ends with, standing as a word of its own unless
  /// `withinWords`. Empty keywords and ones with spaces never match.
  private func matching(_ keywords: [String], withinWords: Bool) -> String? {
    keywords.filter { keyword in
      let characters = Array(keyword)
      guard !characters.isEmpty, !characters.contains(where: \.isWhitespace),
        typed.count >= characters.count, Array(typed.suffix(characters.count)) == characters
      else { return false }
      let before = typed.dropLast(characters.count).last
      return withinWords || before.map { !$0.isLetter && !$0.isNumber } ?? true
    }
    .max { $0.count < $1.count }
  }
}

/// Typed keys turned into the keywords they complete, expanded at once or after Injection Delay.
/// Every key calls off a match still waiting.
@MainActor
public final class KeywordTrigger {
  private var matcher = KeywordMatcher()
  /// A match waiting out Injection Delay.
  private let pending: DelayedAction

  public init(schedule: @escaping Schedule = scheduleOnMain) {
    pending = DelayedAction(schedule: schedule)
  }

  /// Forgets what was typed, and a match still waiting, as when the caret moves.
  public func reset() {
    pending.cancel()
    matcher.reset()
  }

  public func deleteBackward() {
    pending.cancel()
    matcher.deleteBackward()
  }

  /// Takes typed `characters`. A keyword they complete goes to `expand` now, or after
  /// `settings`' Injection Delay if `isStillTyping` then; characters after it are dropped.
  public func type(
    _ characters: String, keywords: [String], settings: SnippetExpansion,
    isStillTyping: @escaping @MainActor () -> Bool,
    expand: @escaping @MainActor (KeywordMatcher.Match) -> Void
  ) {
    // Typed during Injection Delay: the keyword was part of something longer.
    pending.cancel()
    for character in characters {
      let before = matcher
      guard
        let match = matcher.type(
          character, keywords: keywords, mode: settings.mode,
          withinWords: settings.expandsWithinWords)
      else { continue }
      let delay = settings.expansionDelay
      guard delay > 0 else { return expand(match) }
      // Kept as typed until it expands, so typing on into a longer word or keyword still sees it.
      matcher = before
      matcher.keep(character)
      pending.run(after: delay) { [weak self] in
        guard let self else { return }
        // Still where the keyword was typed: focus can move without a key or click.
        guard isStillTyping() else { return matcher.reset() }
        matcher.reset()
        expand(match)
      }
      return
    }
  }
}
