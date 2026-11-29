import Foundation
import Testing

@testable import RipcordCore

@Suite struct SearchFilesTests {
  @Test func listsFilesFoundWithRaycastsActions() throws {
    let home = "/Users/me"
    let report = URL(fileURLWithPath: "/Users/me/Documents/report.pdf")
    let sections = Search.fileSections(
      for: "report",
      files: [report, URL(fileURLWithPath: "/Volumes/Disk/report.txt"), report], home: home)
    let rows = try #require(sections.first).results
    #expect(sections.first?.title == "Files")
    // Once each, in Spotlight's order, where each is shown from the home folder as ~.
    #expect(rows.map(\.title) == ["report.pdf", "report.txt"])
    #expect(rows.map(\.subtitle) == ["~/Documents", "/Volumes/Disk"])
    #expect(rows[0].action == .open(report))
    #expect(
      rows[0].actions.map(\.title) == [
        "Open", "Show in Finder", "Show Info in Finder", "Copy Name", "Copy Path",
      ])
    #expect(rows[0].actions[1].action == .reveal(report))
    #expect(rows[0].actions[4].action == .copy("/Users/me/Documents/report.pdf"))
    #expect(
      Search.fileSections(for: "", files: [report], home: home).first?.title == "Recent Files")
    #expect(Search.fileSections(for: "x", files: [], home: home).isEmpty)
  }

  @Test func takesANameAfterItsNameOrAlias() {
    let items = [BuiltinCommand.searchFiles.settingsKey: ItemSettings(alias: "f")]
    func typed(_ query: String) -> SearchResult? {
      Search.results(for: query, apps: [], quicklinks: [], items: items).first {
        $0.id == "search-files-for"
      }
    }
    #expect(typed("f report")?.action == .searchFiles("report"))
    #expect(typed("search files q3 plan")?.action == .searchFiles("q3 plan"))
    #expect(typed("f report")?.title == "Search Files for “report”")
    // Nothing after the alias, or another word that starts with it: no row.
    #expect(typed("f") == nil)
    #expect(typed("finder") == nil)
    // Turned off, it takes nothing.
    let off = [BuiltinCommand.searchFiles.settingsKey: ItemSettings(alias: "f", disabled: true)]
    #expect(
      !Search.results(for: "f report", apps: [], quicklinks: [], items: off).contains {
        $0.id == "search-files-for"
      })
  }
}
