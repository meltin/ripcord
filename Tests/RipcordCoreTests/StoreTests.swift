import CryptoKit
import Foundation
import Testing

@testable import RipcordCore

@Suite struct StoreTests {
  /// A folder that's removed when the test ends.
  private final class Scratch {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    init() throws {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
  }

  private let demo = Store.Entry(
    name: "demo", title: "Demo", version: "1.0.0", path: "demo", permissions: ["exec"])

  /// An archive as GitHub serves the repository: one top folder holding the extensions.
  private func archive(
    in scratch: Scratch, name: String = "demo", manifestName: String = "demo",
    permissions: [String] = ["exec"], link: Bool = false, binary: [String: String]? = nil
  ) throws -> URL {
    let source = scratch.url.appending(path: "src-\(UUID().uuidString)")
    let top = source.appending(path: "extensions-main")
    let folder = top.appending(path: name)
    try FileManager.default.createDirectory(
      at: folder.appending(path: "bin"), withIntermediateDirectories: true)
    let manifest: [String: Any] = [
      "apiVersion": 1, "name": manifestName, "title": "Demo", "permissions": permissions,
      "commands": [["name": "go", "title": "Go", "mode": "run", "run": "bin/go"]],
    ].merging(binary.map { ["binary": $0] } ?? [:]) { $1 }
    try JSONSerialization.data(withJSONObject: manifest).write(
      to: folder.appending(path: "ripcord.json"))
    let script = folder.appending(path: "bin/go")
    try Data("#!/bin/sh\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    if link {
      try FileManager.default.createSymbolicLink(
        atPath: folder.appending(path: "escape").path, withDestinationPath: "/etc")
    }
    let archive = scratch.url.appending(path: "\(UUID().uuidString).tar.gz")
    let tar = Process()
    tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    tar.arguments = [
      "-czf", archive.path, "-C", source.path,
      "extensions-main",
    ]
    try tar.run()
    tar.waitUntilExit()
    return archive
  }

