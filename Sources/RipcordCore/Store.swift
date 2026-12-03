import CryptoKit
import Foundation

/// The Store: the extensions ripcordapp/extensions lists in its index.json, and installing one
/// from that repository's archive into the extensions folder. The index and the archive come
/// from the network, so neither is trusted: an entry that doesn't read is left out, and an
/// archive is checked against its entry before anything of it is put in place.
public enum Store {
  /// The index format this Ripcord reads; an index of another is refused whole.
  public static let format = 1
  public static let indexURL = URL(
    string: "https://raw.githubusercontent.com/ripcordapp/extensions/main/index.json")!
  /// The repository at main, as one .tar.gz whose entries sit under `extensions-main/`.
  public static let archiveURL = URL(
    string: "https://codeload.github.com/ripcordapp/extensions/tar.gz/refs/heads/main")!
  /// The chip an official extension's row has in place of an author.
  public static let official = "Official"
  static let filesURL = "https://raw.githubusercontent.com/ripcordapp/extensions/main/"
  static let sourceURL = "https://github.com/ripcordapp/extensions/tree/main/"

  /// One extension in the index, as its manifest describes it.
  public struct Entry: Decodable, Equatable, Identifiable, Sendable {
    public let name: String
    public let title: String
    public var description: String = ""
    public var version: String = ""
    public var author: String = ""
    public let path: String
    public var permissions: [String] = []
    public var commands: [Command] = []
    /// Its icon's path in the repository.
    public var icon: String?
    /// The bundle identifier of the app it's for (Arc's, for Arc's commands); nil for one that
    /// needs no app. Ripcord offers it at the first launch only with that app installed.
    public var app: String?
    /// The categories the Store's filter lists it under, by Raycast's names.
    public var categories: [String] = []

    public var id: String { name }

    /// Whether the Store lists a newer version than the one installed, number by number, so
    /// 0.1.10 is newer than 0.1.9. A copy ahead of the list, as one tried from its own folder,
    /// isn't offered the older one as an update (#414). A version that isn't digits and dots
    /// can't be ordered, so there any other one listed is offered, as before.
    public func isNewer(than installed: String) -> Bool {
      let isPlain = { (version: String) in
        !version.isEmpty && version.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
      }
      guard isPlain(version), isPlain(installed) else { return version != installed }
      return version.compare(installed, options: .numeric) == .orderedDescending
    }

    public struct Command: Decodable, Equatable, Sendable {
      public let title: String
      public var description: String = ""

      public init(title: String, description: String = "") {
        self.title = title
        self.description = description
      }

      public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        title = try container.decode(String.self, forKey: .title)
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
      }

      private enum Key: String, CodingKey { case title, description }
    }

    public init(
      name: String, title: String, description: String = "", version: String = "",
      author: String = "", path: String, permissions: [String] = [], commands: [Command] = [],
      icon: String? = nil, app: String? = nil, categories: [String] = []
    ) {
      self.name = name
      self.title = title
      self.description = description
      self.version = version
      self.author = author
      self.path = path
      self.permissions = permissions
      self.commands = commands
      self.icon = icon
      self.app = app
      self.categories = categories
    }

