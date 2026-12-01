import AppKit
import RipcordCore
import SwiftUI

/// What the onboarding asks of the rest of the app: the Store's extensions to offer, and
/// installing the ones left checked.
struct OnboardingActions {
  var offered: () async -> Result<[(entry: Store.Entry, icon: URL?)], Store.Failure>
  var install: ([Store.Entry]) async -> [String]
  /// Shows the panel, as the hotkey does: the last page's button.
  var openPanel: () -> Void = {}
  var isPanelVisible: () -> Bool = { false }
}

/// The first launch's four pages, laid out as Raycast's onboarding is: a label, a heading and a
/// line on the left, the page's own content on the right, and a bar with the way back, how far
/// along it is, and Continue on Return. Welcome; the official extensions, checked, to install;
/// the permissions and what each is for; and the hotkey to try, which ends it.
struct OnboardingView: View {
  @Bindable var model: SettingsModel
  let actions: OnboardingActions
  let onDone: () -> Void

  enum Page: Int, CaseIterable { case welcome, extensions, permissions, hotkey }

  enum Offer {
    case loading
    case ready([(entry: Store.Entry, icon: URL?)])
    case failed(String)
  }

  @State private var page = Page.welcome
  @State private var offer = Offer.loading
  /// The extensions left unchecked, by name; all start checked.
  @State private var unchecked: Set<String> = []
  @State private var isInstalling = false
  @State private var installNote: String?
  @State private var statuses: [Permission: Permission.Status] = [:]
  @State private var celebrating = false

  static let size = CGSize(width: 900, height: 580)