  @Test func readsTheIndexLeavingOutWhatItCant() throws {
    let index = #"""
      {"format": 1, "extensions": [
        {"name": "demo", "title": "Demo", "path": "demo", "permissions": ["exec"],
         "commands": [{"title": "Go"}], "icon": "demo/icon.png"},
        {"name": "Bad Name", "title": "Bad", "path": "x"},
        {"title": "No Name"}]}
      """#
    let entries = try Store.entries(from: Data(index.utf8))
    #expect(entries.map(\.name) == ["demo"])
    #expect(entries[0].iconURL?.absoluteString.hasSuffix("/main/demo/icon.png") == true)
    #expect(throws: Store.Failure.newerIndex(2)) {
      try Store.entries(from: Data(#"{"format": 2, "extensions": []}"#.utf8))
    }
    #expect(throws: Store.Failure.badIndex) { try Store.entries(from: Data("<html>".utf8)) }
  }

  @Test func installsTheFolderWithItsExecutables() throws {
    let scratch = try Scratch()
    let root = scratch.url.appending(path: "extensions")
    let installed = try Store.install(demo, archive: archive(in: scratch), into: root)
    #expect(installed.lastPathComponent == "demo")
    #expect(FileManager.default.isExecutableFile(atPath: installed.appending(path: "bin/go").path))
    // Run again, it's an update: the old folder goes through trash.
    var trashed: [String] = []
    try Store.install(
      demo, archive: archive(in: scratch), into: root,
      trash: {
        trashed.append($0.lastPathComponent)
        try FileManager.default.removeItem(at: $0)
      })
    #expect(trashed == ["demo"])
  }

  @Test func fetchesTheExecutableAManifestNamesAndChecksIt() throws {
    let scratch = try Scratch()
    let root = scratch.url.appending(path: "extensions")
    let native = Store.Entry(
      name: "demo", title: "Demo", version: "1.0.0", path: "demo", permissions: ["native"])
    let release = Store.releasesURL + "demo-1.0.0/demo"
    // Another file's.
    let sha = SHA256Hex.of("other")
    func install(
      path: String = "bin/demo", url: String = release, sha256: String = sha,
      permissions: [String] = ["native"], fetch: (URL) throws -> Data = { _ in Data("built".utf8) }
    ) throws -> URL {
      var entry = native
      entry.permissions = permissions
      return try Store.install(
        entry,
        archive: archive(
          in: scratch, permissions: permissions,
          binary: ["path": path, "url": url, "sha256": sha256]),
        into: root, fetch: fetch, trash: { try FileManager.default.removeItem(at: $0) })
    }
    let real = SHA256Hex.of("built")
    let installed = try install(sha256: real.uppercased())
    #expect(
      FileManager.default.isExecutableFile(atPath: installed.appending(path: "bin/demo").path))
    // Another file than the one published, or none: nothing new is installed.
    #expect(throws: Store.Failure.binaryMismatch) { try install() }
    #expect(throws: Store.Failure.cantFetch) {
      try install(sha256: real, fetch: { _ in throw Store.Failure.cantFetch })
    }
    // From elsewhere, bound outside the folder, or not declared.
    #expect(throws: Store.Failure.badBinary) {
      try install(url: "https://example.com/demo", sha256: real)
    }
    #expect(throws: Store.Failure.badBinary) { try install(path: "../demo", sha256: real) }
    #expect(throws: Store.Failure.badBinary) { try install(path: "/tmp/demo", sha256: real) }
    #expect(throws: Store.Failure.badBinary) { try install(sha256: real, permissions: ["exec"]) }
    #expect(throws: Store.Failure.badBinary) {
      try install(url: Store.releasesURL + "../../../other/demo", sha256: real)
    }
    #expect(FileManager.default.fileExists(atPath: installed.appending(path: "bin/demo").path))
    // A link in the folder is refused before anything is fetched through it.
    #expect(throws: Store.Failure.holdsLink) {
      try Store.install(
        native,
        archive: archive(
          in: scratch, permissions: ["native"], link: true,
          binary: ["path": "escape/demo", "url": release, "sha256": real]),
        into: root, fetch: { _ in throw Store.Failure.cantFetch })
    }
  }

  @Test func anEntryMayNameTheAppItsFor() throws {
    let entries = try Store.entries(
      from: Data(
        #"""
        {"format": 1, "extensions": [
          {"name": "arc", "title": "Arc", "path": "extensions/arc", "app": "company.thebrowser.Browser"},
          {"name": "notes", "title": "Notes", "path": "extensions/notes"}]}
        """#.utf8))
    #expect(entries.map(\.app) == ["company.thebrowser.Browser", nil])
  }

  @Test func filtersByWhatsInstalledOrACategory() throws {
    // An index from before categories still reads.
    let entries = try Store.entries(
      from: Data(
        #"""
        {"format": 1, "extensions": [
          {"name": "web", "title": "Web Thing", "path": "web", "categories": ["Web", "Applications"]},
          {"name": "dev", "title": "Dev Thing", "path": "dev",
           "categories": ["Developer Tools", "Web"]},
          {"name": "old", "title": "Old Thing", "path": "old"}]}
        """#.utf8))
    #expect(entries.map(\.categories.count) == [2, 2, 0])
    #expect(Store.categories(of: entries) == ["Applications", "Developer Tools", "Web"])
    func titles(_ query: String, _ filter: Store.Filter?) -> [String] {
      Search.storeSections(
        for: query, entries: entries, installed: ["old": "1", "dev": ""], filter: filter,
        icon: { _ in nil }
      ).flatMap(\.results).map(\.title)
    }
    #expect(titles("", nil) == ["Dev Thing", "Old Thing", "Web Thing"])
    // One with an update is installed too.
    #expect(titles("", .installed) == ["Dev Thing", "Old Thing"])
    #expect(titles("", .category("Web")) == ["Dev Thing", "Web Thing"])
    #expect(titles("", .category("Fun")) == [])
    // With what's typed.
    #expect(titles("web", .category("Web")) == ["Web Thing"])
    #expect(titles("old", .installed) == ["Old Thing"])
    #expect(Store.Filter.installed.title == "Installed")
    #expect(Store.Filter.category("Web").title == "Web")
  }

  @Test func keepsTheIndexForTheNextOpening() throws {
    let scratch = try Scratch()
    let file = scratch.url.appending(path: "cache/store-index.json")
    #expect(Store.kept(at: file) == nil)
    let index = #"{"format": 1, "extensions": [{"name": "demo", "title": "Demo", "path": "demo"}]}"#
    Store.keep(Data(index.utf8), at: file)
    #expect(Store.kept(at: file)?.map(\.name) == ["demo"])
    // One an older or newer Ripcord kept, or a broken one, is as none.
    Store.keep(Data(#"{"format": 2, "extensions": []}"#.utf8), at: file)
    #expect(Store.kept(at: file) == nil)
    Store.keep(Data("<html>".utf8), at: file)
    #expect(Store.kept(at: file) == nil)
  }

  @Test func offersAnAppsExtensionOnlyWithTheApp() {
    let entries = [
      Store.Entry(name: "arc", title: "Arc", path: "extensions/arc", app: "arc.id"),
      Store.Entry(name: "cra", title: "Cra", path: "extensions/cra", app: "cra.id"),
      Store.Entry(name: "notes", title: "Notes", path: "extensions/notes"),
    ]
    #expect(Store.offered(entries) { $0 == "cra.id" }.map(\.name) == ["cra", "notes"])
  }

  @Test func installsOnlyWhatIsntThereAtThatVersion() {
    let other = Store.Entry(name: "other", title: "Other", version: "2.0.0", path: "other")
    let new = Store.Entry(name: "new", title: "New", path: "new")
    // Installed as listed or newer, left; at an older version or not at all, installed.
    #expect(
      Store.pending([demo, other, new], installed: ["demo": "1.0.0", "other": "1.0.0"])
        .map(\.name) == ["other", "new"])
    #expect(Store.pending([demo, other], installed: ["demo": "1.0.1", "other": "2.0.0"]).isEmpty)
  }

  @Test func installsFromTheExtensionsFolder() throws {
    let scratch = try Scratch()
    let root = scratch.url.appending(path: "extensions")
    let entry = Store.Entry(
      name: "demo", title: "Demo", version: "1.0.0", path: "extensions/demo", permissions: ["exec"])
    let installed = try Store.install(
      entry, archive: archive(in: scratch, name: "extensions/demo"), into: root)
    #expect(installed == root.appending(path: "demo"))
    #expect(FileManager.default.isExecutableFile(atPath: installed.appending(path: "bin/go").path))
  }

  @Test func refusesWhatDoesntMatchTheIndex() throws {
    let scratch = try Scratch()
    let root = scratch.url.appending(path: "extensions")
    #expect(throws: Store.Failure.nameMismatch) {
      try Store.install(demo, archive: archive(in: scratch, manifestName: "other"), into: root)
    }
    #expect(throws: Store.Failure.permissionsChanged) {
      try Store.install(demo, archive: archive(in: scratch, permissions: ["network"]), into: root)
    }
    #expect(throws: Store.Failure.holdsLink) {
      try Store.install(demo, archive: archive(in: scratch, link: true), into: root)
    }
    #expect(throws: Store.Failure.notInArchive) {
      try Store.install(demo, archive: archive(in: scratch, name: "elsewhere"), into: root)
    }
    // A path is the name, or extensions/ and the name; nothing else.
    for path in ["../demo", "other/demo", "extensions/other", "extensions/../demo", "extensions"] {
      #expect(throws: Store.Failure.badName) {
        try Store.install(
          Store.Entry(name: "demo", title: "Demo", path: path), archive: archive(in: scratch),
          into: root)
      }
    }
    // Nothing was put in place.
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "demo").path))
  }

  @Test func listsAndDetailsSayWhatsInstalled() throws {
    let other = Store.Entry(
      name: "other", title: "Another", description: "Does more", path: "other")
    let entries = [other, demo]
    let installed = ["demo": "1.0.0"]
    let rows = Search.storeSections(
      for: "", entries: entries, installed: installed, icon: { _ in nil }
    ).flatMap(\.results)
    #expect(rows.map(\.title) == ["Another", "Demo"])
    #expect(rows.map(\.status) == [nil, "Installed"])
    #expect(rows.map(\.tags) == [[], []])
    // Ripcord's own are marked, without a chip; another's says whose it is.
    #expect(
      Search.storeSections(
        for: "", entries: [Store.Entry(name: "o", title: "O", author: "Ripcord", path: "o")],
        installed: ["o": "0.1"], icon: { _ in nil }
      ).first?.results.first.map { [$0.status ?? ""] + $0.tags + ["\($0.isOfficial)"] }
        == ["Update", "true"])
    #expect(
      Search.storeSections(
        for: "", entries: [Store.Entry(name: "a", title: "A", author: "meltin", path: "a")],
        installed: [:], icon: { _ in nil }
      ).first?.results.first?.tags == ["meltin"])
    // An author of that name has the word, not the chip.
    #expect(
      Search.storeSections(
        for: "", entries: [Store.Entry(name: "a", title: "A", author: "Official", path: "a")],
        installed: [:], icon: { _ in nil }
      ).first?.results.first.map { $0.tags + ["\($0.isOfficial)"] } == ["Official", "false"])
    #expect(rows[0].action == .store(.details("other")))
    // Typed: by title or description.
    #expect(
      Search.storeSections(for: "more", entries: entries, installed: [:], icon: { _ in nil })
        .flatMap(\.results).map(\.title) == ["Another"])
    // Details: install, update, or for one installed and up to date, its settings.
    #expect(
      Search.storeDetailRow(other, installed: nil, icon: nil).action
        == .store(.install("other")))
    #expect(
      Search.storeDetailRow(demo, installed: "0.9.0", icon: nil).action
        == .store(.install("demo")))
    #expect(
      Search.storeDetailRow(demo, installed: "0.9.0", icon: nil).menu?.map(\.title)
        == ["Update Extension", "View Source", "Uninstall Extension…"])
    // Only a newer one listed is an update, number by number; a copy ahead of the list, as one
    // tried from its own folder, is as one installed as listed (#414).
    let listed = { (version: String) in
      Store.Entry(name: "v", title: "V", version: version, path: "v")
    }
    #expect(listed("0.1.10").isNewer(than: "0.1.9"))
    #expect(!listed("0.1.9").isNewer(than: "0.1.10"))
    #expect(!listed("1.0.0").isNewer(than: "1.0.0"))
    // One that isn't digits and dots can't be ordered: any other listed is offered, as before.
    #expect(listed("1.0.0").isNewer(than: "next"))
    #expect(listed("1.0.0-beta").isNewer(than: "1.0.0"))
    #expect(!listed("next").isNewer(than: "next"))
    #expect(
      Search.storeSections(
        for: "", entries: [listed("0.1.5")], installed: ["v": "0.1.6"], icon: { _ in nil }
      ).first?.results.first?.status == "Installed")
    #expect(
      Search.storeDetailRow(demo, installed: "1.0.1", icon: nil).action
        == .configure("extension:demo"))
    // Installed and up to date: Return opens its page in Settings; ⌘K still uninstalls it.
    let current = Search.storeDetailRow(demo, installed: "1.0.0", icon: nil)
    #expect(current.action == .configure("extension:demo"))
    #expect(
      current.menu?.map(\.title)
        == ["Open Extension Settings", "View Source", "Uninstall Extension…"])
  }

  @Test func installsAFolderOfYourOwnByCopyingIt() throws {
    let scratch = try Scratch()
    let root = scratch.url.appending(path: "extensions")
    let mine = scratch.url.appending(path: "work/my-demo")
    try FileManager.default.createDirectory(
      at: mine.appending(path: "bin"), withIntermediateDirectories: true)
    try Data(
      #"{"apiVersion": 1, "name": "demo", "title": "Demo", "commands": []}"#.utf8
    ).write(to: mine.appending(path: "ripcord.json"))
    let script = mine.appending(path: "bin/go")
    try Data("#!/bin/sh\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let installed = try Store.install(folder: mine, into: root)
    // Under its manifest's name, executable, and the folder given stays.
    #expect(installed.lastPathComponent == "demo")
    #expect(FileManager.default.isExecutableFile(atPath: installed.appending(path: "bin/go").path))
    #expect(FileManager.default.fileExists(atPath: mine.path))
    // Again, it's an update.
    var trashed = 0
    try Store.install(
      folder: mine, into: root,
      trash: {
        trashed += 1
        try FileManager.default.removeItem(at: $0)
      })
    #expect(trashed == 1)
    // The installed folder itself, given again, is still there afterwards.
    try Store.install(
      folder: installed, into: root,
      trash: {
        trashed += 1
        try FileManager.default.removeItem(at: $0)
      })
    #expect(trashed == 2)
    #expect(FileManager.default.isExecutableFile(atPath: installed.appending(path: "bin/go").path))
    // Refused: no manifest, a bad name, a link inside.
    let empty = scratch.url.appending(path: "work/empty")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    #expect(throws: Store.Failure.noManifest) { try Store.install(folder: empty, into: root) }
    try Data(#"{"apiVersion": 1, "name": "Bad Name", "title": "B", "commands": []}"#.utf8)
      .write(to: empty.appending(path: "ripcord.json"))
    #expect(throws: Store.Failure.badName) { try Store.install(folder: empty, into: root) }
    try FileManager.default.createSymbolicLink(
      atPath: mine.appending(path: "escape").path, withDestinationPath: "/etc")
    #expect(throws: Store.Failure.holdsLink) { try Store.install(folder: mine, into: root) }
  }

  @Test func neverReplacesALinkedFolder() throws {
    let scratch = try Scratch()
    let root = scratch.url.appending(path: "extensions")
    let mine = scratch.url.appending(path: "work/demo")
    try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      at: root.appending(path: "demo"), withDestinationURL: mine)
    #expect(throws: Store.Failure.linkedInstead) {
      try Store.install(demo, archive: archive(in: scratch), into: root, trash: { _ in })
    }
    #expect(FileManager.default.fileExists(atPath: mine.path))
  }
}

private enum SHA256Hex {
  static func of(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}
