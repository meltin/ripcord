import Carbon.HIToolbox
import Foundation
import Testing

@testable import RipcordCore

@Suite struct FuzzyTests {
  @Test func rejectsNonSubsequence() {
    #expect(Fuzzy.score("xyz", in: "Safari") == nil)
  }

  @Test func isCaseInsensitive() {
    #expect(Fuzzy.score("SAF", in: "safari") != nil)
  }

  @Test func prefersWordStarts() throws {
    let wordStart = try #require(Fuzzy.score("code", in: "Visual Studio Code"))
    let midWord = try #require(Fuzzy.score("code", in: "Xcode"))
    #expect(wordStart > midWord)
  }

  @Test func ranksByClassOfMatch() throws {
    func match(_ query: String, _ text: String) throws -> Int {
      try #require(Fuzzy.match(query, in: text))
    }
    let whole = try match("SYSTEM settings", "System Settings")
    let run = try match("sys", "System Settings")
    let laterRun = try match("set", "System Settings")
    let initials = try match("vsc", "Visual Studio Code")
    let scattered = try match("term", "Determine")
    // Each class above the next by more than use can add.
    for (better, worse) in [(whole, run), (laterRun, initials), (initials, scattered)] {
      #expect(better - worse > Ranking.maxBoost)
    }
    #expect(try match("code", "VisualStudioCode") - initials > Ranking.maxBoost)
    // Within a class a prefix beats a later word, and a shorter name a longer one.
    #expect(run > laterRun)
    #expect(try match("saf", "Safari") > match("saf", "Safari Technology Preview"))
    #expect(Fuzzy.match("xyz", in: "Safari") == nil)
  }

  @Test(arguments: [
    ("cla", "Claude Code URL Handler", [0, 1, 2]), ("vsc", "Visual Studio Code", [0, 7, 14]),
    ("sys set", "System Settings", [0, 1, 2, 7, 8, 9]), ("ft", "FaceTime", [0, 4]),
    // Characters, not UTF-16 units.
    ("ré", "Aperçu Résumé", [7, 8]), ("xyz", "Safari", []),
  ])
  func positionsAreWhereTheBestAlignmentMatched(query: String, text: String, expected: [Int]) {
    #expect(Fuzzy.positions(Fuzzy.needle(query), in: text) == expected)
  }
}

@Suite struct CalculatorTests {
  @Test(arguments: [
    ("1+2*3", 7.0), ("(1+2)*3", 9), ("2^3^2", 512), ("-2^2", -4), ("10%3", 1),
    ("2*-3", -6), ("１＋１", 2), ("6÷4", 1.5),
  ])
  func evaluates(input: String, expected: Double) {
    #expect(Calculator.evaluate(input) == expected)
  }

  @Test(arguments: ["1+", "2**", "abc", "42", "-5", "(3)", "1/0", "1..2+1", "Safari"])
  func rejects(input: String) {
    #expect(Calculator.evaluate(input) == nil)
  }

  @Test func formatsWithoutFloatNoise() throws {
    #expect(Calculator.format(try #require(Calculator.evaluate("0.1+0.2"))) == "0.3")
    #expect(Calculator.format(1_000_000) == "1000000")
  }
}

@Suite struct QuicklinkTests {
  let link = Quicklink(name: "Search", url: "https://example.com/?q={query}", keyword: "s")

  @Test func encodesReservedCharacters() {
    #expect(
      link.url(for: "a b&c#d+e")?.absoluteString == "https://example.com/?q=a%20b%26c%23d%2Be")
  }

  @Test func encodesJapanese() {
    #expect(link.url(for: "日本")?.absoluteString == "https://example.com/?q=%E6%97%A5%E6%9C%AC")
  }
}

@Suite struct HotkeyTests {
  @Test func parsesModifiersAndKey() throws {
    let hotkey = try #require(Hotkey("cmd + Shift + K"))
    #expect(hotkey.keyCode == UInt32(kVK_ANSI_K))
    #expect(hotkey.modifiers == UInt32(cmdKey | shiftKey))
    #expect(Hotkey("option+space")?.keyCode == UInt32(kVK_Space))
  }

  // Shift alone would steal a capital letter from every app.
  @Test(arguments: [
    "space", "cmd+", "cmd+f1", "hyper+space", "", "shift+k", "shift+1", "shift+[", "shift+return",
    "shift+left",
  ])
  func rejects(spec: String) {
    #expect(Hotkey(spec) == nil)
  }

