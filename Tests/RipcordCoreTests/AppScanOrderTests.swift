import Foundation
import Testing

@testable import RipcordCore

/// The scan lists apps in one order every time, so comparing two scans of the same apps finds
/// nothing changed and the root search isn't rebuilt for nothing.
@Suite struct AppScanOrderTests {
  @Test func listsAppsByPathEveryTime() throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "ripcord-scan-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    for path in ["Zed.app", "Arc.app", "Utilities/Mail.app", "Notes.app", "Utilities/Chess.app"] {
      try FileManager.default.createDirectory(
        at: root.appending(path: path), withIntermediateDirectories: true)
    }

    let first = AppIndex.scan(roots: [root])
    let paths = first.map(\.url.path)
    #expect(paths.count == 5)
    #expect(paths == paths.sorted())
    for _ in 0..<20 { #expect(AppIndex.scan(roots: [root]) == first) }
  }

  /// An app is named in the user's language, from its own table or folder, and found by that
  /// name, its reading in Latin letters, and its file's name. CI runs in English, so the
  /// languages are given.
  @Test func namesAppsInTheUsersLanguage() throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "ripcord-names-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    func write(_ value: NSDictionary, _ path: String) throws {
      let url = root.appending(path: path)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try #require(value.write(to: url, atomically: true))
    }
    try write(
      ["ja": ["CFBundleName": "メモ"], "en": ["CFBundleName": "Notes"]],
      "Notes.app/Contents/Resources/InfoPlist.loctable")
    try write(
      ["CFBundleDisplayName": "写真"], "Photos.app/Contents/Resources/ja.lproj/InfoPlist.strings")
    // Renamed in Finder: its file's name isn't the bundle's, so it goes by the file's.
    try write(
      ["CFBundleName": "チャット"], "Chat Classic.app/Contents/Resources/ja.lproj/InfoPlist.strings")
    for (app, name) in [("Notes", "Notes"), ("Photos", "Photos"), ("Chat Classic", "Chat")] {
      try write(["CFBundleName": name], "\(app).app/Contents/Info.plist")
    }
    try write(["Other": "x"], "Chrome.app/Contents/Resources/ja.lproj/InfoPlist.strings")
    try FileManager.default.createDirectory(
      at: root.appending(path: "Zed.app"), withIntermediateDirectories: true)

    let names = AppIndex.scan(roots: [root], languages: ["ja-JP", "en-JP"]).map(\.names)
    #expect(
      names == [
        ["Chat Classic"], ["Chrome"], ["メモ", "memo", "Notes"], ["写真", "shashin", "Photos"], ["Zed"],
      ])
    // A Mac in English isn't shown a name in a language it doesn't list.
    #expect(
      AppIndex.scan(roots: [root], languages: ["en-US"]).map(\.names)
        == [["Chat Classic"], ["Chrome"], ["Notes"], ["Photos"], ["Zed"]])
  }
}
