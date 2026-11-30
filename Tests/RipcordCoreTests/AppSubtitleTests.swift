import Foundation
import Testing

@testable import RipcordCore

/// What an app's row shows beside its name: its path when another app shares the name, as
/// Raycast's, or the folder of its own it's kept in under Applications.
@Suite struct AppSubtitleTests {
  static func app(_ path: String, _ name: String) -> AppEntry {
    AppEntry(url: URL(fileURLWithPath: path), names: [name], bundleID: path)
  }

  let siri = app("/System/Applications/Siri.app", "Siri")
  let siriAI = app("/System/Applications/Siri AI.app", "siri")
  let floatype = app("/Applications/floatype/Settings.app", "Settings")
  let safari = app("/Applications/Safari.app", "Safari")

  func subtitles(_ query: String, _ apps: [AppEntry]) -> [String: String] {
    Dictionary(
      Search.results(for: query, apps: apps, quicklinks: [])
        .filter { $0.kind == .application }.map { ($0.id, $0.subtitle) },
      uniquingKeysWith: { first, _ in first })
  }

  @Test func showsThePathOfAppsThatShareAName() {
    // Case aside, they read the same.
    #expect(
      subtitles("siri", [siri, siriAI, safari]) == [
        siri.url.path: "/System/Applications/Siri.app",
        siriAI.url.path: "/System/Applications/Siri AI.app",
      ])
    let home = NSHomeDirectory()
    let mine = Self.app(home + "/Applications/Siri.app", "Siri")
    #expect(subtitles("siri", [siri, mine])[mine.url.path] == "~/Applications/Siri.app")
  }

  @Test func namesTheTopFolderAndSkipsOneNamedLikeTheApp() {
    let cloud = Self.app(
      "/Applications/Utilities/Adobe Creative Cloud/ACC/Creative Cloud.app", "Creative Cloud")
    #expect(subtitles("creative", [cloud])[cloud.url.path] == "Adobe Creative Cloud")
    let photoshop = Self.app(
      "/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app", "Adobe Photoshop 2026")
    #expect(subtitles("photoshop", [photoshop])[photoshop.url.path] == "")
  }

  @Test func showsTheFolderAnAppIsKeptIn() {
    #expect(subtitles("settings", [floatype])[floatype.url.path] == "floatype")
    let home = NSHomeDirectory()
    let tool = Self.app(home + "/Applications/Maker/Tool.app", "Tool")
    #expect(subtitles("tool", [tool])[tool.url.path] == "Maker")
    // The path wins: a second Settings is what the row must be told apart from.
    let macOS = Self.app("/System/Applications/Settings.app", "Settings")
    #expect(
      subtitles("settings", [floatype, macOS])[floatype.url.path]
        == "/Applications/floatype/Settings.app")
  }

  @Test(arguments: [
    "/Applications/Safari.app", "/Applications/Utilities/Terminal.app",
    "/System/Applications/Utilities/Terminal.app", "/Users/me/Downloads/Tool.app",
    // Safari runs from here, and its path holds /System/Applications/ too.
    "/System/Cryptexes/App/System/Applications/Safari.app",
    // A running Simulator, inside Xcode's bundle.
    "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app",
  ])
  func leavesAnOrdinaryAppWithout(path: String) {
    #expect(
      Search.subtitle(forAppAt: path, named: "Tool", shared: [], home: NSHomeDirectory()) == "")
  }

  @Test func findsAppsByNameAloneNotByWhatTheyShow() {
    let titles = Search.results(for: "settings", apps: [floatype], quicklinks: [])
      .filter { $0.kind == .application }.map(\.title)
    #expect(titles == ["Settings"])
    #expect(
      !Search.results(for: "floatype", apps: [floatype], quicklinks: []).contains {
        $0.kind == .application
      })
  }

  @Test func showsThemInTheEmptySearchAndTheRunningList() throws {
    let applications = try #require(
      Search.sections(for: "", apps: [siri, siriAI, floatype], quicklinks: [])
        .first { $0.title == "Applications" })
    #expect(
      Set(applications.results.map(\.subtitle)) == [
        "/System/Applications/Siri.app", "/System/Applications/Siri AI.app", "floatype",
      ])
    let running = Search.runningSections(
      for: "", running: [siri, siriAI, floatype], scanned: [])
    #expect(
      Set(running.first?.results.map(\.subtitle) ?? []) == Set(applications.results.map(\.subtitle))
    )
  }

  @Test func countsOnlyTheAppsListed() {
    // Off, the second Siri isn't listed for the first to be told apart from.
    let items = [siriAI.settingsKey: ItemSettings(disabled: true)]
    #expect(
      Search.results(for: "siri", apps: [siri, siriAI], quicklinks: [], items: items)
        .first { $0.kind == .application }?.subtitle == "")
  }
}
