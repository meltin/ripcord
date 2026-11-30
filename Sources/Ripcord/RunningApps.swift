import AppKit

/// The running apps, kept up to date from NSWorkspace's launch and quit notifications. Reading
/// `runningApplications` makes each app ask LaunchServices for its details over XPC, which took
/// about 10 ms on every panel open and every keystroke (#220).
@MainActor
final class RunningApps {
  struct App {
    /// A bundle ID, or the app's path when it has none, as Quit's rows key apps.
    let key: String?
    let bundleID: String?
    let name: String?
    /// Has a Dock icon, as Caffeinate While lists.
    let isRegular: Bool
  }

  private(set) var byPID: [pid_t: App] = [:]
  private var observers: [NSObjectProtocol] = []

  init() {
    for app in NSWorkspace.shared.runningApplications { add(app) }
    let center = NSWorkspace.shared.notificationCenter
    observers = [
      center.addObserver(
        forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        MainActor.assumeIsolated { self?.add(app) }
      },
      center.addObserver(
        forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        let pid = app.processIdentifier
        MainActor.assumeIsolated { _ = self?.byPID.removeValue(forKey: pid) }
      },
    ]
  }

  /// shortcut: an app's activation policy is read as it launches; one that turns into a Dock app
  /// later stays out of Caffeinate While until Ripcord restarts.
  private func add(_ app: NSRunningApplication) {
    guard app != .current else { return }
    byPID[app.processIdentifier] = App(
      key: app.bundleIdentifier ?? app.bundleURL?.path, bundleID: app.bundleIdentifier,
      name: app.localizedName, isRegular: app.activationPolicy == .regular)
  }
}
