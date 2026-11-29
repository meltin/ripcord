import Foundation
import SQLite3

/// Arc's browsing history, read from its Chromium History file without writing to it.
public enum ArcHistory {
  public struct Entry: Equatable, Sendable {
    public let url: URL
    public let title: String
    public let lastVisit: Date

    public init(url: URL, title: String, lastVisit: Date) {
      self.url = url
      self.title = title
      self.lastVisit = lastVisit
    }
  }

  /// Where Arc keeps its default profile's history.
  public static let defaultFile = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Application Support/Arc/User Data/Default/History")

  /// The `limit` pages visited last, newest first. Read in place, read-only; Arc can hold the
  /// file locked while it runs, so a copy is read then.
  public static func recent(from file: URL = defaultFile, limit: Int = 5000) throws -> [Entry] {
    do {
      return try read(file, limit: limit)
    } catch {
      let copy = FileManager.default.temporaryDirectory.appending(path: "ripcord-arc-history")
      try? FileManager.default.removeItem(at: copy)
      try FileManager.default.copyItem(at: file, to: copy)
      defer { try? FileManager.default.removeItem(at: copy) }
      return try read(copy, limit: limit)
    }
  }

  struct ReadError: Error {
    let message: String
  }

  private static func read(_ file: URL, limit: Int) throws -> [Entry] {
    var db: OpaquePointer?
    let uri = "file:\(file.path(percentEncoded: true))?mode=ro"
    guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK
    else {
      sqlite3_close(db)
      throw ReadError(message: "Couldn't open Arc's history.")
    }
    defer { sqlite3_close(db) }
    var statement: OpaquePointer?
    let sql = """
      SELECT url, title, last_visit_time FROM urls
      WHERE hidden = 0 ORDER BY last_visit_time DESC LIMIT ?
      """
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
      throw ReadError(message: String(cString: sqlite3_errmsg(db)))
    }
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_int(statement, 1, Int32(limit))
    var entries: [Entry] = []
    while sqlite3_step(statement) == SQLITE_ROW {
      guard let text = sqlite3_column_text(statement, 0),
        let url = URL(string: String(cString: text))
      else { continue }
      let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
      entries.append(
        Entry(
          url: url, title: title, lastVisit: date(chromium: sqlite3_column_int64(statement, 2))))
    }
    return entries
  }

  /// Chromium counts microseconds from 1601-01-01.
  static func date(chromium microseconds: Int64) -> Date {
    Date(timeIntervalSince1970: Double(microseconds) / 1_000_000 - 11_644_473_600)
  }
}