    /// Only its name, title and path must be there; synthesized decoding would require every key.
    public init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: Key.self)
      name = try container.decode(String.self, forKey: .name)
      title = try container.decode(String.self, forKey: .title)
      path = try container.decode(String.self, forKey: .path)
      description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
      version = try container.decodeIfPresent(String.self, forKey: .version) ?? ""
      author = try container.decodeIfPresent(String.self, forKey: .author) ?? ""
      permissions = try container.decodeIfPresent([String].self, forKey: .permissions) ?? []
      commands = try container.decodeIfPresent([Command].self, forKey: .commands) ?? []
      icon = try container.decodeIfPresent(String.self, forKey: .icon)
      app = try container.decodeIfPresent(String.self, forKey: .app)
      categories = try container.decodeIfPresent([String].self, forKey: .categories) ?? []
    }

    private enum Key: String, CodingKey {
      case name, title, description, version, author, path, permissions, commands, icon, app
      case categories
    }

    /// Ripcord's own, as its author says: shown as "Official" where another's shows its author.
    public var isOfficial: Bool { author == "Ripcord" }

    public var iconURL: URL? { icon.flatMap { URL(string: Store.filesURL + $0) } }
    /// Its folder on GitHub, to read before installing.
    public var sourceURL: URL? { URL(string: Store.sourceURL + path) }
  }

  public enum Failure: Error, Equatable {
    /// The index is of a format this Ripcord doesn't read.
    case newerIndex(Int)
    case badIndex
    /// A name other than lowercase letters, digits and hyphens.
    case badName
    case cantExtract(String)
    case notInArchive
    /// The folder given has no ripcord.json that reads.
    case noManifest
    /// The archive's manifest names another extension than the index does.
    case nameMismatch
    /// The archive's manifest asks for other permissions than the index showed.
    case permissionsChanged
    /// The archive's folder holds a link, which could point outside it.
    case holdsLink
    /// What's installed under that name is a link, a folder being worked on: never replaced.
    case linkedInstead
    /// Its executable is named in a way the Store doesn't take, couldn't be fetched, or isn't
    /// the file its manifest says.
    case badBinary
    case cantFetch
    case binaryMismatch

    /// For the HUD.
    public var message: String {
      switch self {
      case .newerIndex: "The Store needs a newer Ripcord"
      case .badIndex: "The Store's list can't be read"
      case .badName: "Its name isn't one an extension can have"
      case .cantExtract(let reason): "Couldn't unpack it: \(reason)"
      case .notInArchive: "It isn't in the download"
      case .noManifest: "There's no ripcord.json Ripcord can read in that folder"
      case .nameMismatch: "The download holds another extension"
      case .permissionsChanged: "The download asks for other permissions than the Store showed"
      case .holdsLink: "The download holds a link, which extensions can't"
      case .linkedInstead:
        "A linked folder is installed under its name; uninstall it in Settings first"
      case .badBinary: "Its executable isn't one the Store installs"
      case .cantFetch: "Couldn't download its executable"
      case .binaryMismatch: "Its executable isn't the one that was published"
      }
    }
  }

  /// What the onboarding offers of `entries`: one for an app only with that app installed.
  public static func offered(_ entries: [Entry], isInstalled: (String) -> Bool) -> [Entry] {
    entries.filter { $0.app.map(isInstalled) ?? true }
  }

  /// The entries of `data`, an index; one that doesn't read, or has a bad name, is left out.
  public static func entries(from data: Data) throws -> [Entry] {
    struct Index: Decodable {
      let format: Int
      let extensions: [Lenient]
    }
    struct Lenient: Decodable {
      let entry: Entry?
      init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
    }
    guard let index = try? JSONDecoder().decode(Index.self, from: data) else {
      throw Failure.badIndex
    }
    guard index.format == format else { throw Failure.newerIndex(index.format) }
    return index.extensions.compactMap(\.entry).filter { isValidName($0.name) }
  }

  /// What the Store's filter picks besides All Categories: what's installed, or one category.
  public enum Filter: Hashable, Sendable {
    case installed
    case category(String)

    public var title: String {
      switch self {
      case .installed: "Installed"
      case .category(let name): name
      }
    }
  }

  /// The categories `entries` are in, each once, by name: the filter lists only these.
  public static func categories(of entries: [Entry]) -> [String] {
    Set(entries.flatMap(\.categories)).sorted {
      $0.localizedStandardCompare($1) == .orderedAscending
    }
  }

  /// Keeps `index`, index.json as fetched, at `file`, for the Store to list at once the next
  /// time it opens.
  public static func keep(_ index: Data, at file: URL) {
    try? FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? index.write(to: file, options: .atomic)
  }

  /// The entries of the index kept at `file`; nil with none there, or one that no longer reads.
  public static func kept(at file: URL) -> [Entry]? {
    (try? Data(contentsOf: file)).flatMap { try? entries(from: $0) }
  }

  public static func isValidName(_ name: String) -> Bool {
    name.wholeMatch(of: /[a-z0-9]+(-[a-z0-9]+)*/) != nil
  }

  /// Those of `entries` to install: not one `installed` at its version already or a newer
  /// one, which installing again would send to the Trash.
  public static func pending(_ entries: [Entry], installed: [String: String]) -> [Entry] {
    entries.filter { entry in installed[entry.name].map(entry.isNewer(than:)) ?? true }
  }

  /// Installs `entry` from `archive`, a downloaded .tar.gz of the repository, into `root`, as
  /// `root/<name>`, and returns that folder. Unpacked into a fresh temporary folder first, its
  /// folder is checked against the entry (name, permissions, no links) before it's put in place.
  /// One installed already under that name is an update, the old folder going through `trash`;
  /// a link there is refused, being someone's own folder. An executable its manifest names is
  /// fetched with `fetch` and checked before anything is put in place.
  @discardableResult
  public static func install(
    _ entry: Entry, archive: URL, into root: URL,
    fetch: (URL) throws -> Data = { try Data(contentsOf: $0) },
    trash: (URL) throws -> Void = {
      try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }
  ) throws -> URL {
    let files = FileManager.default
    // At the repository's top, or in its extensions folder, as Raycast's repository keeps them.
    guard isValidName(entry.name), [entry.name, "extensions/\(entry.name)"].contains(entry.path)
    else { throw Failure.badName }
    let work = files.temporaryDirectory.appending(path: "ripcord-store-\(UUID().uuidString)")
    try files.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: work) }
    try untar(archive, into: work)
    // The archive's one top folder (extensions-main), and the extension's folder in it.
    let tops = (try? files.contentsOfDirectory(atPath: work.path)) ?? []
    guard tops.count == 1 else { throw Failure.notInArchive }
    let folder = work.appending(path: tops[0]).appending(path: entry.path)
    var isFolder: ObjCBool = false
    guard files.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue,
      folder.standardizedFileURL.path.hasPrefix(work.standardizedFileURL.path + "/")
    else { throw Failure.notInArchive }
    guard let manifest = manifest(in: folder) else { throw Failure.notInArchive }
    guard manifest.name == entry.name else { throw Failure.nameMismatch }
    guard (manifest.permissions ?? []) == entry.permissions else {
      throw Failure.permissionsChanged
    }
    if let binary = manifest.binary {
      // Before it's written: a link for its folder would take it outside.
      if try holdsLink(folder) { throw Failure.holdsLink }
      try add(binary, to: folder, permissions: entry.permissions, fetch: fetch)
    }
    return try place(folder, named: entry.name, into: root, copying: false, trash: trash)
  }

  /// Where an executable may be fetched from: a release of the extensions repository, which
  /// only its maintainers and its CI can make.
  static let releasesURL = "https://github.com/ripcordapp/extensions/releases/download/"

  /// Fetches the executable `binary` names into `folder`, once it's a release's file bound for
  /// a place inside the folder, the extension declares `native`, and what comes has the SHA-256
  /// the manifest gives: a release changed after review installs nothing.
  private static func add(
    _ binary: ExtensionManifest.Binary, to folder: URL, permissions: [String],
    fetch: (URL) throws -> Data
  ) throws {
    guard permissions.contains("native"), binary.url.hasPrefix(releasesURL),
      !binary.url.contains(".."),
      let url = URL(string: binary.url), ExtensionManifest.isInside(binary.path)
    else { throw Failure.badBinary }
    guard let data = try? fetch(url) else { throw Failure.cantFetch }
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    guard digest == binary.sha256.lowercased() else { throw Failure.binaryMismatch }
    let file = folder.appending(path: binary.path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
  }

  /// Installs the extension in `folder`, a folder of the user's own (`ripcord ext install`),
  /// by copying it into `root` under the name its manifest gives; the folder itself stays. It's
  /// checked as a download is: a name of lowercase letters, digits and hyphens, no links inside,
  /// never over a linked folder.
  @discardableResult
  public static func install(
    folder: URL, into root: URL,
    trash: (URL) throws -> Void = {
      try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }
  ) throws -> URL {
    guard let manifest = manifest(in: folder) else { throw Failure.noManifest }
    guard isValidName(manifest.name) else { throw Failure.badName }
    return try place(folder, named: manifest.name, into: root, copying: true, trash: trash)
  }

  /// The manifest in `folder`, if it reads.
  public static func manifest(in folder: URL) -> ExtensionManifest? {
    (try? Data(contentsOf: folder.appending(path: "ripcord.json"))).flatMap {
      try? JSONDecoder().decode(ExtensionManifest.self, from: $0)
    }
  }

  /// Puts `folder` in `root` as `name`, moved or copied, once it holds no links; one installed
  /// there already goes through `trash`, unless it's a link, which is refused.
  private static func place(
    _ folder: URL, named name: String, into root: URL, copying: Bool,
    trash: (URL) throws -> Void
  ) throws -> URL {
    let files = FileManager.default
    if try holdsLink(folder) { throw Failure.holdsLink }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let destination = root.appending(path: name)
    let installed =
      try? files.attributesOfItem(atPath: destination.path)[.type] as? FileAttributeType
    if installed == .typeSymbolicLink { throw Failure.linkedInstead }
    // A copy is made before anything is trashed, so installing the installed folder itself
    // keeps it; on the same volume, so the move in is a rename.
    var source = folder
    var staging: URL?
    if copying {
      let work = try files.url(
        for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: root, create: true)
      staging = work
      source = work.appending(path: name)
      try files.copyItem(at: folder, to: source)
    }
    defer { staging.map { try? files.removeItem(at: $0) } }
    if installed != nil { try trash(destination) }
    try files.moveItem(at: source, to: destination)
    return destination
  }

  private static func untar(_ archive: URL, into folder: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    // No absolute paths or "..": bsdtar refuses them unless -P is given.
    process.arguments = ["-xzf", archive.path, "-C", folder.path]
    let errors = Pipe()
    process.standardError = errors
    do {
      try process.run()
    } catch {
      throw Failure.cantExtract(error.localizedDescription)
    }
    let output = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let line = String(decoding: output, as: UTF8.self).split(separator: "\n").last
      throw Failure.cantExtract(line.map(String.init) ?? "tar exited \(process.terminationStatus)")
    }
  }

  private static func holdsLink(_ folder: URL) throws -> Bool {
    let files = FileManager.default
    guard let walk = files.enumerator(atPath: folder.path) else { return false }
    for case let path as String in walk {
      let type = try files.attributesOfItem(atPath: folder.appending(path: path).path)[.type]
      if type as? FileAttributeType == .typeSymbolicLink { return true }
    }
    return false
  }
}

