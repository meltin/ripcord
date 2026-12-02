import Foundation
import Testing

@testable import RipcordCore

struct DatePickerTests {
  private static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
    calendar.firstWeekday = 1
    return calendar
  }()

  private func day(_ month: Int, _ day: Int) throws -> Date {
    try #require(Self.calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
  }

  @Test func movesTheDayPickedWithTheArrows() throws {
    var dates = DateSelection(day: try day(11, 28), calendar: Self.calendar)
    #expect(dates.dates == .days(["2026-11-28"]))
    // Arrows: a day, then a week; the month follows into December.
    dates.move(by: 1)
    dates.move(by: 7)
    #expect(dates.dates == .days(["2026-12-06"]))
    #expect(dates.month == (try day(12, 1)))
  }

  @Test func listsDaysCommandClickedEarliestFirst() throws {
    var dates = DateSelection(day: try day(11, 28), calendar: Self.calendar)
    dates.click(try day(11, 3), command: true)
    dates.click(try day(11, 10), command: true)
    #expect(dates.dates == .days(["2026-11-03", "2026-11-10", "2026-11-28"]))
    // Clicked again, a day comes out; the last one left stays.
    dates.click(try day(11, 10), command: true)
    dates.click(try day(11, 3), command: true)
    dates.click(try day(11, 28), command: true)
    #expect(dates.dates == .days(["2026-11-28"]))
    // A day taken out isn't where a range starts: it goes on from the latest day still picked.
    dates.click(try day(11, 20), command: true)
    dates.click(try day(11, 20), command: true)
    dates.click(try day(11, 26), shift: true)
    #expect(dates.dates == .range(from: "2026-11-26", to: "2026-11-28"))
  }

  @Test func picksAShiftClickedRangeEitherWayRound() throws {
    var dates = DateSelection(day: try day(11, 28), calendar: Self.calendar)
    dates.click(try day(11, 24), shift: true)
    #expect(dates.dates == .range(from: "2026-11-24", to: "2026-11-28"))
    #expect(dates.isPicked(try day(11, 26)))
    #expect(!dates.isPicked(try day(11, 29)))
    // ⌘-click after a range keeps its days and adds one.
    dates.click(try day(11, 30), command: true)
    #expect(
      dates.dates
        == .days([
          "2026-11-24", "2026-11-25", "2026-11-26", "2026-11-27", "2026-11-28", "2026-11-30",
        ]))
  }

  @Test func picksAShiftClickOnTheSameDayAsThatDay() throws {
    var dates = DateSelection(day: try day(11, 28), calendar: Self.calendar)
    dates.click(try day(11, 28), shift: true)
    #expect(dates.dates == .days(["2026-11-28"]))
  }

  @Test func stretchesARangeWithShiftArrows() throws {
    var dates = DateSelection(day: try day(11, 28), calendar: Self.calendar)
    dates.extend(by: 1)
    dates.extend(by: 7)
    // Out into December, which the calendar turns to.
    #expect(dates.dates == .range(from: "2026-11-28", to: "2026-12-06"))
    #expect(dates.month == (try day(12, 1)))
    // Back past where it started, and back onto it: that day alone.
    dates.extend(by: -14)
    #expect(dates.dates == .range(from: "2026-11-22", to: "2026-11-28"))
    dates.extend(by: 6)
    #expect(dates.dates == .days(["2026-11-28"]))
    // An arrow after a range goes on from its far end, alone.
    dates.extend(by: -2)
    dates.move(by: -1)
    #expect(dates.dates == .days(["2026-11-25"]))
  }

  @Test func marksDaysWithSpaceWhileTheArrowsMoveTheCursor() throws {
    var dates = DateSelection(day: try day(11, 28), calendar: Self.calendar)
    dates.extend(by: -1)
    // The first Space keeps the range; the arrows then leave what's picked.
    dates.mark()
    dates.move(by: -7)
    #expect(dates.dates == .range(from: "2026-11-27", to: "2026-11-28"))
    dates.mark()
    #expect(dates.dates == .days(["2026-11-20", "2026-11-27", "2026-11-28"]))
    // Taken out again, the cursor stays on it.
    dates.mark()
    #expect(dates.dates == .days(["2026-11-27", "2026-11-28"]))
    #expect(dates.cursor == (try day(11, 20)))
    // A click ends marking: the arrows pick a day alone again.
    dates.click(try day(11, 3))
    dates.move(by: 1)
    #expect(!dates.isMarking)
    #expect(dates.dates == .days(["2026-11-04"]))
  }

  @Test func countsInTheGregorianCalendarWhateverTheMacs() {
    #expect(DatePickerSettings.calendar.identifier == .gregorian)
  }

  @Test func showsSixWeeksFromTheWeekTheMonthStartsIn() throws {
    var dates = DateSelection(day: try day(11, 28), calendar: Self.calendar)
    // November 2026 starts on a Sunday, the week's first day here.
    #expect(dates.grid.count == 42)
    #expect(dates.grid.first == (try day(11, 1)))
    dates.showMonth(by: 1)
    #expect(dates.grid.first == (try day(11, 29)))
    // The header's arrows leave what's picked.
    #expect(dates.dates == .days(["2026-11-28"]))
  }

  private func request(_ dates: ExtensionDates?) -> String {
    let command = ExtensionManifest.Command(name: "d", title: "D", mode: "calendar", run: "bin/d")
    let manifest = ExtensionManifest(apiVersion: 1, name: "e", title: "E", commands: [command])
    return String(
      decoding: ExtensionCommand(
        folder: URL(fileURLWithPath: "/tmp/e"), manifest: manifest, command: command
      ).request(query: "", dates: dates), as: UTF8.self)
  }

  @Test func anExtensionIsAskedWithTheDaysPickedEarliestFirst() throws {
    var dates = DateSelection(day: try day(12, 5), calendar: Self.calendar)
    dates.click(try day(12, 3), command: true)
    #expect(dates.dates == .days(["2026-12-03", "2026-12-05"]))
    #expect(request(dates.dates).contains(#""dates":{"days":["2026-12-03","2026-12-05"]}"#))
    // Never `lines`, and no `dates` in any other request.
    #expect(!request(dates.dates).contains("lines"))
    #expect(!request(nil).contains("dates"))
  }

  @Test func anExtensionIsAskedWithARangesEndsTheEarlierFirst() throws {
    var dates = DateSelection(day: try day(12, 10), calendar: Self.calendar)
    dates.click(try day(12, 3), shift: true)
    #expect(dates.dates == .range(from: "2026-12-03", to: "2026-12-10"))
    #expect(request(dates.dates).contains(#""dates":{"from":"2026-12-03","to":"2026-12-10"}"#))
  }

  /// A day is its own in the calendar's zone, whatever the Mac's: the same moment is the 3rd
  /// on Kiritimati and still the 2nd in Pago Pago, a day apart.
  @Test func aDayPickedIsItsOwnWhateverTheZone() throws {
    let moment = try #require(
      Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 23)))
    for (zone, day) in [("Pacific/Kiritimati", "2026-12-03"), ("Pacific/Pago_Pago", "2026-12-02")] {
      var calendar = Calendar(identifier: .gregorian)
      calendar.timeZone = try #require(TimeZone(identifier: zone))
      #expect(DateSelection(day: moment, calendar: calendar).dates == .days([day]))
    }
  }

  @Test func anExtensionsCalendarActsOnlyOnTheAnswerForTheDaysPickedNow() {
    let (third, fourth) = (ExtensionDates.days(["2026-12-03"]), ExtensionDates.days(["2026-12-04"]))
    var ask = CalendarAsk()
    // Asked and not answered yet: Return waits, and acts once the answer is in. The cursor
    // alone moving asks nothing more.
    let first = [ask.ask(third), ask.act(0)]
    #expect(first == [true, false])
    #expect(ask.waiting == 0)
    let answered = [ask.answer(for: third), ask.act(0), ask.ask(third)]
    #expect(answered == [true, true, false])
    // Another day picked: the answer kept is the 3rd's, so ⌘↵ waits for the 4th's. The 3rd's
    // again, come late, is dropped and lets nothing act.
    let stale = [ask.ask(fourth), ask.act(1), ask.answer(for: third), ask.act(1)]
    #expect(stale == [true, false, false, false])
    let current = ask.answer(for: fourth)
    #expect(current)
    #expect(ask.waiting == 1)
    let acted = ask.act(1)
    #expect(acted)
    #expect(ask.waiting == nil)
    // Days picked again drop an action that waited for the ones before.
    let moved = [ask.ask(third), ask.act(0), ask.ask(fourth)]
    #expect(moved == [true, false, true])
    #expect(ask.waiting == nil)
    // Stopped, as hiding does: the same days are asked again, answered or not, and until that
    // answers nothing acts.
    let pending = ask.ask(third)
    ask.stop()
    let again = [ask.ask(third), ask.answer(for: third), ask.ask(third)]
    #expect(pending && again == [true, true, false])
    ask.stop()
    let left = [ask.act(0), ask.ask(third)]
    #expect(left == [false, true])
  }
}
