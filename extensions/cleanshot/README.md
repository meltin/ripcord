# CleanShot X

CleanShot X's commands as a Ripcord extension, each a `run` command that opens CleanShot X's URL
scheme (`cleanshot://…`, [its API](https://cleanshot.com/docs-api)), as the built-in and Raycast's
extension do. The capture commands take an Action field (copy, save, annotate, upload or pin), and
Open Settings a Tab; left alone, CleanShot X does as it's set to.

Written in sh, so it starts in a few milliseconds and needs nothing installed.

To try it, link this folder into `~/.config/ripcord/extensions/`:

```sh
ln -s "$PWD" ~/.config/ripcord/extensions/cleanshot
```