  // Space has no capital to steal, and Raycast takes ⇧Space.
  @Test func takesShiftSpace() throws {
    let hotkey = try #require(Hotkey("shift+space"))
    #expect(hotkey.modifiers == UInt32(shiftKey))
    #expect(hotkey.spec == "shift+space")
    #expect(Hotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(shiftKey | alphaLock)) == hotkey)
  }

  @Test func recordsAKeyPressAsASpec() throws {
    let hotkey = try #require(
      Hotkey(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey | alphaLock)))
    #expect(hotkey.spec == "shift+cmd+k")
    #expect(Hotkey(hotkey.spec) == hotkey)
    #expect(hotkey.keycaps == ["⇧", "⌘", "K"])
    #expect(Hotkey("cmd+space")?.keycaps == ["⌘", "Space"])
  }

  // Raycast's ⇧⌘` for Clipboard History and ⇧⌘[ / ⇧⌘] for the halves.
  @Test func takesSymbolKeysByWhatTheyType() throws {
    let left = try #require(Hotkey("cmd+shift+["))
    #expect(left.keyCode == UInt32(kVK_ANSI_LeftBracket))
    #expect(left.keycaps == ["⇧", "⌘", "["])
    let grave = try #require(
      Hotkey(keyCode: UInt32(kVK_ANSI_Grave), modifiers: UInt32(cmdKey | shiftKey)))
    #expect(grave.spec == "shift+cmd+`")
    #expect(Hotkey(grave.spec) == grave)
    let backslash = try #require(Hotkey("ctrl+\\"))
    #expect(Hotkey(backslash.spec) == backslash)
    #expect(Hotkey("shift+[") == nil)
  }

  @Test func rejectsKeyPressesASpecCantName() {
    #expect(Hotkey(keyCode: UInt32(kVK_ANSI_K), modifiers: 0) == nil)
    #expect(Hotkey(keyCode: UInt32(kVK_F1), modifiers: UInt32(cmdKey)) == nil)
  }
}

@Suite struct SearchTests {
  let apps = [
    AppEntry(url: URL(fileURLWithPath: "/Applications/Safari.app"), names: ["Safari"]),
    AppEntry(
      url: URL(fileURLWithPath: "/System/Applications/System Settings.app"),
      names: ["システム設定", "System Settings"]),
  ]
  let links = [Quicklink(name: "Google", url: "https://google.com/?q={query}", keyword: "g")]

