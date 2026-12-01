import Foundation
import Testing

@testable import RipcordCore

@Suite struct ArcTests {
  let arc = AppEntry(
    url: URL(fileURLWithPath: "/Applications/Arc.app"), names: ["Arc"],
    bundleID: ArcBrowser.arc.bundleID)
  let cra = AppEntry(
    url: URL(fileURLWithPath: "/Applications/Cra.app"), names: ["Cra"],
    bundleID: ArcBrowser.cra.bundleID)

  @Test func listsItsCommandsOnlyWithArcInstalled() {
    #expect(
      Search.results(for: "incognito", apps: [arc], quicklinks: []).first?.action
        == .arc(.newIncognitoWindow))
    #expect(
      !Search.results(for: "incognito", apps: [], quicklinks: []).contains {
        $0.action == .arc(.newIncognitoWindow)
      })
    // Found by Arc's name too, below the app itself, as Raycast lists an extension's commands.
    let results = Search.results(for: "arc", apps: [arc], quicklinks: [])
    #expect(results.first?.title == "Arc")
    #expect(results.contains { $0.action == .arc(.newBlankWindow) })
  }

  @Test func takesAnAliasAndASettingsPage() throws {
    let items = [ArcCommand.newWindow.settingsKey(in: .arc): ItemSettings(alias: "bz")]
    let row = try #require(
      Search.results(for: "bz", apps: [arc], quicklinks: [], items: items).first)
    #expect(row.action == .arc(.newWindow))
    #expect(row.subtitle == "Arc")
    #expect(ArcCommand.newWindow.settingsKey(in: .arc) == "arc:new-window")
    let section = Search.catalog(apps: [], quicklinks: []).first { $0.title == "Arc" }
    #expect(section?.entries.count == ArcCommand.allCases.count)
  }

  @Test func craGetsTheSameCommandsUnderItsOwnKeys() throws {
    // Only with Cra installed, and kept apart from Arc's.
    let both = Search.results(for: "incognito", apps: [arc, cra], quicklinks: [])
    #expect(
      both.contains { $0.action == .arc(.newIncognitoWindow, in: .cra) && $0.subtitle == "Cra" })
    #expect(both.contains { $0.action == .arc(.newIncognitoWindow, in: .arc) })
    #expect(
      !Search.results(for: "incognito", apps: [arc], quicklinks: []).contains {
        $0.action == .arc(.newIncognitoWindow, in: .cra)
      })
    #expect(ArcCommand.searchHistory.settingsKey(in: .cra) == "cra:search-history")
    let items = [ArcCommand.newWindow.settingsKey(in: .cra): ItemSettings(alias: "cw")]
    let row = try #require(
      Search.results(for: "cw", apps: [arc, cra], quicklinks: [], items: items).first)
    #expect(row.action == .arc(.newWindow, in: .cra))
    #expect(ArcBrowser.command(forKey: "cra:new-window")! == (.newWindow, .cra))
    #expect(ArcBrowser.command(forKey: "arc:new-window")! == (.newWindow, .arc))
    #expect(ArcBrowser.command(forKey: "cra:nothing") == nil)
    let section = Search.catalog(apps: [], quicklinks: []).first { $0.title == "Cra" }
    #expect(section?.entries.count == ArcCommand.allCases.count)
    // Its scripts tell Cra, and its front tab fills Add Bookmark.
    let script = try #require(ArcCommand.newWindow.script(argument: "Work", in: .cra))
    #expect(script.contains(#"tell application id "dk.kildahl.cra""#))
    #expect(BrowserTab.script(forBundleID: ArcBrowser.cra.bundleID)?.contains("active tab") == true)
    // File › Blank Window: Arc's by its identifier, Cra's by its title.
    #expect(ArcBrowser.arc.isBlankWindowItem(identifier: "newBlankWindow", title: "Blank Window"))
    #expect(!ArcBrowser.arc.isBlankWindowItem(identifier: "menuAction:", title: "Blank Window"))
    #expect(ArcBrowser.cra.isBlankWindowItem(identifier: "menuAction:", title: "Blank Window"))
    #expect(!ArcBrowser.cra.isBlankWindowItem(identifier: "menuAction:", title: "New Window"))
  }

  @Test func opensAWindowInTheSpaceTyped() throws {
    let script = try #require(ArcCommand.newWindow.script(argument: " Work "))
    #expect(script.contains("make new window with properties {incognito:false}"))
    #expect(script.contains(#"tell space "Work" to focus"#))
    // A Space Arc doesn't have closes the window again and stops with noSuchSpace.
    #expect(script.contains("on error number -1728"))
    #expect(script.contains("error number \(ArcCommand.noSuchSpace)"))
    // Nothing typed: just the window.
    #expect(ArcCommand.newWindow.script(argument: "")?.contains("space") == false)
    // A quote typed can't end the string and run the rest as script.
    #expect(
      ArcCommand.newWindow.script(argument: #"a" & do shell script "x"#)?
        .contains(#"space "a\" & do shell script \"x" to focus"#) == true)
    #expect(ArcCommand.newBlankWindow.script(argument: "") == nil)
  }

  @Test func opensAPageOrSearchesWhatIsntOne() throws {
    let script = try #require(ArcCommand.newIncognitoWindow.script(argument: "example.com/a?b=1"))
    #expect(script.contains("{incognito:true}"))
    #expect(script.contains(#"{URL:"https://example.com/a?b=1"}"#))
    #expect(ArcCommand.page(for: "http://localhost:3000") == "http://localhost:3000")
    #expect(ArcCommand.page(for: "localhost:8080/x") == "https://localhost:8080/x")
    #expect(
      ArcCommand.page(for: "swift testing") == "https://www.google.com/search?q=swift%20testing")
    #expect(ArcCommand.page(for: "") == nil)
    #expect(ArcCommand.newWindow.arguments?.first?.placeholder == "Space")
    #expect(ArcCommand.newIncognitoWindow.arguments?.first?.placeholder == "URL")
  }
}
