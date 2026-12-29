# OmaControl

An Omarchy shell plugin: one window for the settings that otherwise live
scattered across `~/.config/omarchy/shell.json`, the Hyprland config, the
per-application configs, and `~/.XCompose`.

It runs inside `omarchy-shell` — a single long-lived Quickshell (QML) process
that also draws the bar. There is no separate app: the plugin's service loads
the window on first use.

## Layout, and what each part may know

```
manifest.json          Plugin manifest — id, kinds, entry point
Panel.qml              The bar button; forwards show/hide/toggle to the service
Service.qml            Owns the window (loaded on first use), the `omacontrol`
                       IPC target, and the launcher entry
SettingsWindow.qml     Window chrome, sidebar, page routing, and the state
                       every page reads. Pages reach it as `app`.
writes.js              Which changes wait, and which replace one waiting
ui/                    Presentational components + the Palette and Strings singletons
                       NavRow is the base: one row the cursor can land on.
                       SettingRow and the table rows are layouts on top of it.
sections/              One file per page
bin/omacontrol         Subcommand routing
lib/                   One module per thing being configured
i18n/                  The words: en.json, and one catalog per language
```

Three rules keep the split honest:

- A `ui/` component knows how a control looks and reports what happened
  through a **signal**. It never knows which setting it is editing, and never
  reaches back into the window.
- A `sections/` page knows what its settings mean and calls `app` to read and
  write them. It never shells out.
- `lib/` shells out. It never knows what any of it looks like.

When a page needs something new, the value goes into `lib/state.sh`'s single
JSON document and a getter goes on the window; the page reads `app.something`.

## The six laws

These apply to every change. Everything else is in `.claude/rules/`, which
loads itself when you open a file it covers.

**1. Never parse and rewrite a hand-written config.** That is how a settings
app eats someone's setup. Every file we touch is one of three patterns:
generated wholly by us (`~/.config/hypr/omacontrol.lua`, or
`omacontrol.conf`), a marked block
inside their file (`bindings.lua`), or edited in place one value at a time
(`herdr/config.toml`, `tmux.conf`, `options.lua`). On top of that:
`backup_once` copies a hand-written file before the **first** write and never
again, and every format is validated in its own terms and rolled back on
failure. Full rules: `.claude/rules/other-peoples-files.md`.

**2. A QML change is not done until the shell has been restarted.** QML is
compiled into the long-lived Quickshell process and is not hot-reloaded, and a
page that fails to load leaves the window blank with no other sign — so a
`.qml` or `manifest.json` change that has not been through
`omarchy restart shell` has not been seen working and **must not be reported
as done**. Run `/verify`.

`lib/` and `bin/` are different and it is worth knowing which: the window
spawns `bash bin/omacontrol …` per call and `bin/omacontrol` re-sources every
module at the top of each invocation, so a shell change is live on the next
call. The exception is a watcher already running — `audio watch`,
`power watch` — which holds its code until its page is closed and reopened.

**3. Follow Omarchy by default.** How Omarchy does a thing is how this window
does it: its numbering, its names, its defaults, where it keeps a value and
what it calls it. Read its source for the version installed before designing
anything, since it moves: the Workspaces page went on offering 1-10 after 4.5
gave every display ten of its own. Doing it differently needs a reason, written
down where the difference is. That starts with its commands, which usually know
something you don't — `omarchy-bluetooth-power` clears an rfkill soft block
rather than setting BlueZ's `Powered`, because BlueZ forgets across reboots
and rfkill doesn't. Before building a page over something the bar already
shows, read the widget and use the same source, filter and labels.

**4. Theme first, always.** Never hardcode a colour in a page. Every surface
is an alpha over the theme's own foreground or accent, expressed in
`ui/Palette.qml`, so a Catppuccin desktop and a Gruvbox one each get the
design in their own colours.

**5. Comments say why, never what.** If a line explains the mechanics of the
code beside it, delete it. The ones worth writing record a decision, a
constraint, or a trap — an unbind before a bind so the override wins; the last
tmux assignment being the one that counts; reading the address from the Wi-Fi
device because the default route points at a VPN tunnel. User-facing strings
follow the same discipline in reverse: they say what a setting does for the
reader, never which command runs underneath.

**6. Fix every issue you find.** A bug met on the way to another one is part of
the work, whoever wrote it and whether or not anyone has reported it: fix it,
or it ships again with your change beside it. It goes in the same pull request
when it is in the code being changed, and in its own when it is not. When the
cause is in Omarchy, Hyprland or a tool we call, stop this window from setting
it off, and offer to report it upstream; posting there is the user's to
approve. "Worth a separate issue" is not an ending. What truly cannot be fixed
now is named to the user, with what stands in the way.

## Where each page writes

This app stores almost nothing. Each page writes into whatever owns the
setting:

