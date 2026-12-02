import Foundation
import Synchronization

public struct AppEntry: Equatable, Sendable {
  public let url: URL
  /// The localized name Finder shows (e.g. "システム設定") and the bundle's file name
  /// ("System Settings"), so either one finds the app.
  public let names: [String]
  public let bundleID: String?

  public init(url: URL, names: [String], bundleID: String? = nil) {
    self.url = url
    self.names = names
    self.bundleID = bundleID
  }

  /// The key its settings are stored under. The bundle ID, because one app can show up at two
  /// paths: Safari is scanned at /Applications/Safari.app but runs from a Cryptex volume.
  public var settingsKey: String { bundleID ?? url.path }
}

public enum AppIndex {
  public static let defaultRoots: [URL] = [
    "/Applications",
    "/System/Applications",
    "/System/Library/CoreServices/Finder.app",
    NSHomeDirectory() + "/Applications",
  ].map { URL(fileURLWithPath: $0) }

  // shortcut: rescans the folders on every panel show (a few ms); watch them with FSEvents if
  // that ever shows up in the hotkey latency.
  public static func scan(
    roots: [URL] = defaultRoots, languages: [String] = Locale.preferredLanguages
  ) -> [AppEntry] {
    let bundles = roots.flatMap { root -> [URL] in
      guard root.pathExtension != "app" else {
        return FileManager.default.fileExists(atPath: root.path) ? [root] : []
      }
      guard
        let enumerator = FileManager.default.enumerator(
          at: root, includingPropertiesForKeys: nil,
          options: [.skipsPackageDescendants, .skipsHiddenFiles])
      else { return [] }
      return enumerator.compactMap { item -> URL? in
        guard let url = item as? URL else { return nil }
        // Apps nest at most a few folders deep (e.g. /Applications/Utilities).
        if enumerator.level > 3 { enumerator.skipDescendants() }
        return url.pathExtension == "app" ? url : nil
      }
    }
    let unique = Dictionary(bundles.map { ($0.resolvingSymlinksInPath().path, $0) }) { a, _ in a }
    // By path, so two scans of the same apps compare equal: a dictionary's order isn't fixed.
    return unique.values.sorted { $0.path < $1.path }.map { url in
      let shown = FileManager.default.displayName(atPath: url.path)
      let fileName = url.deletingPathExtension().lastPathComponent
      let localized = localizedName(of: url, languages: languages) ?? shown
      // Its name in the user's language first, as it's listed; found by the others too.
      let names = [localized, latin(localized, language: languages.first), shown, fileName]
        .compactMap { $0 }
      return AppEntry(
        url: url, names: names.enumerated().filter { names.firstIndex(of: $1) == $0 }.map(\.1),
        bundleID: bundleID(of: url))
    }
  }

  private static let localizedNames = Mutex<[String: String?]>([:])

  /// An app's name in the first of `languages` it has, read from the app itself: macOS answers
  /// names in a language the asking app has, and Ripcord has English alone. nil when it has none.
  /// shortcut: kept per path until Ripcord quits (reading 120 apps takes 90 ms), so an app
  /// renamed by an update shows its old name until then; key by Info.plist's date if that bites.
  static func localizedName(of app: URL, languages: [String]) -> String? {
    let key = app.path + "\n" + languages.joined(separator: ",")
    if let known = localizedNames.withLock({ $0[key] }) { return known }
    let resources = app.appending(path: "Contents/Resources")
    // Finder's rule: an app renamed in Finder, its file's name no longer the bundle's own, goes
    // by its file's name ("ChatGPT Classic" stays, though the bundle says "ChatGPT").
    let plist = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
    let fileName = app.deletingPathExtension().lastPathComponent
    let isOwnName = ["CFBundleName", "CFBundleDisplayName"].contains {
      plist?[$0] as? String == fileName
    }
    func name(_ strings: [String: Any]?) -> String? {
      let name = (strings?["CFBundleDisplayName"] ?? strings?["CFBundleName"]) as? String
      return name?.isEmpty == false ? name : nil
    }
    // Only a language the user lists: with none of them there, the system's pick is the app's
    // first, and a Mac in English would show 写真.
    func preferred(_ available: [String]) -> String? {
      let code = { (id: String) in Locale(identifier: id).language.languageCode }
      return Bundle.preferredLocalizations(from: available, forPreferences: languages).first {
        pick in languages.contains { code($0) == code(pick) }
      }
    }
    let found: String?
    // Apple's apps keep every language's in one table; others in a folder for each.
    if !isOwnName {
      found = nil
    } else if let table = NSDictionary(contentsOf: resources.appending(path: "InfoPlist.loctable"))
      as? [String: [String: Any]]
    {
      found = name(preferred(Array(table.keys)).flatMap { table[$0] })
    } else {
      let folders = ((try? FileManager.default.contentsOfDirectory(atPath: resources.path)) ?? [])
        .filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(".lproj".count)) }
      found = preferred(folders).flatMap {
        name(
          NSDictionary(contentsOf: resources.appending(path: "\($0).lproj/InfoPlist.strings"))
            as? [String: Any])
      }
    }
    localizedNames.withLock { $0[key] = found }
    return found
  }

  /// A name not in Latin letters as it's read, in them: メモ as "memo", 写真 as "shashin", so
  /// it's found without switching the keyboard, as Raycast finds it. nil for a name already Latin.
  static func latin(_ name: String, language: String?) -> String? {
    guard name.unicodeScalars.contains(where: { !$0.isASCII }) else { return nil }
    // By the language's own readings: a plain transform reads kanji as Chinese.
    let tokenizer = CFStringTokenizerCreate(
      nil, name as CFString, CFRangeMake(0, (name as NSString).length),
      kCFStringTokenizerUnitWordBoundary, Locale(identifier: language ?? "") as CFLocale)
    var read = ""
    while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
      read +=
        CFStringTokenizerCopyCurrentTokenAttribute(
          tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String ?? ""
    }
    let latin = (read.isEmpty ? name.applyingTransform(.toLatin, reverse: false) ?? "" : read)
      .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    return latin.isEmpty || latin == name ? nil : latin
  }

  /// Read from Info.plist directly: `Bundle(url:)` caches every bundle it opens for good.
  static func bundleID(of app: URL) -> String? {
    let plist = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
    return plist?["CFBundleIdentifier"] as? String
  }
}
