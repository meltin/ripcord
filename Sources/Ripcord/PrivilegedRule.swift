import Foundation
import RipcordCore

/// An extension's `privileged:` permission on this Mac, for any first-party
/// extension. Its sudoers rule is installed once with the administrator password, and lets
/// Ripcord run exactly the command lines the manifest declares as root from then on.
enum PrivilegedRule {
  /// Whether Ripcord's own rule for it is installed, which Remove… takes out.
  static func hasRule(_ manifest: ExtensionManifest) -> Bool {
    FileManager.default.fileExists(atPath: Privileged.rulePath(for: manifest.name))
  }

  /// Whether some sudoers rule lets Ripcord run each of its commands without a password.
  static func isAllowed(_ manifest: ExtensionManifest) -> Bool {
    Privileged.commands(of: manifest).allSatisfy {
      run("/usr/bin/sudo", ["-n", "-l"] + $0.split(separator: " ").map(String.init)) == 0
    }
  }

  /// Asks for the administrator password once and installs the rule: written, checked with
  /// visudo and installed all as root.
  static func allow(_ manifest: ExtensionManifest) -> Bool {
    guard let rule = Privileged.rule(user: NSUserName(), manifest: manifest) else { return false }
    // Each line in single quotes: Privileged lets nothing through that would end them.
    let lines = rule.map { "'\($0)'" }.joined(separator: " ")
    let name = manifest.name
    let command =
      "umask 077; f=$(/usr/bin/mktemp /tmp/ripcord-\(name).XXXXXX) || exit 1; "
      + "/usr/bin/printf '%s\\n' \(lines) > \"$f\" "
      + "&& /usr/sbin/visudo -c -f \"$f\" "
      + "&& /usr/bin/install -m 0440 -o root -g wheel \"$f\" \(Privileged.rulePath(for: name)); "
      + "r=$?; /bin/rm -f \"$f\"; exit $r"
    let commands = Privileged.commands(of: manifest).joined(separator: ", ")
    return administrator(
      command,
      prompt: "Ripcord \(Privileged.title(of: manifest)) needs to run “\(commands)” as root.")
  }

  /// Takes the rule out again, with the administrator password. What the extension runs is
  /// stopped and cleaned up first, by the caller: its cleanup may need the rule.
  static func disallow(_ manifest: ExtensionManifest) -> Bool {
    // Only one that could be allowed: its name is then one the path takes as it is.
    guard !Privileged.commands(of: manifest).isEmpty else { return false }
    return administrator(
      "/bin/rm -f \(Privileged.rulePath(for: manifest.name))",
      prompt: "Ripcord will remove \(Privileged.title(of: manifest))'s permission.")
  }

  /// Runs `command` as root through macOS's own password prompt.
  private static func administrator(_ command: String, prompt: String) -> Bool {
    // AppleScript's string literal: its backslashes and quotes escaped.
    func quoted(_ text: String) -> String {
      "\""
        + text.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
    let script =
      "do shell script \(quoted(command)) with prompt \(quoted(prompt)) with administrator privileges"
    return run("/usr/bin/osascript", ["-e", script]) == 0
  }

  @discardableResult
  static func run(_ path: String, _ arguments: [String]) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
      process.waitUntilExit()
      return process.terminationStatus
    } catch {
      return -1
    }
  }
}
