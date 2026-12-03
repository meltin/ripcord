import Foundation

/// An installed extension's `ripcord.json`, as docs/design/extensions.md describes it. Only what
/// `list`, `run`, `form`, `calendar` and `background` commands need is read so far; other modes
/// are left out of the root search.
public struct ExtensionManifest: Decodable, Equatable, Sendable {
  public let apiVersion: Int
  public let name: String
  public let title: String
  /// One line under its title in Settings, and later the Store.
  public var description: String? = nil
  public var version: String? = nil
  public var author: String? = nil
  public var icon: String? = nil
  /// The bundle identifier of the app it's for, when it's for one.
  public var app: String? = nil
  /// What it says it does (`network`, `exec`, `files:<path>`…), shown before it's installed.
  public var permissions: [String]? = nil
  public var preferences: [Preference]? = nil
  /// A compiled executable the Store fetches when it installs the extension, its folder in the
  /// repository holding only what's written by hand.
  @LenientKey public var binary: Binary? = nil
  public let commands: [Command]

  public struct Binary: Decodable, Equatable, Sendable {
    /// Where it goes in the extension's folder: `bin/color-picker`.
    public let path: String
    /// The release file it's fetched from, and the SHA-256 it must have, in hex.
    public let url: String
    public let sha256: String
  }

  public struct Command: Decodable, Equatable, Sendable {
    public let name: String
    public let title: String
    public var description: String? = nil
    public var keyword: String? = nil
    public let mode: String
    /// The executable, relative to the extension's folder, and its arguments, split at spaces.
    public let run: String
    /// Its fields beside the search bar, as a Script Command's.
    public var arguments: [Argument]? = nil
    /// Seconds it may take to answer, up to 10; 2 when left out.
    public var timeout: Double? = nil
    /// What Return on a `run` command is called in the footer and ⌘K: "Paste Dummy Text".
    public var action: String? = nil
    /// A `run` command's second way, on ⌘Return, by its title: "Copy Dummy Text". It runs the
    /// command with `"action": "alternate"`.
    public var alternate: String? = nil
    /// A line shown over the screen while a `run` command runs: "Cloning…".
    public var running: String? = nil
    /// A `list` command that searches by itself: asked again for what's typed while its list is
    /// open, its rows shown as it answers them.
    @LenientKey public var live: Bool? = nil
    /// A `run` command's picture, a file in the extension's folder: the panel stays and shows it
    /// while the command runs, as Color Picker's Color Wheel shows its wheel under the loupe.
    @LenientKey public var image: String? = nil
    /// A `background` command's executable that puts right what its process set, written as
    /// `run` is: run once the process has ended, however it did.
    @LenientKey public var cleanup: String? = nil
    /// A `background` command that starts as Ripcord does while the checkbox preference of this
    /// name is on, as Coffee's Start Caffeination When Ripcord Starts.
    @LenientKey public var launch: String? = nil
  }

  /// Whether `path` stays inside the extension's folder: relative, with no `.`, `..` or empty
  /// part.
  static func isInside(_ path: String) -> Bool {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    return parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
  }

  /// A field: a Script Command's argument (`type`, `placeholder`, `optional`, a dropdown's
  /// `data`), and the `name` its value goes under in the request's `arguments`.
  public struct Argument: Decodable, Equatable, Sendable {
    public let name: String
    public let field: ScriptCommand.Argument
    /// A dropdown whose choices are a `folders` preference's, as set now, in place of `data`.
    public var preference: String? = nil

    public init(name: String, field: ScriptCommand.Argument) {
      self.name = name
      self.field = field
    }

    public init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: Key.self)
      name = try container.decode(String.self, forKey: .name)
      preference = try container.decodeIfPresent(String.self, forKey: .preference)
      field = try ScriptCommand.Argument(from: decoder)
    }

    private enum Key: String, CodingKey { case name, preference }
  }

  public struct Preference: Decodable, Equatable, Sendable {
    public let name: String
    /// Its label in Settings; the name when left out.
    public var title: String? = nil
    /// `text` or `file`, both a text field so far, `app`, a dropdown of the installed apps
    /// whose value is the app's path, `dropdown`, one of its `data`, `folders`, a list of
    /// folders with Add Folder… whose value is their paths, comma-separated, `number`, a
    /// stepper from `min` to `max`, or `checkbox`, a switch whose value is `true` or `false`.
    public var type: String? = nil
    public var min: Int? = nil
    public var max: Int? = nil
    /// A dropdown's choices.
    public var data: [ScriptCommand.Argument.Option]? = nil
    /// One line under its title in Settings.
    public var description: String? = nil
    public var `default`: String? = nil
  }
}

