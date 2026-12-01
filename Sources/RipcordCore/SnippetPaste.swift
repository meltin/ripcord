import Foundation

/// Runs `work` on the main thread after `seconds`: the main queue in the app, a test's own clock
/// in tests.
public typealias Schedule = (_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) ->
  Void

/// The main queue's `asyncAfter`, which both waits below use outside tests.
public func scheduleOnMain(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
  DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(work) }
}

/// One piece of work waiting out a delay, as a typed keyword waits out Injection Delay; called
/// off when cancelled or when other work takes its place.
@MainActor
public final class DelayedAction {
  private let schedule: Schedule
  private var current = 0

  public init(schedule: @escaping Schedule = scheduleOnMain) {
    self.schedule = schedule
  }

  public func run(after seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
    current += 1
    let id = current
    schedule(seconds) { [self] in
      guard id == current else { return }
      work()
    }
  }

  public func cancel() {
    current += 1
  }
}

/// What a snippet's paste needs of the pasteboard: ClipboardMonitor's in the app, a fake in tests.
@MainActor
public protocol SnippetPasteboard: AnyObject {
  /// Everything copied, kept to put back after the paste.
  associatedtype Saved
  /// Goes up with every write, Ripcord's own included, as NSPasteboard's does.
  var changeCount: Int { get }
  /// The text copied now.
  var string: String? { get }
  func snapshot() -> Saved
  /// The text in what was saved, if any.
  func string(in saved: Saved) -> String?
  /// Whether what was saved is a password manager's copy.
  func isConcealed(in saved: Saved) -> Bool
  /// Writes `text` without recording it, marked as a paste that's undone right after.
  func writeTransient(_ text: String, concealed: Bool) -> Bool
  /// Puts back what was saved, again without recording it.
  func restore(_ saved: Saved)
  /// Records a copy made since the history last looked, before a write moves past it.
  func recordUnseenCopy()
}

/// Pastes a snippet through the pasteboard, then puts back what was copied once the app has
/// read it.
@MainActor
public final class SnippetPaster<Board: SnippetPasteboard> {
  private unowned let board: Board
  private let schedule: Schedule
  /// Presses ⌘V in the frontmost app, then ← `left` times; false when it can't.
  private let press: (_ left: Int) -> Bool
  /// A beep, when the snippet can't be pasted.
  private let fail: () -> Void

  /// What was copied before a snippet's paste, put back once the app has read it, and the
  /// change count of the paste's own write. Kept while another paste comes first, so the first
  /// snippet isn't taken for what was copied.
  private var pendingRestore: (saved: Board.Saved, written: Int)?
  private var restoreRequest = 0

  public init(
    board: Board, schedule: @escaping Schedule = scheduleOnMain,
    press: @escaping (_ left: Int) -> Bool, fail: @escaping () -> Void
  ) {
    self.board = board
    self.schedule = schedule
    self.press = press
    self.fail = fail
  }

  /// Pastes `text` into the frontmost app after `delay`, its placeholders filled; what was copied
  /// goes back `restoreDelay` after the paste. `trailing` follows it, as a delimiter kept after a
  /// keyword.
  public func paste(
    _ text: String, trailing: String = "", after delay: TimeInterval = 0,
    restoringAfter restoreDelay: TimeInterval = 0.5
  ) {
    let saved: Board.Saved
    let reused: Bool
    if let pendingRestore, pendingRestore.written == board.changeCount {
      saved = pendingRestore.saved
      reused = true
    } else {
      // A copy the history's poll hasn't seen yet, since the last paste (#286) or just before the
      // first: recorded before this write moves the history past it. It's kept and put back too.
      // shortcut: this runs the history's whole poll on the main thread before the paste, an
      // image's read and save included; record after the paste if that ever delays expansion.
      board.recordUnseenCopy()
      saved = board.snapshot()
      reused = false
    }
    // Read before writing, which replaces what {clipboard} stands for. A kept copy with no text
    // (an image) fills in nothing: the pasteboard holds the earlier snippet then.
    let copied = board.string(in: saved) ?? (reused ? "" : board.string ?? "")
    let expansion = Snippet.expand(text, values: Snippet.values(at: .now), clipboard: copied)
    // From what was copied, not the earlier snippet on the pasteboard, so a password pasted into
    // the next one keeps its marker for other clipboard managers.
    let concealed = board.isConcealed(in: saved) && text.contains("{clipboard}")
    guard board.writeTransient(expansion.text + trailing, concealed: concealed) else {
      // The write cleared the pasteboard: put back what was copied.
      pendingRestore = nil
      board.restore(saved)
      return fail()
    }
    let written = board.changeCount
    pendingRestore = (saved, written)
    restoreRequest += 1
    let request = restoreRequest
    // The caret goes back to {cursor}, past the kept delimiter too; without one it stays at the
    // end, after the delimiter.
    let left = text.contains("{cursor}") ? expansion.charactersAfterCursor + trailing.count : 0
    schedule(delay) { [self] in
      guard press(left) else {
        // Not pasted (no Accessibility yet): put back what was copied, or the retry after
        // granting it would fill {clipboard} with this snippet.
        pendingRestore = nil
        board.restore(saved)
        return fail()
      }
      // shortcut: the app reads the pasteboard when it handles ⌘V, which the default 0.5 s
      // covers for ordinary apps; a hung app would paste what was copied before. Snippets'
      // Response Time shortens or lengthens it for keyword expansion.
      schedule(restoreDelay) { [self] in
        // A later paste puts it back instead.
        guard request == restoreRequest else { return }
        pendingRestore = nil
        // Copied over meanwhile, which Response Time's longer waits make likelier: keep that.
        guard board.changeCount == written else { return }
        board.restore(saved)
      }
    }
  }
}