  var body: some View {
    VStack(spacing: 0) {
      Group {
        switch page {
        case .welcome: welcome
        case .extensions: split("Extensions", "Pick your extensions", extensionsLine) { cards }
        case .permissions:
          split(
            "Permissions", "Only what you use",
            "Ripcord asks macOS for these when a command first needs one. You can also allow them now."
          ) { permissions }
        case .hotkey: hotkey
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      bar
    }
    .frame(width: Self.size.width, height: Self.size.height)
    .overlay { if celebrating { Confetti().allowsHitTesting(false) } }
    .task { await loadOffer() }
    .onChange(of: model.config) { model.saveIfChanged() }
    .onReceive(NotificationCenter.default.publisher(for: LauncherController.didShow)) { _ in
      // The hotkey, pressed on the last page: it works, and that's the end.
      if page == .hotkey { finish() }
    }
  }

  // MARK: Pages

  private var welcome: some View {
    VStack(spacing: 14) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
      Text("Welcome to Ripcord").font(.system(size: Metrics.onboardingTitleFontSize, weight: .bold))
      Text("Open apps, search, paste and move windows, from one hotkey. Let's get you set up.")
        .font(.system(size: Metrics.onboardingBodyFontSize))
        .foregroundStyle(.secondary)
      Toggle("Launch Ripcord at login", isOn: $model.config.launchAtLogin)
        .toggleStyle(.checkbox)
        .font(.system(size: Metrics.onboardingNoteFontSize))
        .padding(.top, 10)
    }
    .multilineTextAlignment(.center)
    .padding(40)
  }

  private var extensionsLine: String {
    "The checked ones are installed from the Store. Uncheck what you don't want. The Store has them, and more, whenever you like."
  }

  @ViewBuilder private var cards: some View {
    switch offer {
    case .loading:
      ProgressView().controlSize(.small)
    case .failed(let reason):
      VStack(alignment: .leading, spacing: 6) {
        Text("The Store couldn't be reached").font(
          .system(size: Metrics.onboardingBodyFontSize, weight: .semibold))
        Text("\(reason). Nothing is installed now; open Store in Ripcord later.")
          .font(.system(size: Metrics.onboardingNoteFontSize)).foregroundStyle(.secondary)
      }
    case .ready(let offered):
      ScrollView {
        LazyVGrid(
          columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10
        ) {
          ForEach(offered, id: \.entry.name) { item in
            ExtensionCard(
              entry: item.entry, icon: item.icon, isChecked: !unchecked.contains(item.entry.name)
            ) {
              unchecked.formSymmetricDifference([item.entry.name])
            }
          }
        }
        .padding(.vertical, 4)
      }
      .thinScroller()
    }
  }

  private var permissions: some View {
    VStack(spacing: 0) {
      ForEach(Array(Permission.allCases.enumerated()), id: \.element) { index, permission in
        if index > 0 { Divider() }
        PermissionRow(permission: permission, status: statuses[permission]) {
          await refreshPermissions()
        }
      }
    }
    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    .task { await refreshPermissions() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in Task { await refreshPermissions() } }
  }

  private var hotkey: some View {
    VStack(spacing: 12) {
      Text("Try it now").font(.system(size: Metrics.onboardingTitleFontSize, weight: .bold))
      Text("Press it to open Ripcord from anywhere.")
        .font(.system(size: Metrics.onboardingBodyFontSize)).foregroundStyle(.secondary)
      HStack(spacing: 12) {
        ForEach(Array(Self.keys(of: model.config.hotkey).enumerated()), id: \.offset) {
          index, key in
          if index > 0 {
            Text("+").font(.system(size: Metrics.onboardingBodyFontSize + 4))
              .foregroundStyle(.secondary)
          }
          BigKey(label: key)
        }
      }
      .padding(.vertical, 22)
      HStack(spacing: 8) {
        Text("Another one:").font(.system(size: Metrics.onboardingNoteFontSize))
          .foregroundStyle(.secondary)
        HotkeyRecorder(target: .launcher, model: model, clearable: false)
      }
    }
    .padding(40)
  }

  /// The left column and the page's content beside it.
  private func split(
    _ label: String, _ title: String, _ line: String, @ViewBuilder content: () -> some View
  ) -> some View {
    HStack(alignment: .center, spacing: 32) {
      VStack(alignment: .leading, spacing: 10) {
        Text(label)
          .font(.system(size: Metrics.onboardingNoteFontSize, weight: .semibold))
          .foregroundStyle(Color.accentColor)
          .padding(.horizontal, 9).padding(.vertical, 3)
          .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
        Text(title).font(.system(size: Metrics.onboardingTitleFontSize, weight: .bold))
          .fixedSize(horizontal: false, vertical: true)
        Text(line).font(.system(size: Metrics.onboardingBodyFontSize))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        if let installNote {
          Text(installNote).font(.system(size: Metrics.onboardingNoteFontSize))
            .foregroundStyle(.red)
        }
      }
      .frame(width: 300, alignment: .leading)
      content().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .padding(.horizontal, 36)
    .padding(.top, 36)
    .padding(.bottom, 8)
  }

  // MARK: The bar

  private var bar: some View {
    HStack(spacing: 14) {
      if page != .welcome {
        Button {
          page = Page(rawValue: page.rawValue - 1) ?? .welcome
        } label: {
          Glyph("chevron.left", pointSize: 13).frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .background(.quaternary, in: Circle())
        .accessibilityLabel("Back")
        .disabled(isInstalling)
      }
      HStack(spacing: 5) {
        ForEach(Page.allCases, id: \.self) { step in
          Capsule()
            .fill(step == page ? Color.accentColor : Color.secondary.opacity(0.3))
            .frame(width: step == page ? 44 : 18, height: 3)
        }
      }
      Spacer()
      if page == .extensions, case .ready(let offered) = offer {
        let count = offered.filter { !unchecked.contains($0.entry.name) }.count
        Text(isInstalling ? "Installing…" : count == 0 ? "None to install" : "\(count) to install")
          .font(.system(size: Metrics.onboardingNoteFontSize)).foregroundStyle(.secondary)
      }
      Button(action: advance) {
        HStack(spacing: 6) {
          Text(buttonTitle)
          // Plain, not a key cap: a cap's gray doesn't read on the button's accent.
          if page != .hotkey { Text("↵").opacity(0.7) }
        }
      }
      .keyboardShortcut(.defaultAction)
      .controlSize(.large)
      .disabled(isInstalling || isAwaitingOffer)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 16)
  }

  /// Continue would go on with nothing installed while the page's extensions are still coming.
  private var isAwaitingOffer: Bool {
    if page == .extensions, case .loading = offer { true } else { false }
  }

  private var buttonTitle: String {
    switch page {
    case .welcome: "Get Started"
    case .extensions, .permissions: "Continue"
    case .hotkey: "Open Ripcord"
    }
  }

  // MARK: Steps

  private func advance() {
    switch page {
    case .welcome: page = .extensions
    case .extensions:
      guard case .ready(let offered) = offer else {
        page = .permissions
        return
      }
      let chosen = offered.map(\.entry).filter { !unchecked.contains($0.name) }
      guard !chosen.isEmpty else {
        page = .permissions
        return
      }
      isInstalling = true
      installNote = nil
      Task {
        let failed = await actions.install(chosen)
        isInstalling = false
        // Said, not retried here: the Store installs any of them later.
        installNote =
          failed.isEmpty
          ? nil : "Couldn't install \(failed.joined(separator: ", ")). Try the Store later."
        // On, whatever failed: the note stays beside the next page, and the Store has them.
        page = .permissions
      }
    case .permissions: page = .hotkey
    // The panel showing ends it, as the hotkey itself does.
    case .hotkey: actions.openPanel()
    }
  }

  private func finish() {
    guard !celebrating else { return }
    celebrating = true
    Task {
      try? await Task.sleep(for: .seconds(1.6))
      // The window closing takes the panel with it, as the app stops being a regular one: it's
      // shown again, to end where the hotkey would leave you. Not one dismissed meanwhile.
      let wasVisible = actions.isPanelVisible()
      onDone()
      try? await Task.sleep(for: .seconds(0.2))
      if wasVisible { actions.openPanel() }
    }
  }

  private func loadOffer() async {
    switch await actions.offered() {
    case .success(let offered): offer = .ready(offered)
    case .failure(let failure): offer = .failed(failure.message)
    }
  }

  private func refreshPermissions() async {
    for permission in Permission.allCases {
      statuses[permission] = await permission.status()
    }
  }

  /// A hotkey as the config writes it (`cmd+space`), a key cap each; Space's is left blank and
  /// drawn wide.
  static func keys(of hotkey: String?) -> [String] {
    let names = [
      "cmd": "⌘", "command": "⌘", "opt": "⌥", "option": "⌥", "alt": "⌥", "shift": "⇧",
      "ctrl": "⌃", "control": "⌃", "space": "",
    ]
    return (hotkey ?? "").split(separator: "+").map { part in
      names[part.lowercased()] ?? part.uppercased()
    }
  }
}

/// One extension the Store offers: its icon, title and line, what it declares, and its check.
private struct ExtensionCard: View {
  let entry: Store.Entry
  let icon: URL?
  let isChecked: Bool
  let onToggle: () -> Void

  var body: some View {
    Button(action: onToggle) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          if let icon { ExtensionIconImage(url: icon, size: 26) }
          Text(entry.title).font(.system(size: Metrics.onboardingBodyFontSize, weight: .semibold))
          Spacer(minLength: 4)
          Glyph("checkmark.circle.fill", pointSize: 16)
            .foregroundStyle(isChecked ? Color.green : Color.secondary.opacity(0.25))
        }
        Text(entry.description).font(.system(size: Metrics.onboardingNoteFontSize))
          .foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        Text(
          entry.permissions.isEmpty ? "no permissions" : entry.permissions.joined(separator: ", ")
        )
        .font(.system(size: Metrics.onboardingNoteFontSize - 1, design: .monospaced))
        // Whole, as the Store's question shows them; three lines kept, so every card is one height.
        .foregroundStyle(.tertiary).lineLimit(3, reservesSpace: true)
      }
      .multilineTextAlignment(.leading)
      .padding(12)
      // One height for every card, whatever its lines come to.
      .frame(
        maxWidth: .infinity, minHeight: Metrics.onboardingCardHeight,
        maxHeight: Metrics.onboardingCardHeight, alignment: .topLeading
      )
      .background(
        .quaternary.opacity(isChecked ? 0.6 : 0.25), in: RoundedRectangle(cornerRadius: 12)
      )
      .contentShape(RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(entry.title), \(isChecked ? "will be installed" : "left out")")
  }
}

/// A key of the hotkey, drawn large; a blank label is Space.
private struct BigKey: View {
  let label: String

  var body: some View {
    Text(label)
      .font(.system(size: Metrics.onboardingKeyFontSize, weight: .medium))
      .frame(width: label.isEmpty ? 260 : 86, height: 74, alignment: .bottomLeading)
      .padding(.leading, 12).padding(.bottom, 9)
      .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.3)))
      .accessibilityLabel(label.isEmpty ? "Space" : label)
  }
}

