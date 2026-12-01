import Foundation
import Testing

@testable import RipcordCore

/// A clock that moves only when told, running what was scheduled in deadline order.
@MainActor
final class FakeClock {
  private(set) var now: TimeInterval = 0
  private var queue: [(at: TimeInterval, order: Int, work: @MainActor () -> Void)] = []
  private var scheduled = 0

  func schedule(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
    scheduled += 1
    // Never run at once, even at 0: the main queue runs it on a later turn too.
    queue.append((now + seconds, scheduled, work))
  }

  /// Runs everything due by `now + seconds`, in order; work scheduled meanwhile counts from the
  /// moment it was scheduled.
  func advance(by seconds: TimeInterval) {
    let end = now + seconds
    while let next = queue.filter({ $0.at <= end + 1e-9 }).min(by: {
      ($0.at, $0.order) < ($1.at, $1.order)
    }) {
      queue.removeAll { $0.order == next.order }
      now = max(now, next.at)
      next.work()
    }
    now = end
  }

  func advance(to time: TimeInterval) { advance(by: time - now) }

  var isIdle: Bool { queue.isEmpty }
}

/// A pasteboard holding one text, its change count going up on every write as NSPasteboard's.
@MainActor
final class FakePasteboard: SnippetPasteboard {
  struct Contents: Equatable {
    var text: String?
    var transient = false
    var concealed = false
  }

  private(set) var contents: Contents
  private(set) var changeCount = 0
  /// What `recordUnseenCopy` put in the history.
  private(set) var recorded: [String?] = []
  private(set) var restores = 0
  /// The change count the history last looked at.
  private var seen = 0
  var writeFails = false

  init(_ text: String? = "A", concealed: Bool = false) {
    contents = Contents(text: text, concealed: concealed)
  }

  /// The user copying in another app.
  func copy(_ text: String?, concealed: Bool = false) {
    changeCount += 1
    contents = Contents(text: text, concealed: concealed)
  }

  var text: String? { contents.text }
  var string: String? { contents.text }
  func isConcealed(in saved: Contents) -> Bool { saved.concealed }
  func snapshot() -> Contents { contents }
  func string(in saved: Contents) -> String? { saved.text }

  func writeTransient(_ text: String, concealed: Bool) -> Bool {
    // Cleared first, as NSPasteboard is, so a failed write still counts.
    changeCount += 1
    seen = changeCount
    guard !writeFails else {
      contents = Contents(text: nil)
      return false
    }
    contents = Contents(text: text, transient: true, concealed: concealed)
    return true
  }

  func restore(_ saved: Contents) {
    changeCount += 1
    seen = changeCount
    restores += 1
    contents = saved
  }

  func recordUnseenCopy() {
    guard changeCount != seen else { return }
    seen = changeCount
    recorded.append(contents.text)
  }
}

/// A paster on a fake pasteboard and clock, recording each ⌘V and beep.
@MainActor
final class PasteHarness {
  let clock = FakeClock()
  let board: FakePasteboard
  /// When each ⌘V was pressed, the ← count after it, and the text the app read.
  private(set) var presses: [(at: TimeInterval, left: Int, text: String?)] = []
  private(set) var beeps = 0
  var canPress = true

  init(_ board: FakePasteboard = FakePasteboard()) {
    self.board = board
  }

  lazy var paster = SnippetPaster(
    board: board, schedule: { [clock] in clock.schedule($0, $1) },
    press: { [unowned self] left in
      guard canPress else { return false }
      presses.append((clock.now, left, board.text))
      return true
    },
    fail: { [unowned self] in beeps += 1 })

  /// A keyword's paste, at `timing`'s pace.
  func paste(
    _ text: String, trailing: String = "", timing: SnippetExpansion.ResponseTime = .extended
  ) {
    paster.paste(
      text, trailing: trailing, after: timing.timing.beforePaste,
      restoringAfter: timing.timing.restoreAfter)
  }
}

@MainActor
struct SnippetPasteTests {
  typealias ResponseTime = SnippetExpansion.ResponseTime
  typealias InjectionDelay = SnippetExpansion.InjectionDelay

  // MARK: The settings' seconds

