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

  @Test func scanListsListCommandsOnlyFromReadableManifests() throws {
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
        {"name": "b", "title": "B", "mode": "form", "run": "bin/b"}]}
      """)
    try write("a-broken", "{")
    try write(
      "c-newer",
      #"{"apiVersion": 2, "name": "newer", "title": "N", "commands": [{"name": "a", "title": "A", "mode": "list", "run": "a"}]}"#
    )
    let scanned = ExtensionCommand.scan(root)
    #expect(scanned.map(\.settingsKey) == ["extension:good/a"])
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
  @Test func bookmarksExtensionMatchesTheBuiltIn() throws {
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
    try Data(text.utf8).write(to: file)

    let builtIn = Search.bookmarkSections(for: "", file: BookmarkFile(text: text))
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
    let process = Process()
    process.executableURL = url
    process.arguments = arguments
    process.currentDirectoryURL = command.folder
    let input = Pipe()
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    try process.run()
    let request = String(decoding: command.request(query: ""), as: UTF8.self)
      .replacing(/"file":"[^"]*"/, with: #""file":"\#(file)""#)
    try input.fileHandleForWriting.write(contentsOf: Data(request.utf8))
    try input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    return data
  }
}
