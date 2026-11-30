import AppKit
import Carbon
import RipcordCore

/// Typing a snippet's keyword in any app replaces it with the snippet, as Raycast's Snippets do.
/// It watches keys through AppKit's global monitor, which the Accessibility permission Ripcord
/// already asks for covers, and stands aside while a password field has secure input on. Ripcord's
/// own panel and Notes, which the global monitor doesn't see, are watched by a local one.
@MainActor
final class SnippetExpander {
  /// Pastes a snippet's text, then `trailing`, where the keyword was, at Response Time's pace.
  var onExpand:
    (_ text: String, _ trailing: String, _ timing: SnippetExpansion.ResponseTime) -> Void =
      { _, _, _ in }
  /// Whether keywords typed in Ripcord's panel expand now: not while snippets are searched or
  /// written there, where a keyword is meant as typed.
  var expandsInPanel: () -> Bool = { true }

  private var settings = SnippetExpansion()
  private var snippets: [Snippet] = []
  private var matcher = KeywordMatcher()
  private var monitors: [Any] = []
  private var appObserver: NSObjectProtocol?
  private var windowObserver: NSObjectProtocol?
  /// macOS's text replacement shortcuts, read again whenever another app comes forward.
  private var systemShortcuts: Set<String> = []
  /// A match waiting out Injection Delay; any key or click cancels it.
  private var pending: Task<Void, Never>?
  /// Marks the Backspaces it sends, so the monitor doesn't take them for typing.
  private static let marker: Int64 = 0x5269_7063

  func apply(_ config: Config) {
    settings = config.snippetExpansion
    snippets = config.snippets.filter { $0.keyword?.isEmpty == false }
    systemShortcuts = Self.readSystemShortcuts()
    cancel()
    let wanted = settings.isEnabled && !snippets.isEmpty
    if wanted, monitors.isEmpty {
      start()
    } else if !wanted, !monitors.isEmpty {
      stop()
    }
  }

  private func start() {
    let keys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
      MainActor.assumeIsolated { self?.handle(event, inRipcord: false) }
    }
    // Ripcord's own windows: passed on untouched.
    let ownKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      MainActor.assumeIsolated { self?.handleOwn(event) }
      return event
    }
    // A click may move the caret anywhere.
    let clickTypes: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    let clicks = NSEvent.addGlobalMonitorForEvents(matching: clickTypes) { [weak self] _ in
      MainActor.assumeIsolated { self?.cancel() }
    }
    let ownClicks = NSEvent.addLocalMonitorForEvents(matching: clickTypes) { [weak self] event in
      MainActor.assumeIsolated { self?.cancel() }
      return event
    }
    monitors = [keys, ownKeys, clicks, ownClicks].compactMap { $0 }
    appObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.cancel()
        // Text replacements edited in System Settings count once the user moves on from it.
        self?.systemShortcuts = Self.readSystemShortcuts()
      }
    }
    windowObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.cancel() }
    }
  }

  private func stop() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors = []
    appObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
    windowObserver.map(NotificationCenter.default.removeObserver)
    appObserver = nil
    windowObserver = nil
    cancel()
  }

  /// Forgets what was typed, and a match still waiting, as when the caret moves.
  private func cancel() {
    pending?.cancel()
    pending = nil
    matcher.reset()
  }

  /// Keys in Ripcord's panel and Notes; Settings and the like are left alone.
  private func handleOwn(_ event: NSEvent) {
    guard let window = event.window,
      window is NotesPanel || (window is LauncherPanel && expandsInPanel()),
      // An input method composing there; isTypingASCII covers the rest.
      (window.firstResponder as? NSTextView)?.hasMarkedText() != true
    else { return cancel() }
    handle(event, inRipcord: true)
  }

  private func handle(_ event: NSEvent, inRipcord: Bool) {
    if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Self.marker { return }
    // Typed during Injection Delay: the keyword was part of something longer.
    pending?.cancel()
    pending = nil
    let app =
      inRipcord
      ? Bundle.main.bundleIdentifier : NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    // Shortcuts, other apps' settings and kana input all leave the caret's text unknown.
    guard event.modifierFlags.isDisjoint(with: [.command, .control]), !IsSecureEventInputEnabled(),
      Self.isTypingASCII, let app, !settings.disabledApps.contains(app)
    else { return matcher.reset() }
    if event.keyCode == UInt16(kVK_Delete) { return matcher.deleteBackward() }
    guard let characters = event.characters, !characters.isEmpty,
      // Arrows, Home, Escape and the like move the caret or leave the text.
      !characters.unicodeScalars.contains(where: { (0xF700...0xF8FF).contains($0.value) }),
      event.keyCode != UInt16(kVK_Escape), event.keyCode != UInt16(kVK_ForwardDelete)
    else { return matcher.reset() }
    let keywords = settings.keywords(
      snippets.compactMap(\.keyword), systemShortcuts: systemShortcuts)
    for character in characters {
      guard
        let match = matcher.type(
          character, keywords: keywords, mode: settings.mode,
          withinWords: settings.expandsWithinWords),
        let snippet = snippets.first(where: { $0.keyword == match.keyword })
      else { continue }
      let delay = settings.injectionDelay.seconds
      guard delay > 0 else { return expand(snippet, taking: match) }
      pending = Task { [weak self] in
        try? await Task.sleep(for: .seconds(delay))
        guard !Task.isCancelled else { return }
        self?.pending = nil
        self?.expand(snippet, taking: match)
      }
      return
    }
  }

  /// Takes the keyword back with Backspaces, then pastes the snippet in its place.
  private func expand(_ snippet: Snippet, taking match: KeywordMatcher.Match) {
    guard AccessibilityPermission.check().trusted else { return }
    let source = CGEventSource(stateID: .combinedSessionState)
    for _ in 0..<match.deleting {
      for isDown in [true, false] {
        let event = CGEvent(
          keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: isDown)
        // None, as a real Backspace sends them: a held ⌥ or ⌘ would take a word or a line.
        event?.flags = []
        event?.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        event?.post(tap: .cghidEventTap)
      }
    }
    onExpand(snippet.text, match.trailing, settings.responseTime)
    if settings.completionSound { NSSound(named: "Tink")?.play() }
  }

  /// The shortcuts in System Settings › Keyboard › Text Replacements.
  private static func readSystemShortcuts() -> Set<String> {
    Set(NSSpellChecker.shared.userReplacementsDictionary.keys)
  }

  /// Whether keys type what they say: an English layout, or an input method in its ASCII mode,
  /// not Japanese kana, whose keystrokes are still being composed.
  private static var isTypingASCII: Bool {
    let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable)
    else { return false }
    return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue())
  }
}
