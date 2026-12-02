import Foundation

/// Pick Date's settings: how a day is written, what Return does, and how days are joined.
public struct DatePickerSettings: Codable, Equatable, Sendable {
  public static let defaultFormat = "yyyy/MM/dd(E)"
  /// The patterns Settings offers by name; any other is a custom one.
  public static let presets = [
    "yyyy/MM/dd(E)", "yyyy/MM/dd", "yyyy-MM-dd", "M月d日(E)", "yyyy年M月d日",
  ]

  /// A DateFormatter pattern, as `yyyy/MM/dd(E)`.
  public var format: String
  public var primaryAction: ClipboardSettings.PrimaryAction
  /// Between the days picked with ⌘-click.
  public var separator: String
  /// Between a range's first and last day.
  public var rangeSeparator: String
  /// A space either side of `rangeSeparator`.
  public var spacesAroundRange: Bool

  public init(
    format: String = defaultFormat, primaryAction: ClipboardSettings.PrimaryAction = .paste,
    separator: String = ", ", rangeSeparator: String = "〜", spacesAroundRange: Bool = false
  ) {
    self.format = format
    self.primaryAction = primaryAction
    self.separator = separator
    self.rangeSeparator = rangeSeparator
    self.spacesAroundRange = spacesAroundRange
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let defaults = Self()
    self.init(
      format: try container.decodeIfPresent(String.self, forKey: .format) ?? defaults.format,
      primaryAction: (try? container.decodeIfPresent(
        ClipboardSettings.PrimaryAction.self, forKey: .primaryAction)) ?? defaults.primaryAction,
      separator: try container.decodeIfPresent(String.self, forKey: .separator)
        ?? defaults.separator,
      rangeSeparator: try container.decodeIfPresent(String.self, forKey: .rangeSeparator)
        ?? defaults.rangeSeparator,
      spacesAroundRange: try container.decodeIfPresent(Bool.self, forKey: .spacesAroundRange)
        ?? defaults.spacesAroundRange)
  }

  /// The Gregorian calendar in the Mac's time zone and week: yyyy is 2026 with the Japanese or
  /// Buddhist calendar picked in System Settings too.
  public static var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    calendar.locale = .current
    calendar.firstWeekday = Calendar.current.firstWeekday
    return calendar
  }

  /// `day` in the format; the default one while the pattern is left empty.
  public func text(of day: Date, calendar: Calendar = calendar, locale: Locale = .current)
    -> String
  {
    formatter(calendar: calendar, locale: locale).string(from: day)
  }

  /// What Pick Date pastes: the days earliest first, or a range's first and last day. An emptied
  /// separator writes its default, as an emptied format does.
  public func text(for selection: DateSelection, locale: Locale = .current) -> String {
    let formatter = formatter(calendar: selection.calendar, locale: locale)
    let defaults = Self()
    switch selection.picked {
    case .days(let days):
      return days.sorted().map(formatter.string(from:))
        .joined(separator: separator.isEmpty ? defaults.separator : separator)
    case .range(let start, let end):
      let mark = rangeSeparator.isEmpty ? defaults.rangeSeparator : rangeSeparator
      let between = spacesAroundRange ? " \(mark) " : mark
      return formatter.string(from: min(start, end)) + between
        + formatter.string(from: max(start, end))
    }
  }

  private func formatter(calendar: Calendar, locale: Locale) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.locale = locale
    formatter.dateFormat =
      format.trimmingCharacters(in: .whitespaces).isEmpty ? Self.defaultFormat : format
    return formatter
  }
}

/// The days picked on Pick Date's calendar, and the month it shows.
public struct DateSelection: Equatable, Sendable {
  public enum Picked: Equatable, Sendable {
    /// One day, or several ⌘-clicked; never empty.
    case days([Date])
    /// From the day it started at to the day ⇧-clicked, either way round.
    case range(Date, Date)
  }

