import Foundation

extension Search {
  /// `sections(for:…)`, with the root search kept while nothing it lists from changes: built
  /// afresh, it took about 10 ms of each panel open (#220).
  public struct RootCache {
    /// Everything the root search reads; of the clock, what it shows from it: Lid Awake's,
    /// Coffee's and a background command's time left, and the order Suggestions takes used items in.
    struct Key: Equatable {
      let apps: [AppEntry]
      let quicklinks: [Quicklink]
      let items: [String: ItemSettings]
      let favorites: [String]
      let drafts: SavedDrafts
      let scripts: [ScriptCommand]
      let extensions: [ExtensionCommand]
      /// Of the apps listed only: a helper starting or quitting changes no row.
      let runningApps: Set<String>
      let lidAwake: SearchSection?
      let coffee: SearchSection?
      let background: [SearchResult]
      let pinnedRows: PinnedRows
      let ranked: [String]
    }

    private var key: Key?
    private var root: [SearchSection] = []

    public init() {}

    /// The same array again while the key holds, which compares equal to the one shown at once.
    public mutating func sections(
      for query: String, apps: [AppEntry], quicklinks: [Quicklink],
      items: [String: ItemSettings], favorites: [String], drafts: SavedDrafts,
      scripts: [ScriptCommand], extensions: [ExtensionCommand], lidAwake: LidAwakeStatus?,
      coffee: CoffeeStatus?, background: [BackgroundStatus] = [],
      pinnedRows: PinnedRows, runningKeys: Set<String>, ranking: Ranking, now: Date = .now
    ) -> [SearchSection] {
      let fresh = {
        Search.sections(
          for: query, apps: apps, quicklinks: quicklinks, items: items, favorites: favorites,
          drafts: drafts, scripts: scripts, extensions: extensions, lidAwake: lidAwake,
          coffee: coffee, background: background,
          pinnedRows: pinnedRows, runningKeys: runningKeys, ranking: ranking, now: now)
      }
      guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return fresh() }
      let key = Key(
        apps: apps, quicklinks: quicklinks, items: items, favorites: favorites, drafts: drafts,
        scripts: scripts, extensions: extensions,
        runningApps: Set(apps.lazy.map(\.settingsKey).filter(runningKeys.contains)),
        lidAwake: Search.lidAwakeSection(lidAwake, now: now),
        coffee: Search.coffeeSection(coffee, now: now),
        background: Search.backgroundRows(background, now: now), pinnedRows: pinnedRows,
        // Every used item by rank: Suggestions' five among those listed, and which rows get
        // Reset Ranking.
        ranked: ranking.top(ranking.uses.count, among: Set(ranking.uses.keys), now: now))
      if key != self.key {
        self.key = key
        root = fresh()
      }
      return root
    }
  }
}
