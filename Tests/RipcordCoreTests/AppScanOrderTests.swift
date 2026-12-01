import Foundation
import Testing

@testable import RipcordCore

/// The scan lists apps in one order every time, so comparing two scans of the same apps finds
/// nothing changed and the root search isn't rebuilt for nothing.
@Suite struct AppScanOrderTests {
  @Test func listsAppsByPathEveryTime() throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "ripcord-scan-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    for path in ["Zed.app", "Arc.app", "Utilities/Mail.app", "Notes.app", "Utilities/Chess.app"] {
      try FileManager.default.createDirectory(
        at: root.appending(path: path), withIntermediateDirectories: true)
    }

    let first = AppIndex.scan(roots: [root])
    let paths = first.map(\.url.path)
    #expect(paths.count == 5)
    #expect(paths == paths.sorted())
    for _ in 0..<20 { #expect(AppIndex.scan(roots: [root]) == first) }
  }
}
