import Foundation
import Testing

@testable import RipcordCore

@Suite struct ArcTests {
  let arc = AppEntry(
    url: URL(fileURLWithPath: "/Applications/Arc.app"), names: ["Arc"],
    bundleID: ArcCommand.bundleID)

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
    let items = [ArcCommand.newWindow.settingsKey: ItemSettings(alias: "bz")]
    let row = try #require(
      Search.results(for: "bz", apps: [arc], quicklinks: [], items: items).first)
    #expect(row.action == .arc(.newWindow))
    #expect(row.subtitle == "Arc")
    #expect(ArcCommand.newWindow.settingsKey == "arc:new-window")
    let section = Search.catalog(apps: [], quicklinks: []).first { $0.title == "Arc" }
    #expect(section?.entries.count == ArcCommand.allCases.count)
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