/// One of an installed extension's commands, as the root search lists it.
public struct ExtensionCommand: Equatable, Sendable {
  public let folder: URL
  public let manifest: ExtensionManifest
  public let command: ExtensionManifest.Command
  /// The app it's for, when that's installed, to draw the app's own icon; else the extension's
  /// icon file, when it names one that's there.
  public let icon: URL?
  /// Its extension's data folder, each run's `RIPCORD_DATA`; nil for one not scanned with a
  /// place for them, which gets none.
  public var data: URL? = nil

  init(folder: URL, manifest: ExtensionManifest, command: ExtensionManifest.Command) {
    // Found once, here: finding the app asks the system, and the root search reads it per key.
    self.init(
      folder: folder, manifest: manifest, command: command,
      icon: Self.icon(of: manifest, in: folder, appURL: Self.appURL))
  }

  init(folder: URL, manifest: ExtensionManifest, command: ExtensionManifest.Command, icon: URL?) {
    self.folder = folder
    self.manifest = manifest
    self.command = command
    self.icon = icon
  }

  /// The file a `run` command's `image` names, when that's a place inside the folder; whether
  /// it reads as a picture is the caller's to see.
  public var image: URL? {
    guard command.mode == "run", let path = command.image, ExtensionManifest.isInside(path)
    else { return nil }
    return folder.appending(path: path)
  }

  /// The API version this Ripcord speaks; a manifest asking for another is left out.
  public static let apiVersion = 1

  /// How long it may take to answer: what its manifest asks, within 0.1–10 seconds, as a form's
  /// submit may take 10; the runner's 2 when it asks nothing.
  public var timeout: TimeInterval {
    // A `run` command shows nothing that waits on it, so it may take as long as a clone does.
    command.timeout.map { min(max($0, 0.1), command.mode == "run" ? 600 : 10) }
      ?? ExtensionRunner.timeout
  }

  /// Its alias, hotkey and favorite are kept under this.
  public var settingsKey: String { "extension:\(manifest.name)/\(command.name)" }

  /// Whether a list it answered for `asked` is the one to show while `typed` is in the search
  /// field: a live command's only for what's typed now, more typed since being asked for by
  /// itself; any other's always, as Ripcord filters it.
  public func shows(answerFor asked: String, typed: String) -> Bool {
    command.live != true || asked == typed
  }

  /// What its list is asked for while `typed` is in the search field: that for a live command,
  /// nothing for any other, which Ripcord filters.
  public func query(for typed: String) -> String { command.live == true ? typed : "" }

  /// Its ⌘K actions when it names Return's or has a second way; nil for the usual ones.
  public var ownMenu: [MenuAction]? {
    guard command.mode == "run", command.action != nil || command.alternate != nil else {
      return nil
    }
    let primary = MenuAction(
      title: command.action ?? "Open Command", symbol: "return", shortcut: "↵",
      action: .openExtension(settingsKey))
    let second = command.alternate.map {
      MenuAction(
        title: $0, symbol: "doc.on.doc", shortcut: "⌘↵", action: .extensionAlternate(settingsKey))
    }
    return [primary] + [second].compactMap { $0 } + [.configure(settingsKey)]
  }

  /// The whole extension's switch is kept under this, as a command's is under its own.
  public static func settingsKey(of manifest: ExtensionManifest) -> String {
    "extension:\(manifest.name)"
  }

  /// The commands the root search lists: not those of an extension for an app (`app`) that isn't
  /// on this Mac, as the built-in commands for an app were hidden without it.
  public static func listed(_ commands: [ExtensionCommand], appURL: (String) -> URL?)
    -> [ExtensionCommand]
  {
    commands.filter { $0.manifest.app.map { appURL($0) != nil } ?? true }
  }

  /// Where the app with a bundle identifier is; the app sets it, as only it can ask the system.
  public nonisolated(unsafe) static var appURL: @Sendable (String) -> URL? = { _ in nil }

  static func icon(of manifest: ExtensionManifest, in folder: URL, appURL: (String) -> URL?)
    -> URL?
  {
    if let app = manifest.app.flatMap(appURL) { return app }
    return manifest.icon.map { folder.appending(path: $0) }.flatMap {
      FileManager.default.fileExists(atPath: $0.path) ? $0 : nil
    }
  }

  /// The executable and its arguments; nil when `run` is empty or leaves the folder.
  public var executable: (url: URL, arguments: [String])? { executable(command.run) }

  /// A `background` command's `cleanup`, read as `run` is; nil without one.
  public var cleanup: (url: URL, arguments: [String])? {
    command.mode == "background" ? command.cleanup.flatMap(executable) : nil
  }

