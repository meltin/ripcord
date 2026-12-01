<div align="center">
    <img src="./Resources/AppIcon.svg" alt="Ripcord logo" width="128" height="128">
    <h1>Ripcord</h1>
    <p>English / <a href="./README.ja.md">日本語</a></p>
</div>

> A small, resident launcher for Apple silicon Macs, written in Swift and AppKit.

<p align="center"><img src="./docs/screenshot.png" alt="Ripcord's panel working out 1200*1.08" width="600"></p>

⌘Space opens the panel. Type to open apps, calculate (`1+2*3`) or run one of these, many of
them made to work as Raycast's do:

<table>
  <tr>
    <td><img src="./docs/icons/applications.svg" width="24" height="24" alt=""></td>
    <td><b>Applications</b></td>
    <td>Open apps by their localized or file name, with aliases and hotkeys; what you open often comes first.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/search-files.svg" width="24" height="24" alt=""></td>
    <td><b>Search Files</b></td>
    <td>Find files by name with Space on the empty panel, or by the words inside them with <code>in</code> and Space.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/quicklinks.svg" width="24" height="24" alt=""></td>
    <td><b>Quicklinks</b></td>
    <td>Open a search or a link by keyword, as in <code>g swift</code>.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/clipboard-history.svg" width="24" height="24" alt=""></td>
    <td><b>Clipboard History</b></td>
    <td>Text, images and files you copied, searchable and ready to paste.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/snippets.svg" width="24" height="24" alt=""></td>
    <td><b>Snippets</b></td>
    <td>Saved text to paste, or to expand from a keyword as you type.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/system-actions.svg" width="24" height="24" alt=""></td>
    <td><b>System Actions</b></td>
    <td>Lock, sleep, control music and volume, and quit apps.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/window-management.svg" width="24" height="24" alt=""></td>
    <td><b>Window Management</b></td>
    <td>Put the frontmost window in a half, quarter or third.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/coffee.svg" width="24" height="24" alt=""></td>
    <td><b>Coffee</b></td>
    <td>Keep the Mac awake, for as long as you like.</td>
  </tr>
  <tr>
    <td><img src="./Resources/Icons/sleep-timer.png" width="24" height="24" alt=""></td>
    <td><b>Sleep Timer</b></td>
    <td>Sleep the Mac, or turn its display off, after a while.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/lid-awake.svg" width="24" height="24" alt=""></td>
    <td><b>Lid Awake</b></td>
    <td>Keep the Mac awake with the lid closed, on battery too.</td>
  </tr>
  <tr>
    <td><img src="./Resources/Icons/color-picker.png" width="24" height="24" alt=""></td>
    <td><b>Color Picker</b></td>
    <td>Pick a color anywhere on screen and copy it in any format.</td>
  </tr>
  <tr>
    <td><img src="./Resources/Icons/clean-keyboard.png" width="24" height="24" alt=""></td>
    <td><b>Clean Keyboard</b></td>
    <td>Turn the keyboard off for a while to wipe it.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/bookmarks.svg" width="24" height="24" alt=""></td>
    <td><b>Bookmarks</b></td>
    <td>Bookmarks kept as links in a Markdown file.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/notes.svg" width="24" height="24" alt=""></td>
    <td><b>Notes</b></td>
    <td>Markdown notes in a small floating window.</td>
  </tr>
  <tr>
    <td><img src="./Resources/Icons/lorem-ipsum.png" width="24" height="24" alt=""></td>
    <td><b>Lorem Ipsum Generator JP</b></td>
    <td>Japanese or English filler text of any length.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/script-commands.svg" width="24" height="24" alt=""></td>
    <td><b>Script Commands</b></td>
    <td>Run Raycast's Script Commands, with their arguments.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/emoji.svg" width="24" height="24" alt=""></td>
    <td><b>Emoji &amp; Symbols</b></td>
    <td>Search emoji and symbols in English or Japanese.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/cleanshot.svg" width="24" height="24" alt=""></td>
    <td><b>CleanShot X</b></td>
    <td>Capture, record and annotate with CleanShot X.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/arc.svg" width="24" height="24" alt=""></td>
    <td><b>Arc</b>, <b>Cra</b></td>
    <td>Open Arc or Cra windows in a Space or incognito, and search their history.</td>
  </tr>
  <tr>
    <td><img src="./Resources/Icons/git-repos.png" width="24" height="24" alt=""></td>
    <td><b>Git Repositories</b></td>
    <td>Open, clone and remove the Git repositories in your folders.</td>
  </tr>
  <tr>
    <td><img src="./Resources/Icons/http-status-codes.png" width="24" height="24" alt=""></td>
    <td><b>HTTP Status Codes</b></td>
    <td>Look up a status code by number or name.</td>
  </tr>
  <tr>
    <td><img src="./docs/icons/date-picker.svg" width="24" height="24" alt=""></td>
    <td><b>Date Picker</b></td>
    <td>Pick days on a calendar and paste them in your format.</td>
  </tr>
</table>