  public let calendar: Calendar
  /// The day the arrows move from, and a ⇧-click's range starts at.
  public private(set) var cursor: Date
  public private(set) var picked: Picked
  /// The first of the month the calendar shows.
  public private(set) var month: Date
  /// After a Space: the arrows move the cursor alone, and Space adds or takes out its day.
  public private(set) var isMarking = false

  public init(day: Date = .now, calendar: Calendar = DatePickerSettings.calendar) {
    self.calendar = calendar
    let start = calendar.startOfDay(for: day)
    cursor = start
    picked = .days([start])
    month = calendar.dateInterval(of: .month, for: start)?.start ?? start
  }

  public func isPicked(_ day: Date) -> Bool {
    switch picked {
    case .days(let days): days.contains(day)
    case .range(let start, let end): min(start, end) <= day && day <= max(start, end)
    }
  }

  /// A click: that day alone. With ⌘ it's added or taken out; with ⇧ the range from the cursor
  /// to it.
  public mutating func click(_ day: Date, command: Bool = false, shift: Bool = false) {
    let day = calendar.startOfDay(for: day)
    if shift {
      // From the day itself to itself is that day alone, not a range of one.
      picked = day == cursor ? .days([day]) : .range(cursor, day)
      isMarking = false
    } else if command {
      var days = Set(pickedDays)
      // The last one stays: there'd be nothing to paste.
      if days.contains(day) {
        guard days.count > 1 else { return }
        days.remove(day)
        // A range goes on from a day still picked.
        if cursor == day, let last = days.max() { cursor = last }
      } else {
        days.insert(day)
        cursor = day
      }
      picked = .days(days.sorted())
    } else {
      picked = .days([day])
      cursor = day
      isMarking = false
    }
    show(day)
  }

  /// The arrows: that many days on, alone; from a range's far end, as a list's selection goes on
  /// from where ⇧ took it. While marking, the cursor alone.
  public mutating func move(by days: Int) {
    let from = if !isMarking, case .range(_, let end) = picked { end } else { cursor }
    guard let day = calendar.date(byAdding: .day, value: days, to: from) else { return }
    guard isMarking else { return click(day) }
    cursor = day
    show(day)
  }

  /// ⇧ and an arrow: the range from the cursor out to that many days past its far end.
  public mutating func extend(by days: Int) {
    let from = if case .range(_, let end) = picked { end } else { cursor }
    guard let day = calendar.date(byAdding: .day, value: days, to: from) else { return }
    click(day, shift: true)
  }

  /// Space: the first keeps what's picked and starts marking; the next add or take out the
  /// cursor's day, the last one staying, and the cursor stays put.
  public mutating func mark() {
    guard isMarking else {
      isMarking = true
      // The cursor goes on from where the arrows took a range, as ⇧ left it.
      if case .range(_, let end) = picked { cursor = end }
      return
    }
    var days = Set(pickedDays)
    if days.contains(cursor) {
      guard days.count > 1 else { return }
      days.remove(cursor)
    } else {
      days.insert(cursor)
    }
    picked = .days(days.sorted())
  }

  /// The header's arrows: the month before or after, leaving what's picked.
  public mutating func showMonth(by months: Int) {
    month = calendar.date(byAdding: .month, value: months, to: month) ?? month
  }

  /// Six weeks from the start of the one the month begins in, so the calendar keeps its height.
  public var grid: [Date] {
    let lead = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
    return (-lead..<(42 - lead)).compactMap {
      calendar.date(byAdding: .day, value: $0, to: month)
    }
  }

  private var pickedDays: [Date] {
    switch picked {
    case .days(let days): return days
    case .range(let start, let end):
      // shortcut: lists every day of the range; fine for months, slow for a range of decades.
      return stride(from: 0, through: daysBetween(min(start, end), max(start, end)), by: 1)
        .compactMap { calendar.date(byAdding: .day, value: $0, to: min(start, end)) }
    }
  }