  private func executable(_ run: String) -> (url: URL, arguments: [String])? {
    let parts = run.split(separator: " ").map(String.init)
    guard let first = parts.first else { return nil }
    let url = folder.appending(path: first).standardizedFileURL
    guard url.path.hasPrefix(folder.standardizedFileURL.path + "/") else { return nil }
    return (url, Array(parts.dropFirst()))
  }

  /// Its fields, for the panel to show beside the search bar.
  public func fields(preferences set: [String: String] = [:], home: String = NSHomeDirectory())
    -> [ScriptCommand.Argument]
  {
    (command.arguments ?? []).map { argument in
      guard let name = argument.preference else { return argument.field }
      // Each folder shown from ~, its full path the value.
      let folders = Self.folders(
        set[name] ?? manifest.preferences?.first { $0.name == name }?.default ?? "")
      var field = argument.field
      field.data = folders.map { folder in
        let path = folder == "~" || folder.hasPrefix("~/") ? home + folder.dropFirst() : folder
        return .init(title: Search.tildePath(path, home: home), value: path)
      }
      return field
    }
  }

  /// A `folders` preference's value as its folders: comma-separated, as Settings writes it.
  public static func folders(_ value: String) -> [String] {
    value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
  }

  /// What the fields hold, by name, as the panel shows them: one left alone is "", a dropdown
  /// too, which shows its placeholder then (a Script Command's takes its first choice); and the
  /// first required one that's empty, to ask for instead of running.
  public func arguments(from values: [String]) -> (named: [String: String], missing: Int?) {
    let fields = command.arguments ?? []
    let resolved = fields.indices.map { values.indices.contains($0) ? values[$0] : "" }
    let missing = fields.indices.first { fields[$0].field.isRequired && resolved[$0].isEmpty }
    let named = Dictionary(
      zip(fields.map(\.name), resolved).map { ($0, $1) }, uniquingKeysWith: { first, _ in first })
    return (named, missing)
  }

  /// What the executable reads on stdin: preferences as set in Settings (`set`), else at their
  /// defaults, `~` expanded, a checkbox without either `false`; a row's `run` action adds its
  /// `action` name and `data`, as a form's submit does. `lines` says this run's answers are read
  /// as they come, with something to stop it: only then is it in the request. `resume` is in a
  /// `background` command's when Ripcord starts again what was on as it last went.
  public func request(
    query: String, arguments: [String: String] = [:], preferences set: [String: String] = [:],
    action: String? = nil, data: JSONValue? = nil, lines: Bool = false,
    dates: ExtensionDates? = nil, resume: ExtensionResume? = nil,
    running: [String: ExtensionRunning]? = nil, home: String = NSHomeDirectory()
  ) -> Data {
    // Its extension's background commands that are on, in every request; left out with none.
    let running = running ?? Self.running(manifest.name)
    let preferences = Dictionary(
      (manifest.preferences ?? []).compactMap { preference in
        let unset = preference.type == "checkbox" ? "false" : nil
        return (set[preference.name] ?? preference.default ?? unset).map { value in
          (
            preference.name,
            value == "~" || value.hasPrefix("~/") ? home + value.dropFirst() : value
          )
        }
      }, uniquingKeysWith: { first, _ in first })
    let request = ExtensionRequest(
      apiVersion: Self.apiVersion, command: command.name, query: query, arguments: arguments,
      preferences: preferences, lines: lines ? true : nil, dates: dates, resume: resume,
      running: running.isEmpty ? nil : running, action: action, data: data)
    let encoder = JSONEncoder()
    // Slashes as they are, so a script can take a path out with sed.
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return (try? encoder.encode(request)) ?? Data()
  }

