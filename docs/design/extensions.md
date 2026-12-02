# Extensions

> [!NOTE]
> The agreed shape, not built yet; step 1 below starts it. It reverses the earlier rule that Ripcord
> has built-ins and Script Commands only, with no extension API.

## Goals

- **Installed, not compiled in.** You add and remove an extension; the app doesn't change.
- **Anyone can write one, in any language.** An extension is a folder with a manifest and
  executables. Shell, Python, Bun, Deno or a compiled binary all work.
- **Most features move out.** Bookmarks, Coffee, Lid Awake, Sleep Timer, Color Picker, Clean
  Keyboard, Date Picker, HTTP Status Codes, Dummy Text, Git Repos, CleanShot X and Arc become extensions in their own repositories.
- **The panel stays as fast as it is.** Opening the panel and typing run no extension code by
  default (#220).

Not goals, for now: a store, a sandbox that enforces permissions, Raycast compatibility, UI that an
extension draws itself in the panel. What its own compiled executable shows with macOS, as Color
Picker's shows the loupe, is its own.

## What stays in the app

What needs the app's own macOS permissions, or sits on every keystroke, stays native: app search,
file search, Clipboard History, snippet expansion, Window Management, Running Applications,
Quicklinks, the calculator, System Actions and Notes. They can move later through the same
contract if the API grows to cover them.

## The shape

Extensions return **data**; Ripcord draws it. An extension never makes windows or views of its own,
so every extension looks like Ripcord and the list stays the AppKit list it is today.

```text
my-extension/
  ripcord.json        manifest
  bin/bookmarks       an executable per command (any language)
  icon.png
  README.md
```

### Manifest (`ripcord.json`)

```json
{
  "apiVersion": 1,
  "name": "bookmarks",
  "title": "Bookmarks",
  "description": "Search the bookmarks kept in a Markdown file.",
  "version": "1.0.0",
  "author": "meltin",
  "icon": "icon.png",
  "permissions": ["files:~/.config/ripcord/bookmarks.md"],
  "preferences": [
    { "name": "file", "type": "file", "title": "Bookmarks File",
      "description": "Links under # headings", "default": "~/.config/ripcord/bookmarks.md" }
  ],
  "commands": [
    { "name": "search", "title": "Search Bookmarks", "keyword": "book",
      "mode": "list", "run": "bin/bookmarks search" },
    { "name": "add", "title": "Add Bookmark", "mode": "form",
      "run": "bin/bookmarks add",
      "arguments": [{ "name": "url", "type": "text", "placeholder": "URL" }] }
  ]
}
```

- Commands, keywords, arguments and icons are **static**: Ripcord lists them in the root search
  without running anything.
- `description`, `version` and `author` head its page in Settings › Extensions, as a Store
  extension's does in Raycast's.
- `preferences` become the extension's Options in Settings, drawn by Ripcord, and are passed to
  every run: as set there, else at their `default`. A `secret` preference is kept in the Keychain.
  One of `type` `app` is a dropdown of the installed apps, its value the app's path; one of
  `type` `dropdown` is one of its `data` (`title` and `value`, as an argument's); one of `type`
  `folders` is a list of folders with Add Folder…, its value their paths, comma-separated; one of
  `type` `number` is a stepper from `min` to `max`; one of `type` `checkbox` is a switch, as a
  built-in page's, its value `"true"` or `"false"`: its `default`, and `"false"` without one. An
  older Ripcord draws a checkbox as a text field.
- `app`, the bundle identifier of the app an extension is for, draws that app's icon on its
  commands, and keeps them out of the root search on a Mac without the app.
- `mode` is one of `list`, `detail`, `form`, `calendar`, `run` (no view, as a Script Command) or
  `background`. A command whose mode a Ripcord doesn't know is left out of the root search, and
  the extension's other commands stay: so an older Ripcord does with a `calendar` command.
- `arguments` are the fields beside the search bar, as a Script Command's (`type` `text`,
  `password` or `dropdown` with its `data` choices, `placeholder`, `optional`), each with the
  `name` its value goes under in the request. A field sends what it shows: one left alone is `""`,
  a dropdown too, unlike a Script Command's, which takes its first choice. A required one left
  empty opens to type in instead of running.

### Running a command

Ripcord starts the executable with one JSON request on stdin and reads its JSON response from
stdout: one, or for a list more than one, in lines (below). The working folder is the extension's
folder; stderr goes to the log.

```json
{ "apiVersion": 1, "command": "search", "query": "", "lines": true,
  "arguments": {}, "preferences": { "file": "/Users/you/.config/ripcord/bookmarks.md" } }
```

`"lines": true` is in a request only when its answers are read in lines as they come and leaving
the screen stops the command: a `list` command asked for the list the panel shows, and a row's
`run` action. It's left out, never `false`, of every other request (a `run` or `form` command, a
form's submit and the list asked for after it), and an older Ripcord sends none and waits for the
exit. So a command that answers more than once, or starts what has to be stopped as Clean
Keyboard's lock does, does it only with `lines`, and answers once without.

A `list` response:

```json
{
  "sections": [
    { "title": "Work", "items": [
      { "id": "gh", "title": "GitHub", "subtitle": "github.com",
        "icon": { "url": "https://github.com" }, "keywords": ["git"], "tags": ["dev"],
        "actions": [
          { "title": "Open in Browser", "type": "open", "target": "https://github.com" },
          { "title": "Copy URL", "type": "copy", "text": "https://github.com", "shortcut": "⌘⇧C" },
          { "title": "Delete Bookmark", "type": "run", "action": "delete",
            "data": { "id": "gh" }, "style": "destructive", "confirm": "Delete GitHub?" }
        ] }
    ] }
  ]
}
```

An action's `shortcut` is its own keys, written `⌘⇧C` or `cmd+shift+c`, with ⌘ or ⌃ among them.
The first action is Return's and the second ⌘Return's unless it gives its own. While something is
typed, a section's rows are ordered by how well they match, as the built-in lists order theirs.

**An answer may come in lines.** A `list` command asked for its list, and a row's `run` action,
may write more than one answer while it runs, each a whole JSON object ending its line, as Clean
Keyboard writes its list again each second of its countdown and the list of durations when it's
done. Each is acted on as it comes, as that kind of answer always was, in the place of the one
before; an action whose last answer has no `sections` has the list asked for again once it's
over, not before. At each newline, what has been written since the last answer is one when it reads as an
object, so an answer printed over several lines is still one, and so is a last one with no
newline after it: a command that answers once and exits needs nothing changed. The timeout counts
only to the first answer. From then on the command is on screen and runs until it exits, or
until its list is left, which stops it with SIGTERM and drops what it still writes: Esc, another
command, the panel closing any way (the next open starts from the root search), another `run`
action in that list, a `live` command asked again, Ripcord quitting. So what the command holds,
as Clean Keyboard's lock, never outlives its screen. The signal goes to the command itself: one
that starts a child ends it on SIGTERM, or `exec`s it. When it exits with 0 its last answer
stands; with another status the failure is said and its list is left as Esc leaves it, since
what it showed last, as a countdown, isn't true any more and asking again could start it over. An older Ripcord waits
for the exit, within the timeout, and can't read more than one answer.

A `run` command answers nothing, a line to show over the screen once the panel has closed, text
to paste into the app you were in (as the Dummy Text extension's Generate Dummy Text pastes), or both:

```json
{ "hud": "Copied" }
{ "paste": "吾輩は猫である。" }
```

A Ripcord older than `paste` ignores it. `{ "copy": "text" }` puts text on the clipboard instead.

A `hud` may have a `color` beside it, six hex digits with or without the `#`: a small swatch of
it leads the line, as the color just copied leads Color Picker's. A row's `run` action's answer
may too. One that doesn't read, or an older Ripcord, shows the line without it.

```json
{ "copy": "#FF8800", "hud": "Copied #FF8800", "color": "#FF8800" }
```

A `run` command may name what Return does (`"action": "Paste Dummy Text"`), shown in the footer and
⌘K, and a second way on ⌘Return (`"alternate": "Copy Dummy Text"`), which runs it with
`"action": "alternate"` in the request.

A `run` command may name a picture in its folder (`"image": "wheel.png"`): the panel stays and
shows it, centered, while the command runs, and closes when it answers, as Color Picker's Color
Wheel keeps its wheel in the panel to pick from with the loupe. A PNG's pixels are taken as 2x, so
one 600 across is drawn 300 wide, smaller when the panel is. Leaving the screen first (Esc, another
command, the panel closing) stops the command with SIGTERM, and what it still answers is dropped.
The path stays inside the folder, as `binary`'s does; one that doesn't, or a file that doesn't read
as a picture, leaves a plain `run` command, as an older Ripcord does with any `image`. It's one
picture, not a detail view: nothing else is drawn there. Such a command sets its `timeout`, the 2
seconds it has otherwise ending it under the picture.

- **Filtering is Ripcord's.** By default the list is asked for once when the command opens and
  Ripcord filters it with its own fuzzy search, so typing runs nothing. A command that has to
  search as you type (a color typed in any format, a web API) sets `"live": true` in the
  manifest; while its list is open Ripcord asks it again each time what's typed changes, with
  that as the request's `query`, and shows the rows as answered: every one, in the command's
  order, with no filtering or ranking of Ripcord's. Each change asks at once, by itself, off the
  main thread and within the command's timeout; an answer for what's no longer typed is dropped,
  and one that fails while typing leaves the rows and says nothing. A row's `run` action that
  answers no list has the list asked for again with what's typed. Only that command's own open
  list does this: nothing runs per keystroke in the root search or any other list (#220). An
  older Ripcord asks once, with `""`, and filters what it got.
- A dropdown argument with `"preference": "folders"` lists that `folders` option's folders as they're
  set, each shown from `~` with its full path as the value, in place of `data`.
- A `run` command's `"running": "Cloning…"` is shown over the screen while it runs.
- An item's `accessory` is text at the row's right end, cut at its head when long, as a folder's
  path is shown; a row is found by what it holds, a pasted path in its `~` form.
- An item's `"icon": {"dot": "blue"}` draws a filled dot in that color (blue, green, yellow, orange,
  red, purple, pink or gray) in place of the extension's icon, as Raycast marks an HTTP status.
  `"icon": {"color": "#FF8800"}` draws a swatch of any color there, as Color Picker's rows show
  theirs: six hex digits, with or without the `#`. One that doesn't read leaves the extension's
  icon; with a `dot` beside it the swatch is drawn, and the dot by an older Ripcord.
  `"icon": {"name": "clock"}` draws that glyph on a gray tile, as a built-in row's, by a name in
  Ripcord's icon table as an action's `icon` is, so rows tell themselves apart as Clean Keyboard's
  durations do: `stopwatch`, `clock`, `hourglass`, `infinity`. A `color` or a `dot` beside it is
  what's drawn; a name the table doesn't have, or an older Ripcord, leaves the extension's icon.
- **Actions** are `open` (URL or path; with `app`, an app's path, opened in that app), `copy`,
  `paste`, `run` (calls the same executable with `action` and `data`, and takes its response: a
  new list, a `detail`, a `hud` or nothing), `push` (another command's view) and `quicklook`. The
  first is Return, the second ⌘Return, the rest in ⌘K. Ripcord runs `open`, `copy`, `paste` and
  `run` so far, `reveal` (a path, selected in Finder), and `menu`. A `paste` puts its `text` into
  the app you were in, as a built-in row's Paste does. A `menu` opens its own `actions` where the
  row's were, as Color Picker's Copy as… opens its formats: actions as a row's, with their own
  `shortcut`s only, one level deep, so a `menu` inside one is left out, and so is a `menu` left
  with nothing to run. An older Ripcord leaves `paste` and `menu` actions out, the ones after
  them moving up. A `run`'s answer may hold `copy`, text for the clipboard, as a `run`
  command's may: the panel closes as it does for a row's own copy, the answer's `hud` shown if it
  has one, and the list isn't asked for again. An older Ripcord ignores it and stays on the list. A `run`'s answer may hold `sections`, a `hud`, both or nothing, and without `sections` the
  command is asked for its list again. It may hold a `form` instead, shown over the list, or a `menu` (a `title` and `actions`), shown
  in the action menu's place as a built-in's submenu is, read as it's asked for. An action's `icon`
  names its icon in the menu, by a name in Ripcord's icon table, and `section: true` draws a line
  above it. A `run`'s answer may also hold a `confirm` (a `title`, a `message` and the `run` `action` to
  run on yes, whose title is the button's): a question asked once the command has looked, as Git Repos'
  Remove Repo checks for unsaved work first. An action's `shortcut` of Return takes any modifier
  (`opt+return`). Every row's menu ends with Configure Command…. `confirm` is a question the panel asks before a `run`, the
  action's title its answer. `style: destructive` draws the row red, as Raycast does.
- A list's own words stand beside `sections`: `placeholder` for the search field, `empty` for a
  list with no rows and `noMatch` for one where nothing matches (`{query}` is what's typed).
  `emptyTitle` is the heading over `empty`, in the place of "No Results", as Clean Keyboard's
  countdown is over how to unlock; an older Ripcord keeps its own heading. A list answered with
  no rows at all says `emptyTitle` and `empty` whatever is typed, as nothing typed is what hides
  them; `noMatch` is for rows none of which match, and for a `live` command's answer to what's
  typed.
  `match: contains` keeps the rows that hold what's typed, in the list's order, as a built-in list
  read in a file's order did; without it rows match fuzzily, the best first.
- **`detail`** is Markdown, with a `metadata` list as the Information pane and an optional color
  swatch.
- **`form`** is what a `form` command answers, or a row's `run` action, drawn as Create Quicklink's
  form: `{"form": {"fields": […]}}`. A field has a `type` (`text`, `textarea`, `dropdown` with
  `options` of `title` and `value`, `checkbox` with a `label`, or `separator`, a line; `date` and
  `file` are still to come), a `name`, a `title` for its label, a `placeholder` and a `value`, a
  string (`"true"` or `"false"` for a checkbox). The form's `title` names it in the footer (the
  command's title without one), `submit` is the ⌘Return button's title (Submit without one), and
  `data` is any JSON to get back. Submitting runs the command again with `"action": "submit"`,
  every field's value under its name in `arguments`, and that `data`. An answer with
  `"errors": {"url": "Enter a URL."}` keeps the form and shows each under its field; one with
  `sections` shows that list; a `hud` is shown unless there are errors. With neither, a form a
  row opened goes back to its list, which is asked for again, and a `form` command's closes the
  panel. Esc leaves a row's form for its list, and a command's for the root search. A submit may
  answer a `form` again, with a `hud` saying why: it takes the open one's place, filled by the
  command from the `arguments` it was sent, for when what the form was made from changed. A
  field's `when` (`{"group": "new"}`) shows it only while those fields hold those values, and an
  option's `section: true` draws a line above it. A dropdown opens as Raycast's does: a list
  under it with a search line, which Tab reaches and the arrows, Return and typing work. A `form` command's form left unfinished is a
  draft, kept across relaunches and listed under the root's Drafts as Create Snippet's is: only
  once it differs from what the command filled it with, and gone once it's submitted. Opening the
  command again asks it for its form with the draft as `arguments`, to fill it from.

### A calendar command

An extension can't draw a view, so the calendar is Ripcord's, as Raycast keeps its date picker
while the extension gets the date. A command with `"mode": "calendar"` opens the calendar Pick
Date has: several days, ⇧-arrow and ⇧-click ranges, Space to mark, the months paged, today
marked. The search field names the command, and the bar at the bottom shows the extension's icon.

As it opens, and each time the days picked change, the command runs with the usual request and
the days under `dates`: `{"days": ["2026-12-03", "2026-12-05"]}` for days picked one by one,
earliest first, or `{"from": "2026-12-03", "to": "2026-12-10"}` for a range, `from` the earlier.
A day is `yyyy-MM-dd` as the calendar shows it, in the Mac's time zone and always Gregorian,
never a moment, so it needs no time zone to read. There is no `lines`: it answers once.

```json
{ "apiVersion": 1, "command": "pick", "query": "", "arguments": {}, "preferences": {},
  "dates": { "days": ["2026-12-03", "2026-12-05"] } }
```

The answer is a list's, of which the first item of the first section is all that's used:

```json
{ "sections": [{ "items": [
  { "id": "dates", "title": "2026/12/03(木), 2026/12/05(土)", "actions": [
    { "type": "paste", "title": "Paste to App", "text": "2026/12/03(木), 2026/12/05(土)" },
    { "type": "copy", "title": "Copy to Clipboard", "text": "2026/12/03(木), 2026/12/05(土)" }
  ] }
] }] }
```

Its `title` is what the bar shows, where Pick Date writes the days, and its `actions` are the
calendar's: Return and a double-click run the first, ⌘Return the second, ⌘K lists them. They are
a row's actions (`paste`, `copy`, `open`, `reveal`, `menu`), but for `run`, which a calendar
doesn't take yet. Nothing else of the answer is drawn.

- **The calendar never waits.** Arrows and clicks move it at once; the ask runs off the main
  thread within the command's timeout, as a list's, and only fills the bar. Each change asks by
  itself and stops the one before; the cursor or the month moving alone, with the same days
  picked, asks nothing. Until the first answer the bar names the command, and while a later one
  is on its way it keeps the title before.
- **An action is for the days picked now.** Return pressed while the answer shown is for days
  picked before, or none has come, waits for the answer to the days as they are and runs its
  action then: an earlier answer is never used. Picking other days meanwhile drops the wait.
  Before the first answer Return and ⌘Return wait so; ⌘K has nothing to list yet.
- A failure is said only where something waited for the answer, an action or the first one, and
  then once until an answer comes, as a line for every arrow would bury the screen; the bar
  names the command again.
- Leaving the calendar or hiding the panel stops a command still asked. The panel opened again
  soon after comes back to the calendar as it was, and asks again if that answer never came.

### Background commands

Coffee, Lid Awake and Sleep Timer keep something going after the panel closes.

- `"mode": "background"` starts a process Ripcord owns. Ripcord stops it on the command's Stop
  action, on quit and when the extension is turned off.
- **Cleanup.** A background command names a `cleanup` executable. Ripcord runs it after the process
  ends for any reason, and at the next launch if Ripcord itself didn't quit cleanly. Lid Awake's runs
  `pmset -a disablesleep 0`, so sleep is never left off.
- **Events** arrive on the process's stdin as JSON lines: `battery` (level, on AC), `appQuit`
  (bundle ID, for Caffeinate While), `willSleep`, `wake`.
- **Status.** The process reports what it's doing with `ripcord status set`, below. Ripcord shows it
  in the menu bar and as a row at the top of the root search, and counts down an `endsAt` itself, so
  the process doesn't tick.

### What Ripcord lends (`ripcord` CLI)

An extension reaches the app through the `ripcord` command it already ships
([Command line](../command-line.md)), with `RIPCORD_EXTENSION` set so the app knows which one is
asking.

| Call | Does |
| --- | --- |
| `ripcord status set --title … [--ends-at ISO8601] [--icon …]` / `status clear` | The menu bar and root row status above |
| `ripcord storage get/set/delete KEY` | A small JSON store per extension, under `~/.config/ripcord/extensions/<name>/` |
| `ripcord hud TEXT`, `ripcord notify TITLE [BODY]` | A HUD over the panel, a notification |
| `ripcord clipboard read/write` | Needs the `clipboard` permission |
| `ripcord pick` (exists) | Lists lines in the panel and prints the one picked |

macOS permissions (Accessibility, Screen Recording, Automation) stay with Ripcord.app. An extension
gets what they allow only through these calls.

### Permissions

Declared in the manifest and shown on the Store's details and the onboarding's cards, before you
install. Installing and updating from there ask nothing more; `ripcord ext` and the MCP tools,
asked from outside the panel, still show a question that names them.

| Permission | Means |
| --- | --- |
| `network` | Talks to the internet |
| `files:<path>` | Reads and writes that file or folder |
| `exec` | Runs other programs |
| `clipboard` | `ripcord clipboard` |
| `background` | Background commands |
| `privileged:<command>` | Installs a sudoers rule for exactly that command, with your password, once |

The executables run as you, as Script Commands do, so these are **what an extension says it does,
not a fence**. Ripcord can't stop an extension from doing more. Install extensions you trust, as
with Raycast, whose extensions also run with your access and are kept safe by review. A sandbox per
extension (`sandbox-exec` profiles built from the permissions) can come later without changing the
manifest.

## Distribution

- First-party extensions live in `ripcordapp/extensions`, one folder each under `extensions/`, as
  Raycast's repository keeps them, reviewed before merge.
  Its `index.json` (`"format": 1`), written from the manifests by a script that CI checks, is what
  the Store lists: each extension's name, title, description, version, author, permissions,
  commands, icon and categories. A manifest's optional `"categories"` are Raycast's names
  (`"Developer Tools"`, `"Web"` …).
- **The onboarding**, at the first launch and once for whoever used Ripcord before it had one,
  lists the Store's extensions as cards, all checked, each with the permissions it declares, and
  installs the ones left checked. A manifest's `"app"`, a
  bundle identifier, says the extension is for that app (Arc's commands for Arc): the onboarding
  offers it only with the app installed, and everywhere its icon shows, the app's own icon is
  drawn while the app is installed, its icon file being what's left without it.
- **The Store** is a panel command, as Raycast's is: its list, Return for an extension's details
  (what it does, its commands, the permissions it declares, its source), Return again to install
  or update it, with no question as Raycast's asks none: the details list what it declares, and
  nothing in it runs until a command of its is used. Uninstalling asks first. A row says
  "Installed" or "Update" in a green outline; Ripcord's own (author `Ripcord`) has a blue check
  beside its title, and "Official" in its details, where another's row names its author.
  The dropdown at the search bar's end (⌘P), as Raycast's,
  lists Installed, then All Categories and the categories the index has, and works with what's
  typed; it's back at All Categories each time the Store opens. It fetches the index and
  icons only when it opens, or for the onboarding. The index last fetched is kept beside the
  cached icons, so the list shows at once from it and is brought up to date in place when the
  fresh one and then the icons come; a refresh that fails says so and leaves the list. Only with
  none kept does the list load first. The onboarding and `ripcord ext update` always read the
  fresh index.
- **Installing** downloads the repository's archive and unpacks it with `tar` into a fresh
  temporary folder; nothing in it runs. The extension's folder is put in
  `~/.config/ripcord/extensions/<name>/` only when its name is lowercase letters, digits and
  hyphens, its manifest names it as the index does, its permissions are the ones shown, and it
  holds no links. An extension installed already is updated in place, the old folder going to the
  Trash; a folder linked in there (one being written) is never replaced.
- **A compiled executable**, for what a script can't do (Color Picker's loupe is AppKit's, as
  Raycast's Color Picker ships a Swift one), isn't kept in the repository: its source is, under
  `native/<name>`, and CI builds it for Apple silicon and Intel and releases it when a
  `<name>-<version>` tag is pushed. The manifest names it, `"binary": {"path": "bin/color-picker",
  "url": "https://github.com/ripcordapp/extensions/releases/download/…", "sha256": "…"}`, and
  declares `native`. Installing fetches the file, only from that repository's releases, and puts
  it in the folder only when its SHA-256 is the manifest's, which was reviewed: a release changed
  later installs nothing. A child of Ripcord, it has Ripcord's macOS permissions, as a script
  does. A Ripcord from before this installs the folder without it, so the command's own `sh`
  wrapper says to update. A linked folder, or one of your own, brings its own.
- Settings › Extensions lists what's installed, with a switch each, and uninstalls.
- `ripcord ext list`, `install <folder>`, `update <name>` and `remove <name>`, and the same as
  MCP tools, ask in the panel as the Store does; a folder of one's own is copied in, checked as a
  download is but against its own manifest (see docs/command-line.md).
- Still to come: extensions published elsewhere, found by the `ripcord-extension` topic; `ripcord ext new`.
  Recorded request and answer cases, as `ripcordapp/extensions` keeps in `tests/cases/`, are what
  `ripcord ext test` would replay.

## Performance rules

- The root search reads manifests only. No extension runs when the panel opens or as you type in
  the root search. A `live` command runs as you type only in its own open list.
- A `list` command's response is kept until Ripcord quits; opening it again shows the kept list at
  once and refreshes behind it. A `live` command's is kept only as it answered nothing typed,
  which is what opening it asks for.
- Each run has a timeout (default 2 s, 10 s for `form` submits). A command may ask for up to 10 s
  with `"timeout"`, as Arc's window commands do to start Arc; a `run` command, which shows nothing
  that waits on it, for up to 600 s, as a clone takes. A slow extension shows a spinner,
  never a frozen panel. A list that answers in lines has it only to its first answer.
- Spawning costs about 3 ms for sh, 6 ms for Deno, 15 ms for Python or Bun and 37 ms for Node on an
  M-series Mac, which is why per-keystroke runs are opt-in.
- Through Ripcord's runner (#292), the Bookmarks extension (sh and awk) answers 10 bookmarks in
  about 11 ms and 500 in about 24 ms, and Ripcord reads the 500 in 4 ms more; the built-in read
  them in 2. The runner waits on a termination handler: `Process.waitUntilExit()` polls its run
  loop and added about 60 ms to every run.

## Moving the built-ins out

| Step | Contract adds | Moves out |
| --- | --- | --- |
| 1 | Manifest, `list`, `run`, actions, preferences, install from Git | Search Bookmarks, HTTP Status Codes, Dummy Text, Search Repositories, CleanShot X, Arc |
| 2 | `form`, `detail`, `calendar`, storage, compiled executables | Add Bookmark, Clone Repo, Color Picker, Clean Keyboard, Date Picker |
| 3 | `background`, events, status, cleanup, `privileged` | Coffee, Sleep Timer, Lid Awake |

A built-in leaves the app only when its extension matches it in speed and looks, measured as #220
does. Until then both exist and the built-in wins. Bookmarks, Git Repositories, Color Picker, Clean
Keyboard, HTTP Status Codes, Dummy Text, CleanShot X and Cra have left: they're extensions from the
Store only. Arc's commands went with Arc. Bookmarks went once forms reached extensions, and Search
Repositories, Clone Repo and Remove Repo after it. Color Picker went once the Store could fetch a
compiled executable, its loupe, and a `run` command could show a picture, its wheel. Clean Keyboard
went once a list could be answered again in lines while its command runs, its countdown, and
leaving the list stopped the command, its lock. Date Picker is on its way: a `calendar` command
opens its calendar, and the built-in Pick Date stays beside it until its extension matches it.

## Compared with Raycast and dupin

Neither lets an extension draw its own views either: Raycast's are React trees of its own components,
dupin's are rows, details and forms it draws, and both keep the look and the speed that way. This
contract is about as free as dupin's. Next to Raycast it lacks a Grid and an open view that the
extension updates as it works (Raycast's React state); the nearest here is a list answered again
in lines while its command runs. Both can come later as a new `apiVersion`, which leaves existing
extensions working.

## Decided

- The manifest is `ripcord.json`, not a key in `package.json`, so an extension needs no npm.
- Script Commands stay as they are; making them a kind of extension can wait.
- No sandbox per extension yet; permissions are declarations, as above.
- Emoji & Symbols, Pick Date and Script Commands stay in the app.
- Compiled executables are for the extensions in `ripcordapp/extensions` only, built by its CI.
- `privileged:<command>` is for first-party extensions only, until there is a rule for which
  commands a third-party one may name.

## Open questions

- How are first-party extensions installed: bundled with the app and on by default, or installed on
  first run? Needed before a built-in is removed, not for step 1.
- Lid Awake's cleanup runs `pmset -a disablesleep 0`, which also ends another app's hold on the same
  setting (sidepulse keeps the Mac awake with the lid closed the same way). Settle before step 3.
