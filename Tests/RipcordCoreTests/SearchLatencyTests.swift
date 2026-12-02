import Foundation
import Testing

@testable import RipcordCore

/// How fast the root search answers a keystroke, on a load like a real Mac's, and that speeding
/// it up hasn't changed what it finds or in which order.
@Suite struct SearchLatencyTests {
  static let appNames = [
    "Safari", "Mail", "Calendar", "Notes", "Reminders", "Maps", "Photos", "Messages", "FaceTime",
    "Music", "Podcasts", "TV", "Books", "App Store", "System Settings", "Finder", "Terminal",
    "Activity Monitor", "Console", "Disk Utility", "Preview", "TextEdit", "Calculator",
    "Dictionary", "Font Book", "Keychain Access", "Screenshot", "QuickTime Player", "Shortcuts",
    "Automator", "Script Editor", "Xcode", "Simulator", "Instruments", "Visual Studio Code",
    "Cursor", "Zed", "Google Chrome", "Firefox", "Arc", "Slack", "Discord", "Zoom",
    "Microsoft Teams",
    "Microsoft Word", "Microsoft Excel", "Microsoft PowerPoint", "Microsoft Outlook", "OneDrive",
    "Figma", "Sketch", "Adobe Photoshop 2026", "Adobe Illustrator 2026", "Adobe Lightroom",
    "Docker", "Postman", "TablePlus", "Sequel Ace", "1Password", "Bitwarden", "Raycast", "Alfred",
    "CleanShot X", "Bartender 5", "Rectangle", "Magnet", "Amphetamine", "Spotify", "VLC", "IINA",
    "Obsidian", "Notion", "Bear", "Things 3", "Todoist", "Fantastical", "Day One", "Craft",
    "GitHub Desktop", "Tower", "Fork", "Sourcetree", "iTerm", "Warp", "Ghostty", "Kitty",
    "Android Studio", "IntelliJ IDEA", "PyCharm", "WebStorm", "DataGrip", "Rider", "GoLand",
    "Pages", "Numbers", "Keynote", "GarageBand", "iMovie", "Final Cut Pro", "Logic Pro",
    "Motion", "Compressor", "LINE", "WhatsApp", "Telegram", "Signal", "Kindle", "Steam",
    "テキストエディット", "プレビュー", "システム設定", "カレンダー", "メモ", "写真", "ミュージック",
  ]

  static let apps: [AppEntry] =
    appNames.map {
      // One in the user's language is found by its reading and its file's name too.
      AppEntry(
        url: URL(fileURLWithPath: "/Applications/\($0).app"),
        names: $0.allSatisfy(\.isASCII) ? [$0] : [$0, "\($0.count) yomi kata", "App \($0.count)"],
        bundleID: nil)
    }
    // The rest of a busy Applications folder: helpers and tools with ordinary names.
    + (1...40).map {
      AppEntry(
        url: URL(fileURLWithPath: "/Applications/Utility \($0).app"),
        names: ["Utility Tool \($0)"], bundleID: nil)
    }

  static let quicklinks = (1...20).map {
    Quicklink(
      name: "Search Site \($0)", url: "https://example\($0).com/?q={query}", keyword: "s\($0)")
  }

  static let items: [String: ItemSettings] = Dictionary(
    uniqueKeysWithValues: apps.prefix(30).enumerated().map {
      ($1.settingsKey, ItemSettings(alias: "a\($0)"))
    })

  static let queries = [
    "s", "sa", "saf", "safari", "t", "te", "ter", "terminal", "c", "ch", "chr", "chrome", "v",
    "vs", "x", "xc", "sl", "sla", "slack", "no", "not", "notes", "f", "fi", "fin", "finder",
    "テ", "テキスト",
  ]

  func milliseconds(_ body: () -> Void) -> Double {
    let start = ContinuousClock.now
    body()
    let elapsed = ContinuousClock.now - start
    return Double(elapsed.components.seconds) * 1000
      + Double(elapsed.components.attoseconds) / 1e15
  }

  @Test func answersAKeystrokeQuickly() {
    var ranking = Ranking()
    // Picked for what was typed too, so each keystroke weighs the picks.
    for app in Self.apps.prefix(50) {
      for length in 1...3 {
        ranking.record(app.settingsKey, query: String(app.names[0].prefix(length)))
      }
    }
    // Each keystroke's best of 15: what the search costs, not what else the machine was doing,
    // which on CI's shared runner moved the p95 between 2.9 and 5.6 ms for the same code.
    var times = Self.queries.map { query in
      (0..<15).map { _ in
        milliseconds {
          _ = Search.results(
            for: query, apps: Self.apps, quicklinks: Self.quicklinks, items: Self.items,
            ranking: ranking)
        }
      }.min() ?? 0
    }
    times.sort()
    let p95 = times[times.count * 95 / 100]
    print("search p95 \(p95) ms, p50 \(times[times.count / 2]) ms")
    // A third of dupin's 3 ms in a release build, as Ripcord runs; a debug build, as `swift test`
    // builds by default, does the same work several times slower.
    #if DEBUG
      let local = 6.0
    #else
      let local = 1.0
    #endif
    // CI's shared runner is slower and noisier than a Mac at rest, so it sets its own limit.
    let limit =
      ProcessInfo.processInfo.environment["RIPCORD_SEARCH_P95_LIMIT_MS"].flatMap(Double.init)
      ?? local
    #expect(p95 <= limit, "p95 \(p95) ms over \(times.count) keystrokes")
  }

  /// `Fuzzy.score` as it was before it was made faster: every character lowercased as a String.
  static func slowScore(_ query: String, in text: String) -> Int? {
    let needle = query.map { $0.lowercased() }
    let original = Array(text)
    let haystack = original.map { $0.lowercased() }
    guard let first = needle.first else { return 0 }
    func isWordStart(_ index: Int) -> Bool {
      guard index > 0 else { return true }
      let previous = original[index - 1]
      return " -_./".contains(previous) || (previous.isLowercase && original[index].isUppercase)
    }
    return haystack.indices.filter { haystack[$0] == first }.compactMap { start -> Int? in
      var score = 0
      var next = 0
      var previousMatch = -2
      for index in start..<haystack.count where next < needle.count {
        guard haystack[index] == needle[next] else { continue }
        score += 1
        if index == previousMatch + 1 { score += 5 }
        if isWordStart(index) { score += 8 }
        previousMatch = index
        next += 1
      }
      return next == needle.count ? score : nil
    }.max()
  }

  @Test func scoresAsBefore() {
    let texts =
      Self.appNames + Self.quicklinks.map(\.name) + [
        "İstanbul", "Straße", "ÉCOLE", "naïve café", "VisualStudioCode", "a.b-c_d e", "👍🏽 Thumbs",
        "ＡＢＣ", "Ⅻ", "",
      ]
    let queries = Self.queries + ["i", "ss", "é", "vsc", "ab", "👍", "ａ", "XII", "e c", ""]
    for text in texts {
      for query in queries {
        #expect(
          Fuzzy.score(query, in: text) == Self.slowScore(query, in: text),
          "\(query) in \(text)")
      }
    }
  }
}