  /// The `list`, `run`, `form`, `calendar` and `background` commands of the extensions in `root`'s
  /// folders, by folder name; a folder without a readable manifest, or one for another API
  /// version, is left out. `data` is where their data folders go, each under its extension's
  /// name; without it they have none.
  public static func scan(_ root: URL, data dataRoot: URL? = nil) -> [ExtensionCommand] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    return names.sorted().filter { !$0.hasPrefix(".") }.flatMap { name -> [ExtensionCommand] in
      let folder = root.appending(path: name, directoryHint: .isDirectory)
      guard let data = try? Data(contentsOf: folder.appending(path: "ripcord.json")),
        let manifest = try? JSONDecoder().decode(ExtensionManifest.self, from: data),
        manifest.apiVersion == apiVersion
      else { return [] }
      // Once for the extension, whose commands share it.
      let icon = icon(of: manifest, in: folder, appURL: appURL)
      let known = ["list", "run", "form", "calendar", "background"]
      // Only a name that is one folder's, as the Store installs: a linked one's could leave it.
      let isOne = ExtensionManifest.isInside(manifest.name) && !manifest.name.contains("/")
      let own = isOne ? dataRoot : nil
      return manifest.commands.filter { known.contains($0.mode) }.map {
        var command = ExtensionCommand(folder: folder, manifest: manifest, command: $0, icon: icon)
        command.data = own?.appending(path: manifest.name, directoryHint: .isDirectory)
        return command
      }
    }
  }

  /// Takes an installed extension away, by its own kind rather than what it points at: a folder
  /// linked in (as one being written is) loses only its link, so the folder linked to stays; a
  /// folder of its own goes to the Trash, through `trash`.
  public static func uninstall(
    _ folder: URL,
    trash: (URL) throws -> Void = {
      try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }
  ) throws {
    // Without the trailing slash a folder's URL carries, which would follow the link.
    var path = folder.path(percentEncoded: false)
    while path.count > 1, path.hasSuffix("/") { path.removeLast() }
    let type = try FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType
    if type == .typeSymbolicLink {
      try FileManager.default.removeItem(atPath: path)
    } else {
      try trash(URL(fileURLWithPath: path, isDirectory: true))
    }
  }

  /// Where extensions are installed.
  public static func root(home: String = NSHomeDirectory()) -> URL {
    URL(fileURLWithPath: home + "/.config/ripcord/extensions", isDirectory: true)
  }

  /// Where extensions keep what must outlive an update, a folder each: beside `root`, whose
  /// folders the Store replaces.
  public static func dataRoot(home: String = NSHomeDirectory()) -> URL {
    URL(fileURLWithPath: home + "/.config/ripcord/data", isDirectory: true)
  }
}

/// An installed extension, for its page in Settings: its folder, manifest, and the commands
/// Ripcord runs.
public struct InstalledExtension: Identifiable, Equatable, Sendable {
  public let folder: URL
  public let manifest: ExtensionManifest
  public let commands: [ExtensionCommand]

  public var id: String { manifest.name }
  /// Its switch, as a command's is kept.
  public var settingsKey: String { ExtensionCommand.settingsKey(of: manifest) }
  public var icon: URL? { commands.first?.icon }

  /// The extensions in `root`, by folder name, each with the commands Ripcord runs.
  public static func scan(_ root: URL) -> [InstalledExtension] {
    let commands = ExtensionCommand.scan(root)
    var folders: [URL] = []
    for command in commands where !folders.contains(command.folder) {
      folders.append(command.folder)
    }
    return folders.compactMap { folder in
      let own = commands.filter { $0.folder == folder }
      return own.first.map {
        InstalledExtension(folder: folder, manifest: $0.manifest, commands: own)
      }
    }
  }
}

struct ExtensionRequest: Encodable {
  let apiVersion: Int
  let command: String
  let query: String
  let arguments: [String: String]
  let preferences: [String: String]
  /// True, and left out otherwise, when this run's answers are read in lines as they come and
  /// something can stop it: what Clean Keyboard waits for to lock the keyboard.
  var lines: Bool? = nil
  /// The days picked on a `calendar` command's calendar; left out of every other request.
  var dates: ExtensionDates? = nil
  /// In a `background` command's request when it's started again at launch; left out otherwise.
  var resume: ExtensionResume? = nil
  /// The extension's background commands that are on, by name; left out with none.
  var running: [String: ExtensionRunning]? = nil
  /// Left out of a plain request, as nil is.
  var action: String? = nil
  var data: JSONValue? = nil
}

/// Any JSON, kept as it came: a `run` action's or a form's `data`, handed back to its command.
public enum JSONValue: Codable, Equatable, Sendable {
  case null
  case bool(Bool)
  /// Apart from `number`, so an id past 2^53 comes back whole.
  case integer(Int)
  /// Past Int64.max, as an unsigned 64-bit id is.
  case unsigned(UInt64)
  case number(Double)
  case string(String)
  case array([JSONValue])
  case object([String: JSONValue])

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Int.self) {
      self = .integer(value)
    } else if let value = try? container.decode(UInt64.self) {
      self = .unsigned(value)
    } else if let value = try? container.decode(Double.self) {
      self = .number(value)
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode([JSONValue].self) {
      self = .array(value)
    } else {
      self = .object(try container.decode([String: JSONValue].self))
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null: try container.encodeNil()
    case .bool(let value): try container.encode(value)
    case .integer(let value): try container.encode(value)
    case .unsigned(let value): try container.encode(value)
    case .number(let value): try container.encode(value)
    case .string(let value): try container.encode(value)
    case .array(let value): try container.encode(value)
    case .object(let value): try container.encode(value)
    }
  }
}

