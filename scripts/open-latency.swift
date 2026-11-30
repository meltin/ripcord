// Measures hotkey → panel on screen, the way a person sees it: presses the hotkey at the HID level,
// as a keyboard does, and polls the window list until a window of the app shows, opaque. Then
// hides it with the same hotkey, and repeats.
//
//   swift -O scripts/open-latency.swift [runs] [app] [cmd|ctrl|shift]
//
// Defaults: 30 runs of Ripcord with ⌘Space; the first open isn't counted, as it loads what later
// ones find ready. Start from the root search: a command left open comes back for 90 seconds
// (Pop to Root), so every open would show that command's rows instead. Other launchers work too,
// as `swift -O scripts/open-latency.swift 30 Raycast shift` for Raycast on ⇧Space.
// It stops if the first press shows nothing, so stray keys don't go on reaching other apps.
import CoreGraphics
import Foundation

let arguments = CommandLine.arguments
let runs = arguments.count > 1 ? Int(arguments[1]) ?? 30 : 30
let owner = arguments.count > 2 ? arguments[2] : "Ripcord"
let modifiers: [String: (key: CGKeyCode, flag: CGEventFlags)] = [
  "cmd": (55, .maskCommand), "ctrl": (59, .maskControl), "shift": (56, .maskShift),
]
guard let held = modifiers[arguments.count > 3 ? arguments[3] : "cmd"] else {
  fatalError("the modifier is cmd, ctrl or shift")
}
let source = CGEventSource(stateID: .hidSystemState)

/// A window of the app on screen: taller than a menu bar item, and opaque, as a launcher that
/// keeps its hidden window at alpha 0 isn't seen until it fades in.
func isShown() -> Bool {
  let windows =
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
  return windows.contains {
    ($0[kCGWindowOwnerName as String] as? String) == owner
      && ((($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double) ?? 0) > 40
      && (($0[kCGWindowAlpha as String] as? Double) ?? 1) > 0.5
  }
}

/// The modifier pressed and let go on its own, so the system doesn't keep it held for later keys.
func modifier(_ isDown: Bool) {
  let event = CGEvent(keyboardEventSource: source, virtualKey: held.key, keyDown: isDown)
  event?.type = .flagsChanged
  event?.flags = isDown ? held.flag : []
  event?.post(tap: .cghidEventTap)
}

func space(_ isDown: Bool) {
  let event = CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: isDown)
  event?.flags = held.flag
  event?.post(tap: .cghidEventTap)
}

/// Presses the hotkey; milliseconds until the window is shown or gone, or nil after a second.
func press(until shown: Bool) -> Double? {
  modifier(true)
  usleep(20_000)
  let start = DispatchTime.now().uptimeNanoseconds
  space(true)
  var elapsed: Double?
  while DispatchTime.now().uptimeNanoseconds - start < 1_000_000_000 {
    if isShown() == shown {
      elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
      break
    }
  }
  space(false)
  usleep(20_000)
  modifier(false)
  return elapsed
}

// What one look at the window list costs: the resolution of every number below.
let pollStart = DispatchTime.now().uptimeNanoseconds
for _ in 0..<50 { _ = isShown() }
print("poll", Double(DispatchTime.now().uptimeNanoseconds - pollStart) / 50e6, "ms")

guard !isShown() else { fatalError("a window of \(owner) is already on screen") }
var times: [Double] = []
for run in 0...runs {
  guard let shown = press(until: true) else {
    print("no window after run \(run)")
    break
  }
  usleep(400_000)
  guard press(until: false) != nil else {
    print("the window didn't hide after run \(run)")
    break
  }
  usleep(400_000)
  if run > 0 { times.append(shown) }
}
modifier(false)
times.sort()
if !times.isEmpty {
  let format = { (ms: Double) in String(format: "%.1f", ms) }
  print(
    "\(owner): n \(times.count), p50 \(format(times[times.count / 2])) ms,",
    "p95 \(format(times[times.count * 95 / 100])) ms, max \(format(times.last!)) ms")
}
