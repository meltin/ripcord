import Foundation
import Testing

@testable import RipcordCore

@Suite struct CoffeeTests {
  @Test func readsTheTimeTypedAfterCaffeinate() {
    #expect(Coffee.duration(from: "1h 30m") == 5400)
    #expect(Coffee.duration(from: "1h30m") == 5400)
    #expect(Coffee.duration(from: "90m") == 5400)
    #expect(Coffee.duration(from: "1.5h") == 5400)
    #expect(Coffee.duration(from: "45s") == 45)
    #expect(Coffee.duration(from: "20") == 1200)
    #expect(Coffee.duration(from: " 2H ") == 7200)
  }

  @Test func refusesWhatIsNotATime() {
    for text in [
      "", "soon", "1h 30", "h", "0m", "-5", "1x", "inf", "1e20", "0x10", "200h",
      "99999999999999999999h",
    ] {
      #expect(Coffee.duration(from: text) == nil, "\(text)")
    }
  }

  @Test func showsTheTimeAsRaycastDoes() {
    #expect(Coffee.format(5400) == "1h 30m")
    #expect(Coffee.format(3600) == "1h")
    #expect(Coffee.format(90) == "1m 30s")
    #expect(Coffee.format(3630) == "1h 30s")
    #expect(Coffee.format(30) == "30s")
    // The menu bar's countdown drops the seconds from a minute up.
    #expect(Coffee.format(5340.5, seconds: false) == "1h 29m")
    #expect(Coffee.format(42, seconds: false) == "42s")
    #expect(Coffee.format(.infinity) == "168h")
  }

  @Test func aSessionComesBackUnlessItHasRunOut() throws {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let running: (String) -> Bool = { $0 == "com.apple.Safari" }
    #expect(CoffeeSession().resumes(at: now, isRunning: running))
    #expect(CoffeeSession(endsAt: now + 60).resumes(at: now, isRunning: running))
    #expect(!CoffeeSession(endsAt: now).resumes(at: now, isRunning: running))
    #expect(CoffeeSession(whileApp: "com.apple.Safari").resumes(at: now, isRunning: running))
    #expect(!CoffeeSession(whileApp: "com.apple.Music").resumes(at: now, isRunning: running))
    // As saved and read back.
    let session = CoffeeSession(endsAt: now + 60, whileApp: nil)
    let data = try JSONEncoder().encode(session)
    #expect(try JSONDecoder().decode(CoffeeSession.self, from: data) == session)
  }

