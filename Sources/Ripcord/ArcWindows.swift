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
  /// System Events: no Automation prompt.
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
      press(in: app, browser: browser, triesLeft: 10, report: report)
      return nil
    }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID)
    else { return "\(name) isn't installed." }
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { app, _ in
      Task { @MainActor in
        guard let app else { return report("Couldn't open \(name).") }
        press(in: app, browser: browser, triesLeft: 25, report: report)
      }
    }
    return nil
  }

  /// Tries again every 0.2 seconds until the browser's menus are up, as they aren't just after
  /// launch.
  private static func press(
    in app: NSRunningApplication, browser: ArcBrowser, triesLeft: Int,
    report: @escaping @MainActor (String) -> Void
  ) {
    if let item = blankWindowItem(of: browser, in: app.processIdentifier),
      AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    {
      return
    }
    guard triesLeft > 1 else {
      return report("Couldn't find \(browser.name)'s Blank Window menu item.")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
      press(in: app, browser: browser, triesLeft: triesLeft - 1, report: report)
    }
  }

  /// File › Blank Window, in any of the browser's menus.
  private static func blankWindowItem(of browser: ArcBrowser, in pid: pid_t) -> AXUIElement? {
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
          var title: AnyObject?
          AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &id)
          AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &title)
          if browser.isBlankWindowItem(identifier: id as? String, title: title as? String) {
            return item
          }
        }
      }
    }
    return nil
  }
}
