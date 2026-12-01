import Foundation
import Testing

@testable import RipcordCore

@Suite struct ExtensionTests {
  /// The repository's extensions/ folder, as installed extensions sit in theirs.
  private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
  private var extensions: URL { repository.appending(path: "extensions") }

  private func bookmarks() throws -> ExtensionCommand {
    try #require(ExtensionCommand.scan(extensions).first { $0.manifest.name == "bookmarks" })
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
        {"name": "b", "title": "B", "mode": "form", "run": "bin/b"},
        {"name": "c", "title": "C", "mode": "run", "run": "bin/c"}]}
      """)
    try write("a-broken", "{")
    try write(
      "c-newer",
      #"{"apiVersion": 2, "name": "newer", "title": "N", "commands": [{"name": "a", "title": "A", "mode": "list", "run": "a"}]}"#
    )
    let scanned = ExtensionCommand.scan(root)
    #expect(scanned.map(\.settingsKey) == ["extension:good/a", "extension:good/c"])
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
    #expect(command.fields.map(\.placeholder) == ["Text", "How"])
    #expect(command.fields[1].data?.map(\.value) == ["loud", "soft"])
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
    let request = try bookmarks().request(
      query: "", preferences: ["file": "~/notes/links.md"], home: "/Users/me")
    #expect(
      String(decoding: request, as: UTF8.self).contains(#""file":"/Users/me/notes/links.md""#))
  }

  @Test func aDisabledExtensionHidesItsCommands() throws {
    let command = try bookmarks()
    let items = [ExtensionCommand.settingsKey(of: command.manifest): ItemSettings(disabled: true)]
    #expect(
      !Search.results(for: "search bookmarks", apps: [], quicklinks: [], extensions: [command])
        .isEmpty)
    #expect(
      !Search.results(
        for: "search bookmarks", apps: [], quicklinks: [], items: items, extensions: [command]
      ).contains { $0.id == command.settingsKey })
    // Its ⌘K configures it, and turns it off.
    let row = try #require(
      Search.results(for: "search bookmarks", apps: [], quicklinks: [], extensions: [command])
        .first { $0.id == command.settingsKey })
    #expect(row.actions.contains { $0.action == .configureMenu(command.settingsKey) })
  }

  @Test func runStaysInsideTheExtensionsFolder() throws {
    let command = try bookmarks()
    #expect(command.executable?.url.path == extensions.path + "/bookmarks/bin/bookmarks")
    let escaping = ExtensionCommand(
      folder: command.folder, manifest: command.manifest,
      command: .init(name: "x", title: "X", mode: "list", run: "../../etc/thing --flag"))
    #expect(escaping.executable == nil)
    let withArguments = ExtensionCommand(
      folder: command.folder, manifest: command.manifest,
      command: .init(name: "x", title: "X", mode: "list", run: "bin/bookmarks search  all"))
    #expect(withArguments.executable?.arguments == ["search", "all"])
  }

  @Test func theRequestCarriesPreferencesAtTheirDefaults() throws {
    let request = try bookmarks().request(query: "gi", home: "/Users/me")
    #expect(
      String(decoding: request, as: UTF8.self)
        == #"{"apiVersion":1,"arguments":{},"command":"search","preferences":{"file":"/Users/me/.config/ripcord/bookmarks.md"},"query":"gi"}"#
    )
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
            {"id": "home", "title": "Home", "actions": [
              {"title": "Open", "type": "open", "target": "~/Documents"}]}]}
        ]}
        """#.utf8))
    let command = try bookmarks()
    let all = Search.extensionSections(for: "", list: list, command: command)
    // A row with no action Ripcord runs yet is left out; an untitled section takes the
    // extension's title.
    #expect(all.map(\.title) == ["Work", "Bookmarks"])
    #expect(all.flatMap(\.results).map(\.title) == ["GitHub", "Home"])
    let github = all[0].results[0]
    #expect(github.action == .open(URL(string: "https://github.com")!))
    #expect(github.actions.map(\.title) == ["Open in Browser", "Copy URL"])
    #expect(github.actions.map(\.shortcut) == ["↵", "⌘↵"])
    #expect(github.tags == ["dev"])
    #expect(github.thumbnail == command.icon)
    #expect(
      all[1].results[0].action
        == .open(URL(fileURLWithPath: NSHomeDirectory() + "/Documents")))
    #expect(
      Search.extensionSections(for: "code", list: list, command: command).flatMap(\.results)
        .map(\.title) == ["GitHub"])
    #expect(
      Search.extensionSections(for: "gthb", list: list, command: command).flatMap(\.results)
        .map(\.title) == ["GitHub"])
    #expect(Search.extensionSections(for: "zzz", list: list, command: command).isEmpty)
  }

  /// The extension reads bookmarks.md as the built-in does: the same sections, rows, URLs and
  /// subtitles from a file with each case the built-in handles.
  @Test(arguments: [false, true])
  func bookmarksExtensionMatchesTheBuiltIn(windowsLines: Bool) throws {
    let text = """
      ---
      # front matter, not a heading
      ---
      - [Before Any Heading](https://first.example/path) - At the top

      # Work ##
      - [GitHub](https://github.com/meltin/ripcord)
      * [ ] [Task](https://tasks.example) - With a box
        - [x] [Done](https://done.example/a?b=c#d)
      - [Wiki](https://en.wikipedia.org/wiki/Swift_(programming_language)) - With "quotes" and \\ too
      - [Tip](https://tip.example "A link title")
      - [Mail](mailto:me@example.com)
      - [Port](https://user@port.example:8080/x)
      - not a bookmark
      ```
      - [In a Fence](https://fence.example)
      ```

      ## Work
      - [Second Work](https://second.example) -
      ~~~
      - [Tilde Fence](https://tilde.example)
      ~~~
      ### Empty

      #NotAHeading
      - [Under Second](https://under.example)
      - [No Scheme](example.com)
      - [](https://untitled.example)
      - [日本語](https://日本.example/パス) - 説明
      """
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "bookmarks.md")
    // As a file saved on Windows: CRLF endings and a byte order mark.
    let written = windowsLines ? "\u{FEFF}" + text.replacing("\n", with: "\r\n") : text
    try Data(written.utf8).write(to: file)

    let builtIn = Search.bookmarkSections(for: "", file: BookmarkFile(text: written))
    let command = try bookmarks()
    let list = try JSONDecoder().decode(
      ExtensionList.self, from: run(command, file: file.path))
    let extended = Search.extensionSections(for: "", list: list, command: command)

    #expect(extended.map(\.title) == builtIn.map(\.title))
    let rows = { (sections: [SearchSection]) in
      sections.flatMap(\.results).map { [$0.title, $0.subtitle, "\($0.action)"] }
    }
    #expect(rows(extended) == rows(builtIn))
    #expect(extended.flatMap(\.results).count == 11)
    // What's typed finds what the built-in finds, by title, URL or description; the fuzzy match
    // may find more.
    for query in ["git", "example", "wikipedia.org", "with a box", "日本", "tasks.ex"] {
      let found = Set(
        Search.extensionSections(for: query, list: list, command: command).flatMap(\.results)
          .map(\.title))
      let builtInFound = Set(
        Search.bookmarkSections(for: query, file: BookmarkFile(text: written)).flatMap(\.results)
          .map(\.title))
      #expect(!builtInFound.isEmpty)
      #expect(builtInFound.isSubset(of: found), "\(query)")
    }
    // Copy URL and Copy Title, as the built-in's ⌘K has them.
    let github = try #require(extended.flatMap(\.results).first { $0.title == "GitHub" })
    #expect(
      github.actions.map(\.action) == [
        .open(URL(string: "https://github.com/meltin/ripcord")!),
        .copy("https://github.com/meltin/ripcord"), .copy("GitHub"),
      ])
  }

  @Test func bookmarksExtensionAnswersAnEmptyListWithoutTheFile() throws {
    let list = try JSONDecoder().decode(
      ExtensionList.self, from: run(try bookmarks(), file: "/nonexistent/bookmarks.md"))
    #expect(list.sections.isEmpty)
  }

  private func run(_ command: ExtensionCommand, file: String) throws -> Data {
    let (url, arguments) = try #require(command.executable)
    let request = String(decoding: command.request(query: ""), as: UTF8.self)
      .replacing(/"file":"[^"]*"/, with: #""file":"\#(file)""#)
    return try ExtensionRunner.run(
      url, arguments: arguments, in: command.folder, input: Data(request.utf8),
      environment: ProcessInfo.processInfo.environment, timeout: 10
    ).get()
  }

  /// CleanShot X as an extension opens the URL the built-in opens, for every command and choice,
  /// and lists the same commands with the same fields.
  @Test func cleanShotExtensionMatchesTheBuiltIn() throws {
    let commands = ExtensionCommand.scan(extensions).filter { $0.manifest.name == "cleanshot" }
    #expect(commands.map(\.command.name) == CleanShotCommand.allCases.map(\.rawValue))
    #expect(commands.map(\.command.title) == CleanShotCommand.allCases.map(\.title))
    // A stand-in for open(1), first on PATH, that writes down the URL.
    let bin = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: bin) }
    let opened = bin.appending(path: "opened")
    try Data("#!/bin/sh\nprintf '%s' \"$1\" > '\(opened.path)'\n".utf8)
      .write(to: bin.appending(path: "open"))
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: bin.appending(path: "open").path)
    for (command, builtIn) in zip(commands, CleanShotCommand.allCases) {
      #expect(command.fields == builtIn.arguments ?? [], "\(builtIn)")
      for choice in [""] + (builtIn.arguments?.first?.data?.map(\.value) ?? []) {
        let (named, _) = command.arguments(from: [choice])
        try ExtensionRunner.run(
          command, arguments: named, path: bin.path + ":/usr/bin:/bin", timeout: 10
        ).get()
        #expect(
          (try? String(contentsOf: opened, encoding: .utf8))
            == builtIn.url(argument: choice)?
            .absoluteString, "\(builtIn) \(choice)")
      }
    }
  }
}

@Suite struct ExtensionRunnerTests {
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

  @Test func aRunCommandAnswersNothingOrALine() throws {
    func run(_ script: String) throws -> Result<String?, ExtensionRunner.Failure> {
      let (command, cleanup) = try command(script)
      defer { cleanup() }
      return ExtensionRunner.run(
        command, arguments: ["a": "1"], path: "/usr/bin:/bin", timeout: 10)
    }
    #expect(try run("cat > /dev/null").get() == nil)
    #expect(try run(#"printf '{"hud":"Done"}'"#).get() == "Done")
    // Its fields reach it.
    #expect(
      try run(#"a=$(sed -n 's/.*"a":"\([^"]*\)".*/\1/p'); printf '{"hud":"%s"}' "$a""#).get()
        == "1")
    #expect(throws: ExtensionRunner.Failure.badAnswer) { try run("echo hello").get() }
    #expect(throws: ExtensionRunner.Failure.failed(2, "no")) {
      try run("echo no >&2; exit 2").get()
    }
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
