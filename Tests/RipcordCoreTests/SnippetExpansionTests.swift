import Foundation
import Testing

@testable import RipcordCore

struct SnippetExpansionTests {
  func run(
    _ text: String, keywords: [String] = [";addr"], mode: SnippetExpansion.Mode = .immediately,
    withinWords: Bool = false
  ) -> [KeywordMatcher.Match] {
    var matcher = KeywordMatcher()
    return text.compactMap {
      matcher.type($0, keywords: keywords, mode: mode, withinWords: withinWords)
    }
  }

  @Test func expandsAsTheLastCharacterIsTyped() {
    #expect(run("hi ;addr") == [.init(keyword: ";addr", deleting: 5, trailing: "")])
  }

  @Test func waitsForADelimiterAndKeepsOrDropsIt() {
    #expect(run(";addr", mode: .afterDelimiterKeeping).isEmpty)
    #expect(
      run(";addr ", mode: .afterDelimiterKeeping)
        == [.init(keyword: ";addr", deleting: 6, trailing: " ")])
    #expect(
      run(";addr.", mode: .afterDelimiterDiscarding)
        == [.init(keyword: ";addr", deleting: 6, trailing: "")])
  }

  @Test func expandsOnlyAsAWordOfItsOwnUnlessAskedTo() {
    #expect(run("xaddr", keywords: ["addr"]).isEmpty)
    #expect(run("xaddr", keywords: ["addr"], withinWords: true).count == 1)
    #expect(run("(addr", keywords: ["addr"]).count == 1)
  }

  @Test func prefersTheLongerKeywordEndingTheText() {
    #expect(run(";;log", keywords: [";log", ";;log"]).first?.keyword == ";;log")
  }

  @Test func ignoresEmptyKeywordsAndOnesWithSpaces() {
    #expect(run("a b", keywords: ["", "a b"]).isEmpty)
  }

  @Test func forgetsWhatWasTypedAtReturnAndBackspace() {
    #expect(run(";ad\ndr").isEmpty)
    var matcher = KeywordMatcher()
    for character in ";adx" {
      _ = matcher.type(character, keywords: [";addr"], mode: .immediately, withinWords: false)
    }
    matcher.deleteBackward()
    #expect(
      "dr".compactMap {
        matcher.type($0, keywords: [";addr"], mode: .immediately, withinWords: false)
      }.count == 1)
  }

  @Test func readsMissingSettingsAsDefaults() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"hotkey":"cmd+space"}"#.utf8))
    #expect(config.snippetExpansion == SnippetExpansion())
    #expect(config.snippetExpansion.disabledApps.contains("com.1password.1password"))
  }

  @Test func keepsAnEmptiedDisabledList() throws {
    let data = Data(#"{"hotkey":"cmd+space","snippetExpansion":{"disabledApps":[]}}"#.utf8)
    #expect(try JSONDecoder().decode(Config.self, from: data).snippetExpansion.disabledApps == [])
  }

  @Test func writesShortKeys() throws {
    let data = try JSONEncoder().encode(
      SnippetExpansion(isEnabled: false, expandsWithinWords: true))
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains("\"enabled\":false") && text.contains("\"withinWords\":true"))
    #expect(try JSONDecoder().decode(SnippetExpansion.self, from: data).isEnabled == false)
  }

  @Test func readsTheFineTuningSettingsAndFallsBackOnUnknownValues() throws {
    let defaults = SnippetExpansion()
    #expect(defaults.injectionDelay == .none && defaults.responseTime == .default)
    #expect(!defaults.completionSound && defaults.overridesSystemSnippets)
    let data = Data(
      #"{"injectionDelay":"extraLong","responseTime":"later","completionSound":true,"overrideSystemSnippets":false}"#
        .utf8)
    let expansion = try JSONDecoder().decode(SnippetExpansion.self, from: data)
    #expect(expansion.injectionDelay == .extraLong && expansion.responseTime == .default)
    #expect(expansion.completionSound && !expansion.overridesSystemSnippets)
  }

  @Test func timingsKeepTodaysDefaultAndGrowWithTheSetting() {
    #expect(SnippetExpansion.InjectionDelay.none.seconds == 0)
    let delays = SnippetExpansion.InjectionDelay.allCases.map(\.seconds)
    #expect(delays == delays.sorted() && Set(delays).count == delays.count)
    #expect(SnippetExpansion.ResponseTime.default.timing == (0, 0.5))
    let restores = SnippetExpansion.ResponseTime.allCases.map(\.timing.restoreAfter)
    #expect(restores == restores.sorted() && Set(restores).count == restores.count)
  }

  @Test func skipsKeywordsMacOSAlsoReplacesUnlessOverriding() {
    let keywords = [";addr", "omw"]
    #expect(
      SnippetExpansion(overridesSystemSnippets: false).keywords(keywords, systemShortcuts: ["omw"])
        == [";addr"])
    #expect(SnippetExpansion().keywords(keywords, systemShortcuts: ["omw"]) == keywords)
  }

  @Test func aJapaneseInputMethodExpandsOnlyKeywordsItLeavesAKeyACharacter() {
    let keywords = [";rpt", ";ka", ";nn", "zh", ";MAIL", "@sg"]
    #expect(
      SnippetExpansion().keywords(keywords, systemShortcuts: [], composing: true)
        == [";rpt", "@sg"])
    // Space converts there, so a delimiter never comes.
    #expect(
      SnippetExpansion(mode: .afterDelimiterKeeping)
        .keywords(keywords, systemShortcuts: [], composing: true).isEmpty)
  }

  @Test func aMatchPutOffKeepsWhatWasTypedForALongerKeyword() {
    let keywords = [";addr", ";address"]
    var matcher = KeywordMatcher()
    func type(_ text: String) -> String? {
      text.compactMap {
        matcher.type($0, keywords: keywords, mode: .immediately, withinWords: false)?.keyword
      }.last
    }
    #expect(type(";add") == nil)
    let before = matcher
    #expect(type("r") == ";addr")
    // Injection Delay: kept as typed, then typing goes on.
    matcher = before
    matcher.keep("r")
    #expect(type("ess") == ";address")
  }
}