  @Test func colorsOnlyATitleThatMatched() throws {
    let claude = ["Claude", "Claude Code URL Handler"].map {
      AppEntry(url: URL(fileURLWithPath: "/Applications/\($0).app"), names: [$0])
    }
    let found = Search.results(for: "cla", apps: claude, quicklinks: [])
    #expect(found.filter { $0.kind == .application }.map(\.matched) == [[0, 1, 2], [0, 1, 2]])
    // Found by its other name, not the one shown.
    #expect(
      Search.results(for: "sys", apps: apps, quicklinks: []).first { $0.title == "システム設定" }?
        .matched == [])
    // An alias typed whole outranks the title's scattered "s" and "f".
    let items = [apps[0].settingsKey: ItemSettings(alias: "sf")]
    let safari = try #require(
      Search.results(for: "sf", apps: apps, quicklinks: [], items: items).first)
    #expect(safari.title == "Safari" && safari.matched == [])
    // An alias that only starts like the title leaves the title colored.
    let first = Search.results(for: "s", apps: apps, quicklinks: [], items: items)
    #expect(first.first { $0.title == "Safari" }?.matched == [0])
    // A command found only by its group's name.
    let notesBar = AppEntry(
      url: URL(fileURLWithPath: "/Applications/Notes Bar.app"), names: ["Notes Bar"])
    let notes = Search.results(for: "notes", apps: [notesBar], quicklinks: [])
    #expect(notes.first { $0.action == .run(.createNote) }?.matched == [])
    #expect(notes.first?.matched == [0, 1, 2, 3, 4])
  }

  @Test func emptyQueryShowsStartSections() {
    var ranking = Ranking()
    ranking.record(apps[0].settingsKey)
    let sections = Search.sections(for: "", apps: apps, quicklinks: links, ranking: ranking)
    // Then every other command, and every other app, as Raycast lists them.
    #expect(sections.map(\.title) == ["Suggestions", "Quicklinks", "Commands", "Applications"])
    #expect(sections[0].results.map(\.title) == ["Safari"])
    #expect(sections[3].results.map(\.title) == ["システム設定"])
    #expect(sections[2].results.contains { $0.action == .run(.clipboardHistory) })
    // Nothing used and no Quicklinks still lists them, not an empty panel.
    #expect(
      Search.sections(for: " ", apps: apps, quicklinks: []).map(\.title) == [
        "Commands", "Applications",
      ])
  }

  @Test func runningAppGetsRaycastsQuitActions() throws {
    // Matched by settings key: Safari runs from another path than the one scanned.
    let key = apps[0].settingsKey
    let app = try #require(
      Search.results(for: "safari", apps: apps, quicklinks: [], runningKeys: [key]).first)
    let titles = app.actions.map(\.title)
    let configure = try #require(titles.firstIndex(of: "Configure Command…"))
    #expect(
      Array(titles[(configure + 1)...]) == [
        "Hide Application", "Quit Application", "Force Quit Application", "Restart Application",
        "Disable Command",
      ])
    #expect(
      app.actions.suffix(5).map(\.shortcut) == ["⇧⌘H", "⌃⇧Q", "⌃⌥⇧Q", "⌘R", "⌃⇧⌘D"])
    #expect(app.actions[configure + 1].startsSection)
    #expect(app.actions[configure + 3].action == .controlApp(key, .forceQuit))
    // A suggested app too.
    var ranking = Ranking()
    ranking.record(key)
    let suggested = Search.sections(
      for: "", apps: apps, quicklinks: [], runningKeys: [key], ranking: ranking)
    #expect(suggested[0].results[0].actions.contains { $0.title == "Quit Application" })
    // Not running: none of them.
    let idle = try #require(Search.results(for: "safari", apps: apps, quicklinks: []).first)
    #expect(!idle.actions.contains { $0.title == "Hide Application" })
  }

  @Test func actionsPutPrimaryFirst() throws {
    let app = try #require(Search.results(for: "safari", apps: apps, quicklinks: []).first)
    // Raycast's actions, keys and order. Copy Bundle Identifier is there only when the app's
    // bundle can be read, as on a Mac with Safari.
    let hasBundle = Bundle(url: URL(fileURLWithPath: "/Applications/Safari.app")) != nil
    #expect(
      app.actions.map(\.title) == [
        "Open Application", "Show in Finder", "Show Info in Finder", "Show Package Contents",
        "Add to Favorites", "Copy Path", "Copy Name",
      ] + (hasBundle ? ["Copy Bundle Identifier"] : []) + ["Configure Command…", "Disable Command"])
    #expect(
      app.actions.map(\.shortcut)
        == ["↵", "⌘↵", "⌘I", "⌥⌘I", "⇧⌘F", "⌥⌘C", "⌃⌘C"] + (hasBundle ? ["⇧⌘C"] : []) + [
          "⇧⌘,", "⌃⇧⌘D",
        ])
    #expect(
      app.actions[3].action
        == .open(URL(fileURLWithPath: "/Applications/Safari.app").appending(path: "Contents")))
    // The identifier the index read, not the bundle opened again (#409).
    let indexed = AppEntry(
      url: URL(fileURLWithPath: "/Applications/Safari.app"), names: ["Safari"],
      bundleID: "test.indexed")
    let known = try #require(Search.results(for: "safari", apps: [indexed], quicklinks: []).first)
    #expect(known.actions[7].title == "Copy Bundle Identifier")
    #expect(known.actions[7].shortcut == "⇧⌘C")
    #expect(known.actions[7].action == .copy("test.indexed"))
    #expect(app.actions[5].action == .copy("/Applications/Safari.app"))
    #expect(app.actions[6].action == .copy("Safari"))
    // An app is configured by its settings key, as the Applications page lists it.
    #expect(app.actions.dropLast().last?.action == .configureMenu(apps[0].settingsKey))
    let link = try #require(Search.results(for: "google", apps: [], quicklinks: links).first)
    #expect(
      link.actions.map(\.title) == [
        "Open Command", "Copy URL", "Add to Favorites", "Disable Command",
      ])
    // A Quicklink's is found by its row's key, as its switch is on the Quicklink itself.
    #expect(link.actions.last?.action == .disableCommand(link.id))
  }

  @Test func typedQueryShowsOneResultsSection() {
    let sections = Search.sections(for: "quit", apps: apps, quicklinks: links)
    #expect(sections.map(\.title) == ["Results"])
    #expect(sections[0].results.first?.action == .run(.quit))
    let reset = Search.results(for: "reset window", apps: apps, quicklinks: links)
    #expect(reset.first?.action == .run(.resetWindowPosition))
  }

  @Test func noMatchFallsBackToQuicklinks() {
    let sections = Search.sections(for: "zz zz", apps: apps, quicklinks: links)
    #expect(sections.map(\.title) == ["Use “zz zz” with…"])
    #expect(
      sections[0].results.first?.action == .open(URL(string: "https://google.com/?q=zz%20zz")!))
    // Then Search Files and Search Snippets, so a query has somewhere to go without Quicklinks.
    #expect(
      sections[0].results.suffix(2).map(\.action) == [
        .searchFiles("zz zz"), .searchSnippets("zz zz"),
      ])
    let bare = Search.sections(for: "zzzz", apps: apps, quicklinks: [])
    #expect(bare.map(\.title) == ["Use “zzzz” with…"])
    #expect(bare[0].results.map(\.title) == ["Search Files", "Search Snippets"])
    // A command switched off isn't offered.
    let off = Search.sections(
      for: "zzzz", apps: apps, quicklinks: [],
      items: [BuiltinCommand.searchFiles.settingsKey: ItemSettings(disabled: true)])
    #expect(off[0].results.map(\.title) == ["Search Snippets"])
  }

  @Test func emptyQueryShowsNothing() {
    #expect(Search.results(for: "  ", apps: apps, quicklinks: links).isEmpty)
  }

  @Test func matchesLocalizedAndFileNames() {
    #expect(Search.results(for: "システム", apps: apps, quicklinks: []).first?.title == "システム設定")
    #expect(Search.results(for: "settings", apps: apps, quicklinks: []).first?.title == "システム設定")
  }

  @Test(arguments: [
    ("180+20", "Sum"), ("10-2*3", "Difference"), ("2*3+4", "Sum"), ("6*7", "Product"),
    ("9/3", "Quotient"), ("7%4", "Remainder"), ("2^10", "Power"), ("(1+2)*3", "Product"),
    ("2*3^2", "Product"),
  ])
  func namesTheCalculation(input: String, name: String) {
    #expect(Calculator.operation(input) == name)
  }

  @Test func writesTheAnswerInWords() {
    #expect(Calculator.words(200) == "Two Hundred")
  }

  @Test func convertsDollars() {
    let rates = Calculator.DollarRates(rates: ["JPY": 161.06, "EUR": 0.5], fetched: .now)
    #expect(Calculator.convert("$17", to: "JPY", at: rates) == "¥2,738")
    #expect(Calculator.convert("＄ 2*3", to: "EUR", at: rates) == "€3.00")
    for input in ["$HOME", "17", "$", "$17+", "17$"] {
      #expect(Calculator.convert(input, to: "JPY", at: rates) == nil)
    }
    #expect(Calculator.convert("$17", to: "USD", at: rates) == nil)
    #expect(Calculator.rate(to: "JPY", at: rates) == "$1 = ¥161.06")
    #expect(Calculator.rate(to: "EUR", at: rates) == "$1 = €0.50")
    #expect(Calculator.convert("$17", to: "GBP", at: rates) == nil)
  }

  @Test func readsCoinbaseRates() throws {
    let answer = Data(#"{"data":{"currency":"USD","rates":{"JPY":"160.94","EUR":"x"}}}"#.utf8)
    let rates = try #require(Calculator.DollarRates(coinbase: answer, fetched: .now))
    #expect(rates.rates == ["JPY": 160.94])
    #expect(Calculator.DollarRates(coinbase: Data("{}".utf8), fetched: .now) == nil)
  }

  @Test func notesHowOldTheRatesAre() {
    let now = Date.now
    let rates = { (age: TimeInterval) in
      Calculator.DollarRates(rates: [:], fetched: now.addingTimeInterval(-age))
    }
    #expect(Calculator.updated(rates(10), now: now) == "Updated less than a minute ago")
    #expect(Calculator.updated(rates(300), now: now) == "Updated 5 minutes ago")
    #expect(Calculator.updated(rates(7200), now: now) == "Updated 2 hours ago")
  }

  @Test func dollarsShowAsACalculationOnlyWithRates() {
    let rates = Calculator.DollarRates(rates: ["JPY": 161.06, "EUR": 0.5], fetched: .now)
    #expect(Search.sections(for: "$17", apps: apps, quicklinks: links).first?.title != "Calculator")
    let sections = Search.sections(
      for: "$17", apps: apps, quicklinks: links, dollarRates: rates, currency: "JPY")
    #expect(sections.first?.title == "Calculator")
    #expect(sections.first?.results.first?.title == "¥2,738")
    #expect(sections.first?.results.first?.tags.count == 2)
  }

  @Test func calculationGetsItsOwnSectionAndTheFallbacks() {
    let sections = Search.sections(for: "180+20", apps: apps, quicklinks: links)
    #expect(sections.map(\.title) == ["Calculator", "Use “180+20” with…"])
    #expect(sections[0].results.map(\.title) == ["200"])
  }

  @Test func calculatorComesFirst() throws {
    let results = Search.results(for: "2+2", apps: apps, quicklinks: links)
    #expect(results.first?.action == .copy("4"))
    // Raycast's ⌘K, without its calculation history.
    let answer = try #require(results.first)
    #expect(
      answer.actions.map(\.title) == [
        "Copy Answer", "Paste Answer", "Copy Question and Answer", "Put Answer in Search Bar",
      ])
    #expect(answer.actions.map(\.shortcut) == ["↵", "⌘↵", "⌥⇧⌘C", "⇧⌘↵"])
    #expect(
      answer.actions.map(\.action) == [
        .copy("4"), .pasteText("4"), .copy("2+2 = 4"), .setQuery("4"),
      ])
  }

  /// Put Answer in Search Bar: the answer as written reads back, so the sum can go on.
  @Test func answersReadBack() throws {
    for value in [1234.5, -7, 0.1, 1e20, 2.0 / 3] {
      let next = try #require(Calculator.evaluate(Calculator.format(value) + "+1"))
      #expect(abs(next - (value + 1)) <= abs(value) * 1e-9 + 1e-9)
    }
  }

  @Test func keywordExpandsQuicklink() {
    let results = Search.results(for: "g swift testing", apps: apps, quicklinks: links)
    #expect(
      results.first?.action == .open(URL(string: "https://google.com/?q=swift%20testing")!))
  }
}

