import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Ripcord's alert, laid out as Raycast's: the icon over the title and message, then Cancel and
/// the answer side by side, or the answer alone. It shows no keycaps and takes no keys itself;
/// whoever shows it handles Esc and Return, as the panel already does.
struct AlertCard: View {
  let art: IconTile.Art
  let title: String
  var message = ""
  /// Nil for a message with one button.
  var cancelTitle: String? = "Cancel"
  let confirmTitle: String
  var isDestructive = false
  let onCancel: () -> Void
  let onConfirm: () -> Void

  private static let width: CGFloat = 260
  private static let inset: CGFloat = 16

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 0) {
        IconTile(art: art, side: 64, glyphSize: 28)
        // Larger than Raycast's 13pt, which looks small under a 64pt icon.
        Text(title)
          .font(.system(size: Metrics.confirmationTitleFontSize, weight: .semibold))
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 14)
        if !message.isEmpty {
          Text(message)
            .font(.system(size: Metrics.confirmationMessageFontSize))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 5)
        }
      }
      // The text sits further in than the buttons, as Raycast's.
      .padding(.horizontal, 6)
      // A label too long for half the card (Quit All Apps Except Frontmost) stacks the buttons,
      // the answer on top, as macOS stacks an alert's.
      let layout =
        fitsSideBySide
        ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
      layout {
        if !fitsSideBySide { confirmButton }
        if let cancelTitle {
          button(cancelTitle, tint: .primary, fill: 0.07, action: onCancel)
        }
        if fitsSideBySide { confirmButton }
      }
    }
    .padding(.horizontal, Self.inset)
    .padding(.top, 22)
    .padding(.bottom, Self.inset)
    .frame(width: Self.width)
    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26))
    .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
  }

  private var confirmButton: some View {
    // Only an answer that loses something is red.
    button(
      confirmTitle, tint: isDestructive ? .red : .primary, fill: isDestructive ? 0.14 : 0.07,
      action: onConfirm)
  }

  /// Whether both labels fit in half the card's width, with room either side; one button
  /// always takes the whole width.
  private var fitsSideBySide: Bool {
    guard let cancelTitle else { return true }
    let font = NSFont.systemFont(ofSize: Metrics.confirmationButtonFontSize)
    let widest =
      [cancelTitle, confirmTitle].map {
        ($0 as NSString).size(withAttributes: [.font: font]).width
      }.max() ?? 0
    return widest + 24 <= (Self.width - 2 * Self.inset - 6) / 2
  }

  private func button(_ title: String, tint: Color, fill: Double, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Text(title)
        .foregroundStyle(tint)
        .font(.system(size: Metrics.confirmationButtonFontSize))
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 32)
        .background(tint.opacity(fill), in: Capsule())
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
  }
}

/// An `AlertCard` in a window of its own over everything, for alerts outside the panel. It waits
/// for the answer as `NSAlert.runModal` does, so callers read it on the next line.
@MainActor
enum ModalAlert {
  /// True for the answer button (or Return), false for Cancel (or Esc).
  @discardableResult
  static func run(
    title: String, message: String = "", art: IconTile.Art? = nil, cancelTitle: String? = nil,
    confirmTitle: String = "OK", isDestructive: Bool = false
  ) -> Bool {
    let window = AlertWindow()
    var answer = false
    let card = AlertCard(
      art: art ?? .image(NSApp.applicationIconImage), title: title, message: message,
      cancelTitle: cancelTitle, confirmTitle: confirmTitle, isDestructive: isDestructive,
      onCancel: { NSApp.stopModal() },
      onConfirm: {
        answer = true
        NSApp.stopModal()
      })
    window.onKey = { confirmed in
      answer = confirmed
      NSApp.stopModal()
    }
    // Glass alone, with nothing of Ripcord's behind it, comes out a dull gray; the material under
    // it lightens it as the panel does. Room around the card for its shadow.
    let host = NSHostingView(
      rootView: card.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
        .padding(40))
    window.contentView = host
    window.setContentSize(host.fittingSize)
    let screen =
      NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    if let area = screen?.visibleFrame {
      window.setFrameOrigin(
        NSPoint(
          x: (area.midX - window.frame.width / 2).rounded(),
          y: (area.midY - window.frame.height / 2).rounded()))
    }
    // An accessory app's window takes the keys only once the app is active.
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
    NSApp.runModal(for: window)
    window.orderOut(nil)
    return answer
  }
}

/// Borderless, so only the card shows; a borderless window takes no keys unless it says it can.
private final class AlertWindow: NSPanel {
  var onKey: (Bool) -> Void = { _ in }

  init() {
    super.init(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    level = .modalPanel
    isReleasedWhenClosed = false
  }

  override var canBecomeKey: Bool { true }

  override func keyDown(with event: NSEvent) {
    switch Int(event.keyCode) {
    case kVK_Escape: onKey(false)
    case kVK_Return, kVK_ANSI_KeypadEnter: onKey(true)
    default: super.keyDown(with: event)
    }
  }
}
