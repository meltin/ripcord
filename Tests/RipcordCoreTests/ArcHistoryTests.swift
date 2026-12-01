import Foundation
import SQLite3
import Testing

@testable import RipcordCore

@Suite struct ArcHistoryTests {
  /// A History file as Chromium writes it, with only the columns read.
  func historyFile(_ rows: [(url: String, title: String, visit: Int64, hidden: Int)]) throws -> URL
  {
    let file = FileManager.default.temporaryDirectory.appending(path: "History-\(UUID())")
    var db: OpaquePointer?
    try #require(sqlite3_open(file.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    sqlite3_exec(
      db, "CREATE TABLE urls (url TEXT, title TEXT, last_visit_time INTEGER, hidden INTEGER)", nil,
      nil, nil)
    for row in rows {
      let title = row.title.replacingOccurrences(of: "'", with: "''")
      sqlite3_exec(
        db,
        "INSERT INTO urls VALUES ('\(row.url)', '\(title)', \(row.visit), \(row.hidden))",
        nil, nil, nil)
    }
    return file
  }

  @Test func readsTheNewestVisibleVisitsFirst() throws {
    // 2026-01-01 00:00:00 UTC in Chromium's microseconds since 1601.
    let newYear: Int64 = 13_411_699_200_000_000
    let file = try historyFile([
      ("https://example.com/old", "Old", newYear - 1_000_000, 0),
      ("https://swift.org/", "Swift", newYear, 0),
      ("https://example.com/hidden", "Hidden", newYear + 1, 1),
    ])
    let entries = try ArcHistory.recent(from: file, limit: 10)
    #expect(entries.map(\.title) == ["Swift", "Old"])
    #expect(entries[0].lastVisit == Date(timeIntervalSince1970: 1_767_225_600))
    #expect(try ArcHistory.recent(from: file, limit: 1).count == 1)
  }

  @Test func listsWhatMatchesWithRaycastsActions() throws {
    let arc = URL(fileURLWithPath: "/Applications/Arc.app")
    let swift = URL(string: "https://swift.org/documentation/")!
    let entries = [
      ArcHistory.Entry(url: swift, title: "Documentation | Swift.org", lastVisit: .now),
      ArcHistory.Entry(url: URL(string: "https://example.com/")!, title: "", lastVisit: .now),
    ]
    let all = try #require(Search.arcHistorySections(for: "", entries: entries, app: arc).first)
    // No title: the address stands in.
    #expect(all.results.map(\.title) == ["Documentation | Swift.org", "https://example.com/"])
    let found = try #require(
      Search.arcHistorySections(for: "swift.org/doc", entries: entries, app: arc).first?.results
    )
    #expect(found.count == 1)
    #expect(found[0].subtitle == "swift.org")
    #expect(found[0].action == .openWith(swift, app: arc))
    #expect(
      found[0].actions.map(\.title) == [
        "Open in Arc", "Copy URL", "Copy Title", "Copy as Markdown",
      ])
    #expect(found[0].actions[3].action == .copy("[Documentation | Swift.org](\(swift))"))
    #expect(Search.arcHistorySections(for: "nothing like it", entries: entries, app: arc).isEmpty)
    // Cra's opens in Cra, and says so.
    let cra = URL(fileURLWithPath: "/Applications/Cra.app")
    let inCra = try #require(
      Search.arcHistorySections(for: "", entries: entries, app: cra, name: "Cra").first?.results
        .first)
    #expect(inCra.action == .openWith(swift, app: cra))
    #expect(inCra.actions.first?.title == "Open in Cra")
    #expect(ArcBrowser.cra.historyFile.path.hasSuffix("Cra/Chromium/Default/History"))
    #expect(ArcBrowser.arc.historyFile.path.hasSuffix("Arc/User Data/Default/History"))
  }
}