| Page | Lands in |
| --- | --- |
| Windows, Layout, Effects, Groups, Keyboard, Mouse & touchpad, Workspaces | `~/.config/hypr/omacontrol.lua`, loaded last (`omacontrol.conf` on a `.conf` setup) |
| Layout, and a workspace's layout | Omarchy's own saved layouts, `~/.local/state/omarchy/workspace-layouts`, where it keeps them (4.5 on) |
| Windows (animations on and off) | Omarchy's own `no-animations` toggle, via `omarchy-toggle-animations` (4.5 on) |
| Appearance | Omarchy's own config, via `omarchy-theme-set`, `omarchy font set`, `omarchy display text size` |
| Bar, Idle & Lock, Plugins, Settings | `~/.config/omarchy/shell.json` (Plugins also *reads* plugins.omarchy.org, cached) |
| Bar (whether it is shown) | Omarchy's own `bar-off` toggle, via `omarchy-toggle-bar` |
| Keybindings | a marked block in `~/.config/hypr/bindings.lua` |
| Compose Keys | `~/.XCompose` |
| Herdr, Tmux, Neovim | their own configs, edited in place |
| Displays | `~/.config/hypr/omacontrol.lua`, applied with `hyprctl eval` — and, where Omarchy keeps them, resolution, position, scale and rotation in its own record, `~/.local/state/omarchy/monitors/settings`, via `omarchy-hyprland-monitor-persist`, and `omarchy-hyprland-monitor-layout` for the displays beside it (without that record, `monitors.lua` for the laptop panel's scale). Omarchy's own toggle turns that panel off |
| Audio, Network, Bluetooth, Power | nowhere — live system state, owned by PipeWire, NetworkManager, BlueZ and power-profiles-daemon |
| Overview | nowhere — every switch is Omarchy's own command, asked and relayed |
| Disk, Processes | nowhere — readings, plus the two or three things there are to *do* |

**Most of the store is not settings** — `hypr`/`hyprOriginal`, `written`,
`corners`, `devices`, `monitors`, `monitorRecords`, `bindings` and `extras` exist to say what changed and
put it back. The exceptions own themselves and nothing else holds them:
`windowRules`, `workspaceRules`, `barHidden`, `newsRead`, `newsSeeded`,
`dismissed`, `monitorsSchema`.

## The loop

`/verify` runs it: validate the manifest, `bash -n` over `lib/` and `bin/`,
qmllint against a recorded baseline, check the catalogs against the code,
restart the shell, open the window, check it **drew** rather than merely
opened, and read the journal from before the restart onwards.

There is one shell and it loads one tree. From a git worktree, or with several
agents at work, take the desktop with `turn.sh` first: the omacontrol-testing
skill says how. `verify.sh` refuses to pass a tree the shell is not loading.

QML errors surface **only** in the journal, and the ones that matter here do
not contain the word "error" — a binding loop, an undefined reaching a
QString, a page that failed to load, an ambiguous import reported as "File name
case mismatch".

`lib/` honours env overrides so writes can be aimed at a sandbox
(`OMACONTROL_STORE`, `OMACONTROL_HYPR_DIR`, `OMACONTROL_XCOMPOSE`,
`OMACONTROL_HERDR_CONFIG`, `OMACONTROL_TMUX_CONFIG`, `OMACONTROL_NVIM_OPTIONS`,
`OMACONTROL_BINDINGS_LUA`, `OMARCHY_SHELL_JSON`, and `XDG_STATE_HOME` for the
saved layouts) — but **redirecting the file
does not redirect the system**: a sandboxed Hyprland write still reaches the
running compositor through `hyprctl eval`. To see what a write *produces*
without performing one, read `render_managed_lua`.

## Where the rest lives

`.claude/rules/` — path-scoped; each loads when you open a file it covers.

| Rule | Covers |
| --- | --- |
| `other-peoples-files.md` `shell.md` `changed-and-reset.md` `omarchy-commands.md` | `lib/`, `bin/` |
| `hyprland.md` `displays.md` `workspaces.md` | the compositor, monitors, window rules |
| `reporting-pages.md` `news.md` `bar-and-plugins.md` | the pages that report, the feed, the bar and plugin lifecycle |
| `qml.md` `navigation.md` `design.md` `search.md` | anything the reader sees or types at |
| `i18n.md` | every word the reader sees, in a page, a component or `lib/`, and the catalogs |
| `migration.md` | `bin/omacontrol-migrate` |

A path-scoped rule fires when Claude **reads** a matching file with the Read
tool. **`sed`, `cat`, `python3` and a heredoc do not count**, and that is not a
detail: in bypass-permissions mode the harness asks for shell tools by
preference, so every rule in that table silently stops being delivered exactly
when the most code is being written fastest.

It has already cost something. `design.md` has said "a note earns its place by
adding a fact you cannot see" since before the Plugins page was rewritten; the
rewrite went in through `python3` heredocs, the rule never loaded, and the
table shipped with three lines of legend explaining a heart icon to the reader.

So: **before the first edit to a path in that table, `cat` the rules it names**
— not after, and not only when something feels uncertain. The rules exist
because these mistakes are not the kind that feel uncertain while you are
making them. Two in particular do not announce themselves:

- `design.md` for anything with a word of user-facing copy in it. Notes,
  descriptions, headings, chip labels, empty states. And `i18n.md` beside
  it: the word goes in `i18n/en.json`, not in the page.
- `shell.md` for anything in `lib/`, for the `pipefail` and `index(.)` traps
  that pass every test run by hand.

`.claude/skills/` — `omacontrol-testing` (verify a change in the running
shell), `omacontrol-new-page` (add a page end to end), `omacontrol-setting`
(add a setting that writes into someone else's config).

`.claude/commands/` — `/verify`, `/lint`, `/page-shot`, `/state-diff`.

`.claude/agents/` — `omacontrol-reviewer` reviews a diff against these laws;
`devils-advocate` argues the other side of a plan or a piece of work.
