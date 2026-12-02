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
  private var observation: NSKeyValueObservation?
  private var notifications: [NSObjectProtocol] = []
  private var reloadQueued = false

  init() {
    // KVO, unlike the launch and quit notifications, covers background apps and ones still
    // launching too.
    observation = NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) {
      [weak self] _, _ in
      DispatchQueue.main.async { self?.reload() }
    }
    // An app's name, bundle ID and Dock policy can arrive or change after the list does: once it
    // finishes launching, or as it first opens a window and comes forward.
    let center = NSWorkspace.shared.notificationCenter
    notifications = [
      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification,
    ].map { name in
      center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
        // Not for Ripcord itself, which comes forward with every panel open.
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard app != .current else { return }
        MainActor.assumeIsolated { self?.reloadSoon() }
      }
    }
    reload()
  }

  /// After whatever the caller is doing, as hiding the panel before an app opens, which mustn't
  /// wait on it; one reload for several asks.
  func reloadSoon() {
    guard !reloadQueued else { return }
    reloadQueued = true
    DispatchQueue.main.async { [weak self] in
      self?.reloadQueued = false
      self?.reload()
    }
  }

  private func reload() {
    apps = NSWorkspace.shared.runningApplications.filter { $0 != .current }
    keys = Set(apps.compactMap { $0.bundleIdentifier ?? $0.bundleURL?.path })
  }
}
