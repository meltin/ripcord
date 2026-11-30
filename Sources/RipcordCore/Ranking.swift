import Foundation

/// How often and how recently each app, command, Quicklink and script was opened, by its item
/// key, and for which queries, for the empty search's Suggestions and the order of typed matches,
/// as dupin ranks them (crates/dupin-core/src/history.rs): frecency as Firefox's address bar,
/// and the result picked for a query as Alfred's knowledge.
public struct Ranking: Codable, Equatable, Sendable {
  public struct Use: Codable, Equatable, Sendable {
    /// Every time the item was opened, not only the visits kept.
    public var count: Int
    public var last: Date
    /// The latest opens, oldest first, which frecency samples.
    public var visits: [Date]
    /// When the item was last opened for each query (trimmed and lowercased).
    public var queries: [String: Date]

    public init(count: Int, last: Date, visits: [Date], queries: [String: Date] = [:]) {
      self.count = count
      self.last = last
      self.visits = visits
      self.queries = queries
    }

    /// #242's files kept only the count and the last use: that use stands for the visits. `last`
    /// is still written, so an older build reads the file rather than starting over.
    public init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      count = try container.decode(Int.self, forKey: .count)
      last = try container.decode(Date.self, forKey: .last)
      visits = try container.decodeIfPresent([Date].self, forKey: .visits) ?? [last]
      queries = try container.decodeIfPresent([String: Date].self, forKey: .queries) ?? [:]
    }
  }

  public private(set) var uses: [String: Use] = [:]

  public init(uses: [String: Use] = [:]) { self.uses = uses }

  /// Visits kept per item, which frecency samples.
  static let visitsKept = 10
  /// Queries remembered per item.
  static let queriesKept = 20
  /// Picked for exactly this query: first among matches as good as it.
  static let sameQuery = 1000
  /// Picked for a longer query this one begins ("safari", now "saf").
  static let longerQuery = 200
  /// Frecency on a log scale reorders matches about equally good: a first open adds about 55, a
  /// hundred recent ones about 110.
  static let frecencyScale = 12.0
  /// The most use adds to a match's score; `Fuzzy.classWidth` keeps classes further apart.
  static let maxBoost = sameQuery + 300

  /// The item with `key` was opened, after typing `query` (none from a hotkey or Suggestions).
  public mutating func record(_ key: String, query: String = "", at date: Date = .now) {
    let use = uses[key]
    let typed = Self.normalized(query)
    var queries = use?.queries ?? [:]
    if !typed.isEmpty {
      queries[typed] = date
      // Forget the query picked longest ago.
      if queries.count > Self.queriesKept,
        let stalest = queries.min(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key
      {
        queries[stalest] = nil
      }
    }
    uses[key] = Use(
      count: (use?.count ?? 0) + 1, last: date,
      visits: Array(((use?.visits ?? []) + [date]).suffix(Self.visitsKept)), queries: queries)
  }

  /// Reset Ranking: the item leaves Suggestions until it's opened again.
  public mutating func reset(_ key: String) { uses[key] = nil }

  /// How much a visit or a pick counts by its age, as Firefox's frecency buckets do.
  static func weight(_ age: TimeInterval) -> Double {
    switch age / 86400 {
    case ..<4: 100
    case ..<14: 70
    case ..<31: 50
    case ..<90: 30
    default: 10
    }
  }

  /// How much `key` was used: its count times the mean weight of its latest visits, 0 if never,
  /// so what was used a lot long ago gives way.
  public func frecency(of key: String, now: Date = .now) -> Double {
    guard let use = uses[key], !use.visits.isEmpty else { return 0 }
    let sampled = use.visits.reduce(0) { $0 + Self.weight(now.timeIntervalSince($1)) }
    return Double(use.count) * sampled / Double(use.visits.count)
  }

  /// What use adds to the match score of the item with `key` for `query`: the latest pick for
  /// exactly this query, or else for a longer one it begins, worth less as it ages, plus frecency.
  public func boost(of key: String, for query: String, now: Date = .now) -> Int {
    guard let use = uses[key] else { return 0 }
    let typed = Self.normalized(query)
    func knowledge(_ full: Int, _ matches: (String) -> Bool) -> Int {
      use.queries.filter { matches($0.key) }
        .map { Self.weight(now.timeIntervalSince($0.value)) }.max()
        .map { Int(Double(full) * $0 / 100) } ?? 0
    }
    let same = knowledge(Self.sameQuery) { $0 == typed }
    let longer = knowledge(Self.longerQuery) {
      !typed.isEmpty && $0.count > typed.count && $0.hasPrefix(typed)
    }
    let used = Int(log1p(frecency(of: key, now: now)) * Self.frecencyScale)
    return min(max(same, longer) + used, Self.maxBoost)
  }

  /// The `limit` keys used most, by `frecency(of:now:)`.
  public func top(_ limit: Int, among keys: Set<String>, now: Date = .now) -> [String] {
    uses.filter { keys.contains($0.key) }
      .map { key, use in (key: key, score: frecency(of: key, now: now), last: use.last) }
      .sorted { ($0.score, $0.last, $1.key) > ($1.score, $1.last, $0.key) }
      .prefix(limit).map(\.key)
  }

  static func normalized(_ query: String) -> String {
    query.trimmingCharacters(in: .whitespaces).lowercased()
  }
}

/// The ranking, in a JSON file of its own.
public struct RankingStore: Sendable {
  public private(set) var ranking = Ranking()
  public let fileURL: URL

  public init(fileURL: URL) {
    self.fileURL = fileURL
    guard let data = try? Data(contentsOf: fileURL),
      let saved = try? JSONDecoder().decode(Ranking.self, from: data)
    else { return }
    ranking = saved
  }

  /// Writes `new` when it differs, and only then keeps it, so the list matches the file.
  public mutating func save(_ new: Ranking) throws {
    guard new != ranking else { return }
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(new).write(to: fileURL, options: .atomic)
    ranking = new
  }
}
