import AppKit

/// The running apps, read again only when NSWorkspace's list changes. Kept objects still answer
/// slowly the first time they're read as the panel opens, a second read just after being free:
/// some 14 ms of every open with a hundred running (#220). So what the open panel needs from them
/// is read here, ahead of it.
@MainActor
final class RunningApps {
  /// Every running app but Ripcord.
  private(set) var apps: [NSRunningApplication] = []
  /// Their bundle IDs, or paths for apps without one: the root search's running apps.
  private(set) var keys: Set<String> = []
  /// The apps in the Dock, (name, bundle ID), by name: Caffeinate While's menu.
  private(set) var regular: [(title: String, value: String)] = []
  private var observation: NSKeyValueObservation?

  init() {
    // KVO, unlike the launch and quit notifications, covers background apps and ones still
    // launching too.
    observation = NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) {
      [weak self] _, _ in
      DispatchQueue.main.async { self?.reload() }
    }
    reload()
  }

  /// Also as the panel hides, for an app that changed its activation policy since it launched.
  /// shortcut: a policy changed while the panel is hidden shows from the hide after the next
  /// open; observe each app's activationPolicy if Caffeinate While's menu must follow it sooner.
  func reload() {
    apps = NSWorkspace.shared.runningApplications.filter { $0 != .current }
    keys = Set(apps.compactMap { $0.bundleIdentifier ?? $0.bundleURL?.path })
    regular = apps.filter { $0.activationPolicy == .regular }
      .compactMap { app in
        app.bundleIdentifier.map { (title: app.localizedName ?? $0, value: $0) }
      }
      .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }
}