These are built in for now; they're moving to
[ripcordapp/extensions](https://github.com/ripcordapp/extensions), whose extensions the **Store**
command lists and installs (Bookmarks and CleanShot X so far). Each installed one gets a page under
Settings › Extensions. How they work is in [Extensions](./docs/design/extensions.md).

## Quick start

Free ⌘Space first: turn off Spotlight's shortcut and unassign it in any other launcher, or pick
another hotkey in Settings later.

1. Install it one of these ways:
   - In Terminal, which puts Ripcord in `/Applications` and opens it:

     ```sh
     curl -fsSL https://raw.githubusercontent.com/ripcordapp/ripcord/main/install.sh | sh
     ```

   - With Homebrew: `brew install --cask meltin/tap/ripcord`.
   - By hand: download `Ripcord.dmg` from [Releases](https://github.com/ripcordapp/ripcord/releases),
     open it and drag Ripcord into Applications.
2. Ripcord is signed with its own self-signed certificate and not notarized, so macOS blocks the
   first launch of a copy downloaded with a browser or Homebrew. Run
   `xattr -dr com.apple.quarantine /Applications/Ripcord.app`, or Control-click the app and
   choose Open. A copy installed with the curl command opens as it is.

Requires macOS 26 or later on Apple silicon. Pasting and snippet keywords need Accessibility;
Ripcord asks for it on the first paste (see [Permissions](./docs/permissions.md)).

### Updates

Ripcord looks for a new release once a day and offers to install it, through
[Sparkle](https://sparkle-project.org). Check for Updates is in the menu bar menu, the panel's ⌘K
menu and the search; Settings › General turns the daily check off. 0.1.0 has no updater, so install
the release after it by hand once. A copy installed with Nix is updated by Nix instead.

### With Nix

```sh
nix profile add github:ripcordapp/ripcord
# or try it without installing
nix build github:ripcordapp/ripcord && open result/Applications/Ripcord.app
```

The flake builds with the host's Xcode 26 or later, because SwiftUI's `@State` is a macro whose
plugin ships only with Xcode and nixpkgs' Swift can't expand it. The build therefore runs outside
the Nix sandbox, which macOS's default `sandbox = false` or `relaxed` allows.

## Build from source

Requires Xcode 26 or later.

```sh
scripts/build-app.sh
open build/Ripcord.app
swift test
```

## Documentation

- [Permissions](./docs/permissions.md): pasting and snippet keywords need Accessibility
- [Configuration](./docs/configuration.md): every key in `~/.config/ripcord/config.json`
- [Command line](./docs/command-line.md): the `ripcord` command and its MCP server

## Known limitations

Things Ripcord leaves as they are rather than work around with something macOS doesn't support:

- Notes: with Ripcord Notes and another app's floating window that doesn't bring its app forward,
  such as Raycast Notes, both open, clicking the other one can leave the keys with Ripcord Notes
  ([#73](https://github.com/ripcordapp/ripcord/issues/73)). Clicking any ordinary app moves them as
  usual.
- Extensions: an extension for an app finds it by the exact bundle identifier its manifest gives.
  A build with another identifier, as a store's edition of CleanShot X has, isn't found: the
  onboarding doesn't offer its extension, and the extension keeps its own icon.
- Quicklinks: a hotkey's `{query}` takes the selection only from apps that report it through
  Accessibility; elsewhere it's left empty rather than copied with ⌘C, which would replace what's
  on the clipboard.
- Snippets: keywords typed while a Japanese input method is in kana mode don't expand. The keys
  reach Ripcord before the input method composes them, and the committed text could only be read
  back through Accessibility, which not every app reports; sending Backspaces on a guess could cut
  into text still being composed ([#79](https://github.com/ripcordapp/ripcord/issues/79)).
- Snippets: Override System Snippets can't stop macOS's own text replacement, only stop skipping
  keywords that clash with it, so in the After Delimiter modes both can insert.
- System Actions: there's no Dismiss Notifications, as Raycast has. macOS offers no way for an app
  to clear Notification Center; the only route is pressing its buttons through Accessibility, which
  breaks as macOS changes them ([#30](https://github.com/ripcordapp/ripcord/issues/30)).

## License

Ripcord is licensed under [MIT](./LICENSE).

The GitHub icon in the panel's actions comes from [it-icons](https://github.com/ouka-lab/it-icons), under
[MIT](./Resources/ThirdParty/GitHub-LICENSE.txt).
The emoji names come from Unicode's [CLDR](https://github.com/unicode-org/cldr-json) and
[emoji-test.txt](https://unicode.org/Public/emoji/latest/emoji-test.txt), under the
[Unicode License](./Resources/ThirdParty/Unicode-LICENSE.txt).
The icons of Sleep Timer, Color Picker, Clean Keyboard, Generate Dummy Text, Git Repositories and HTTP
Status Codes are those of their [Raycast store extensions](https://github.com/raycast/extensions), under
[MIT](./Resources/ThirdParty/RaycastExtensions-LICENSE.txt); Git Repositories' shows the Git logo by
Jason Long, under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).
The other icons are [Tabler Icons](https://github.com/tabler/tabler-icons), under
[MIT](./Resources/ThirdParty/Tabler-LICENSE.txt), or drawn for Ripcord.
Generate Dummy Text's word lists come from Raycast's
[Japanese Lorem Ipsum Generator](https://github.com/raycast/extensions/tree/main/extensions/lipsum),
under [MIT](./Resources/ThirdParty/Lipsum-LICENSE.txt).
Updates come through [Sparkle](https://github.com/sparkle-project/Sparkle), under
[its license](./Resources/ThirdParty/Sparkle-LICENSE.txt).