  @Test func filesItsCommandsUnderCoffee() {
    #expect(
      Search.results(for: "decaffeinate", apps: [], quicklinks: []).first?.subtitle == "Coffee")
  }

  @Test func caffeinateWithATimeComesFirst() throws {
    let first = try #require(
      Search.results(for: "caffeinate 1h 30m", apps: [], quicklinks: []).first)
    #expect(first.title == "Caffeinate for 1h 30m")
    #expect(first.action == .caffeinate(5400))
    // By its alias too, and not without a time it can read.
    let items = [BuiltinCommand.caffeinate.settingsKey: ItemSettings(alias: "cof")]
    #expect(
      Search.results(for: "cof 20m", apps: [], quicklinks: [], items: items).first?.action
        == .caffeinate(1200))
    #expect(
      !Search.results(for: "caffeinate soon", apps: [], quicklinks: []).contains {
        $0.id == "caffeinate-for"
      })
    // Plain Caffeinate runs until Decaffeinate.
    #expect(
      Search.results(for: "caffeinate", apps: [], quicklinks: []).first?.action
        == .run(.caffeinate))
  }

  @Test func aSwitchedOffCaffeinateTakesNoTime() {
    let items = [BuiltinCommand.caffeinate.settingsKey: ItemSettings(disabled: true)]
    #expect(
      !Search.results(for: "caffeinate 1h", apps: [], quicklinks: [], items: items).contains {
        $0.id == "caffeinate-for"
      })
  }

  @Test func caffeinateForAddsItsFields() {
    #expect(Coffee.duration(hours: "1", minutes: "30", seconds: "") == 5400)
    #expect(Coffee.duration(hours: "", minutes: "", seconds: "45") == 45)
    #expect(Coffee.duration(hours: "", minutes: "", seconds: "") == nil)
    #expect(Coffee.duration(hours: "1.5", minutes: "", seconds: "") == nil)
    #expect(Coffee.duration(hours: "-1", minutes: "", seconds: "") == nil)
    #expect(Coffee.duration(hours: "999", minutes: "", seconds: "") == nil)
  }

  @Test func caffeinateUntilReadsATimeOfDay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    // 14:00 in Tokyo.
    let now = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 14)))
    #expect(Coffee.until("5pm", now: now, calendar: calendar) == 3.0 * 3600)
    #expect(Coffee.until("5:30 PM", now: now, calendar: calendar) == 3.5 * 3600)
    #expect(Coffee.until("17:30", now: now, calendar: calendar) == 3.5 * 3600)
    #expect(Coffee.until("12am", now: now, calendar: calendar) == 10.0 * 3600)
    // A bare hour is the next of its two: 9 at 14:00 is 21:00; with a leading 0, 9 tomorrow.
    #expect(Coffee.until("9", now: now, calendar: calendar) == 7.0 * 3600)
    #expect(Coffee.until("09", now: now, calendar: calendar) == 19.0 * 3600)
    #expect(Coffee.until("5", now: now, calendar: calendar) == 3.0 * 3600)
    for text in ["", "25:00", "5:75", "noon", "5 o'clock"] {
      #expect(Coffee.until(text, now: now, calendar: calendar) == nil, "\(text)")
    }
  }

  @Test func statusSaysWhatKeepsTheMacAwake() {
    #expect(Coffee.status(isActive: false, remaining: nil, whileApp: nil) == "Not caffeinated")
    #expect(
      Coffee.status(isActive: true, remaining: nil, whileApp: nil)
        == "Caffeinated until Decaffeinate")
    #expect(
      Coffee.status(isActive: true, remaining: 4000, whileApp: nil)
        == "Caffeinated for 1h 6m more")
    #expect(
      Coffee.status(isActive: true, remaining: nil, whileApp: "Xcode")
        == "Caffeinated while Xcode is running")
  }

  /// Raycast's Coffee defaults: display, system and disk on; AC power and launch off.
  @Test func coffeeSettingsDefaultAsRaycasts() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"hotkey":"cmd+space"}"#.utf8))
    #expect(config.coffee == CoffeeSettings())
    #expect(
      config.coffee.assertionTypes == [
        "PreventUserIdleDisplaySleep", "PreventUserIdleSystemSleep", "PreventDiskIdle",
      ])
    let some = try JSONDecoder().decode(
      CoffeeSettings.self, from: Data(#"{"preventDisplay":false,"preventSleepOnAC":true}"#.utf8))
    #expect(
      some.assertionTypes == [
        "PreventUserIdleSystemSleep", "PreventDiskIdle", "PreventSystemSleep",
      ])
    #expect(!some.startOnLaunch)
    let none = CoffeeSettings(preventDisplay: false, preventSystem: false, preventDisk: false)
    #expect(none.assertionTypes == ["PreventUserIdleSystemSleep"])
  }

  @Test func whileOnARowIsPinnedToTheRootSearch() throws {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let timed = try #require(
      Search.coffeeSection(
        CoffeeStatus(endsAt: now.addingTimeInterval(600), whileApp: nil), now: now)
    )
    #expect(timed.title == "Coffee")
    let row = try #require(timed.results.first)
    #expect(row.title == "Coffee Is On")
    #expect(row.subtitle == "10m left")
    #expect(row.action == .decaffeinate)
    #expect(row.actions.first?.title == "Decaffeinate")
    #expect(row.actions.first?.action == .decaffeinate)
    // Not an item: Return on it isn't counted for Suggestions.
    #expect(row.itemKey == nil)
    let waiting = Search.coffeeSection(CoffeeStatus(endsAt: nil, whileApp: "Slack"), now: now)
    #expect(waiting?.results.first?.subtitle == "While Slack is running")
    let open = Search.coffeeSection(CoffeeStatus(endsAt: nil, whileApp: nil), now: now)
    #expect(open?.results.first?.subtitle == "Until turned off")
    #expect(Search.coffeeSection(nil) == nil)
  }

  @Test func pinnedRowsGoAboveOrBelowFavoritesWithDraftsLeftAtTheTop() {
    let favorite = BuiltinCommand.searchSnippets.settingsKey
    let root = { (pinnedRows: PinnedRows) in
      Search.sections(
        for: "", apps: [], quicklinks: [], favorites: [favorite],
        drafts: SavedDrafts(snippet: Snippet(name: "Hi", text: "Hello")),
        lidAwake: LidAwakeStatus(endsAt: nil), coffee: CoffeeStatus(endsAt: nil, whileApp: nil),
        pinnedRows: pinnedRows
      ).map(\.title).prefix(3)
    }
    // One section for whatever is on, Lid Awake's row before Coffee's.
    #expect(root(.aboveFavorites) == ["Active", "Drafts", "Favorites"])
    #expect(root(.belowFavorites) == ["Drafts", "Favorites", "Active"])
    let both = Search.sections(
      for: "", apps: [], quicklinks: [], lidAwake: LidAwakeStatus(endsAt: nil),
      coffee: CoffeeStatus(endsAt: nil, whileApp: nil))
    #expect(both.first?.results.map(\.title) == ["Lid Awake Is On", "Coffee Is On"])
  }

  @Test func readsPinnedRowsAboveFavoritesUnlessSetBelow() throws {
    let read = { (json: String) in
      try JSONDecoder().decode(Config.self, from: Data(json.utf8)).pinnedRows
    }
    #expect(try read(#"{"hotkey": "ctrl+space", "quicklinks": []}"#) == .aboveFavorites)
    #expect(try read(#"{"pinnedRows": "sideways"}"#) == .aboveFavorites)
    #expect(try read(#"{"pinnedRows": "belowFavorites"}"#) == .belowFavorites)
  }
}
