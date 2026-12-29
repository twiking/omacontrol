---
paths:
  - "lib/*.sh"
  - "bin/*"
---

# Other people's files

> **Read this when:** you are about to write to any file OmaControl did not generate — a Hyprland config, `shell.json`, `tmux.conf`, `options.lua`, `config.toml`, `.XCompose`.

## The one rule about other people's files

**Never parse and rewrite a hand-written config.** That is how a settings app
eats someone's setup. Every file falls into one of three patterns:

1. **Generated wholly by us** — `~/.config/hypr/omacontrol.lua`, rendered
   from our store (`~/.config/omarchy/omacontrol.json`); `omacontrol.conf` and a
   `source =` line are rendered instead for a setup still on `.conf`. Hyprland
   settings are applied live with `hyprctl eval` on a Lua config — **never
   `keyword`, which does nothing there** and says so on stderr while exiting 0;
   `hypr_apply_live` falls back to `keyword` only when there is no
   `hyprland.lua`. They are recorded in the generated file, which is loaded last
   so the user's own files still say what they wrote. It is created with the
   first setting there is to put in it, not at install and not by opening the
   window: a state read writes the store, and `render_managed` starts no file
   that would say nothing. It is written again only when it would say something
   else, because Hyprland loads its config again on every write and drops the
   keys another plugin bound while running (#50). The `require` line goes into
   `hyprland.lua` at the same moment as the file is created —
   **above `require("default.hypr.toggles")`** where their config loads those,
   and moved up there if an older version left it at the end. Omarchy turns the
   laptop panel off by writing a monitor rule into its toggles directory, and a
   monitor rule of ours read afterwards replaces that one whole: the panel came
   straight back on, so their own toggle silently did nothing.
2. **A marked block inside their file** — keybindings, appended to
   `bindings.lua` between `-- >>> omacontrol bindings` markers. Everything
   outside the markers is copied through untouched, and removing the last
   binding removes the block.
3. **Edited in place, one value at a time** — `herdr/config.toml`, `tmux.conf`,
   Neovim's `options.lua`. These are hand-written *and* commented, so a value is
   replaced exactly where it stands (keeping its comment attached) and a new one
   is appended to its table or file.

**The store is written under a lock, by `edit_store` and `note_store` alone.**
A state read writes to it too, and so does the news, so two writers at once is
ordinary. Without the lock each put back a store without the other's change,
and on the very first write one of them could read the empty placeholder
`write_file` used to put down and save *blank* back: jq makes nothing of
nothing and exits 0, so a blank store stayed blank, and every setting undid
itself (#42). Now blank is an empty store, and one that holds something
unreadable is never taken for empty. `read_store` answers `{}` for showing;
anything that writes goes through `store_doc`, which fails instead. A command
that changes something outside the store before noting it calls `store_check`
first.

Two invariants on top:

- **First-touch backup.** `backup_once` copies any hand-written file to
  `<file>.omacontrol.bak` before the first write, and never again — later
  writes must not overwrite the pristine copy. Files we generate get no backup.
- **Validate, then roll back.** Each format is checked in its own terms:
  Herdr with `herdr config check`, Neovim by compiling the Lua, tmux by applying
  the option to the running server. On failure, restore the previous content and
  `die` with the tool's own message.
- **Read whole, or not written.** An edit that puts a file back reads it with
  `hold_file`, which stops the change when the file did not answer or is longer
  than a read goes. `<(read_file "$f") | write_file "$f"` turns a read that
  timed out into an empty file with one setting in it.