  private func daysBetween(_ start: Date, _ end: Date) -> Int {
    calendar.dateComponents([.day], from: start, to: end).day ?? 0
  }

  private mutating func show(_ day: Date) {
    month = calendar.dateInterval(of: .month, for: day)?.start ?? month
  }
}

/// The days picked, as an extension's `calendar` command is asked with them: each `yyyy-MM-dd`
/// in the calendar's own time zone, never a moment, so a day is the same day wherever it's read.
public enum ExtensionDates: Encodable, Equatable, Sendable {
  /// Earliest first.
  case days([String])
  case range(from: String, to: String)

  private enum CodingKeys: String, CodingKey { case days, from, to }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .days(let days): try container.encode(days, forKey: .days)
    case .range(let from, let to):
      try container.encode(from, forKey: .from)
      try container.encode(to, forKey: .to)
    }
  }
}

extension DateSelection {
  /// What's picked, for an extension's command: a range's ends the earlier first.
  public var dates: ExtensionDates {
    // From the calendar's own parts: a formatter could write another zone's or era's day.
    let text: (Date) -> String = { day in
      let parts = calendar.dateComponents([.year, .month, .day], from: day)
      return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    switch picked {
    case .days(let days): return .days(days.sorted().map(text))
    case .range(let start, let end):
      return .range(from: text(min(start, end)), to: text(max(start, end)))
    }
  }
}

/// What an extension's calendar has asked its command and what came back, so Return acts on
/// the days as picked now: an answer for days picked before is never used.
public struct CalendarAsk: Equatable, Sendable {
  /// The days the command was last asked with, answered or not.
  public private(set) var asked: ExtensionDates?
  /// The days the answer kept is for.
  public private(set) var answered: ExtensionDates?
  /// The action to run once the days asked are answered, by its place among the answer's.
  public private(set) var waiting: Int?

  public init() {}

  /// Whether to ask for `picked`: not again for the days already asked, as the cursor alone
  /// moving leaves them. Days picked anew drop an action that waited for the ones before.
  public mutating func ask(_ picked: ExtensionDates) -> Bool {
    guard asked != picked else { return false }
    asked = picked
    waiting = nil
    return true
  }

  /// An answer came for `dates`: false when other days are asked by now, and it's dropped.
  public mutating func answer(for dates: ExtensionDates) -> Bool {
    guard dates == asked else { return false }
    answered = dates
    return true
  }

  /// An action asked for: true to run it now, the answer kept being for the days asked; else
  /// it waits for that answer.
  public mutating func act(_ index: Int) -> Bool {
    guard asked != nil, answered == asked else {
      waiting = index
      return false
    }
    waiting = nil
    return true
  }

  /// The calendar was left: nothing waits, and the same days are asked again when it's come
  /// back to, answered or not, as an option changed meanwhile changes what they come to.
  public mutating func stop() { self = CalendarAsk() }
}

extension Search {
  /// Pick Date's one row: what Return pastes or copies, with both on ⌘K.
  public static func datePickerSections(
    _ selection: DateSelection, settings: DatePickerSettings, locale: Locale = .current
  ) -> [SearchSection] {
    let text = settings.text(for: selection, locale: locale)
    let copyFirst = settings.primaryAction == .copy
    let paste = MenuAction(
      title: "Paste to App", symbol: "return", shortcut: copyFirst ? "⌘↵" : "↵",
      action: .pasteText(text))
    let copy = MenuAction(
      title: "Copy to Clipboard", symbol: "doc.on.doc", shortcut: copyFirst ? "↵" : "⌘↵",
      action: .copy(text))
    var row = SearchResult(
      id: "date", title: text, subtitle: "", keyword: nil, kind: .text,
      action: copyFirst ? copy.action : paste.action)
    row.menu = copyFirst ? [copy, paste] : [paste, copy]
    return [SearchSection(title: "Date", results: [row])]
  }
}