/// What the Store does to an extension, by name.
public enum StoreAction: Equatable, Hashable, Sendable {
  case details(String)
  case install(String)
  /// `confirmed` once the user has said yes.
  case uninstall(String, confirmed: Bool = false)
  case viewSource(String)
}

extension Search {
  /// The Store's list: each extension the index has, by title, whose title or description holds
  /// what's typed; one installed is marked, one of another version marked as an update.
  /// `icon` is where its icon is kept, once fetched. With a `filter`, only those installed (one
  /// with an update too), or those in its category.
  public static func storeSections(
    for query: String, entries: [Store.Entry], installed: [String: String],
    filter: Store.Filter? = nil, icon: (String) -> URL?
  ) -> [SearchSection] {
    let typed = query.trimmingCharacters(in: .whitespaces)
    let rows = entries.filter {
      switch filter {
      case nil: true
      case .installed: installed[$0.name] != nil
      case .category(let category): $0.categories.contains(category)
      }
    }
    .filter {
      typed.isEmpty || $0.title.localizedStandardContains(typed)
        || $0.description.localizedStandardContains(typed)
    }
    .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    .map { entry in
      var row = SearchResult(
        id: "store:\(entry.name)", title: entry.title, subtitle: entry.description, keyword: nil,
        kind: .storeExtension, action: .store(.details(entry.name)), thumbnail: icon(entry.name))
      row.status = installed[entry.name].map { entry.isNewer(than: $0) ? "Update" : "Installed" }
      // One of the Store's own has a mark beside its title; another's row ends in its author.
      row.tags = entry.isOfficial || entry.author.isEmpty ? [] : [entry.author]
      row.isOfficial = entry.isOfficial
      row.menu = storeMenu(
        entry, installed: installed[entry.name], primary: "Show Details",
        action: .store(.details(entry.name)))
      return row
    }
    return rows.isEmpty ? [] : [SearchSection(title: "All Extensions", results: rows)]
  }

