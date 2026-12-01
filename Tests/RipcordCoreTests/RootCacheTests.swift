import Foundation
import Testing

@testable import RipcordCore

/// The kept root search is always what building it afresh gives, as anything it lists from changes.
@Suite struct RootCacheTests {
  struct Inputs {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var apps = ["Safari", "Mail"].map {
      AppEntry(url: URL(fileURLWithPath: "/Applications/\($0).app"), names: [$0])
    }
    var quicklinks = [Quicklink(name: "Docs", url: "https://docs.example/?q={query}")]
    var items: [String: ItemSettings] = [:]
    var favorites: [String] = []
    var drafts = SavedDrafts()
    var scripts: [ScriptCommand] = []
    var extensions: [ExtensionCommand] = []
    var lidAwake: LidAwakeStatus?
    var coffee: CoffeeStatus?
    var pinnedRows = PinnedRows.aboveFavorites
    var runningKeys: Set<String> = []
    var ranking = Ranking()

    func fresh() -> [SearchSection] {
      Search.sections(
        for: "", apps: apps, quicklinks: quicklinks, items: items, favorites: favorites,
        drafts: drafts, scripts: scripts, extensions: extensions, lidAwake: lidAwake,
        coffee: coffee,
        pinnedRows: pinnedRows, runningKeys: runningKeys, ranking: ranking, now: now)
    }

    func cached(_ cache: inout Search.RootCache) -> [SearchSection] {
      cache.sections(
        for: "", apps: apps, quicklinks: quicklinks, items: items, favorites: favorites,
        drafts: drafts, scripts: scripts, extensions: extensions, lidAwake: lidAwake,
        coffee: coffee,
        pinnedRows: pinnedRows, runningKeys: runningKeys, ranking: ranking, now: now)
    }
  }

  @Test func followsEveryInput() {
    var cache = Search.RootCache()
    var inputs = Inputs()
    let safari = inputs.apps[0].settingsKey
    let changes: [(String, (inout Inputs) -> Void)] = [
      ("nothing", { _ in }),
      ("a favorite", { $0.favorites = [safari] }),
      ("an alias", { $0.items[safari] = ItemSettings(alias: "sf") }),
      (
        "a new app",
        {
          $0.apps.append(
            AppEntry(url: URL(fileURLWithPath: "/Applications/Zed.app"), names: ["Zed"]))
        }
      ),
      ("a Quicklink", { $0.quicklinks[0].name = "Manual" }),
      ("a draft", { $0.drafts = SavedDrafts(snippet: Snippet(name: "Hi", text: "Hello")) }),
      (
        "an extension installed",
        {
          $0.extensions = [
            ExtensionCommand(
              folder: URL(fileURLWithPath: "/tmp/ext/bookmarks"),
              manifest: ExtensionManifest(
                apiVersion: 1, name: "bookmarks", title: "Bookmarks",
                commands: [.init(name: "search", title: "Search Bookmarks", mode: "list", run: "b")]
              ),
              command: .init(name: "search", title: "Search Bookmarks", mode: "list", run: "b"))
          ]
        }
      ),
      ("Lid Awake on", { $0.lidAwake = LidAwakeStatus(endsAt: $0.now.addingTimeInterval(600)) }),
      ("a minute less left", { $0.now.addTimeInterval(60) }),
      ("Lid Awake off", { $0.lidAwake = nil }),
      (
        "Coffee on",
        { $0.coffee = CoffeeStatus(endsAt: $0.now.addingTimeInterval(600), whileApp: nil) }
      ),
      ("a minute less of Coffee", { $0.now.addTimeInterval(60) }),
      // Past the favorite and the draft above.
      ("the pinned rows below Favorites", { $0.pinnedRows = .belowFavorites }),
      ("the pinned rows above Favorites", { $0.pinnedRows = .aboveFavorites }),
      ("Coffee off", { $0.coffee = nil }),
      (
        "a script",
        {
          let url = URL(fileURLWithPath: "/tmp/hello.sh")
          $0.scripts = [
            ScriptCommand(
              url: url, title: "Hello", mode: .compact, icon: nil, packageName: "tmp",
              directory: url.deletingLastPathComponent())
          ]
        }
      ),
      ("a running app", { $0.runningKeys = [safari] }),
      ("an open", { $0.ranking.record(BuiltinCommand.searchSnippets.settingsKey, at: $0.now) }),
    ]
    // What changes no row: nothing, and a helper app, not listed, starting.
    let unchanged = ["nothing", "a helper running"]
    var shown = inputs.cached(&cache)
    for (change, apply) in changes + [("a helper running", { $0.runningKeys.insert("helper") })] {
      apply(&inputs)
      let next = inputs.cached(&cache)
      #expect(next == inputs.fresh(), "after \(change)")
      #expect((next == shown) == unchanged.contains(change), "after \(change)")
      shown = next
    }
  }

  @Test func reordersSuggestionsAsUsesAge() throws {
    var cache = Search.RootCache()
    var inputs = Inputs()
    let (old, new) = (
      BuiltinCommand.searchSnippets.settingsKey, BuiltinCommand.searchQuicklinks.settingsKey
    )
    // Many uses nearly four days ago, then fewer today: the old ones count less from day four.
    for _ in 0..<10 { inputs.ranking.record(old, at: inputs.now.addingTimeInterval(-3.9 * 86400)) }
    for _ in 0..<8 { inputs.ranking.record(new, at: inputs.now) }
    func suggested() throws -> [String?] {
      try #require(inputs.cached(&cache).first { $0.title == "Suggestions" }).results.map(\.itemKey)
    }
    #expect(try suggested() == [old, new])
    inputs.now.addTimeInterval(0.2 * 86400)
    #expect(try suggested() == [new, old])
    #expect(inputs.cached(&cache) == inputs.fresh())
  }
}