/// A key the contract gained later, read when it's there and reads: one of another type is as
/// one left out, so it never costs the manifest or the answer it's in, as a key an older Ripcord
/// doesn't know costs nothing there.
@propertyWrapper
public struct LenientKey<Value: Decodable & Equatable & Sendable>: Decodable, Equatable, Sendable {
  public var wrappedValue: Value?

  public init(wrappedValue: Value? = nil) { self.wrappedValue = wrappedValue }

  public init(from decoder: Decoder) { wrappedValue = try? Value(from: decoder) }
}

extension KeyedDecodingContainer {
  /// What the synthesized decoding calls for such a key: nothing there is nil too.
  func decode<Value>(_ type: LenientKey<Value>.Type, forKey key: Key) -> LenientKey<Value> {
    (try? decodeIfPresent(type, forKey: key)) ?? LenientKey()
  }
}

/// What a `list` command answers.
public struct ExtensionList: Decodable, Equatable, Sendable {
  /// No rows: a list's screen before its command has answered.
  public static let empty = ExtensionList(sections: [])

  public let sections: [Section]
  /// The search field's words; "Search <extension>…" without.
  public var placeholder: String? = nil
  /// What the list says with no rows, and with none that match, where `{query}` is what's typed;
  /// Ripcord's own words without.
  public var empty: String? = nil
  public var noMatch: String? = nil
  /// The heading over `empty` in a list with no rows, in the place of "No Results", as Clean
  /// Keyboard's countdown is.
  @LenientKey public var emptyTitle: String? = nil
  /// `contains` keeps the rows that hold what's typed, in the list's order, as a built-in list
  /// of a file's lines did; without it rows match fuzzily, the best first.
  public var match: String? = nil

  public struct Section: Decodable, Equatable, Sendable {
    public var title: String? = nil
    /// After the title and dimmer, as the "3 bookmarks" of a group in Raycast's bookmarks.
    @LenientKey public var subtitle: String? = nil
    public let items: [Item]
  }

  public struct Item: Decodable, Equatable, Sendable {
    public let id: String
    public let title: String
    public var subtitle: String? = nil
    public var keywords: [String]? = nil
    public var tags: [String]? = nil
    /// Text at the row's right end, cut at its head when long, as a folder's path is shown;
    /// a row is found by what it holds too, a pasted path matching its `~` form.
    public var accessory: String? = nil
    /// Its own icon in place of the extension's: a dot in a named color, or a swatch of any.
    public var icon: Icon? = nil
    public var actions: [Action]? = nil
  }

  public struct Icon: Decodable, Equatable, Sendable {
    /// A filled dot in this color, as Raycast marks an HTTP status by its class.
    public var dot: String? = nil
    /// A swatch of this color, `#RRGGBB`; it wins over `dot`.
    @LenientKey public var color: String? = nil
    /// A glyph on a tile, as a built-in row's, by a name in Ripcord's icon table, as an action's
    /// `icon`; `color` and `dot` win over it, and one the table doesn't have leaves the
    /// extension's icon.
    @LenientKey public var name: String? = nil
    /// A web address whose site's favicon is the row's icon once it's fetched, as a Quicklink's
    /// is, over the rest; until then, and with link previews off in Settings, the rest draws.
    /// Asked row by row: a list of pages someone visited mustn't call on every site in it.
    @LenientKey public var link: String? = nil

    /// The colors a dot takes; another name leaves the extension's icon.
    public static let dotColors = [
      "blue", "green", "yellow", "orange", "red", "purple", "pink", "gray",
    ]

