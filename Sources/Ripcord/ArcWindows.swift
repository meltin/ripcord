import AppKit
import ApplicationServices
import RipcordCore

/// Runs Arc's window commands: its AppleScript, or for a blank window its File menu item.
@MainActor
enum ArcWindows {
  /// Nil once the command is on its way; otherwise why it can't run. A failure the script meets
  /// later, such as Automation refused, reaches `report`.
  static func run(
    _ command: ArcCommand, argument: String, report: @escaping @MainActor (String) -> Void
  ) -> String? {
    if let script = command.script(argument: argument) {
      return SystemActions.runAppleScript(script, controlling: "Arc") { message in
        report(
          message.contains("(\(ArcCommand.noSuchSpace))")
            ? "Arc has no Space named “\(argument.trimmingCharacters(in: .whitespaces))”."
            : message)
      }
    }
    return openBlankWindow(report: report)
  }

  /// Presses File › Blank Window, as Raycast's does, but through Accessibility rather than
  /// System Events: no Automation prompt, and found by its identifier whatever the language.
  private static func openBlankWindow(report: @escaping @MainActor (String) -> Void) -> String? {
    guard AXIsProcessTrusted() else {
      return
        "Allow Ripcord under System Settings › Privacy & Security › Accessibility, then try again."
    }
    if let arc = NSRunningApplication.runningApplications(withBundleIdentifier: ArcCommand.bundleID)
      .first
    {
      arc.activate()
      press(in: arc, triesLeft: 10, report: report)
      return nil
    }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ArcCommand.bundleID)
    else { return "Arc isn't installed." }
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { arc, _ in
      Task { @MainActor in
        guard let arc else { return report("Couldn't open Arc.") }
        press(in: arc, triesLeft: 25, report: report)
      }
    }
    return nil
  }

  /// Tries again every 0.2 seconds until Arc's menus are up, as they aren't just after launch.
  private static func press(
    in arc: NSRunningApplication, triesLeft: Int, report: @escaping @MainActor (String) -> Void
  ) {
    if let item = menuItem(ArcCommand.blankWindowMenuItem, in: arc.processIdentifier),
      AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    {
      return
    }
    guard triesLeft > 1 else { return report("Couldn't find Arc's Blank Window menu item.") }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
      press(in: arc, triesLeft: triesLeft - 1, report: report)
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
