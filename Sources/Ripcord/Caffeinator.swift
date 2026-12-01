import AppKit
import IOKit.pwr_mgt
import RipcordCore

/// Coffee: keeps the Mac awake with power assertions, for a time or until Decaffeinate, as
/// `caffeinate` does: the display, the system and the disk, as Settings › Coffee says.
@MainActor
final class Caffeinator {
  private var assertions: [IOPMAssertionID] = []
  /// What it keeps awake; changed while on, it holds the new set at once.
  var settings = CoffeeSettings() {
    didSet {
      guard isActive, settings != oldValue else { return }
      release()
      // Never on while holding nothing.
      if !hold() { decaffeinate() }
    }
  }
  private var timer: Timer?
  private(set) var isActive = false
  /// When a timed Caffeinate ends; nil while it runs until Decaffeinate.
  private(set) var endsAt: Date?
  /// The app Caffeinate While waits on, by name; nil otherwise.
  private(set) var whileApp: String?
  private var whileObserver: NSObjectProtocol?
  /// The bundle ID behind `whileApp`, saved with the session.
  private var whileBundleID: String?
  /// Coffee as it is, kept while it's on and removed by Decaffeinate and Quit, so a crash, a
  /// force quit or a restart doesn't end it: its assertions end with the process.
  private static let marker = URL.applicationSupportDirectory.appending(path: "Ripcord/coffee-on")
  /// After every change, and each second while timed, for the menu bar.
  var onChange: () -> Void = {}

  var remaining: TimeInterval? { endsAt.map { max(0, $0.timeIntervalSinceNow) } }
  var status: CoffeeStatus? { isActive ? CoffeeStatus(endsAt: endsAt, whileApp: whileApp) : nil }

  /// Starts, or while running restarts the clock with the new time. False when macOS refused.
  @discardableResult
  func caffeinate(for seconds: TimeInterval?) -> Bool {
    if !isActive {
      guard hold() else { return false }
      isActive = true
    }
    endsAt = seconds.map { Date.now.addingTimeInterval($0) }
    stopWaiting()
    timer?.invalidate()
    timer = nil
    if endsAt != nil {
      let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tick() }
      }
      // .common, so it keeps counting, and ends on time, while a menu is open.
      RunLoop.main.add(timer, forMode: .common)
      self.timer = timer
    }
    save()
    onChange()
    return true
  }

  /// Caffeinate While: kept awake until every copy of the app `bundleID` has quit. False when
  /// it isn't running or macOS refused.
  @discardableResult
  func caffeinate(whileRunning bundleID: String) -> Bool {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
      caffeinate(for: nil)
    else { return false }
    whileApp = app.localizedName ?? bundleID
    whileBundleID = bundleID
    save()
    whileObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        let left = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        if left.allSatisfy(\.isTerminated) { self?.decaffeinate() }
      }
    }
    onChange()
    return true
  }

  private func stopWaiting() {
    whileObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
    whileObserver = nil
    whileApp = nil
    whileBundleID = nil
  }

  private func save() {
    let session = CoffeeSession(endsAt: endsAt, whileApp: whileBundleID)
    guard let data = try? JSONEncoder().encode(session) else { return }
    try? FileManager.default.createDirectory(
      at: Self.marker.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: Self.marker, options: .atomic)
  }

  /// Coffee as it was when Ripcord last stopped without quitting, unless it has run out since;
  /// whether it came back.
  /// shortcut: a marker left by a crash or a power cut brings it back at the next launch even
  /// days later; give it an age limit if that ever surprises anyone.
  func resume() -> Bool {
    let resumed: Bool = {
      guard let data = try? Data(contentsOf: Self.marker),
        let session = try? JSONDecoder().decode(CoffeeSession.self, from: data),
        session.resumes(
          at: .now,
          isRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        )
      else { return false }
      if let app = session.whileApp { return caffeinate(whileRunning: app) }
      return caffeinate(for: session.endsAt.map(\.timeIntervalSinceNow))
    }()
    if !resumed { try? FileManager.default.removeItem(at: Self.marker) }
    return resumed
  }

  /// Takes the assertions the settings ask for; false, holding none, when macOS refused one.
  private func hold() -> Bool {
    for type in settings.assertionTypes {
      var id = IOPMAssertionID(0)
      let created = IOPMAssertionCreateWithName(
        type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Ripcord Coffee" as CFString,
        &id)
      guard created == kIOReturnSuccess else {
        release()
        return false
      }
      assertions.append(id)
    }
    return true
  }

  private func release() {
    for assertion in assertions { IOPMAssertionRelease(assertion) }
    assertions = []
  }

  func decaffeinate() {
    release()
    try? FileManager.default.removeItem(at: Self.marker)
    isActive = false
    endsAt = nil
    stopWaiting()
    timer?.invalidate()
    timer = nil
    onChange()
  }

  private func tick() {
    if let remaining, remaining <= 0 { return decaffeinate() }
    onChange()
  }
}