@Suite struct ConfigTests {
  @Test func writesDefaultsWhenMissingThenReadsThem() throws {
    let url = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString).appending(path: "config.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    #expect(try Config.load(from: url) == .default)
    #expect(FileManager.default.fileExists(atPath: url.path))
    #expect(try Config.load(from: url) == .default)
  }

  @Test func reportsInvalidJSON() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data("{".utf8).write(to: url)
    #expect(throws: (any Error).self) { try Config.load(from: url) }
  }

  @Test func readsFilesWrittenBeforeLaunchAtLoginExisted() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(#"{"hotkey": "ctrl+space", "quicklinks": []}"#.utf8).write(to: url)
    let config = try Config.load(from: url)
    #expect(config.hotkey == "ctrl+space")
    #expect(config.launchAtLogin == false)
  }

  @Test func savesTheInputSourceOnlyWhenOneIsChosen() throws {
    let url = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString).appending(path: "config.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try Config.default.save(to: url)
    // Off writes no key, so a config saved before this setting existed stays byte-identical.
    #expect(try !String(contentsOf: url, encoding: .utf8).contains("inputSource"))
    #expect(try Config.load(from: url).inputSource == nil)
    var config = Config.default
    config.inputSource = "com.apple.keylayout.ABC"
    try config.save(to: url)
    #expect(try Config.load(from: url).inputSource == "com.apple.keylayout.ABC")
  }

  @Test func savesEditsAndReadsThemBack() throws {
    let url = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString).appending(path: "config.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    var config = Config.default
    config.launchAtLogin = true
    config.quicklinks.append(
      Quicklink(name: "MDN", url: "https://developer.mozilla.org/search?q={query}"))
    try config.save(to: url)
    #expect(try Config.load(from: url) == config)
  }
}

@Suite struct AppIndexTests {
  @Test func findsSystemApps() {
    let names = AppIndex.scan().flatMap(\.names)
    #expect(names.contains("Finder"))
    #expect(names.contains("System Settings"))
  }
}