  /// The one row behind an extension's details, whose Return installs it, updates it, or for
  /// one installed as new as that, opens its page in Settings; ⌘K uninstalls one installed.
  public static func storeDetailRow(_ entry: Store.Entry, installed: String?, icon: URL?)
    -> SearchResult
  {
    let primary: (String, SearchResult.Action) =
      switch installed {
      case nil: ("Install Extension", .store(.install(entry.name)))
      case let installed? where entry.isNewer(than: installed):
        ("Update Extension", .store(.install(entry.name)))
      default: ("Open Extension Settings", .configure("extension:\(entry.name)"))
      }
    var row = SearchResult(
      id: "store-detail:\(entry.name)", title: entry.title, subtitle: entry.description,
      keyword: nil, kind: .storeExtension, action: primary.1, thumbnail: icon)
    row.menu = storeMenu(entry, installed: installed, primary: primary.0, action: primary.1)
    return row
  }

  private static func storeMenu(
    _ entry: Store.Entry, installed: String?, primary: String, action: SearchResult.Action
  ) -> [MenuAction] {
    // Settings' gear for one installed and up to date; a download for one to install or update.
    let symbol = if case .configure = action { "gearshape" } else { "square.and.arrow.down" }
    var menu = [MenuAction(title: primary, symbol: symbol, shortcut: "↵", action: action)]
    menu.append(
      MenuAction(
        title: "View Source", symbol: "arrow.up.forward.app", shortcut: "⌘O",
        action: .store(.viewSource(entry.name)), startsSection: true))
    if installed != nil {
      menu.append(
        MenuAction(
          title: "Uninstall Extension…", symbol: "trash", shortcut: "⌃X",
          action: .store(.uninstall(entry.name)), isDestructive: true, startsSection: true))
    }
    return menu
  }
}
