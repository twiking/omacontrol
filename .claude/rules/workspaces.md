---
paths:
  - "lib/workspaces.sh"
  - "lib/apps.sh"
  - "sections/{Workspaces,Apps}Section.qml"
  - "ui/AppRules.qml"
---

# Workspaces and window rules

> **Read this when:** you touch `lib/workspaces.sh`, `sections/WorkspacesSection.qml`, `sections/AppsSection.qml` or `ui/AppRules.qml`.

## The Workspaces page

An application bound to a workspace is a window rule: `o.window("slack",
{ workspace = "3" })`, the line people write at the foot of `hyprland.lua` by
hand. Ours go into the managed Lua under `.windowRules`, keyed by window class,
rendered in the same shape so the two read alike. A rule is an override, so a
row carries Remove rather than a reset; an off switch or an empty workspace
deletes the field rather than writing `false`, since `float = false` would pin
a window tiled against the user's own config.

**The class is the trap.** Slack's desktop entry says `StartupWMClass=Slack`
and its windows say `slack`, and a Hyprland match is a case-sensitive regex.
So `workspace_apps` lists desktop entries but takes the class from a running
window of the same name in any case when there is one, and lists running
classes with no entry at all. An application that has never run is bound by
its entry's class, which is the best guess there is.

Their own single-line `o.window("<class>", { ... })` rules are read, never
written, and shown as "set in your own config"; a value picked for the same
class lands in our file, which loads last and wins per property. A match given
as a table is about more than a class and is left alone. Removing a rule they
wrote comments the line out in place with a note, after `backup_once` and with
a `luac -p` check and restore — the same targeted edit a device block gets.

**The rest of a window rule is a short list, on purpose.** Beyond workspace
and how it shows, an application gets display, a floating size as a width and
height in percent of the screen plus a Centred switch (coordinates are for
Lua), pinned, no initial focus, idle
inhibit and no screen share. Opacity, blur, animation and the like are the
Effects page's, per application in Lua only, and groups and tags are left
alone. Pinned and placement only mean anything floating, so turning floating
off drops both rather than keeping a promise Hyprland ignores.

**Autostart is a desktop id, not a command.** "Start when you log in" writes
`o.launch_on_start("slack.desktop")` — Omarchy's own helper, launching through
uwsm by desktop entry id the way the launcher does — so the switch exists only
for an application with a desktop entry; a bare window class has no command
to start. Their own `o.launch_on_start("<id>.desktop")` lines are read, put
the application on the page, and are commented out on Remove with its window
rule. A bare command in their autostart is theirs to keep.

**Workspaces themselves are the second half of the page.** `.workspaceRules`
renders as `hl.workspace_rule({ workspace = "3", ... })`: display, default on
that display, persistent, default name, layout, and one "borderless" switch
that writes the five look rules together. Only a workspace with something set
gets a group; the rest wait behind a picker, so ten empty groups do not bury
the applications. Their single-line `hl.workspace_rule` calls are read and
commented out on remove, exactly as window rules are.

**A workspace is one of a display's ten, from 4.5 on.** Hyprland still numbers
them in one run, and Omarchy gives each display a block: the second display's
Super + 3 is Hyprland's 13. Which display has which block is in
`~/.local/state/omarchy/monitors/workspaces`, and `workspace_places` counts from
it, so the page says what the keys and the bar say. The store, the rules and
the layout files keep Hyprland's number. Three things follow:

- **Never list 1 to 10 yourself.** Take `app.workspacePlaces`, and
  `app.workspaceLabel(id)` for one. Where the file is missing, on an older
  Omarchy, those are the plain ten.
- **A workspace is not moved to another display.** Omarchy puts it back, so the
  Display picker is gone there, and an application sent to a workspace is not
  asked for a display as well.
- **A workspace that does not exist yet is made on the focused display**,
  whatever its number says. So one with a setup, or an application sent to it,
  also gets a rule naming the display it belongs to.

**A name is for this window.** Omarchy's bar draws numbers and nothing else.
Hyprland is told the name as well, for a widget that reads it, except where
`workspace_names_reach_hyprland` says no: up to 4.6.3 Omarchy looks a workspace
up by its name, which makes Hyprland create a second one and leaves Omarchy's
own code failing at every reload. Hyprland reads `default_name` only as it makes
a workspace, so one already open is renamed as well.

**A layout is Omarchy's to keep, from 4.5 on.** It holds one file per
workspace and one for the default under `~/.local/state/omarchy/workspace-layouts`,
loaded after our managed file and winning over it, and floating exists only
there. So a layout picked here is written there too, and the page shows what
is saved there. Three traps:

- **The other files in that folder are Super + L choices.** Write or delete
  only the file of the workspace the reader just acted on. #45 swept every
  workspace with a setup, and lost layouts nobody had touched.
- **Setting the default clears the file of every workspace without windows**,
  ours included, so `workspace_layout_default_set` puts ours back.
- **An old `general:layout` override is not dead weight.** It counts for as
  long as Omarchy has no default saved, which is how it ships. It is folded
  into the new setting when a layout is next picked, never on a read.

**A rule only governs windows that open after it.** So every write also
applies the rule in force to the windows of that class already open, through
`hyprctl eval` and the `hl.dsp.window.*` dispatchers with a `window =
"address:0x…"` target. Without this, "Shown as: Floating" left a fullscreen
Typora fullscreen — and Typora, like most Electron apps, remembers how it was
closed, so it came back fullscreen however the rule read. Two dispatcher traps:
`hyprctl dispatch <old syntax>` on a Lua config parses its argument as Lua and
fails — silently, if stderr is dropped — so nothing here uses it; and
`hl.dsp.window.float()` toggles whatever argument it is given, so it is sent
only to a window on the wrong side of the rule. `fullscreen_state` and `move`
do set rather than toggle.

