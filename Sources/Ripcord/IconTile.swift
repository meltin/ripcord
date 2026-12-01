import AppKit
import RipcordCore
import SwiftUI

/// A command's icon: a picture bundled in Resources/Icons, an app's icon, or a white glyph on a
/// colored tile; with a badge at the bottom right, a solid disc as Raycast draws them.
struct IconTile: View {
  enum Art {
    case glyph(String, Color)
    /// Resources/Icons/<name>.svg or .png: drawn icons, and Raycast store extensions' (MIT).
    case picture(String)
    case image(NSImage)
    /// The tile as the screen and the window a white block on it, the rest of its split faint.
    case layout(WindowLayout)
  }

  struct Badge {
    let symbol: String
    var color = Color(red: 0.11, green: 0.11, blue: 0.12)

    static func red(_ symbol: String) -> Badge {
      Badge(symbol: symbol, color: Color(red: 1, green: 0.23, blue: 0.19))
    }
  }

  let art: Art
  var badge: Badge?
  var side: CGFloat = 24
  /// The glyph's size on its tile; the panel's rows and Settings set theirs.
  var glyphSize: CGFloat = 12

  var body: some View {
    base
      .frame(width: side, height: side)
      .overlay(alignment: .bottomTrailing) {
        if let badge {
          // Half the tile and a little past its corner: at 41% and inside, it couldn't be read in
          // a row.
          Glyph(badge.symbol, pointSize: side * 0.32)
            .foregroundStyle(.white)
            .frame(width: side * 0.5, height: side * 0.5)
            .background(badge.color, in: Circle())
            .offset(x: side * 0.08, y: side * 0.08)
        }
      }
  }

  @ViewBuilder private var base: some View {
    switch art {
    case .glyph(let symbol, let color):
      Glyph(symbol, pointSize: glyphSize)
        .foregroundStyle(.white)
        .frame(width: side, height: side)
        .background(color.gradient, in: RoundedRectangle(cornerRadius: side / 4))
    case .picture(let name):
      if let image = Self.picture(name) {
        Image(nsImage: image).resizable()
      } else {
        RoundedRectangle(cornerRadius: side / 4).fill(.gray.gradient)
      }
    case .image(let image):
      Image(nsImage: image).resizable()
    case .layout(let layout):
      ZStack(alignment: .topLeading) {
        RoundedRectangle(cornerRadius: side / 4).fill(Color.indigo.gradient)
        // The screen fills as much of the tile as other icons' glyphs do.
        let area = side * 0.515
        ForEach(Array(layout.iconParts.enumerated()), id: \.offset) { _, part in
          // Worked out apart from the view, so Xcode 26's type checker doesn't give up on it.
          let gap: CGFloat = side * 0.019
          let inset: CGFloat = (side - area) / 2 + gap / 2
          let width: CGFloat = max(area * part.rect.width - gap, 1)
          let height: CGFloat = max(area * part.rect.height - gap, 1)
          let x: CGFloat = inset + area * part.rect.minX
          let y: CGFloat = inset + area * part.rect.minY
          RoundedRectangle(cornerRadius: side * 0.055)
            .fill(.white.opacity(part.isWindow ? 1 : 0.28))
            .frame(width: width, height: height)
            .offset(x: x, y: y)
        }
      }
    }
  }

  /// A bundled picture, loaded once; nil when the app's resources aren't there (`swift run`).
  @MainActor static func picture(_ name: String) -> NSImage? {
    if let cached = pictures[name] { return cached }
    let url =
      Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Icons")
      ?? Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Icons")
    let image = url.flatMap(NSImage.init(contentsOf:))
    pictures[name] = image
    return image
  }

  @MainActor private static var pictures: [String: NSImage?] = [:]
}

extension WindowLayout {
  /// Its icon's blocks, as fractions of the screen: the faint parts of its split, then the window;
  /// empty for the moves and resizes, which are drawn as a glyph.
  var iconParts: [(rect: CGRect, isWindow: Bool)] {
    // Put on a 120-point screen, whose fractions come out whole, for a window in the middle.
    let screen = CGRect(x: 0, y: 0, width: 120, height: 120)
    guard isDrawnAsScreen,
      let frame = frame(for: CGRect(x: 36, y: 36, width: 48, height: 48), in: screen)
    else { return [] }
    let window = CGRect(
      x: frame.minX / 120, y: frame.minY / 120, width: frame.width / 120,
      height: frame.height / 120)
    let (columns, rows) = iconSplit ?? (1, 1)
    let cells = (0..<columns).flatMap { column in
      (0..<rows).map { row in
        CGRect(
          x: CGFloat(column) / CGFloat(columns), y: CGFloat(row) / CGFloat(rows),
          width: 1 / CGFloat(columns), height: 1 / CGFloat(rows))
      }
    }
    return cells.map { ($0, false) } + [(window, true)]
  }

  /// Drawn as the screen with its window, rather than as a glyph.
  private var isDrawnAsScreen: Bool {
    switch self {
    case .makeLarger, .makeSmaller, .moveTop, .moveBottom, .moveLeft, .moveRight, .minimize,
      .toggleFullscreen, .maximize, .almostMaximize, .center, .nextDisplay, .previousDisplay,
      .restore:
      false
    default: true
    }
  }

  /// The split its faint parts show; nil shows the whole screen faint.
  private var iconSplit: (Int, Int)? {
    switch self {
    case .leftHalf, .rightHalf: (2, 1)
    case .topHalf, .bottomHalf: (1, 2)
    case .topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter: (2, 2)
    case .firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds: (3, 1)
    case .firstFourth, .secondFourth, .thirdFourth, .lastFourth, .firstThreeFourths,
      .lastThreeFourths, .centerHalf:
      (4, 1)
    case .centerThreeFourths: (8, 1)
    case .topThird, .middleThird, .bottomThird, .topTwoThirds, .bottomTwoThirds: (1, 3)
    default: nil
    }
  }
}

/// An extension's icon at `size`: its file, or the app it's for, drawn as large as a file's art by
/// letting the margin every app icon carries spill, as an app's row does.
struct ExtensionIconImage: View {
  private let image: NSImage
  private let isApp: Bool
  private let size: CGFloat

  /// nil for a file that doesn't read, read here once: the caller draws its own tile then.
  init?(url: URL, size: CGFloat) {
    guard let image = Self.image(url) else { return nil }
    self.image = image
    isApp = url.pathExtension == "app"
    self.size = size
  }

  static func image(_ url: URL) -> NSImage? {
    url.pathExtension == "app"
      ? NSWorkspace.shared.icon(forFile: url.path) : NSImage(contentsOf: url)
  }

  var body: some View {
    Image(nsImage: image).resizable()
      .frame(width: isApp ? size * 1.25 : size, height: isApp ? size * 1.25 : size)
      .padding(isApp ? -size * 0.125 : 0)
  }
}
