import AppKit
import SwiftUI

/// A command's icon: a picture bundled in Resources/Icons, an app's icon, or a white glyph on a
/// colored tile; with a badge at the bottom right, a solid disc as Raycast draws them.
struct IconTile: View {
  enum Art {
    case glyph(String, Color)
    /// Resources/Icons/<name>.svg or .png: drawn icons, and Raycast store extensions' (MIT).
    case picture(String)
    case image(NSImage)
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
          // Sized and placed as the icon review drew it: 41% of the tile, near the corner.
          Glyph(badge.symbol, pointSize: side * 0.24)
            .foregroundStyle(.white)
            .frame(width: side * 0.41, height: side * 0.41)
            .background(badge.color, in: Circle())
            .padding(side * 0.0575)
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