  @Test func injectionDelaysAreTheirDocumentedSeconds() {
    let seconds: [InjectionDelay: Double] = [
      .none: 0, .short: 0.1, .regular: 0.25, .long: 0.5, .extraLong: 1,
    ]
    for delay in InjectionDelay.allCases { #expect(delay.seconds == seconds[delay]) }
  }

  @Test func responseTimesAreTheirDocumentedSeconds() {
    let timings: [ResponseTime: (Double, Double)] = [
      .instant: (0, 0.25), .quick: (0, 0.35), .default: (0, 0.5), .delayed: (0.05, 1),
      .extended: (0.15, 2),
    ]
    for time in ResponseTime.allCases {
      let expected = timings[time]
      #expect(time.timing.beforePaste == expected?.0)
      #expect(time.timing.restoreAfter == expected?.1)
    }
  }

  @Test func injectionDelayCountsOnlyAsAKeywordIsTyped() {
    for delay in InjectionDelay.allCases {
      #expect(
        SnippetExpansion(mode: .immediately, injectionDelay: delay).expansionDelay
          == delay.seconds)
      #expect(
        SnippetExpansion(mode: .afterDelimiterKeeping, injectionDelay: delay).expansionDelay
          == 0)
      #expect(
        SnippetExpansion(mode: .afterDelimiterDiscarding, injectionDelay: delay).expansionDelay
          == 0)
    }
  }

  // MARK: One paste

  @Test func pastesAfterBeforePasteAndPutsBackRestoreAfterLaterForEveryResponseTime() {
    for time in ResponseTime.allCases {
      let (beforePaste, restoreAfter) = time.timing
      let harness = PasteHarness()
      harness.paste("snippet", timing: time)
      #expect(harness.board.contents == .init(text: "snippet", transient: true))
      #expect(harness.presses.isEmpty, "⌘V waits for the next turn even at 0 s")
      if beforePaste > 0 {
        harness.clock.advance(to: beforePaste - 0.001)
        #expect(harness.presses.isEmpty)
      }
      harness.clock.advance(to: beforePaste)
      #expect(harness.presses.map(\.at) == [beforePaste])
      #expect(harness.presses.map(\.text) == ["snippet"])
      // The wait for the app to read it starts at ⌘V, not at the write.
      harness.clock.advance(to: beforePaste + restoreAfter - 0.001)
      #expect(harness.board.text == "snippet")
      harness.clock.advance(to: beforePaste + restoreAfter)
      #expect(harness.board.contents == .init(text: "A"))
      #expect(harness.board.restores == 1 && harness.beeps == 0 && harness.clock.isIdle)
    }
  }

  @Test func theClipboardPlaceholderReadsWhatWasCopied() {
    let harness = PasteHarness()
    harness.paste("[{clipboard}]")
    #expect(harness.board.text == "[A]")
    harness.clock.advance(by: 3)
    #expect(harness.board.text == "A")
  }

  @Test func theClipboardPlaceholderIsEmptyWhenNoTextWasCopied() {
    let harness = PasteHarness(FakePasteboard(nil))
    harness.paste("[{clipboard}]")
    #expect(harness.board.text == "[]")
    harness.clock.advance(by: 3)
    #expect(harness.board.text == nil && harness.board.restores == 1)
  }

  @Test func aDelimiterKeptGoesAfterTheSnippetAndTheCaretBackToCursor() {
    let harness = PasteHarness()
    harness.paste("a{cursor}bc", trailing: " ")
    #expect(harness.board.text == "abc ")
    harness.paste("abc", trailing: " ")
    harness.clock.advance(by: 3)
    // Back past "bc" and the space; without {cursor} the caret stays after the delimiter.
    #expect(harness.presses.map(\.left) == [3, 0])
  }

  @Test func marksTheSnippetConcealedOnlyWhenItCarriesAPasswordManagersCopy() {
    let concealed = PasteHarness(FakePasteboard("secret", concealed: true))
    concealed.paste("{clipboard}")
    #expect(concealed.board.contents == .init(text: "secret", transient: true, concealed: true))
    let plain = PasteHarness(FakePasteboard("secret", concealed: true))
    plain.paste("hello")
    #expect(plain.board.contents == .init(text: "hello", transient: true))
    let notSecret = PasteHarness()
    notSecret.paste("{clipboard}")
    #expect(notSecret.board.contents == .init(text: "A", transient: true))
  }

  @Test func keepsACopyMadeWhileWaitingToPutBack() {
    let harness = PasteHarness()
    harness.paste("snippet")
    harness.clock.advance(to: 1)
    harness.board.copy("B")
    harness.clock.advance(to: 5)
    #expect(harness.board.text == "B" && harness.board.restores == 0)
    // Not saved for later either: the next paste takes B as what was copied.
    harness.paste("{clipboard}")
    #expect(harness.board.text == "B")
  }

  // MARK: Pastes in a row

  @Test func twoPastesInARowPutBackWhatWasCopiedBeforeTheFirst() {
    let harness = PasteHarness()
    harness.paste("one")
    harness.clock.advance(to: 1)
    harness.paste("two {clipboard}")
    // Not "one", the first snippet still on the pasteboard.
    #expect(harness.board.text == "two A")
    #expect(harness.board.recorded.isEmpty, "the first snippet isn't a copy to record")
    // The first paste's turn to put back passes without touching the second's text.
    harness.clock.advance(to: 2.15)
    #expect(harness.board.text == "two A" && harness.board.restores == 0)
    harness.clock.advance(to: 1 + 0.15 + 2)
    #expect(harness.board.contents == .init(text: "A") && harness.board.restores == 1)
    #expect(harness.presses.map(\.text) == ["one", "two A"])
  }

  /// #286: with Extended, copying B between two pastes lost B to the clipboard from before.
  @Test func aCopyBetweenTwoPastesIsKeptAndPutBack() {
    let harness = PasteHarness()
    harness.paste("one")
    harness.clock.advance(to: 1)
    harness.board.copy("B")
    harness.paste("two {clipboard}")
    #expect(harness.board.text == "two B")
    // Recorded before the write moves the history past it.
    #expect(harness.board.recorded == ["B"])
    harness.clock.advance(to: 2.15)
    #expect(harness.board.text == "two B")
    harness.clock.advance(to: 5)
    #expect(harness.board.contents == .init(text: "B") && harness.board.restores == 1)
  }

  @Test func aCopyBeforeTheThirdOfThreePastesIsWhatGoesBack() {
    let harness = PasteHarness()
    harness.paste("one")
    harness.clock.advance(to: 0.5)
    harness.paste("two {clipboard}")
    #expect(harness.board.text == "two A")
    harness.clock.advance(to: 1)
    harness.board.copy("B")
    harness.paste("three {clipboard}")
    #expect(harness.board.text == "three B" && harness.board.recorded == ["B"])
    harness.clock.advance(to: 10)
    #expect(harness.board.contents == .init(text: "B") && harness.board.restores == 1)
  }

  @Test func aCopyJustBeforeTheFirstPasteIsRecordedBeforeTheWrite() {
    let harness = PasteHarness()
    // Copied too recently for the history's half-second poll to have seen it.
    harness.board.copy("B")
    harness.paste("{clipboard}")
    #expect(harness.board.text == "B" && harness.board.recorded == ["B"])
    harness.clock.advance(to: 5)
    #expect(harness.board.contents == .init(text: "B"))
  }

  @Test func aCopyAfterThePutBackIsRecordedByTheNextPaste() {
    let harness = PasteHarness()
    harness.paste("one")
    harness.clock.advance(to: 3)
    #expect(harness.board.restores == 1)
    harness.board.copy("B")
    harness.paste("two")
    #expect(harness.board.recorded == ["B"])
    // Seen once, recorded once.
    harness.clock.advance(to: 4)
    harness.paste("three")
    #expect(harness.board.recorded == ["B"])
  }

  @Test func aPasteAfterThePutBackSavesAfresh() {
    let harness = PasteHarness()
    harness.paste("one")
    harness.clock.advance(to: 3)
    #expect(harness.board.text == "A")
    harness.board.copy("B")
    harness.paste("{clipboard}")
    #expect(harness.board.text == "B")
    harness.clock.advance(to: 6)
    #expect(harness.board.text == "B" && harness.board.restores == 2)
  }

  @Test func aPasteBeforeTheFirstsPressStillPutsBackWhatWasCopied() {
    let harness = PasteHarness()
    harness.paste("one")
    harness.paste("two {clipboard}")
    harness.clock.advance(to: 0.15)
    #expect(harness.presses.map(\.text) == ["two A", "two A"])
    harness.clock.advance(to: 10)
    #expect(harness.board.contents == .init(text: "A") && harness.board.restores == 1)
  }

  // MARK: Failures

  @Test func aPasteThatCantPressPutsBackAtOnceAndBeeps() {
    let harness = PasteHarness()
    harness.canPress = false
    harness.paste("{clipboard}!", timing: .delayed)
    harness.clock.advance(to: 0.05)
    #expect(harness.board.contents == .init(text: "A"))
    #expect(harness.beeps == 1 && harness.board.restores == 1 && harness.clock.isIdle)
    // Retried once Accessibility is granted: {clipboard} is still what was copied.
    harness.canPress = true
    harness.paste("{clipboard}!")
    #expect(harness.board.text == "A!")
  }

  @Test func aWriteThatFailsBeepsPastesNothingAndPutsBackWhatWasCopied() {
    let board = FakePasteboard()
    board.writeFails = true
    let harness = PasteHarness(board)
    harness.paste("snippet")
    // The failed write cleared the pasteboard; A is back at once, not left empty.
    #expect(board.contents == .init(text: "A") && board.restores == 1)
    harness.clock.advance(by: 5)
    #expect(harness.beeps == 1 && harness.presses.isEmpty && board.restores == 1)
  }

  @Test func aWriteThatFailsDuringAnEarlierPastesWaitPutsBackTheFirstCopy() {
    let board = FakePasteboard()
    let harness = PasteHarness(board)
    harness.paste("one")
    harness.clock.advance(to: 0.5)
    board.writeFails = true
    harness.paste("two")
    #expect(board.contents == .init(text: "A"))
    harness.clock.advance(to: 10)
    // The first paste's put-back sees the second one's and leaves A alone.
    #expect(board.contents == .init(text: "A") && board.restores == 1 && harness.beeps == 1)
  }

  @Test func aPasswordKeptForTheNextPasteStaysConcealed() {
    let harness = PasteHarness(FakePasteboard("secret", concealed: true))
    harness.paste("hello")
    #expect(harness.board.contents == .init(text: "hello", transient: true))
    harness.clock.advance(to: 0.5)
    harness.paste("{clipboard}")
    // Read from what was saved, not the first snippet on the pasteboard.
    #expect(harness.board.contents == .init(text: "secret", transient: true, concealed: true))
  }

  @Test func aKeptCopyWithNoTextFillsInNothingRatherThanTheEarlierSnippet() {
    let harness = PasteHarness(FakePasteboard(nil))
    harness.paste("Hello")
    harness.clock.advance(to: 0.5)
    harness.paste("[{clipboard}]")
    #expect(harness.board.text == "[]")
    harness.clock.advance(to: 10)
    #expect(harness.board.contents == .init(text: nil))
  }

  // MARK: Injection Delay

  @Test func delayedWorkRunsAtItsDelayAndOnce() {
    for delay in InjectionDelay.allCases where delay.seconds > 0 {
      let clock = FakeClock()
      let action = DelayedAction(schedule: clock.schedule)
      var runs: [TimeInterval] = []
      action.run(after: delay.seconds) { runs.append(clock.now) }
      clock.advance(to: delay.seconds - 0.001)
      #expect(runs.isEmpty)
      clock.advance(to: 5)
      #expect(runs == [delay.seconds])
    }
  }

  @Test func cancellingBeforeTheDelayCallsTheWorkOff() {
    let clock = FakeClock()
    let action = DelayedAction(schedule: clock.schedule)
    var ran = false
    action.run(after: 0.25) { ran = true }
    clock.advance(to: 0.2)
    action.cancel()
    clock.advance(to: 5)
    #expect(!ran)
  }

  @Test func newerWorkTakesTheWaitingOnesPlace() {
    let clock = FakeClock()
    let action = DelayedAction(schedule: clock.schedule)
    var runs: [String] = []
    action.run(after: 0.25) { runs.append("first") }
    clock.advance(to: 0.1)
    action.run(after: 0.25) { runs.append("second") }
    clock.advance(to: 5)
    #expect(runs == ["second"])
  }

  @Test func cancellingAfterTheWorkRanIsHarmless() {
    let clock = FakeClock()
    let action = DelayedAction(schedule: clock.schedule)
    var runs = 0
    action.run(after: 0.1) { runs += 1 }
    clock.advance(to: 1)
    action.cancel()
    action.run(after: 0.1) { runs += 1 }
    clock.advance(to: 2)
    #expect(runs == 2)
  }

  // MARK: Typed keywords

  /// A trigger on `clock`, recording each match it expands and when.
  @MainActor
  final class Typist {
    let clock: FakeClock
    let settings: SnippetExpansion
    var stillTyping = true
    private(set) var expanded: [(at: TimeInterval, match: KeywordMatcher.Match)] = []
    var onExpand: (KeywordMatcher.Match) -> Void = { _ in }

    init(_ settings: SnippetExpansion, clock: FakeClock = FakeClock()) {
      self.settings = settings
      self.clock = clock
    }

    lazy var trigger = KeywordTrigger(schedule: { [clock] in clock.schedule($0, $1) })

    /// `text` as one key's characters; `type` sends each character as a key of its own.
    func key(_ text: String) {
      trigger.type(
        text, keywords: [";addr", ";address"], settings: settings,
        isStillTyping: { [unowned self] in stillTyping },
        expand: { [unowned self] match in
          expanded.append((clock.now, match))
          onExpand(match)
        })
    }

    func type(_ text: String) {
      for character in text { key(String(character)) }
    }

    var matches: [KeywordMatcher.Match] { expanded.map(\.match) }
  }

  static let addr = KeywordMatcher.Match(keyword: ";addr", deleting: 5, trailing: "")

  @Test func expandsOnTheKeyWhenThereIsNoWait() {
    let cases: [(SnippetExpansion, String, KeywordMatcher.Match)] = [
      (SnippetExpansion(injectionDelay: .none), ";addr", Self.addr),
      (
        SnippetExpansion(mode: .afterDelimiterKeeping, injectionDelay: .extraLong), ";addr ",
        .init(keyword: ";addr", deleting: 6, trailing: " ")
      ),
      (
        SnippetExpansion(mode: .afterDelimiterDiscarding, injectionDelay: .extraLong), ";addr.",
        .init(keyword: ";addr", deleting: 6, trailing: "")
      ),
    ]
    for (settings, text, match) in cases {
      let typist = Typist(settings)
      typist.type(text)
      #expect(typist.matches == [match])
      #expect(typist.clock.isIdle)
    }
  }

  @Test func eachInjectionDelayExpandsOnceAtItsSeconds() {
    for delay in InjectionDelay.allCases where delay.seconds > 0 {
      let typist = Typist(SnippetExpansion(injectionDelay: delay))
      typist.type(";addr")
      #expect(typist.expanded.isEmpty)
      typist.clock.advance(to: delay.seconds - 0.001)
      #expect(typist.expanded.isEmpty)
      typist.clock.advance(to: delay.seconds)
      #expect(typist.matches == [Self.addr])
      #expect(typist.expanded.map(\.at) == [delay.seconds])
      typist.clock.advance(to: 5)
      #expect(typist.expanded.count == 1)
    }
  }

  @Test func aKeyTypedDuringTheWaitCallsItOff() {
    let typist = Typist(SnippetExpansion(injectionDelay: .long))
    typist.type(";addr")
    typist.clock.advance(to: 0.3)
    typist.type("x")
    typist.clock.advance(to: 5)
    #expect(typist.expanded.isEmpty)
  }

  @Test func typingOnIntoALongerKeywordExpandsThatOneAfterItsOwnWait() {
    let typist = Typist(SnippetExpansion(injectionDelay: .regular))
    typist.type(";addr")
    typist.clock.advance(to: 0.1)
    typist.type("ess")
    typist.clock.advance(to: 0.349)
    #expect(typist.expanded.isEmpty)
    typist.clock.advance(to: 5)
    #expect(typist.matches == [.init(keyword: ";address", deleting: 8, trailing: "")])
    #expect(typist.expanded.map(\.at) == [0.35])
  }

  @Test func aBackspaceDuringTheWaitCallsItOffAndKeepsTheRestTyped() {
    let typist = Typist(SnippetExpansion(injectionDelay: .regular))
    typist.type(";addr")
    typist.clock.advance(to: 0.1)
    typist.trigger.deleteBackward()
    typist.clock.advance(to: 1)
    #expect(typist.expanded.isEmpty)
    // ";add" is still there: retyping the r completes the keyword.
    typist.type("r")
    typist.clock.advance(to: 2)
    #expect(typist.matches == [Self.addr] && typist.expanded.map(\.at) == [1.25])
  }

  @Test func aResetDuringTheWaitForgetsWhatWasTyped() {
    let typist = Typist(SnippetExpansion(injectionDelay: .regular))
    typist.type(";addr")
    typist.clock.advance(to: 0.1)
    // A click, an app switch, an arrow key, a shortcut: the caret may be anywhere now.
    typist.trigger.reset()
    typist.clock.advance(to: 1)
    typist.type("ess")
    typist.clock.advance(to: 2)
    #expect(typist.expanded.isEmpty)
  }

  @Test func aMatchNoLongerWhereItWasTypedIsDroppedAndForgotten() {
    let typist = Typist(SnippetExpansion(injectionDelay: .regular))
    typist.stillTyping = false
    typist.type(";addr")
    typist.clock.advance(to: 1)
    #expect(typist.expanded.isEmpty)
    typist.stillTyping = true
    typist.type("ess")
    typist.clock.advance(to: 2)
    #expect(typist.expanded.isEmpty)
  }

  @Test func charactersAfterAMatchInTheSameKeyAreDropped() {
    let now = Typist(SnippetExpansion())
    now.key(";addr;addr")
    #expect(now.matches == [Self.addr])
    let later = Typist(SnippetExpansion(injectionDelay: .regular))
    later.key(";address")
    later.clock.advance(to: 1)
    // Stopped at ";addr", so the longer keyword in the same key isn't seen.
    #expect(later.matches == [Self.addr])
  }

  // MARK: A keyword, end to end

  /// A typist whose matches paste through `harness`, as LauncherController wires them.
  func typist(_ settings: SnippetExpansion, pastingThrough harness: PasteHarness) -> Typist {
    let typist = Typist(settings, clock: harness.clock)
    typist.onExpand = { match in
      harness.paste("— {clipboard}", trailing: match.trailing, timing: settings.responseTime)
    }
    return typist
  }

  @Test func aKeywordWaitsOutInjectionDelayThenPastesAndPutsBack() {
    let harness = PasteHarness()
    let typist = typist(
      SnippetExpansion(injectionDelay: .regular, responseTime: .extended), pastingThrough: harness)
    typist.type(";addr")
    harness.clock.advance(to: 0.249)
    #expect(harness.board.text == "A" && harness.board.changeCount == 0)
    harness.clock.advance(to: 0.25)
    #expect(harness.board.text == "— A")
    harness.clock.advance(to: 0.4)
    #expect(harness.presses.map(\.at) == [0.4])
    harness.clock.advance(to: 2.399)
    #expect(harness.board.text == "— A")
    harness.clock.advance(to: 2.4)
    #expect(harness.board.contents == .init(text: "A"))
  }

  @Test func aKeyTypedDuringInjectionDelayLeavesTheClipboardAlone() {
    let harness = PasteHarness()
    let typist = typist(SnippetExpansion(injectionDelay: .long), pastingThrough: harness)
    typist.type(";addr")
    harness.clock.advance(to: 0.3)
    typist.type(" ")
    harness.clock.advance(to: 5)
    #expect(harness.presses.isEmpty && harness.board.changeCount == 0)
    #expect(harness.board.contents == .init(text: "A"))
  }

  /// Issue 286 as reported: Extended, a keyword, a copy, the keyword again within 2 s.
  @Test func aCopyBetweenTwoTypedKeywordsIsKept() {
    let harness = PasteHarness()
    let typist = typist(SnippetExpansion(responseTime: .extended), pastingThrough: harness)
    typist.type(";addr")
    harness.clock.advance(to: 1)
    harness.board.copy("B")
    typist.type(" ;addr")
    #expect(harness.board.text == "— B" && harness.board.recorded == ["B"])
    harness.clock.advance(to: 5)
    #expect(harness.presses.map(\.text) == ["— A", "— B"])
    #expect(harness.board.contents == .init(text: "B"))
  }
}
