import AppKit
import ApplicationServices
import RipcordCore

/// Runs Arc's window commands, in Arc or Cra: its AppleScript, or for a blank window its File
/// menu item.
@MainActor
enum ArcWindows {
  /// Nil once the command is on its way; otherwise why it can't run. A failure the script meets
  /// later, such as Automation refused, reaches `report`.
  static func run(
    _ command: ArcCommand, in browser: ArcBrowser, argument: String,
    report: @escaping @MainActor (String) -> Void
  ) -> String? {
    if let script = command.script(argument: argument, in: browser) {
      return SystemActions.runAppleScript(script, controlling: browser.name) { message in
        report(
          message.contains("(\(ArcCommand.noSuchSpace))")
            ? "\(browser.name) has no Space named “\(argument.trimmingCharacters(in: .whitespaces))”."
            : message)
      }
    }
    return openBlankWindow(in: browser, report: report)
  }

  /// Presses File › Blank Window, as Raycast's does, but through Accessibility rather than
  /// System Events: no Automation prompt, and found by its identifier whatever the language.
  private static func openBlankWindow(
    in browser: ArcBrowser, report: @escaping @MainActor (String) -> Void
  ) -> String? {
    guard AXIsProcessTrusted() else {
      return
        "Allow Ripcord under System Settings › Privacy & Security › Accessibility, then try again."
    }
    let name = browser.name
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID)
      .first
    {
      app.activate()
      press(in: app, name: name, triesLeft: 10, report: report)
      return nil
    }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID)
    else { return "\(name) isn't installed." }
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { app, _ in
      Task { @MainActor in
        guard let app else { return report("Couldn't open \(name).") }
        press(in: app, name: name, triesLeft: 25, report: report)
      }
    }
    return nil
  }

  /// Tries again every 0.2 seconds until the browser's menus are up, as they aren't just after
  /// launch.
  private static func press(
    in app: NSRunningApplication, name: String, triesLeft: Int,
    report: @escaping @MainActor (String) -> Void
  ) {
    if let item = menuItem(ArcCommand.blankWindowMenuItem, in: app.processIdentifier),
      AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    {
      return
    }
    guard triesLeft > 1 else { return report("Couldn't find \(name)'s Blank Window menu item.") }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
      press(in: app, name: name, triesLeft: triesLeft - 1, report: report)
    }
  }

  /// The menu bar item with this identifier, in any of the app's menus.
  private static func menuItem(_ identifier: String, in pid: pid_t) -> AXUIElement? {
    func children(_ element: AXUIElement) -> [AXUIElement] {
      var value: AnyObject?
      AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
      return value as? [AXUIElement] ?? []
    }
    var bar: AnyObject?
    guard
      AXUIElementCopyAttributeValue(
        AXUIElementCreateApplication(pid), kAXMenuBarAttribute as CFString, &bar) == .success,
      let bar, CFGetTypeID(bar) == AXUIElementGetTypeID()
    else { return nil }
    for title in children(unsafeDowncast(bar, to: AXUIElement.self)) {
      for menu in children(title) {
        for item in children(menu) {
          var id: AnyObject?
          AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &id)
          if id as? String == identifier { return item }
        }
      }
    }
    return nil
  }
}