    /// A color as `#RRGGBB` in capitals, from six hex digits with or without the `#`; nil for
    /// anything else, which leaves a row the extension's icon, and a line over the screen bare.
    public static func hex(_ color: String?) -> String? {
      guard let digits = color.map({ $0.hasPrefix("#") ? $0.dropFirst() : Substring($0) }),
        digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit })
      else { return nil }
      return "#" + digits.uppercased()
    }
  }

  public struct Action: Decodable, Equatable, Sendable {
    public let title: String
    /// `open`, `reveal`, `copy`, `paste`, `run`, `menu` or `background` so far; an action of
    /// another type is left out.
    public let type: String
    /// Its icon in the menu, by a name in Ripcord's icon table (`pencil`, `link`, `folder`); its
    /// type's own without one, or with a name the table doesn't have.
    public var icon: String? = nil
    /// A line above it in the menu, setting it apart from the actions before.
    public var section: Bool? = nil
    public var target: String? = nil
    /// The app an `open` opens its target in, by its path; the target's default app without one.
    public var app: String? = nil
    public var text: String? = nil
    /// A `menu`'s own actions, opened where the row's were; a `menu` among them is left out.
    @LenientKey public var actions: [Action]? = nil
    /// What a `run` asks of its command, by name, and what it hands back with it; a `run`
    /// without a name is left out.
    public var action: String? = nil
    public var data: JSONValue? = nil
    /// The `background` command of the same extension a `background` action starts, by name, and
    /// the arguments it starts with.
    @LenientKey public var command: String? = nil
    @LenientKey public var arguments: [String: String]? = nil
    /// `destructive` draws it red in the menu, and its question's answer.
    public var style: String? = nil
    /// Asked before a `run`, in the panel's own card.
    public var confirm: String? = nil
    /// Its own keys, as `cmd+shift+c` or `⇧⌘C`: modifiers of `ctrl`, `opt`, `shift` and `cmd`,
    /// then one key. The first action is Return's and the second ⌘Return's without it.
    public var shortcut: String? = nil

    /// `shortcut` as the menu writes one (`⇧⌘C`); nil for one that doesn't read, has no ⌘ or ⌃
    /// (a plain key is typed into the search; Return takes ⌥ or ⇧ alone), or is the panel's own.
    public var keys: String? {
      let names: [Character: String] = ["⌃": "ctrl+", "⌥": "opt+", "⇧": "shift+", "⌘": "cmd+"]
      let spelled = shortcut.map { $0.map { names[$0] ?? String($0) }.joined() }
      guard let parts = spelled?.lowercased().split(separator: "+").map(String.init),
        let key = parts.last, key.count == 1 || key == "return"
      else { return nil }
      let glyphs = ["ctrl": "⌃", "opt": "⌥", "shift": "⇧", "cmd": "⌘"]
      let modifiers = Set(parts.dropLast())
      guard modifiers.count == parts.count - 1, modifiers.isSubset(of: glyphs.keys),
        // Return with any of them is a row's, never the search's text.
        modifiers.contains("cmd") || modifiers.contains("ctrl")
          || (key == "return" && !modifiers.isEmpty)
      else { return nil }
      let keys =
        ["ctrl", "opt", "shift", "cmd"].filter(modifiers.contains).compactMap { glyphs[$0] }
        .joined() + (key == "return" ? "↵" : key.uppercased())
      // The panel's, ⌘↵ the second action's, and the text's, which reach a field before a row.
      let reserved = ["⌘K", "⌘P", "⌘,", "⌘↵", "⌘X", "⌘V", "⌘A", "⌘Z", "⇧⌘Z"]
      return reserved.contains(keys) ? nil : keys
    }
  }
}

/// A menu a row's `run` action answers, shown in the action menu's place: Move to Group's groups.
public struct ExtensionMenu: Decodable, Equatable, Sendable {
  public var title: String? = nil
  public let actions: [ExtensionList.Action]
}

/// A question a `run` action answers once it has looked: asked in the panel's card, and on yes
/// its `action`, a `run`, runs; its title is the button's.
public struct ExtensionConfirm: Decodable, Equatable, Sendable {
  public let title: String
  public var message: String? = nil
  public let action: ExtensionList.Action
}

/// A form a command answers, for the panel to draw.
public struct ExtensionForm: Decodable, Equatable, Sendable {
  /// The footer's name for it; the command's title when left out.
  public var title: String? = nil
  /// The ⌘Return button's title; "Submit" when left out.
  public var submit: String? = nil
  /// Handed back with what's submitted.
  public var data: JSONValue? = nil
  /// Those Ripcord draws: one of another type, or without a name to go under, is left out.
  public let fields: [Field]

  public struct Field: Decodable, Equatable, Sendable {
    /// What its value goes under in the submit's `arguments`; a separator has none.
    public var name: String? = nil
    /// `text`, `textarea`, `dropdown`, `checkbox` or `separator` so far.
    public let type: String
    /// Its label, in the column on the left.
    public var title: String? = nil
    public var placeholder: String? = nil
    /// The words beside a checkbox.
    public var label: String? = nil
    /// What it holds as the form opens; `true` or `false` for a checkbox.
    public var value: String? = nil
    /// A dropdown's choices.
    public var options: [Option]? = nil
    /// Shown only while each field named here holds this value, as a New Group name is asked
    /// for only once New Group… is chosen. Hidden, it's submitted as it is all the same.
    public var when: [String: String]? = nil
  }