/// Paper falling over the last page as the onboarding ends.
private struct Confetti: View {
  private struct Piece {
    let x, delay, speed, sway, size: Double
    let color: Color
  }

  private let start = Date.now
  private let pieces: [Piece] = (0..<90).map { _ in
    Piece(
      x: .random(in: 0...1), delay: .random(in: 0...0.5), speed: .random(in: 0.5...1.1),
      sway: .random(in: -0.08...0.08), size: .random(in: 6...11),
      color: [.red, .orange, .yellow, .green, .blue, .purple, .pink].randomElement() ?? .blue)
  }

  var body: some View {
    TimelineView(.animation) { timeline in
      Canvas { context, size in
        let elapsed = timeline.date.timeIntervalSince(start)
        for piece in pieces {
          let t = max(elapsed - piece.delay, 0)
          let y = -20 + t * piece.speed * size.height
          let x = (piece.x + sin(t * 4) * piece.sway) * size.width
          let rect = CGRect(x: x, y: y, width: piece.size, height: piece.size * 0.6)
          context.fill(
            Path(rect).applying(
              CGAffineTransform(translationX: -rect.midX, y: -rect.midY)
                .concatenating(CGAffineTransform(rotationAngle: t * 5 + piece.x * 6))
                .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))),
            with: .color(piece.color))
        }
      }
    }
    .accessibilityHidden(true)
  }
}
