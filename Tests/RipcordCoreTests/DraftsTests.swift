import Foundation
import Testing

@testable import RipcordCore

@Suite struct DraftsTests {
  @Test func listsEachFormLeftUnfinishedFirst() throws {
    let drafts = SavedDrafts(snippet: Snippet(name: "", text: "Dear team,\nthanks"))
    let sections = Search.sections(
      for: "", apps: [], quicklinks: [], drafts: drafts)
    #expect(sections.first?.title == "Drafts")
    let rows = try #require(sections.first?.results)
    // Named by what was typed: the name, else the text's first line.
    #expect(rows.map(\.title) == ["Create Snippet"])
    #expect(rows.map(\.subtitle) == ["Dear team,"])
    #expect(rows[0].kind == .draft)
    #expect(rows[0].actions.map(\.title) == ["Open Draft", "Discard Draft"])
    #expect(rows[0].actions[1].shortcut == "⌃X")
    // No drafts, no section; a query doesn't list them.
    #expect(!Search.sections(for: "", apps: [], quicklinks: []).contains { $0.title == "Drafts" })
    #expect(
      !Search.sections(for: "dear", apps: [], quicklinks: [], drafts: drafts)
        .contains { $0.title == "Drafts" })
  }

  @Test func keepsDraftsAcrossLaunches() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    var store = DraftStore(fileURL: file)
    try store.save(SavedDrafts(snippet: Snippet(name: "Hi", text: ""), snippetTags: "work"))
    let read = DraftStore(fileURL: file)
    #expect(read.drafts.snippet?.name == "Hi")
    #expect(read.drafts.snippetTags == "work")
  }

  @Test func anExtensionsFormDraftIsListedWhileItsCommandIsInstalled() throws {
    let extensions = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appending(path: "Fixtures/extensions")
    let command = try #require(
      ExtensionCommand.scan(extensions).first { $0.command.mode == "form" })
    let drafts = SavedDrafts(forms: [
      command.settingsKey: .init(values: ["title": "Dune"], name: "Dune"),
      "extension:gone/add": .init(values: [:], name: "Lost"),
    ])
    let rows = try #require(Search.draftSection(drafts, extensions: [command])).results
    #expect(rows.map(\.subtitle) == ["Dune"])
    #expect(rows[0].action == .openExtension(command.settingsKey))
    #expect(rows[0].actions.last?.action == .discardFormDraft(command.settingsKey))
    // Read back from its file, and by a file from before forms had drafts.
    let data = try JSONEncoder().encode(drafts)
    #expect(try JSONDecoder().decode(SavedDrafts.self, from: data) == drafts)
    #expect(try JSONDecoder().decode(SavedDrafts.self, from: Data("{}".utf8)).forms == nil)
  }

  @Test func readsADraftsFileThatStillHoldsABookmark() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    // As written before Add Bookmark left the app for its extension.
    let json = #"""
      {"snippet": {"name": "Hi", "text": "Hello"}, "snippetTags": "work",
       "bookmark": {"title": "Swift", "url": "https://swift.org", "description": "",
                    "group": null, "newGroup": ""}}
      """#
    try Data(json.utf8).write(to: file)
    let read = DraftStore(fileURL: file)
    #expect(read.drafts.snippet?.name == "Hi")
    #expect(read.drafts.snippetTags == "work")
  }
}
