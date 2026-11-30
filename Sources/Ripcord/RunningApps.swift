import AppKit

/// The running apps, read again only when NSWorkspace's list changes. Reading
/// `runningApplications` hands back objects that each ask LaunchServices for their details over
/// XPC, which took about 10 ms on every panel open and every keystroke (#220); the objects kept
/// here have theirs already, and AppKit keeps them up to date.
@MainActor
final class RunningApps {
  /// Every running app but Ripcord.
  private(set) var apps: [NSRunningApplication] = []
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

  private func reload() {
    apps = NSWorkspace.shared.runningApplications.filter { $0 != .current }
  }
}
