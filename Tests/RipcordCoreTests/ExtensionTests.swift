import Foundation
import Testing
import os

@testable import RipcordCore

@Suite struct ExtensionTests {
  /// A folder of extensions for the tests, as installed ones sit in theirs; the real ones live in
  /// ripcordapp/extensions, tested there.
  private let extensions = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appending(path: "Fixtures/extensions")

  private func links() throws -> ExtensionCommand {
    try #require(ExtensionCommand.scan(extensions).first { $0.manifest.name == "links" })
  }

  @Test func anExtensionForAnInstalledAppTakesTheAppsIcon() throws {
    let links = try links()
    var manifest = links.manifest
    manifest.app = "some.app"
    let command = ExtensionCommand(
      folder: links.folder, manifest: manifest, command: links.command)
    let app = URL(fileURLWithPath: "/Applications/Some.app")
    func icon(_ appURL: (String) -> URL?) -> URL? {
      ExtensionCommand.icon(of: command.manifest, in: command.folder, appURL: appURL)
    }
    #expect(icon { $0 == "some.app" ? app : nil } == app)
    // Without the app, its own icon file, as one that names no app.
    #expect(icon { _ in nil } == links.icon)
  }

  @Test func anActionTakesItsOwnShortcut() throws {
    let list = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        #"""
        {"sections": [{"items": [{"id": "a", "title": "A", "actions": [
          {"title": "Open", "type": "open", "target": "https://a.example", "shortcut": "cmd+o"},
          {"title": "Copy URL", "type": "copy", "text": "u"},
          {"title": "Copy Title", "type": "copy", "text": "t", "shortcut": "cmd+shift+c"},
          {"title": "Copy Markdown", "type": "copy", "text": "m", "shortcut": "⌘⌥⇧C"},
          {"title": "Same Keys", "type": "copy", "text": "s", "shortcut": "cmd+shift+c"},
          {"title": "Plain", "type": "copy", "text": "p", "shortcut": "c"},
          {"title": "The Panel's", "type": "copy", "text": "k", "shortcut": "cmd+k"},
          {"title": "Unknown", "type": "copy", "text": "x", "shortcut": "hyper+c"},
          {"title": "The First's", "type": "copy", "text": "o", "shortcut": "cmd+o"},
          {"title": "Cut", "type": "copy", "text": "1", "shortcut": "cmd+x"},
          {"title": "Paste", "type": "copy", "text": "2", "shortcut": "cmd+v"},
          {"title": "All", "type": "copy", "text": "3", "shortcut": "cmd+a"},
          {"title": "Undo", "type": "copy", "text": "4", "shortcut": "cmd+z"},
          {"title": "Redo", "type": "copy", "text": "5", "shortcut": "cmd+shift+z"},
          {"title": "Delete", "type": "copy", "text": "6", "shortcut": "ctrl+x"}]}]}]}
        """#.utf8))
    let row = try #require(
      Search.extensionSections(for: "", list: list, command: try links()).first?.results.first)
    // Return's is the first and ⌘Return's the second; the rest have what they ask, in the menu's
    // order of modifiers, and none when it's taken, has no ⌘ or ⌃, is the panel's or doesn't read.
    #expect(row.actions.prefix(8).map(\.shortcut) == ["↵", "⌘↵", "⇧⌘C", "⌥⇧⌘C", "", "", "", ""])
    // The first's own keys are free, Return being its key; cut, paste, select all, undo and redo
    // are the text's, while ⌃X is a row's.
    #expect(
      row.actions.dropFirst(8).dropLast().map(\.shortcut) == ["⌘O", "", "", "", "", "", "⌃X"])
  }

  @Test func whatsTypedOrdersAnExtensionsRowsByMatch() throws {
    let list = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        #"""
        {"sections": [{"items": [
          {"id": "1", "title": "Legit", "actions": [{"title": "O", "type": "copy", "text": "1"}]},
          {"id": "2", "title": "Git", "actions": [{"title": "O", "type": "copy", "text": "2"}]},
          {"id": "3", "title": "Other", "actions": [{"title": "O", "type": "copy", "text": "3"}]},
          {"id": "4", "title": "Git", "actions": [{"title": "O", "type": "copy", "text": "4"}]}]}]}
        """#.utf8))
    let command = try links()
    func ids(_ query: String) -> [String] {
      Search.extensionSections(for: query, list: list, command: command).flatMap(\.results)
        .map { String($0.id.split(separator: ":").last ?? "") }
    }
    // Nothing typed, the extension's order; typed, the best match first, equals as given.
    #expect(ids("") == ["1", "2", "3", "4"])
    #expect(ids("git") == ["2", "4", "1"])
  }

  @Test func scanListsListAndRunCommandsOnlyFromReadableManifests() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    func write(_ folder: String, _ json: String) throws {
      let url = root.appending(path: folder)
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      try Data(json.utf8).write(to: url.appending(path: "ripcord.json"))
    }
    try write(
      "b-good",
      """
      {"apiVersion": 1, "name": "good", "title": "Good", "commands": [
        {"name": "a", "title": "A", "mode": "list", "run": "bin/a"},
        {"name": "b", "title": "B", "mode": "detail", "run": "bin/b"},
        {"name": "c", "title": "C", "mode": "run", "run": "bin/c"},
        {"name": "d", "title": "D", "mode": "calendar", "run": "bin/d"}]}
      """)
    try write("a-broken", "{")
    try write(
      "c-newer",
      #"{"apiVersion": 2, "name": "newer", "title": "N", "commands": [{"name": "a", "title": "A", "mode": "list", "run": "a"}]}"#
    )
    let scanned = ExtensionCommand.scan(root)
    // A mode Ripcord doesn't know, as `detail`, is left out; the extension's others stay.
    #expect(
      scanned.map(\.settingsKey) == ["extension:good/a", "extension:good/c", "extension:good/d"])
    #expect(scanned.last?.command.mode == "calendar")
  }

  @Test func aRunCommandsFieldsGoUnderTheirNames() throws {
    let json = #"""
      {"name": "c", "title": "C", "mode": "run", "run": "bin/c", "arguments": [
        {"name": "text", "type": "text", "placeholder": "Text"},
        {"name": "how", "type": "dropdown", "placeholder": "How", "optional": true,
         "data": [{"title": "Loud", "value": "loud"}, {"title": "Soft", "value": "soft"}]}]}
      """#
    let decoded = try JSONDecoder().decode(ExtensionManifest.Command.self, from: Data(json.utf8))
    let manifest = ExtensionManifest(apiVersion: 1, name: "e", title: "E", commands: [decoded])
    let command = ExtensionCommand(
      folder: URL(fileURLWithPath: "/tmp/e"), manifest: manifest, command: decoded)
    #expect(command.fields().map(\.placeholder) == ["Text", "How"])
    #expect(command.fields()[1].data?.map(\.value) == ["loud", "soft"])
    // The required text left empty is asked for; a dropdown left alone is "", as it shows.
    #expect(command.arguments(from: []).missing == 0)
    let (named, missing) = command.arguments(from: ["hi"])
    #expect(missing == nil)
    #expect(named == ["text": "hi", "how": ""])
    #expect(command.arguments(from: ["hi", "soft"]).named["how"] == "soft")
    #expect(
      String(decoding: command.request(query: "", arguments: named), as: UTF8.self)
        .contains(#""arguments":{"how":"","text":"hi"}"#))
  }

  @Test func uninstallingALinkedExtensionKeepsWhatItLinksTo() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let target = root.appending(path: "work/my-extension", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: target.appending(path: "ripcord.json"))
    let installed = root.appending(path: "extensions")
    try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
    let link = installed.appending(path: "mine")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    var trashed: [URL] = []
    // As scan names it: a folder, with its trailing slash.
    try ExtensionCommand.uninstall(
      installed.appending(path: "mine", directoryHint: .isDirectory), trash: { trashed.append($0) })
    #expect(!FileManager.default.fileExists(atPath: link.path))
    #expect(FileManager.default.fileExists(atPath: target.appending(path: "ripcord.json").path))
    #expect(trashed.isEmpty)
    // A folder of its own goes to the Trash, whole.
    let own = installed.appending(path: "own", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
    try ExtensionCommand.uninstall(own, trash: { trashed.append($0) })
    #expect(trashed.map { $0.path(percentEncoded: false) } == [own.path(percentEncoded: false)])
  }

  @Test func storedPreferencesOverrideTheirDefaults() throws {
    let request = try links().request(
      query: "", preferences: ["file": "~/notes/links.md"], home: "/Users/me")
    #expect(
      String(decoding: request, as: UTF8.self).contains(#""file":"/Users/me/notes/links.md""#))
  }

  @Test func aDisabledExtensionHidesItsCommands() throws {
    let command = try links()
    let items = [ExtensionCommand.settingsKey(of: command.manifest): ItemSettings(disabled: true)]
    #expect(
      !Search.results(for: "search links", apps: [], quicklinks: [], extensions: [command])
        .isEmpty)
    #expect(
      !Search.results(
        for: "search links", apps: [], quicklinks: [], items: items, extensions: [command]
      ).contains { $0.id == command.settingsKey })
    // Its ⌘K configures it, and turns it off.
    let row = try #require(
      Search.results(for: "search links", apps: [], quicklinks: [], extensions: [command])
        .first { $0.id == command.settingsKey })
    #expect(row.actions.contains { $0.action == .configureMenu(command.settingsKey) })
  }

  @Test func runStaysInsideTheExtensionsFolder() throws {
    let command = try links()
    #expect(command.executable?.url.path == extensions.path + "/links/bin/links")
    let escaping = ExtensionCommand(
      folder: command.folder, manifest: command.manifest,
      command: .init(name: "x", title: "X", mode: "list", run: "../../etc/thing --flag"))
    #expect(escaping.executable == nil)
    let withArguments = ExtensionCommand(
      folder: command.folder, manifest: command.manifest,
      command: .init(name: "x", title: "X", mode: "list", run: "bin/links search  all"))
    #expect(withArguments.executable?.arguments == ["search", "all"])
  }

  @Test func theRequestCarriesPreferencesAtTheirDefaults() throws {
    let request = try links().request(query: "gi", home: "/Users/me")
    #expect(
      String(decoding: request, as: UTF8.self)
        == #"{"apiVersion":1,"arguments":{},"command":"search","preferences":{"file":"/Users/me/.config/ripcord/links.md"},"query":"gi"}"#
    )
  }

  @Test func aRequestSaysLinesOnlyWhenItsAnswersAreReadAsTheyCome() throws {
    #expect(
      String(decoding: try shelf().request(query: "", lines: true), as: UTF8.self)
        == #"{"apiVersion":1,"arguments":{},"command":"books","lines":true,"preferences":{},"query":""}"#
    )
    // Left out otherwise, not false: what an older Ripcord, which waits for the exit, sends.
    let plain = [
      try links().request(query: ""),
      try shelf().request(query: "", action: "delete"),
      try shelf().request(query: "", arguments: ["title": "Dune"], action: "submit"),
    ]
    for request in plain {
      let sent = try #require(try JSONSerialization.jsonObject(with: request) as? [String: Any])
      #expect(sent["lines"] == nil)
    }
  }

  @Test func aListsHeadingForNoRowsIsReadAndOneOfAnotherTypeLeftOut() throws {
    func list(_ json: String) throws -> ExtensionList {
      try JSONDecoder().decode(ExtensionList.self, from: Data(json.utf8))
    }
    #expect(try list(#"{"sections": [], "emptyTitle": "Empty"}"#).emptyTitle == "Empty")
    #expect(try list(#"{"sections": [], "empty": "None"}"#).emptyTitle == nil)
    // It doesn't cost the list it's in.
    let wrong = try list(#"{"sections": [], "empty": "None", "emptyTitle": 3}"#)
    #expect(wrong.emptyTitle == nil && wrong.empty == "None")
  }

  @Test func aRunActionsAnswerInLinesCarriesItsListsWords() throws {
    // Clean Keyboard's countdown, and its last line.
    let counting = try ExtensionRunner.actionAnswer(
      Data(
        #"{"empty":"Press ⌃U at any time to unlock the keyboard.","emptyTitle":"Cleaning keyboard for 14 seconds…","sections":[]}"#
          .utf8)
    ).get()
    #expect(counting.list?.emptyTitle == "Cleaning keyboard for 14 seconds…")
    #expect(counting.list?.empty == "Press ⌃U at any time to unlock the keyboard.")
    #expect(counting.list?.sections.isEmpty == true && !counting.asksForList)
    let done = try ExtensionRunner.actionAnswer(
      Data(
        #"{"hud":"Keyboard unlocked","placeholder":"Lock keyboard for…","sections":[{"title":"Durations","items":[{"id":"15","title":"15 seconds"}]}]}"#
          .utf8)
    ).get()
    #expect(done.hud == "Keyboard unlocked" && done.list?.placeholder == "Lock keyboard for…")
    #expect(done.list?.sections[0].items.map(\.title) == ["15 seconds"] && !done.asksForList)
  }

  @Test func sectionsKeepTheirOrderAndFilterByTitleSubtitleAndKeywords() throws {
    let list = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        #"""
        {"sections": [
          {"title": "Work", "items": [
            {"id": "gh", "title": "GitHub", "subtitle": "github.com", "keywords": ["code"],
             "tags": ["dev"],
             "actions": [
               {"title": "Open in Browser", "type": "open", "target": "https://github.com"},
               {"title": "Copy URL", "type": "copy", "text": "https://github.com"},
               {"title": "Later", "type": "push"}]},
            {"id": "none", "title": "Nothing to do", "actions": [{"title": "X", "type": "run"}]}]},
          {"items": [
            {"id": "home", "title": "Home", "icon": {"dot": "green"}, "actions": [
              {"title": "Open", "type": "open", "target": "~/Documents"},
              {"title": "Open in TextEdit", "type": "open", "target": "~/Documents",
               "app": "/System/Applications/TextEdit.app"}]}]}
        ]}
        """#.utf8))
    let command = try links()
    let all = Search.extensionSections(for: "", list: list, command: command)
    // A row with no action Ripcord runs yet is left out; an untitled section takes the
    // extension's title.
    #expect(all.map(\.title) == ["Work", "Links"])
    #expect(all.flatMap(\.results).map(\.title) == ["GitHub", "Home"])
    let github = all[0].results[0]
    #expect(github.action == .open(URL(string: "https://github.com")!))
    #expect(github.actions.map(\.title) == ["Open in Browser", "Copy URL", "Configure Command…"])
    #expect(github.actions.map(\.shortcut) == ["↵", "⌘↵", "⇧⌘,"])
    #expect(github.tags == ["dev"])
    // A row's own dot, in a color Ripcord has; none asked, none.
    #expect(github.dot == nil)
    #expect(all[1].results[0].dot == "green")
    #expect(github.thumbnail == command.icon)
    let documents = URL(fileURLWithPath: NSHomeDirectory() + "/Documents")
    #expect(all[1].results[0].action == .open(documents))
    // An app named: opened in it.
    #expect(
      all[1].results[0].actions.dropLast().last?.action
        == .openWith(documents, app: URL(fileURLWithPath: "/System/Applications/TextEdit.app")))
    #expect(
      Search.extensionSections(for: "code", list: list, command: command).flatMap(\.results)
        .map(\.title) == ["GitHub"])
    #expect(
      Search.extensionSections(for: "gthb", list: list, command: command).flatMap(\.results)
        .map(\.title) == ["GitHub"])
    #expect(Search.extensionSections(for: "zzz", list: list, command: command).isEmpty)
  }

  private func shelf() throws -> ExtensionCommand {
    try #require(ExtensionCommand.scan(extensions).first { $0.manifest.name == "shelf" })
  }

  @Test func aRunActionsRequestCarriesItsNameAndData() throws {
    let data = try JSONDecoder().decode(
      JSONValue.self,
      from: Data(
        #"{"id": "gh", "n": 9007199254740993, "big": 18446744073709551615, "half": 1.5, "on": true, "none": null, "list": [1, "a", {"deep": false}]}"#
          .utf8))
    #expect(
      data
        == .object([
          "id": .string("gh"), "n": .integer(9_007_199_254_740_993),
          "big": .unsigned(.max), "half": .number(1.5),
          "on": .bool(true), "none": .null,
          "list": .array([.integer(1), .string("a"), .object(["deep": .bool(false)])]),
        ]))
    let request = try shelf().request(query: "", action: "delete", data: data)
    // One line, its keys sorted, the data's too.
    #expect(
      String(decoding: request, as: UTF8.self)
        == #"{"action":"delete","apiVersion":1,"arguments":{},"command":"books","data":{"big":18446744073709551615,"half":1.5,"id":"gh","list":[1,"a",{"deep":false}],"n":9007199254740993,"none":null,"on":true},"preferences":{},"query":""}"#
    )
    // Without an action, what it always was.
    #expect(
      String(decoding: try shelf().request(query: ""), as: UTF8.self)
        == #"{"apiVersion":1,"arguments":{},"command":"books","preferences":{},"query":""}"#)
  }

  @Test func aRunActionIsARowsActionRedWhenDestructive() throws {
    let command = try shelf()
    let list = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        #"""
        {"sections": [{"items": [{"id": "gh", "title": "GitHub", "actions": [
          {"title": "Refresh", "type": "run", "action": "refresh"},
          {"title": "Delete Bookmark", "type": "run", "action": "delete", "data": {"id": "gh"},
           "style": "destructive", "confirm": "Delete GitHub?", "shortcut": "ctrl+x"},
          {"title": "Nameless", "type": "run"}]}]}]}
        """#.utf8))
    let delete = try #require(list.sections[0].items[0].actions?[1])
    #expect(delete.action == "delete")
    #expect(delete.data == .object(["id": .string("gh")]))
    #expect(delete.style == "destructive")
    #expect(delete.confirm == "Delete GitHub?")
    let row = try #require(
      Search.extensionSections(for: "", list: list, command: command).first?.results.first)
    // Return's when it's first; one without a name is left out.
    #expect(row.actions.dropLast().map(\.title) == ["Refresh", "Delete Bookmark"])
    #expect(row.actions.dropLast().map(\.shortcut) == ["↵", "⌃X"])
    #expect(row.actions.dropLast().map(\.isDestructive) == [false, true])
    #expect(row.actions[1].action == .extensionRun(command.settingsKey, delete))
  }

  @Test func aRunActionAnswersAListALineOrNothing() throws {
    let command = try shelf()
    func act(_ action: String, _ data: JSONValue? = nil) -> Result<
      ExtensionRunner.ActionAnswer, ExtensionRunner.Failure
    > {
      ExtensionRunner.act(command, action: action, data: data, path: "/usr/bin:/bin", timeout: 10)
    }
    // Its own list, without the row it deleted, and a line.
    let deleted = try act("delete", .object(["id": .string("a")])).get()
    #expect(deleted.hud == "Deleted a")
    #expect(deleted.list?.sections[0].items.map(\.id) == ["b"])
    // Only a line, or nothing: the list is asked for again.
    let pong = try act("ping").get()
    #expect(pong.hud == "Pong")
    #expect(pong.list?.sections[0].items.map(\.id) == ["a", "b"])
    let nothing = try act("other").get()
    #expect(nothing.hud == nil)
    #expect(nothing.list?.sections[0].items.map(\.id) == ["a", "b"])
    #expect(throws: ExtensionRunner.Failure.failed(4, "no such book")) { try act("fail").get() }
  }

  @Test func aFormCommandIsScannedAndAnswersItsForm() throws {
    let add = try #require(
      ExtensionCommand.scan(extensions).first { $0.settingsKey == "extension:shelf/add" })
    #expect(add.command.mode == "form")
    let form = try ExtensionRunner.form(add, path: "/usr/bin:/bin", timeout: 10).get()
    #expect(form.title == "Add Book")
    #expect(form.submit == "Save Book")
    #expect(form.data == .object(["id": .string("new")]))
    #expect(form.fields.map(\.type) == ["text", "textarea", "separator", "dropdown", "checkbox"])
    #expect(form.values == ["title": "", "notes": "", "shelf": "unread", "lent": "false"])
    // A list command's answer holds no form.
    #expect(throws: ExtensionRunner.Failure.badAnswer) {
      try ExtensionRunner.form(try shelf(), path: "/usr/bin:/bin", timeout: 10).get()
    }
  }

  @Test func aFormReadsItsFieldsLeavingOutWhatItCantDraw() throws {
    let form = try JSONDecoder().decode(
      ExtensionForm.self,
      from: Data(
        #"""
        {"fields": [
          {"name": "title", "type": "text", "title": "Title", "placeholder": "Optional", "value": "GitHub"},
          {"name": "notes", "type": "textarea", "title": "Description"},
          {"name": "group", "type": "dropdown", "title": "Group", "value": "Gone",
           "options": [{"title": "No group", "value": ""}, {"title": "Docs", "value": "Docs"}]},
          {"name": "kind", "type": "dropdown", "value": "b",
           "options": [{"title": "A", "value": "a"}, {"title": "B", "value": "b"}]},
          {"name": "pin", "type": "checkbox", "title": "Pinned", "label": "Keep at the top", "value": "true"},
          {"name": "seen", "type": "checkbox", "value": "yes"},
          {"type": "separator"},
          {"name": "when", "type": "date"},
          {"type": "text"},
          {"name": 7, "type": "text"},
          "text"]}
        """#.utf8))
    #expect(form.title == nil)
    #expect(form.submit == nil)
    #expect(form.data == nil)
    // Another type, one without a name and one that doesn't read are left out.
    #expect(
      form.fields.map(\.name) == ["title", "notes", "group", "kind", "pin", "seen", nil])
    #expect(form.fields[0].placeholder == "Optional")
    #expect(form.fields[2].options?.map(\.title) == ["No group", "Docs"])
    #expect(form.fields[4].label == "Keep at the top")
    #expect(form.fields[6].type == "separator")
    // A dropdown holds one of its choices, and a checkbox true or false.
    #expect(
      form.values == [
        "title": "GitHub", "notes": "", "group": "", "kind": "b", "pin": "true", "seen": "false",
      ])
    // Nothing to fill in is no form.
    for fields in [#"[]"#, #"[{"type": "separator"}]"#, #"[{"name": "when", "type": "date"}]"#] {
      #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(ExtensionForm.self, from: Data(#"{"fields": \#(fields)}"#.utf8))
      }
    }
  }

  @Test func aSubmitsRequestCarriesTheFieldsAndTheFormsData() throws {
    let request = try shelf().request(
      query: "", arguments: ["title": "Dune", "lent": "false"], action: "submit",
      data: .object(["line": .integer(12)]))
    #expect(
      String(decoding: request, as: UTF8.self)
        == #"{"action":"submit","apiVersion":1,"arguments":{"lent":"false","title":"Dune"},"command":"books","data":{"line":12},"preferences":{},"query":""}"#
    )
  }

  @Test func aSubmitAnswersErrorsAListALineOrNothing() throws {
    func answer(_ output: String) -> Result<ExtensionRunner.SubmitAnswer, ExtensionRunner.Failure> {
      ExtensionRunner.submitAnswer(Data(output.utf8))
    }
    #expect(
      try answer(#"{"errors": {"url": "Enter a URL."}, "hud": "No"}"#).get()
        == .errors(["url": "Enter a URL."]))
    #expect(
      try answer(#"{"hud": "Saved", "sections": [{"items": []}]}"#).get()
        == .list(ExtensionList(sections: [.init(items: [])]), hud: "Saved"))
    #expect(try answer(#"{"hud": "Saved"}"#).get() == .done(hud: "Saved"))
    // No errors is none, and nothing at all is done.
    #expect(try answer(#"{"errors": {}}"#).get() == .done(hud: nil))
    #expect(try answer("\n").get() == .done(hud: nil))
    #expect(throws: ExtensionRunner.Failure.badAnswer) { try answer("saved").get() }
  }

  @Test func aFormIsSubmittedToItsCommand() throws {
    let command = try shelf()
    func submit(_ title: String) -> Result<ExtensionRunner.SubmitAnswer, ExtensionRunner.Failure> {
      ExtensionRunner.submit(
        command, values: ["title": title, "notes": ""], data: .object(["id": .string("a")]),
        path: "/usr/bin:/bin", timeout: 10)
    }
    #expect(try submit("").get() == .errors(["title": "Enter a title."]))
    #expect(try submit("Dune").get() == .done(hud: "Saved Dune as a"))
  }

  @Test func aRunActionMayAnswerAForm() throws {
    let answer = try ExtensionRunner.act(
      try shelf(), action: "edit", data: .object(["id": .string("b")]), path: "/usr/bin:/bin",
      timeout: 10
    ).get()
    let form = try #require(answer.form)
    #expect(form.title == "Edit Book")
    #expect(form.data == .object(["id": .string("b")]))
    #expect(form.values["title"] == "Book b")
    // The list isn't asked for: the open one stays under the form.
    #expect(answer.list == nil)
  }

  @Test func aListCommandAnswersFromItsFolder() throws {
    let command = try links()
    let list = try ExtensionRunner.list(command, query: "", path: "/usr/bin:/bin", timeout: 10)
      .get()
    #expect(list.sections[0].items.map(\.title) == ["Example"])
  }
}

@Suite struct ExtensionRunnerTests {
  @Test func aCommandMayAskForMoreTime() throws {
    func asking(_ seconds: Double?) -> TimeInterval {
      let manifest = ExtensionManifest(
        apiVersion: 1, name: "test", title: "Test",
        commands: [.init(name: "c", title: "C", mode: "run", run: "run", timeout: seconds)])
      return ExtensionCommand(
        folder: URL(fileURLWithPath: "/tmp"), manifest: manifest, command: manifest.commands[0]
      ).timeout
    }
    #expect(asking(nil) == 2)
    #expect(asking(10) == 10)
    #expect(asking(30) == 30)
    #expect(asking(900) == 600)
    #expect(asking(0) == 0.1)
    // The runner takes it when it's given none: one asking for half a second is stopped there.
    let (slow, cleanup) = try command("sleep 2")
    defer { cleanup() }
    let hurried = ExtensionManifest(
      apiVersion: 1, name: "test", title: "Test",
      commands: [.init(name: "c", title: "C", mode: "run", run: "run", timeout: 0.5)])
    let started = Date()
    #expect(throws: ExtensionRunner.Failure.timedOut) {
      try ExtensionRunner.run(
        ExtensionCommand(folder: slow.folder, manifest: hurried, command: hurried.commands[0]),
        arguments: [:], path: "/usr/bin:/bin"
      ).get()
    }
    #expect(Date().timeIntervalSince(started) < 1.5)
  }

  /// An extension whose one command runs `script` with sh.
  private func command(_ script: String) throws -> (ExtensionCommand, cleanup: () -> Void) {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "run")
    try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    let manifest = ExtensionManifest(
      apiVersion: 1, name: "test", title: "Test",
      commands: [.init(name: "c", title: "C", mode: "list", run: "run")])
    return (
      ExtensionCommand(folder: folder, manifest: manifest, command: manifest.commands[0]),
      { try? FileManager.default.removeItem(at: folder) }
    )
  }

  private func list(_ script: String, timeout: TimeInterval = 5) throws -> Result<
    ExtensionList, ExtensionRunner.Failure
  > {
    let (command, cleanup) = try command(script)
    defer { cleanup() }
    return ExtensionRunner.list(command, query: "", path: "/usr/bin:/bin", timeout: timeout)
  }

  @Test func readsTheRequestAndAnswers() throws {
    // The query comes back as the one row's title.
    let list = try list(
      #"q=$(sed -n 's/.*"query":"\([^"]*\)".*/\1/p'); printf '{"sections":[{"items":[{"id":"1","title":"%s"}]}]}' "[$q]""#
    ).get()
    #expect(list.sections[0].items[0].title == "[]")
  }

  @Test func givesUpAtTheDeadlineWhenAChildHoldsItsOutput() throws {
    // Not exec'd: sh waits on sleep, and sleep keeps stdout open after sh is stopped.
    let start = Date.now
    #expect(throws: ExtensionRunner.Failure.timedOut) { try list("sleep 5", timeout: 0.5).get() }
    #expect(Date.now.timeIntervalSince(start) < 2)
    // Done itself, a child left in the background holding stdout.
    #expect(throws: ExtensionRunner.Failure.timedOut) {
      try list(#"printf '{"sections":[]}'; sleep 5 &"#, timeout: 0.5).get()
    }
  }

  @Test func aCancelledRunStopsAtOnce() throws {
    // exec'd, so the signal reaches sleep itself and nothing is left running.
    let (command, cleanup) = try command("exec sleep 30")
    defer { cleanup() }
    func run(_ cancel: ExtensionRunner.Cancel) -> Result<
      ExtensionRunner.RunAnswer, ExtensionRunner.Failure
    > {
      ExtensionRunner.run(
        command, arguments: [:], path: "/usr/bin:/bin", timeout: 30, cancel: cancel)
    }
    let start = Date.now
    let cancel = ExtensionRunner.Cancel()
    Thread.detachNewThread {
      Thread.sleep(forTimeInterval: 0.3)
      cancel.cancel()
    }
    #expect(throws: ExtensionRunner.Failure.cancelled) { try run(cancel).get() }
    // Asked before it started, it's stopped as it starts.
    let early = ExtensionRunner.Cancel()
    early.cancel()
    #expect(throws: ExtensionRunner.Failure.cancelled) { try run(early).get() }
    // Well short of the 30 seconds it sleeps, with room for a slow machine's start.
    #expect(Date.now.timeIntervalSince(start) < 20)
  }

  @Test func whatsWrittenIsSplitIntoAnswersAtTheLinesThatEndOne() throws {
    var lines = ExtensionRunner.AnswerLines()
    func take(_ text: String) -> [String] {
      lines.take(Data(text.utf8)).map { String(decoding: $0, as: UTF8.self) }
    }
    // One to a line, and two that came together.
    #expect(take("{\"hud\": \"a\"}\n") == ["{\"hud\": \"a\"}\n"])
    #expect(take("{\"a\": 1}\n{\"b\": 2}\n") == ["{\"a\": 1}\n", "{\"b\": 2}\n"])
    // Printed over several lines, in pieces, a brace inside it ending a line: still one.
    #expect(take("{\n  \"sections\": [\n    {\"items\": [\n      {\"id\": \"1\",") == [])
    #expect(take(" \"title\": \"}\"}\n    ]}\n  ]") == [])
    #expect(
      take("\n}\n{\"hud\":")
        == [
          "{\n  \"sections\": [\n    {\"items\": [\n      {\"id\": \"1\", \"title\": \"}\"}\n    ]}\n  ]\n}\n"
        ])
    // What's left with no newline after it waits for the exit.
    #expect(take(" \"last\"}") == [])
    #expect(String(decoding: lines.rest, as: UTF8.self) == "{\"hud\": \"last\"}")
    // What isn't an object is never an answer, and what follows it gathers with it.
    var wrong = ExtensionRunner.AnswerLines()
    #expect(wrong.take(Data("hello\n[1]\n{\"a\": 1}\n".utf8)) == [])
  }

  /// What `script`'s list command answers, each as it comes, and how it ended.
  private func answers(
    _ script: String, timeout: TimeInterval = 5, cancel: ExtensionRunner.Cancel? = nil,
    onAnswer: (@Sendable () -> Void)? = nil
  ) throws -> (
    came: [(titles: [String], at: Date)], result: Result<ExtensionList, ExtensionRunner.Failure>
  ) {
    let (command, cleanup) = try command(script)
    defer { cleanup() }
    let came = OSAllocatedUnfairLock(initialState: [(titles: [String], at: Date)]())
    let result = ExtensionRunner.list(
      command, query: "", path: "/usr/bin:/bin", timeout: timeout, cancel: cancel
    ) { list in
      came.withLock { $0.append((list.sections.flatMap(\.items).map(\.title), .now)) }
      onAnswer?()
    }
    return (came.withLock { $0 }, result)
  }

  /// A list of one row, as a script prints it.
  private func row(_ title: String) -> String {
    #"{"sections":[{"items":[{"id":"1","title":"\#(title)"}]}]}"#
  }

  @Test func answersComeInOrderEachAsItsWritten() throws {
    // The last with no newline after it, as one that answers once often has none.
    let (came, result) = try answers(
      "echo '\(row("3"))'; sleep 0.5; echo '\(row("2"))'; sleep 0.5; printf '\(row("1"))'")
    #expect(came.map(\.titles) == [["3"], ["2"], ["1"]])
    // As written, not all at the exit: the first well before the last.
    #expect(try #require(came.last).at.timeIntervalSince(try #require(came.first).at) > 0.5)
    #expect(try result.get().sections[0].items[0].title == "1")
  }

  @Test func onlyAListReadAsItComesIsToldSo() throws {
    // The row says whether the request had `lines`.
    let script =
      #"grep -q '"lines":true' && t=lines || t=plain; printf '{"sections":[{"items":[{"id":"1","title":"%s"}]}]}' $t"#
    #expect(try answers(script).came.map(\.titles) == [["lines"]])
    #expect(try list(script).get().sections[0].items[0].title == "plain")
    // Nor is a row's action that isn't, or the list it asks for again.
    let (command, cleanup) = try command(script)
    defer { cleanup() }
    let acted = try ExtensionRunner.act(command, action: "x", path: "/usr/bin:/bin").get()
    #expect(acted.list?.sections[0].items[0].title == "plain")
  }

  @Test func oneThatAnswersOnceIsHandedThatAnswerAsItAlwaysRead() throws {
    #expect(try answers("printf '\(row("a"))'").came.map(\.titles) == [["a"]])
    // Printed over several lines.
    let printed = try answers(
      #"printf '{\n  "sections": [\n    {"items": [{"id": "1", "title": "a"}]}\n  ]\n}\n'"#)
    #expect(printed.came.map(\.titles) == [["a"]])
    #expect(try printed.result.get().sections.count == 1)
    // A long one with a brace ending a line in every row is read once, not at each of them,
    // which would take it past its time.
    let long = try answers(
      #"awk 'BEGIN { printf "{\"sections\":[{\"items\":[\n"; for (i = 0; i < 8000; i++) printf "%s{\"id\":\"%d\",\"title\":\"Row %d\",\"icon\":{\n\"dot\":\"red\"\n}\n}\n", (i ? "," : ""), i, i; printf "]}]}\n" }'"#
    )
    #expect(try long.result.get().sections[0].items.count == 8000 && long.came.count == 1)
    // What can't be read, at the exit or as the last of several, is said as it was.
    let wrong = try answers("echo hello")
    #expect(wrong.came.isEmpty && wrong.result == .failure(.badAnswer))
    let half = try answers(#"echo '\#(row("a"))'; printf '{"sections":'"#)
    #expect(half.came.map(\.titles) == [["a"]] && half.result == .failure(.badAnswer))
    #expect(try answers("exit 0").result == .failure(.badAnswer))
    // A failure after an answer is still one.
    let failed = try answers("echo '\(row("a"))'; echo gone >&2; exit 2")
    #expect(failed.came.map(\.titles) == [["a"]] && failed.result == .failure(.failed(2, "gone")))
  }

  @Test func theDeadlineCountsOnlyToTheFirstAnswer() throws {
    // It answers, runs on well past its 3 seconds, which a busy machine's start fits in, and
    // answers again.
    let (came, result) = try answers(
      "echo '\(row("first"))'; sleep 4; printf '\(row("last"))'", timeout: 3)
    #expect(came.map(\.titles) == [["first"], ["last"]])
    #expect(try result.get().sections[0].items[0].title == "last")
    // With no answer yet, it's given up on as ever.
    let start = Date.now
    let late = try answers("sleep 5; echo '\(row("late"))'", timeout: 0.5)
    #expect(late.came.isEmpty && late.result == .failure(.timedOut))
    // Nor does an object that isn't a list end it: nothing of it is on screen to stop it from.
    let wrong = try answers(#"echo '{"hud":"Locked"}'; exec sleep 5"#, timeout: 0.5)
    #expect(wrong.came.isEmpty && wrong.result == .failure(.timedOut))
    #expect(Date.now.timeIntervalSince(start) < 5)
  }

  @Test func oneStoppedAfterAnAnswerStopsAtOnce() throws {
    // exec'd, so the signal reaches sleep itself and nothing is left running. Stopped past the
    // 3 seconds it had to answer in, which a busy machine's start fits in.
    let cancel = ExtensionRunner.Cancel()
    let start = Date.now
    let (came, result) = try answers(
      "echo '\(row("locked"))'; exec sleep 30", timeout: 3, cancel: cancel
    ) {
      Thread.detachNewThread {
        Thread.sleep(forTimeInterval: 3.5)
        cancel.cancel()
      }
    }
    #expect(came.map(\.titles) == [["locked"]])
    #expect(result == .failure(.cancelled))
    #expect(cancel.isCancelled)
    // Well short of the 30 seconds it sleeps, with room for a slow machine's start.
    #expect(Date.now.timeIntervalSince(start) < 20)
  }

  @Test func aRunActionsAnswersComeAsWrittenAndLeaveTheListToItsCaller() throws {
    let (command, cleanup) = try command(
      #"echo '{"hud":"Locked","sections":[]}'; sleep 0.2; echo '{"hud":"Unlocked"}'"#)
    defer { cleanup() }
    let came = OSAllocatedUnfairLock(initialState: [ExtensionRunner.ActionAnswer]())
    let last = try ExtensionRunner.act(command, action: "lock", path: "/usr/bin:/bin") { answer in
      came.withLock { $0.append(answer) }
    }.get()
    #expect(came.withLock { $0.map(\.hud) } == ["Locked", "Unlocked"])
    #expect(came.withLock { $0.map(\.asksForList) } == [false, true])
    // The last is the result, as written: its list isn't asked for here.
    #expect(last.hud == "Unlocked" && last.list == nil)
    // One that wrote nothing answered nothing, once.
    let (silent, cleanupSilent) = try self.command("exit 0")
    defer { cleanupSilent() }
    let none = OSAllocatedUnfairLock(initialState: 0)
    let nothing = try ExtensionRunner.act(silent, action: "x", path: "/usr/bin:/bin") { _ in
      none.withLock { $0 += 1 }
    }.get()
    #expect(nothing.asksForList && none.withLock { $0 } == 1)
  }

  @Test func aRunCommandNamesAPictureInsideItsFolder() throws {
    func image(_ value: String, mode: String = "run") throws -> URL? {
      let manifest = try JSONDecoder().decode(
        ExtensionManifest.self,
        from: Data(
          """
          {"apiVersion": 1, "name": "t", "title": "T", "commands": [
            {"name": "c", "title": "C", "mode": "\(mode)", "run": "c", "image": \(value)}]}
          """.utf8))
      return ExtensionCommand(
        folder: URL(fileURLWithPath: "/tmp/t"), manifest: manifest, command: manifest.commands[0],
        icon: nil
      ).image
    }
    #expect(try image(#""wheel.png""#)?.path == "/tmp/t/wheel.png")
    #expect(try image(#""assets/wheel.png""#)?.path == "/tmp/t/assets/wheel.png")
    // Only a `run` command's; one of another type is left out, the command staying.
    #expect(try image(#""wheel.png""#, mode: "list") == nil)
    #expect(try image("3") == nil)
    for outside in ["/tmp/w.png", "../w.png", "a/../../w.png", "./w.png", "a//w.png", ""] {
      #expect(try image("\"\(outside)\"") == nil)
    }
  }

  @Test func aFailureSaysWhatItWroteLast() throws {
    #expect(throws: ExtensionRunner.Failure.failed(3, "no file there")) {
      try list("echo starting >&2; echo 'no file there' >&2; exit 3").get()
    }
    #expect(throws: ExtensionRunner.Failure.failed(1, nil)) { try list("exit 1").get() }
  }

  @Test func anAnswerThatIsntAListIsSaidSo() throws {
    #expect(throws: ExtensionRunner.Failure.badAnswer) { try list("echo hello").get() }
  }

  @Test func oneThatNeverReadsItsInputStillAnswers() throws {
    let list = try list(#"printf '{"sections":[]}'"#).get()
    #expect(list.sections.isEmpty)
  }

  @Test func aLongAnswerIsReadWhole() throws {
    // About 400 KB, many times a pipe's buffer.
    let list = try list(
      #"awk 'BEGIN { printf "{\"sections\":[{\"items\":["; for (i = 0; i < 8000; i++) printf "%s{\"id\":\"%d\",\"title\":\"Row %d with some padding to make it long\"}", (i ? "," : ""), i, i; printf "]}]}" }'"#
    ).get()
    #expect(list.sections[0].items.count == 8000)
  }

  @Test func aRunCommandAnswersNothingALineOrTextToPaste() throws {
    func run(_ script: String) throws -> Result<ExtensionRunner.RunAnswer, ExtensionRunner.Failure>
    {
      let (command, cleanup) = try command(script)
      defer { cleanup() }
      return ExtensionRunner.run(
        command, arguments: ["a": "1"], path: "/usr/bin:/bin", timeout: 10)
    }
    #expect(try run("cat > /dev/null").get() == .init())
    #expect(try run(#"printf '{"hud":"Done"}'"#).get() == .init(hud: "Done"))
    #expect(try run(#"printf '{"paste":"日本語\\nです"}'"#).get() == .init(paste: "日本語\nです"))
    // Its fields reach it.
    #expect(
      try run(#"a=$(sed -n 's/.*"a":"\([^"]*\)".*/\1/p'); printf '{"hud":"%s"}' "$a""#).get()
        == .init(hud: "1"))
    #expect(try run(#"printf '{"copy":"a"}'"#).get() == .init(copy: "a"))
    // Its line's color, as it gave it.
    #expect(
      try run(##"printf '{"hud":"Copied","color":"#ff8800"}'"##).get()
        == .init(hud: "Copied", color: "#ff8800"))
    #expect(throws: ExtensionRunner.Failure.badAnswer) { try run("echo hello").get() }
    #expect(throws: ExtensionRunner.Failure.failed(2, "no")) {
      try run("echo no >&2; exit 2").get()
    }
  }

  @Test func aRunActionsLineOutlivesAListThatCantBeReadAgain() throws {
    // The action answers; asked for its list after, the command fails.
    func act(_ answer: String) throws -> Result<
      ExtensionRunner.ActionAnswer, ExtensionRunner.Failure
    > {
      let (failing, cleanup) = try command(
        "if grep -q '\"action\"'; then echo '\(answer)'; else echo gone >&2; exit 3; fi")
      defer { cleanup() }
      return ExtensionRunner.act(failing, action: "go", path: "/usr/bin:/bin", timeout: 10)
    }
    #expect(try act(#"{"hud": "Done"}"#).get() == .init(hud: "Done", list: nil))
    // With no line of its own, why the list is as it was is what there is to say.
    #expect(throws: ExtensionRunner.Failure.failed(3, "gone")) { try act("{}").get() }
  }

  @Test func aRunActionAnswersTextToCopyAndItsLinesColor() throws {
    // Asked for its list, the command fails: text to copy closes the panel, so it
    // isn't asked.
    func act(_ answer: String) throws -> ExtensionRunner.ActionAnswer {
      let (failing, cleanup) = try command(
        "if grep -q '\"action\"'; then echo '\(answer)'; else echo gone >&2; exit 3; fi")
      defer { cleanup() }
      return try ExtensionRunner.act(failing, action: "go", path: "/usr/bin:/bin", timeout: 10)
        .get()
    }
    #expect(
      try act(##"{"copy": "#FF8800", "hud": "Copied #FF8800", "color": "#FF8800"}"##)
        == .init(hud: "Copied #FF8800", color: "#FF8800", list: nil, copy: "#FF8800"))
    // A form, a menu or a question it answers keeps its line's color.
    #expect(
      try act(
        ##"{"hud": "Pick one", "color": "#FF8800", "menu": {"actions": []}}"##
      ).color == "#FF8800")
    // One of another type is as one left out: the line still shows.
    #expect(try act(#"{"hud": "Done", "color": 5, "copy": 1}"#).hud == "Done")
  }

  @Test func aRunActionAsksForItsListWithTheQueryItsGiven() throws {
    // The action answers nothing; its list is one row, named by the query it was asked for.
    let (command, cleanup) = try command(
      #"""
      input=$(cat)
      case "$input" in
        *'"action"'*) echo '{"hud": "Done", "color": "#000000"}' ;;
        *) query=$(printf %s "$input" | sed -n 's/.*"query":"\([^"]*\)".*/\1/p')
           printf '{"sections":[{"items":[{"id":"%s","title":"T"}]}]}' "$query" ;;
      esac
      """#)
    defer { cleanup() }
    let answer = try ExtensionRunner.act(
      command, action: "go", query: "ora", path: "/usr/bin:/bin", timeout: 10
    ).get()
    #expect(answer.list?.sections[0].items.map(\.id) == ["ora"])
    #expect(answer.hud == "Done" && answer.color == "#000000")
  }

  @Test func aMissingExecutableCantRun() throws {
    let (command, cleanup) = try command("")
    defer { cleanup() }
    let missing = ExtensionCommand(
      folder: command.folder, manifest: command.manifest,
      command: .init(name: "c", title: "C", mode: "list", run: "nothing-here"))
    let result = ExtensionRunner.list(missing, query: "", path: "/usr/bin:/bin")
    guard case .failure(.cantRun) = result else {
      Issue.record("\(result)")
      return
    }
  }
}

@Suite struct ExtensionContractAdditionsTests {
  @Test func whatGitReposNeeds() throws {
    let manifest = try JSONDecoder().decode(
      ExtensionManifest.self,
      from: Data(
        #"""
        {"apiVersion": 1, "name": "x", "title": "X",
         "preferences": [{"name": "folders", "type": "folders", "default": "~/dev, /srv/code, /Users/me/src"},
                         {"name": "depth", "type": "number", "min": 1, "max": 6}],
         "commands": [
           {"name": "clone", "title": "Clone", "mode": "run", "run": "c", "timeout": 300,
            "running": "Cloning…", "arguments": [
              {"name": "url", "type": "text", "placeholder": "URL"},
              {"name": "into", "type": "dropdown", "placeholder": "Into", "optional": true,
               "preference": "folders"}]},
           {"name": "list", "title": "List", "mode": "list", "run": "c", "timeout": 300}]}
        """#.utf8))
    let folder = URL(fileURLWithPath: "/tmp/x")
    let clone = ExtensionCommand(
      folder: folder, manifest: manifest, command: manifest.commands[0], icon: nil)
    let list = ExtensionCommand(
      folder: folder, manifest: manifest, command: manifest.commands[1], icon: nil)
    // A dropdown lists a folders option's folders: at their default, then as they're set.
    #expect(
      clone.fields(home: "/Users/me")[1].data
        == [
          .init(title: "~/dev", value: "/Users/me/dev"),
          .init(title: "/srv/code", value: "/srv/code"),
          .init(title: "~/src", value: "/Users/me/src"),
        ])
    #expect(
      clone.fields(preferences: ["folders": " ~/a ,, "], home: "/Users/me")[1].data
        == [.init(title: "~/a", value: "/Users/me/a")])
    // Only a command with nothing waiting on it may run long.
    #expect(clone.timeout == 300)
    #expect(list.timeout == 10)
    #expect(clone.command.running == "Cloning…")
    #expect(manifest.preferences?[1].max == 6)

    // A row's right end is held, a pasted path in its ~ form; its title still matches loosely.
    let rows = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        #"""
        {"sections": [{"title": "", "items": [
          {"id": "1", "title": "ripcord", "accessory": "~/dev/oss/ripcord",
           "actions": [{"title": "Open", "type": "open", "target": "/Users/me/dev/oss/ripcord"}]},
          {"id": "2", "title": "notes", "accessory": "~/src/notes",
           "actions": [{"title": "Open", "type": "open", "target": "/Users/me/src/notes"}]}]}]}
        """#.utf8))
    func titles(_ query: String) -> [String] {
      Search.extensionSections(for: query, list: rows, command: list, home: "/Users/me")
        .flatMap(\.results).map(\.title)
    }
    #expect(titles("rpc") == ["ripcord"])
    #expect(titles("dev/oss") == ["ripcord"])
    #expect(titles("/Users/me/src") == ["notes"])
    #expect(titles("dvs") == [])
    let row = try #require(
      Search.extensionSections(for: "", list: rows, command: list).first?.results.first)
    // Return with ⌥ or ⇧ alone is a row's key, as Open With's five were.
    func keys(_ shortcut: String) -> String? {
      ExtensionList.Action(title: "A", type: "open", shortcut: shortcut).keys
    }
    #expect(
      ["opt+return", "shift+return", "ctrl+return", "opt+c"].map(keys) == ["⌥↵", "⇧↵", "⌃↵", nil])
    #expect(row.accessory == "~/dev/oss/ripcord")
    #expect(row.actions.last?.title == "Configure Command…")
  }

  @Test func aRunActionMayAnswerAQuestion() throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "ripcord-confirm-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
      at: root.appending(path: "q"), withIntermediateDirectories: true)
    try
      #"{"apiVersion": 1, "name": "q", "title": "Q", "commands": [{"name": "l", "title": "L", "mode": "list", "run": "run.sh"}]}"#
      .write(to: root.appending(path: "q/ripcord.json"), atomically: true, encoding: .utf8)
    let script = root.appending(path: "q/run.sh")
    try
      ("#!/bin/sh\n"
      + #"cat > /dev/null; printf '{"confirm":{"title":"Remove “a”?","message":"To the Trash.","action":{"title":"Remove","type":"run","action":"trash","style":"destructive"}}}'"#)
      .write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let command = try #require(ExtensionCommand.scan(root).first)
    let answer = try ExtensionRunner.act(command, action: "remove", path: "/usr/bin:/bin").get()
    #expect(answer.confirm?.title == "Remove “a”?")
    #expect(answer.confirm?.action.action == "trash")
    #expect(answer.list == nil)
  }

  @Test func aRunCommandNamesReturnAndASecondWayAndAnAppsCommandsHideWithoutIt() throws {
    let manifest = try JSONDecoder().decode(
      ExtensionManifest.self,
      from: Data(
        #"""
        {"apiVersion": 1, "name": "x", "title": "X", "app": "com.example.x",
         "preferences": [{"name": "l", "type": "dropdown", "data": [{"title": "A", "value": "a"}]}],
         "commands": [{"name": "c", "title": "C", "mode": "run", "run": "c", "action": "Paste It",
                       "alternate": "Copy It"}]}
        """#.utf8))
    #expect(manifest.preferences?.first?.data == [.init(title: "A", value: "a")])
    let folder = URL(fileURLWithPath: "/tmp/x")
    let command = ExtensionCommand(
      folder: folder, manifest: manifest, command: manifest.commands[0], icon: nil)
    #expect(command.ownMenu?.map(\.title) == ["Paste It", "Copy It", "Configure Command…"])
    #expect(command.ownMenu?[1].shortcut == "⌘↵")
    #expect(command.ownMenu?[1].action == .extensionAlternate("extension:x/c"))
    #expect(ExtensionCommand.listed([command], appURL: { _ in nil }).isEmpty)
    #expect(ExtensionCommand.listed([command], appURL: { _ in folder }) == [command])
  }

  private func links() throws -> ExtensionCommand {
    let extensions = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appending(path: "Fixtures/extensions")
    return try #require(ExtensionCommand.scan(extensions).first { $0.manifest.name == "links" })
  }

  @Test func anActionNamesItsIconItsLineAndAFileToReveal() throws {
    let list = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        #"""
        {"sections": [{"items": [{"id": "1", "title": "A", "actions": [
          {"title": "Open", "type": "open", "target": "https://a.example"},
          {"title": "Edit", "type": "run", "action": "edit", "icon": "pencil", "section": true},
          {"title": "Reveal", "type": "reveal", "target": "/tmp/a.md", "shortcut": "cmd+shift+o"},
          {"title": "Nowhere", "type": "reveal", "target": "a.md"}]}]}]}
        """#.utf8))
    let menu = try #require(
      Search.extensionSections(for: "", list: list, command: try links()).first?.results.first?
        .menu?.dropLast())
    #expect(menu.map(\.title) == ["Open", "Edit", "Reveal"])
    #expect(menu.map(\.symbol) == ["arrow.up.right.square", "pencil", "folder"])
    #expect(menu.map(\.startsSection) == [false, true, false])
    #expect(menu[2].action == .reveal(URL(fileURLWithPath: "/tmp/a.md")))
    #expect(menu[2].shortcut == "⇧⌘O")
  }

  @Test func aListMatchesByContainingWhatsTypedInItsOrder() throws {
    func titles(_ match: String, _ query: String) throws -> [String] {
      let list = try JSONDecoder().decode(
        ExtensionList.self,
        from: Data(
          """
          {\(match)"noMatch": "No link matches “{query}”.", "sections": [{"items": [
            {"id": "1", "title": "Garden hit", "actions": [{"title": "C", "type": "copy", "text": "a"}]},
            {"id": "2", "title": "git", "actions": [{"title": "C", "type": "copy", "text": "b"}]}]}]}
          """.utf8))
      #expect(list.noMatch == "No link matches “{query}”.")
      return Search.extensionSections(for: query, list: list, command: try links())
        .flatMap(\.results).map(\.title)
    }
    // Fuzzily, "git" is in both and the closer one leads; containing it, only one has it.
    #expect(try titles("", "git") == ["git", "Garden hit"])
    #expect(try titles(#""match": "contains","#, "git") == ["git"])
    #expect(try titles(#""match": "contains","#, "hit") == ["Garden hit"])
  }

  @Test func aRunActionCanAnswerAMenuAndASubmitAForm() throws {
    let submit = try ExtensionRunner.submitAnswer(
      Data(#"{"hud": "It changed.", "form": {"fields": [{"name": "t", "type": "text"}]}}"#.utf8)
    ).get()
    guard case .form(let form, let hud) = submit else {
      Issue.record("\(submit)")
      return
    }
    #expect(hud == "It changed." && form.fields.map(\.name) == ["t"])
    let menu = try JSONDecoder().decode(
      ExtensionMenu.self,
      from: Data(
        #"{"title": "Move", "actions": [{"title": "Work", "type": "run", "action": "to", "shortcut": "cmd+e"}, {"title": "Home", "type": "run", "action": "to"}]}"#
          .utf8))
    // A menu's actions have their own keys only: none is Return's or ⌘Return's by its place.
    #expect(
      Search.menu(for: menu.actions, command: try links()).map(\.shortcut) == ["⌘E", ""])
  }

  @Test func aRowsIconIsASwatchOfAColorOverADot() throws {
    func row(_ icon: String) throws -> SearchResult {
      let list = try JSONDecoder().decode(
        ExtensionList.self,
        from: Data(
          """
          {"sections": [{"items": [{"id": "1", "title": "Orange", "icon": \(icon),
            "actions": [{"title": "Copy", "type": "copy", "text": "a"}]}]}]}
          """.utf8))
      return try #require(
        Search.extensionSections(for: "", list: list, command: try links()).first?.results.first)
    }
    // Six hex digits, with or without the #, in capitals for the row.
    #expect(try row(##"{"color": "#ff8800"}"##).swatch == "#FF8800")
    #expect(try row(#"{"color": "FF8800"}"#).swatch == "#FF8800")
    // Anything else leaves the extension's icon.
    for color in ["#F80", "#GG8800", "#FF880011", "orange", "", "#", "ｆｆ8800", "ｆ123"] {
      #expect(try row(#"{"color": "\#(color)"}"#).swatch == nil)
    }
    // Beside a dot, the swatch is what's drawn; a color that doesn't read leaves the dot.
    let both = try row(##"{"color": "#FF8800", "dot": "blue"}"##)
    #expect(both.swatch == "#FF8800" && both.dot == "blue")
    let dot = try row(#"{"color": "orange", "dot": "blue"}"#)
    #expect(dot.swatch == nil && dot.dot == "blue")
    // A glyph by its name; one of another type is as one left out, and a color or a dot
    // beside it stays, being what's drawn.
    #expect(try row(#"{"name": "clock"}"#).symbol == "clock")
    #expect(try row(#"{"name": 3, "dot": "blue"}"#).symbol == nil)
    #expect(try row(#"{"name": 3, "dot": "blue"}"#).dot == "blue")
    let all = try row(##"{"name": "clock", "color": "#FF8800", "dot": "blue"}"##)
    #expect(all.swatch == "#FF8800" && all.dot == "blue" && all.symbol == "clock")
  }

  @Test func aRowAsksForItsPagesFaviconAndASectionSaysMoreAfterItsTitle() throws {
    let list = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        """
        {"sections": [
          {"title": "Work", "subtitle": "2 bookmarks", "items": [
            {"id": "1", "title": "Docs", "subtitle": "The manual", "accessory": "example.com",
             "icon": {"link": "https://example.com/docs?page=1"},
             "actions": [{"title": "Copy", "type": "copy", "text": "a"}]},
            {"id": "2", "title": "Odd", "icon": {"link": 3, "dot": "blue"},
             "actions": [{"title": "Copy", "type": "copy", "text": "b"}]}]},
          {"title": "Home", "subtitle": 7, "items": [
            {"id": "3", "title": "Plain",
             "actions": [{"title": "Copy", "type": "copy", "text": "c"}]}]}]}
        """.utf8))
    let sections = Search.extensionSections(for: "", list: list, command: try links())
    #expect(sections.map(\.subtitle) == ["2 bookmarks", ""])
    let rows = sections.flatMap(\.results)
    #expect(rows[0].favicon == URL(string: "https://example.com/docs?page=1"))
    // Its description and its right end's text both stay.
    #expect(rows[0].subtitle == "The manual" && rows[0].accessory == "example.com")
    // One of another type is as one left out, and the rest of the icon stays.
    #expect(rows[1].favicon == nil && rows[1].dot == "blue")
    #expect(rows[2].favicon == nil)
  }

  @Test func anActionPastesItsTextOrOpensAMenuOfActionsOneLevelDeep() throws {
    let list = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        #"""
        {"sections": [{"items": [{"id": "1", "title": "Orange", "actions": [
          {"title": "Copy", "type": "copy", "text": "a"},
          {"title": "Paste", "type": "paste", "text": "a"},
          {"title": "Textless", "type": "paste"},
          {"title": "Copy as…", "type": "menu", "shortcut": "cmd+shift+c", "actions": [
            {"title": "RGB", "type": "copy", "text": "rgb"},
            {"title": "Deeper", "type": "menu", "actions": [
              {"title": "X", "type": "copy", "text": "x"}]},
            {"title": "HSL", "type": "paste", "text": "hsl", "shortcut": "cmd+h"}]},
          {"title": "Only Deeper", "type": "menu", "actions": [
            {"title": "Deeper", "type": "menu", "actions": [
              {"title": "X", "type": "copy", "text": "x"}]}]},
          {"title": "Empty", "type": "menu", "actions": []},
          {"title": "None", "type": "menu"}]}]}]}
        """#.utf8))
    let menu = try #require(
      Search.extensionSections(for: "", list: list, command: try links()).first?.results.first?
        .menu?.dropLast())
    // A paste without text, and a menu with nothing in it to run, are left out.
    #expect(menu.map(\.title) == ["Copy", "Paste", "Copy as…"])
    #expect(menu.map(\.shortcut) == ["↵", "⌘↵", "⇧⌘C"])
    #expect(menu[1].action == .pasteText("a") && menu[1].symbol == "return")
    // The menu's own actions have their own keys only, and the menu inside it is left out.
    #expect(
      menu[2].action
        == .submenu(
          title: "Copy as…",
          items: [
            MenuAction(title: "RGB", symbol: "doc.on.doc", shortcut: "", action: .copy("rgb")),
            MenuAction(title: "HSL", symbol: "return", shortcut: "⌘H", action: .pasteText("hsl")),
          ]))
  }

  @Test func aLiveCommandsRowsAreShownAsAnsweredAndOnlyForWhatsTypedNow() throws {
    let manifest = try JSONDecoder().decode(
      ExtensionManifest.self,
      from: Data(
        #"""
        {"apiVersion": 1, "name": "x", "title": "X", "commands": [
          {"name": "live", "title": "L", "mode": "list", "run": "c", "live": true},
          {"name": "plain", "title": "P", "mode": "list", "run": "c"}]}
        """#.utf8))
    #expect(manifest.commands.map(\.live) == [true, nil])
    let commands = manifest.commands.map {
      ExtensionCommand(
        folder: URL(fileURLWithPath: "/tmp/x"), manifest: manifest, command: $0, icon: nil)
    }
    let (live, plain) = (commands[0], commands[1])
    let list = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        #"""
        {"sections": [{"items": [
          {"id": "1", "title": "Zebra", "actions": [{"title": "C", "type": "copy", "text": "a"}]},
          {"id": "2", "title": "Apple", "actions": [{"title": "C", "type": "copy", "text": "b"}]}]}]}
        """#.utf8))
    func titles(_ command: ExtensionCommand) -> [String] {
      Search.extensionSections(for: "apple", list: list, command: command).flatMap(\.results)
        .map(\.title)
    }
    // It searched by itself: every row, in its order, where Ripcord would keep the one match.
    #expect(titles(live) == ["Zebra", "Apple"])
    #expect(titles(plain) == ["Apple"])
    // Its list is asked for with what's typed, and an answer for what's typed no more is dropped.
    #expect(live.query(for: "ap") == "ap" && plain.query(for: "ap") == "")
    #expect(live.shows(answerFor: "ap", typed: "ap"))
    #expect(!live.shows(answerFor: "a", typed: "ap"))
    #expect(!live.shows(answerFor: "", typed: "ap"))
    #expect(plain.shows(answerFor: "", typed: "ap"))
  }

  @Test func aLaterKeyOfAnotherTypeIsAsOneLeftOut() throws {
    // Each would have cost the manifest, the list or the answer it's in.
    let manifest = try JSONDecoder().decode(
      ExtensionManifest.self,
      from: Data(
        #"""
        {"apiVersion": 1, "name": "x", "title": "X", "commands": [
          {"name": "c", "title": "C", "mode": "list", "run": "c", "live": "yes"}]}
        """#.utf8))
    #expect(manifest.commands[0].live == nil)
    let list = try JSONDecoder().decode(
      ExtensionList.self,
      from: Data(
        #"""
        {"sections": [{"items": [{"id": "1", "title": "A", "icon": {"color": 5, "dot": "red"},
          "actions": [
            {"title": "Copy", "type": "copy", "text": "a"},
            {"title": "More", "type": "menu", "actions": [{"type": "copy"}]},
            {"title": "Most", "type": "menu", "actions": "all"}]}]}]}
        """#.utf8))
    let row = try #require(
      Search.extensionSections(for: "", list: list, command: try links()).first?.results.first)
    #expect(row.swatch == nil && row.dot == "red")
    #expect(row.menu?.dropLast().map(\.title) == ["Copy"])
    #expect(
      try JSONDecoder().decode(
        ExtensionRunner.RunAnswer.self, from: Data(#"{"hud": "Done", "color": 16711680}"#.utf8))
        == .init(hud: "Done"))
  }

  @Test func aCheckboxPreferenceIsTrueOrFalseAndFalseWhenLeftAlone() throws {
    let manifest = try JSONDecoder().decode(
      ExtensionManifest.self,
      from: Data(
        #"""
        {"apiVersion": 1, "name": "x", "title": "X",
         "preferences": [
           {"name": "names", "type": "checkbox", "title": "Show Color Name",
            "description": "After the color copied.", "default": "true"},
           {"name": "sound", "type": "checkbox"}],
         "commands": [{"name": "c", "title": "C", "mode": "run", "run": "c"}]}
        """#.utf8))
    #expect(manifest.preferences?.map(\.type) == ["checkbox", "checkbox"])
    #expect(manifest.preferences?.first?.title == "Show Color Name")
    let command = ExtensionCommand(
      folder: URL(fileURLWithPath: "/tmp/x"), manifest: manifest, command: manifest.commands[0],
      icon: nil)
    func sent(_ set: [String: String]) -> String {
      String(decoding: command.request(query: "", preferences: set), as: UTF8.self)
    }
    // At its default, and false without one; as set in Settings once it is.
    #expect(sent([:]).contains(#""preferences":{"names":"true","sound":"false"}"#))
    #expect(
      sent(["names": "false", "sound": "true"])
        .contains(#""preferences":{"names":"false","sound":"true"}"#))
  }

  @Test func aFieldShowsForOneChoiceAndADraftIsNamedByItsFirstLine() throws {
    let form = try JSONDecoder().decode(
      ExtensionForm.self,
      from: Data(
        #"""
        {"fields": [{"name": "title", "type": "text"}, {"name": "url", "type": "text"},
          {"name": "group", "type": "dropdown", "options": [{"title": "None", "value": "0"}, {"title": "New…", "value": "new"}]},
          {"name": "newGroup", "type": "text", "when": {"group": "new"}}]}
        """#.utf8))
    let name = form.fields[3]
    #expect(!ExtensionForm.shows(name, with: ["group": "0"]))
    #expect(ExtensionForm.shows(name, with: ["group": "new"]))
    #expect(ExtensionForm.shows(form.fields[0], with: [:]))
    #expect(
      form.draftName(of: ["title": " ", "url": "https://a.example\nb"]) == "https://a.example")
    #expect(form.draftName(of: [:]) == "")
  }
}
