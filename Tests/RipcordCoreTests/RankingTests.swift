import Foundation
import Testing

@testable import RipcordCore

@Suite struct RankingTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func ranksByUseAndRecency() {
    var ranking = Ranking()
    for _ in 0..<3 { ranking.record("old", at: now.addingTimeInterval(-100 * 86400)) }
    ranking.record("new", at: now)
    ranking.record("gone", at: now)
    // Three uses a hundred days ago count less than one today; keys not listed are left out.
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

  @Test func typedAliasComesFirstOverAMuchUsedPartialName() {
    let named = app("Rxjs")
    let aliased = app("Remote Explorer")
    let titles = Search.results(
      for: "rx", apps: [named, aliased], quicklinks: [],
      items: [aliased.settingsKey: ItemSettings(alias: "rx")],
      ranking: used([named.settingsKey: 50])
    ).map(\.title)
    #expect(titles.prefix(2) == ["Remote Explorer", "Rxjs"])
  }

  /// The apps' titles in the order `query` lists them, without Ripcord's own commands.
  func titles(_ query: String, _ apps: [AppEntry], _ ranking: Ranking = Ranking()) -> [String] {
    Search.results(for: query, apps: apps, quicklinks: [], ranking: ranking)
      .filter { $0.kind == .application }.map(\.title)
  }

  @Test func aPickForTheQueryPutsItFirst() {
    let chrome = app("Google Chrome")
    let apps = [app("Chess"), chrome]
    // Unused, a prefix beats a later word.
    #expect(titles("ch", apps) == ["Chess", "Google Chrome"])
    var picked = Ranking()
    picked.record(chrome.settingsKey, query: " CH ")
    #expect(titles("ch", apps, picked) == ["Google Chrome", "Chess"])
  }

  @Test func theMoreUsedOfOneClassComesFirst() {
    let chrome = app("Google Chrome")
    let apps = [app("Chess"), chrome]
    #expect(titles("ch", apps, used([chrome.settingsKey: 50])) == ["Google Chrome", "Chess"])
  }

  @Test func aWholeNameStaysAboveAMuchUsedAndPickedPartialOne() {
    let linear = app("Linear")
    var ranking = used([linear.settingsKey: 100])
    ranking.record(linear.settingsKey, query: "line")
    #expect(titles("line", [linear, app("LINE")], ranking) == ["LINE", "Linear"])
  }

  @Test func aPickForALongerQueryCountsForItsStart() {
    let chrome = app("Google Chrome")
    var ranking = Ranking()
    ranking.record(chrome.settingsKey, query: "chr")
    #expect(titles("ch", [app("Chess"), chrome], ranking) == ["Google Chrome", "Chess"])
    // Not for a query it doesn't begin.
    #expect(ranking.boost(of: chrome.settingsKey, for: "cg") < 100)
  }

  @Test func picksAgeOut() {
    let chrome = app("Google Chrome")
    let recent = Date.now
    let old = recent.addingTimeInterval(-100 * 86400)
    var aged = Ranking()
    aged.record(chrome.settingsKey, query: "ch", at: old)
    var fresh = Ranking()
    fresh.record(chrome.settingsKey, query: "ch", at: recent)
    #expect(
      fresh.boost(of: chrome.settingsKey, for: "ch") > aged.boost(of: chrome.settingsKey, for: "ch")
    )
    var longer = Ranking()
    longer.record(chrome.settingsKey, query: "chr", at: old)
    #expect(titles("ch", [app("Chess"), chrome], longer) == ["Chess", "Google Chrome"])
  }

  @Test func keepsTheLatestTenVisitsAndTwentyQueries() throws {
    var ranking = Ranking()
    for day in 0..<21 {
      ranking.record("rex", query: "q\(day)", at: now.addingTimeInterval(Double(day) * 86400))
    }
    let use = try #require(ranking.uses["rex"])
    #expect(use.count == 21)
    #expect(use.visits.count == 10)
    #expect(use.queries.count == 20)
    #expect(use.queries["q0"] == nil)
  }

  @Test func initialsRankAboveAMuchUsedScatteredMatch() {
    let scattered = app("Versions Cloud")
    #expect(
      titles("vsc", [scattered, app("Visual Studio Code")], used([scattered.settingsKey: 50]))
        == ["Visual Studio Code", "Versions Cloud"])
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

  @Test func storeReadsTheRankingBeforeQueriesWereKept() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "ranking-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(#"{"uses":{"rex":{"count":3,"last":790000000}}}"#.utf8).write(to: url)
    let last = Date(timeIntervalSinceReferenceDate: 790_000_000)
    let use = try #require(RankingStore(fileURL: url).ranking.uses["rex"])
    #expect(use == Ranking.Use(count: 3, last: last, visits: [last]))
    #expect(RankingStore(fileURL: url).ranking.frecency(of: "rex", now: last) == 300)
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