  public struct Option: Decodable, Equatable, Sendable {
    public let title: String
    public let value: String
    /// A line above it in the dropdown, as New Group… is set apart from the groups there are.
    public var section: Bool? = nil
  }

  public init(
    title: String? = nil, submit: String? = nil, data: JSONValue? = nil, fields: [Field]
  ) {
    self.title = title
    self.submit = submit
    self.data = data
    self.fields = fields
  }

  public init(from decoder: Decoder) throws {
    /// A field that doesn't read is left out by itself, the others staying.
    struct Lenient: Decodable {
      let field: Field?
      init(from decoder: Decoder) { field = try? Field(from: decoder) }
    }
    let container = try decoder.container(keyedBy: Key.self)
    title = try container.decodeIfPresent(String.self, forKey: .title)
    submit = try container.decodeIfPresent(String.self, forKey: .submit)
    data = try container.decodeIfPresent(JSONValue.self, forKey: .data)
    fields = try container.decode([Lenient].self, forKey: .fields).compactMap(\.field).filter {
      $0.type == "separator"
        || ["text", "textarea", "dropdown", "checkbox"].contains($0.type)
          && $0.name?.isEmpty == false
    }
    // Only lines, or nothing: there's nothing to fill in or submit.
    guard fields.contains(where: { $0.name != nil && $0.type != "separator" }) else {
      throw DecodingError.dataCorruptedError(
        forKey: .fields, in: container, debugDescription: "no field Ripcord draws")
    }
  }

  private enum Key: String, CodingKey { case title, submit, data, fields }

  /// Whether `field` shows while the fields hold `values`: one with a `when` only while each
  /// field it names holds that value.
  public static func shows(_ field: Field, with values: [String: String]) -> Bool {
    (field.when ?? [:]).allSatisfy { values[$0.key] == $0.value }
  }

  /// What a draft of `values` is named by in the root's Drafts: the first line typed, in the
  /// fields' order.
  public func draftName(of values: [String: String]) -> String {
    fields.lazy.filter { ["text", "textarea"].contains($0.type) }
      .compactMap { $0.name.flatMap { values[$0] } }
      .compactMap { $0.split(whereSeparator: \.isNewline).first.map(String.init) }
      .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
  }

  /// What each field holds as the form opens, by name: its `value`, or "" without one; a
  /// checkbox `true` or `false`; a dropdown one of its choices, the first when its value is none
  /// of them.
  public var values: [String: String] {
    Dictionary(
      fields.compactMap { field in
        guard let name = field.name, field.type != "separator" else { return nil }
        let value = field.value ?? ""
        switch field.type {
        case "checkbox": return (name, value == "true" ? "true" : "false")
        case "dropdown":
          let choices = (field.options ?? []).map(\.value)
          return (name, choices.contains(value) ? value : choices.first ?? "")
        default: return (name, value)
        }
      }, uniquingKeysWith: { first, _ in first })
  }
}

