# Bookmarks

Search Bookmarks as a Ripcord extension: the bookmarks in `~/.config/ripcord/bookmarks.md`, one
`- [Title](URL) - Optional description` per line under `# Group` headings, read as the built-in
reads them. Return opens one in the browser; ⌘K copies its URL or title.

Written in sh and awk, so it starts in a few milliseconds and needs nothing installed. Editing,
moving and deleting bookmarks wait for the `form` and `run` actions
([Extensions](../../docs/design/extensions.md)).

To try it, link this folder into `~/.config/ripcord/extensions/`:

```sh
ln -s "$PWD" ~/.config/ripcord/extensions/bookmarks
```
