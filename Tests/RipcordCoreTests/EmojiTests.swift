import Foundation
import Testing

@testable import RipcordCore

@Suite struct EmojiTests {
  /// The data the app bundles.
  let catalog: EmojiCatalog = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appending(path: "../../Resources/Emoji/emoji.json").standardized
    // The file ships with the repo; a test can't run without it.
    return try! EmojiCatalog(data: Data(contentsOf: url))
  }()

  func history() -> EmojiHistory {
    EmojiHistory(fileURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json"))
  }

  func characters(_ query: String, category: Int? = nil) -> [String] {
    Search.emojiSections(for: query, catalog: catalog, history: history(), category: category)
      .flatMap(\.results).compactMap(\.subtitle)
  }

  @Test func findsByEnglishAndJapaneseKanaEitherWay() {
    #expect(characters("cat").prefix(3).contains("🐱"))
    #expect(characters("ねこ").contains("🐱"))
    #expect(characters("ネコ").contains("🐱"))
    #expect(characters("猫").contains("🐱"))
    #expect(characters("ＣＡＴ").contains("🐱"))
    #expect(characters("zzzzqq").isEmpty)
  }

  @Test func includesSymbolsAndMacKeys() {
    #expect(characters("right-pointing arrow").first == "→")
    #expect(characters("command key").first == "⌘")
    #expect(characters("degree").contains("°"))
  }

  @Test func listsCategoriesAndFrequentlyUsedFirst() throws {
    var used = history()
    try used.use("🐱")
    let sections = Search.emojiSections(for: "", catalog: catalog, history: used)
    #expect(sections.map(\.title).first == "Frequently Used")
    #expect(sections.first?.results.first?.subtitle == "🐱")
    #expect(Array(sections.map(\.title).dropFirst()) == catalog.groups)
    // A category shows only itself, without Frequently Used.
    let flags = try #require(catalog.groups.firstIndex(of: "Flags"))
    let only = Search.emojiSections(for: "", catalog: catalog, history: used, category: flags)
    #expect(only.map(\.title) == ["Flags"])
  }

  @Test func remembersRecentAndSkinTone() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    var saved = EmojiHistory(fileURL: file)
    for emoji in ["😀", "🐱", "😀"] { try saved.use(emoji) }
    try saved.setSkinTone(3)
    let read = EmojiHistory(fileURL: file)
    #expect(read.recent == ["😀", "🐱"])
    #expect(read.skinTone == 3)
    let thumbs = Search.emojiSections(for: "thumbs up", catalog: catalog, history: read)
      .flatMap(\.results).first
    #expect(thumbs?.subtitle == "👍🏽")
    #expect(thumbs?.action == .emoji("👍🏽", base: "👍", .paste))
  }

  @Test func offersRaycastsActions() throws {
    let cat = try #require(
      Search.emojiSections(for: "cat face", catalog: catalog, history: history())
        .first?.results.first)
    #expect(cat.title == "Cat Face")
    // No skin tones and not used yet: no skin tone rows, and no ranking to reset.
    #expect(
      cat.actions.map(\.title) == [
        "Paste", "Copy to Clipboard", "Paste and Keep Window Open", "Copy Unicode",
        "Copy All Emojis from Section", "Save as Snippet", "Pin Emoji",
      ])
    #expect(cat.actions[5].action == .saveAsSnippet("🐱"))
    #expect(cat.actions[5].shortcut == "⌘S")
    #expect(cat.actions[3].action == .copy("U+1F431"))
    #expect(cat.actions[6].shortcut == "⌘.")
    // In the skin tone picked, with Raycast's skin tone rows.
    var toned = history()
    try toned.setSkinTone(3)
    let thumbs = try #require(
      Search.emojiSections(for: "thumbs up", catalog: catalog, history: toned).first?.results
        .first)
    #expect(
      thumbs.actions.map(\.title)[3...4] == ["Paste with Skin Tone…", "Copy with Skin Tone…"])
    #expect(thumbs.actions[4].action == .emojiSkinToneMenu("👍", .copy))
    #expect(thumbs.actions[5].action == .copy("U+1F44D U+1F3FD"))
    let tones = Search.skinToneMenu(for: "👍", .paste, catalog: catalog)
    #expect(tones.first?.title.hasSuffix("None") == true)
    #expect(tones[1].action == .emoji("👍🏻", base: "👍", .paste))
  }

  @Test func pinsAndResetsAsRaycastDoes() throws {
    var used = history()
    try used.use("🐱")
    try used.togglePin("🐱")
    let sections = Search.emojiSections(for: "", catalog: catalog, history: used)
    // Pinned comes first, and the emoji stays in Frequently Used too.
    #expect(sections.prefix(2).map(\.title) == ["Pinned", "Frequently Used"])
    let pinned = try #require(sections.first?.results.first)
    #expect(pinned.actions.map(\.title).suffix(2) == ["Unpin Emoji", "Reset Ranking"])
    try used.forget("🐱")
    try used.togglePin("🐱")
    #expect(used.recent.isEmpty && used.pinned.isEmpty)
    #expect(Search.emojiSections(for: "", catalog: catalog, history: used).first?.title != "Pinned")
    // A file from before Pin Emoji still reads, keeping what it holds.
    let old = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    try Data(#"{"recent":["😀"],"skinTone":2}"#.utf8).write(to: old)
    let read = EmojiHistory(fileURL: old)
    #expect(read.recent == ["😀"] && read.skinTone == 2 && read.pinned.isEmpty)
  }

  @Test func searchesQuickly() {
    let clock = ContinuousClock()
    let took = clock.measure {
      for query in ["c", "ca", "cat", "ね", "ねこ"] { _ = characters(query) }
    }
    // Loose, for a busy machine and a debug build: folding on every key press took seconds.
    #expect(took < .seconds(2))
  }

  /// Raycast's Emoji & Symbols settings: eight columns, kept within 6 to 10, and Return
  /// copying with Copy to Clipboard as the Primary Action.
  @Test func takesRaycastsSettings() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"hotkey":"cmd+space"}"#.utf8))
    #expect(config.emoji == EmojiSettings())
    #expect(config.emoji.columns == 8)
    let wide = try JSONDecoder().decode(EmojiSettings.self, from: Data(#"{"columns":42}"#.utf8))
    #expect(wide.columns == 10)
    let copying = Search.emojiSections(
      for: "cat", catalog: catalog, history: history(), primaryAction: .copy)
    let first = try #require(copying.first?.results.first)
    #expect(first.actions.prefix(2).map(\.title) == ["Copy to Clipboard", "Paste"])
    #expect(first.actions.prefix(2).map(\.shortcut) == ["↵", "⌘↵"])
  }

  /// `:` and two letters at the caret offer emoji; a colon inside a word or a time doesn't.
  @Test func findsTheInlineEmojiWord() {
    func word(_ text: String) -> String? {
      InlineEmoji.token(in: text, caret: (text as NSString).length)?.word
    }
    #expect(word(":sm") == "sm")
    #expect(word("hello :smile") == "smile")
    #expect(word("(:thumbs_up") == "thumbs_up")
    #expect(word(":s") == nil)
    #expect(word("12:30") == nil)
    #expect(word("http://") == nil)
    #expect(word("a:bc") == nil)
    #expect(word(":smile ") == nil)
    let token = InlineEmoji.token(in: "hi :cat", caret: 7)
    #expect(token?.range == NSRange(location: 3, length: 4))
    #expect(InlineEmoji.suggestions(for: "cat", catalog: catalog).contains { $0.character == "🐱" })
  }
}