extension Search {
  /// An extension's list, filtered by what's typed: each section in its order, its items in
  /// theirs, those whose title, subtitle or keywords match. A live command's rows are all shown,
  /// in its order: it searched for what's typed itself.
  public static func extensionSections(
    for query: String, list: ExtensionList, command: ExtensionCommand,
    home: String = NSHomeDirectory()
  ) -> [SearchSection] {
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    let icon = command.icon
    return list.sections.enumerated().compactMap { index, section in
      // What's typed keeps the rows it matches, the best match first, as the built-in lists
      // order theirs; rows that match as well stay in the extension's order.
      let scored = section.items.enumerated().compactMap {
        offset, item -> (Int, Int, ExtensionList.Item)? in
        guard !trimmed.isEmpty, command.command.live != true else { return (0, offset, item) }
        let texts = [item.title, item.subtitle ?? ""] + (item.keywords ?? [])
        // What's at the right end is held, not matched loosely: a path matches every short word.
        let held = item.accessory?.localizedStandardContains(Search.tildePath(trimmed, home: home))
        if list.match == "contains" {
          return held == true || texts.contains { $0.localizedStandardContains(trimmed) }
            ? (0, offset, item) : nil
        }
        let best = (texts.compactMap { Fuzzy.score(trimmed, in: $0) } + (held == true ? [0] : []))
          .max()
        return best.map { ($0, offset, item) }
      }
      .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }
      let results = scored.compactMap { result(for: $0.2, command: command, icon: icon) }
      guard !results.isEmpty else { return nil }
      return SearchSection(
        title: section.title ?? command.manifest.title, results: results,
        id: "extension-section:\(index):\(section.title ?? "")", subtitle: section.subtitle ?? "")
    }
  }

  /// The item's row, its first action on Return; nil for one with no action Ripcord can run.
  private static func result(
    for item: ExtensionList.Item, command: ExtensionCommand, icon: URL?
  ) -> SearchResult? {
    let own = menu(for: item.actions ?? [], command: command, defaults: ["↵", "⌘↵"])
    guard let first = own.first else { return nil }
    // As a built-in list's rows end theirs, and Raycast's.
    let menu = own + [.configure(command.settingsKey)]
    var row = SearchResult(
      id: "extension-item:\(command.settingsKey):\(item.id)", title: item.title,
      subtitle: item.subtitle ?? "", keyword: nil, kind: .extensionItem, action: first.action,
      thumbnail: icon, tags: item.tags ?? [], menu: menu)
    row.accessory = item.accessory
    row.dot = item.icon?.dot.flatMap { ExtensionList.Icon.dotColors.contains($0) ? $0 : nil }
    row.swatch = ExtensionList.Icon.hex(item.icon?.color)
    row.symbol = item.icon?.name
    row.favicon = item.icon?.link.flatMap(URL.init(string:))
    return row
  }

  /// A row's actions as its menu, those Ripcord can't run left out: the first on Return and the
  /// second on ⌘Return with `defaults` of those, as a row's own have; a menu an action answered
  /// or opens has neither, and one `nested` in another holds no `menu` of its own.
  public static func menu(
    for actions: [ExtensionList.Action], command: ExtensionCommand, defaults: [String] = [],
    nested: Bool = false
  ) -> [MenuAction] {
    let actions = actions.compactMap { action in
      Self.action(for: action, command: command, nested: nested).map { (pair: $0, asked: action) }
    }
    return actions.enumerated().map { index, action in
      // Return's is the first whatever it asks; the others take their own keys, the second
      // ⌘Return without any. One already taken above it is left without; the first's aren't.
      let taken = Set(
        actions.prefix(index).dropFirst(defaults.isEmpty ? 0 : 1).compactMap(\.asked.keys))
      let own = action.asked.keys.flatMap { taken.contains($0) ? nil : $0 }
      return MenuAction(
        title: action.pair.title, symbol: action.asked.icon ?? action.pair.symbol,
        shortcut: index == 0 && !defaults.isEmpty
          ? defaults[0] : own ?? (defaults.indices.contains(index) ? defaults[index] : ""),
        action: action.pair.action, isDestructive: action.asked.style == "destructive",
        startsSection: action.asked.section == true && index > 0)
    }
  }

  private static func action(
    for action: ExtensionList.Action, command: ExtensionCommand, nested: Bool = false
  ) -> (title: String, symbol: String, action: SearchResult.Action)? {
    switch action.type {
    case "open":
      guard let target = action.target, !target.isEmpty else { return nil }
      let url =
        target.hasPrefix("/") || target.hasPrefix("~/")
        ? URL(fileURLWithPath: (target as NSString).expandingTildeInPath) : URL(string: target)
      guard let url, url.scheme != nil else { return nil }
      if let app = action.app, !app.isEmpty {
        let appURL = URL(fileURLWithPath: (app as NSString).expandingTildeInPath)
        return (action.title, "arrow.up.forward.app", .openWith(url, app: appURL))
      }
      return (action.title, "arrow.up.right.square", .open(url))
    case "reveal":
      guard let target = action.target, target.hasPrefix("/") || target.hasPrefix("~/") else {
        return nil
      }
      return (
        action.title, "folder",
        .reveal(URL(fileURLWithPath: (target as NSString).expandingTildeInPath))
      )
    case "copy":
      guard let text = action.text else { return nil }
      return (action.title, "doc.on.doc", .copy(text))
    case "paste":
      guard let text = action.text else { return nil }
      return (action.title, "return", .pasteText(text))
    case "menu":
      // One level, as the built-in submenus go; one with nothing to run is left out.
      guard !nested else { return nil }
      let items = menu(for: action.actions ?? [], command: command, nested: true)
      guard !items.isEmpty else { return nil }
      return (action.title, "list.bullet", .submenu(title: action.title, items: items))
    case "run":
      guard action.action?.isEmpty == false else { return nil }
      return (
        action.title, action.style == "destructive" ? "trash" : "bolt",
        .extensionRun(command.settingsKey, action)
      )
    case "background":
      guard let name = action.command, !name.isEmpty else { return nil }
      return (
        action.title, "bolt",
        .startBackground(
          "extension:\(command.manifest.name)/\(name)", arguments: action.arguments ?? [:])
      )
    default:
      return nil
    }
  }
}
