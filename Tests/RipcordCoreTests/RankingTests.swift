import Foundation
import Testing

@testable import RipcordCore

@Suite struct RankingTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func ranksByUseAndRecency() {
    var ranking = Ranking()
    for _ in 0..<3 { ranking.record("old", at: now.addingTimeInterval(-28 * 86400)) }
    ranking.record("new", at: now)
    ranking.record("gone", at: now)
    // Three uses four weeks ago count less than one today; keys not listed are left out.
    #expect(ranking.top(5, among: ["old", "new"], now: now) == ["new", "old"])
    #expect(ranking.top(1, among: ["old", "new"], now: now) == ["new"])
    ranking.reset("new")
    #expect(ranking.top(5, among: ["old", "new"], now: now) == ["old"])
  }

  @Test func suggestsFiveLeavingOutFavoritesAndAvoidingQuicklinkRepeats() throws {
    let link = Quicklink(name: "Docs", url: "https://docs.example/?q={query}", keyword: "d")
    let commands = BuiltinCommand.allCases.prefix(6).map(\.settingsKey)
    var ranking = Ranking()
    for (index, key) in commands.enumerated() {
      for _ in 0...index { ranking.record(key, at: now) }
    }
    for _ in 0..<10 { ranking.record(link.rowID, at: now) }
    let sections = Search.sections(
      for: "", apps: [], quicklinks: [link], favorites: [commands[5]], ranking: ranking)
    let suggestions = try #require(sections.first { $0.title == "Suggestions" })
    // The favorite is shown above, not here; five at most; the Quicklink isn't listed twice.
    #expect(suggestions.results.count == 5)
    #expect(!suggestions.results.contains { $0.itemKey == commands[5] })
    #expect(suggestions.results.map(\.itemKey).prefix(2) == [link.rowID, commands[4]])
    #expect(!sections.contains { $0.title == "Quicklinks" })
  }

  @Test func typedQuicklinksCountForTheirQuicklink() throws {
    let link = Quicklink(name: "Google", url: "https://google.com/?q={query}", keyword: "g")
    let typed = try #require(Search.results(for: "g swift", apps: [], quicklinks: [link]).first)
    #expect(typed.rankingKey == link.rowID)
    let fallback = try #require(
      Search.sections(for: "zzqq", apps: [], quicklinks: [link]).first?.results.first)
    #expect(fallback.rankingKey == link.rowID)
    #expect(
      Search.results(for: "search snippets", apps: [], quicklinks: []).first?.rankingKey
        == BuiltinCommand.searchSnippets.settingsKey)
  }

  @Test func rankedRunningAppKeepsRaycastsOrder() throws {
    let app = AppEntry(
      url: URL(fileURLWithPath: "/Applications/Rex.app"), names: ["Rex"], bundleID: "rex")
    var ranking = Ranking()
    ranking.record("rex", at: now)
    let row = try #require(
      Search.sections(for: "", apps: [app], quicklinks: [], runningKeys: ["rex"], ranking: ranking)
        .first?.results.first)
    let titles = row.actions.map(\.title)
    let configure = try #require(titles.firstIndex(of: "Configure Command…"))
    #expect(
      Array(titles[configure...]) == [
        "Configure Command…", "Reset Ranking", "Hide Application", "Quit Application",
        "Force Quit Application", "Restart Application", "Disable Command",
      ])
  }

  func app(_ name: String) -> AppEntry {
    AppEntry(url: URL(fileURLWithPath: "/Applications/\(name).app"), names: [name], bundleID: nil)
  }

  /// `ranking` with each key opened `count` times, all at one moment so equal counts tie.
  func used(_ counts: [String: Int]) -> Ranking {
    let at = Date.now
    var ranking = Ranking()
    for (key, count) in counts { for _ in 0..<count { ranking.record(key, at: at) } }
    return ranking
  }

  @Test func typedAliasComesFirstOverAMuchUsedName() {
    let named = app("Rx")
    let aliased = app("Remote Explorer")
    let titles = Search.results(
      for: "rx", apps: [named, aliased], quicklinks: [],
      items: [aliased.settingsKey: ItemSettings(alias: "rx")],
      ranking: used([named.settingsKey: 20])
    ).map(\.title)
    #expect(titles.prefix(2) == ["Remote Explorer", "Rx"])
  }

  @Test func theMoreUsedOfTwoNamesTheQueryStartsComesFirst() {
    let slack = app("Slack")
    let slalom = app("Slalom")
    // The same score, so unused the shorter is first.
    let unused = Search.results(for: "sla", apps: [slack, slalom], quicklinks: []).map(\.title)
    #expect(unused.prefix(2) == ["Slack", "Slalom"])
    let titles = Search.results(
      for: "sla", apps: [slack, slalom], quicklinks: [], ranking: used([slalom.settingsKey: 3])
    ).map(\.title)
    #expect(titles.prefix(2) == ["Slalom", "Slack"])
  }

  @Test func aNameTheQueryStartsStaysAboveAMuchUsedLooseMatch() {
    // "term" sits mid-word in "Determine", which no word start begins.
    let loose = app("Determine")
    let titles = Search.results(
      for: "term", apps: [loose, app("Terminal")], quicklinks: [],
      ranking: used([loose.settingsKey: 50])
    ).map(\.title)
    #expect(titles.prefix(2) == ["Terminal", "Determine"])
  }

  @Test func aNameTheQueryStartsStaysAboveAMuchUsedLaterWord() {
    let later = app("Go Set")
    let titles = Search.results(
      for: "set", apps: [later, app("Settings")], quicklinks: [],
      ranking: used([later.settingsKey: 50])
    ).map(\.title)
    let first = titles.firstIndex(of: "Settings")
    let word = titles.firstIndex(of: "Go Set")
    #expect(first.flatMap { f in word.map { f < $0 } } == true)
  }

  @Test func aMatchOnlyByItsGroupStaysBelowOwnNameMatches() {
    let cleanShot = AppEntry(
      url: URL(fileURLWithPath: "/Applications/CleanShot X.app"), names: ["CleanShot X"],
      bundleID: CleanShotCommand.bundleID)
    // "clean" spread through "Cold Beta Pan", scoring below CleanShot X's halved score, but by
    // its own name.
    let titles = Search.results(
      for: "clean", apps: [cleanShot, app("Cold Beta Pan")], quicklinks: [],
      ranking: used([CleanShotCommand.captureArea.settingsKey: 50])
    ).map(\.title)
    let loose = titles.firstIndex(of: "Cold Beta Pan")
    let area = titles.firstIndex(of: CleanShotCommand.captureArea.title)
    #expect(loose.flatMap { l in area.map { l < $0 } } == true)
  }

  @Test func storeKeepsTheRankingAcrossLaunches() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "ranking-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    var store = RankingStore(fileURL: url)
    var ranking = store.ranking
    ranking.record("rex", at: now)
    try store.save(ranking)
    #expect(RankingStore(fileURL: url).ranking == ranking)
  }
}
