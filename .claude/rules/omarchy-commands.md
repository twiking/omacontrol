---
paths:
  - "lib/*.sh"
  - "bin/*"
---

# Follow Omarchy by default

> **Read this when:** you are about to implement something Omarchy already does, or build a page over something the bar already shows.

## Read how Omarchy does it first

Its source is on the machine, under `/usr/share/omarchy`: the shell and its
widgets in `shell/`, the Hyprland side in `default/hypr/`, the commands in
`bin/`. Look there for the thing you are about to build, and match its model as
well as its commands: what it numbers, what it calls a thing, which file it
keeps a value in, and what it does with none set.

- **Check the version installed, and the ones still supported.** Omarchy
  changes how it works between releases. Tell them apart by what is there (a
  file, a command), not by a version number.
- **A setting that works against Omarchy is a bug here.** Hyprland will take a
  rule that Omarchy's own code undoes a moment later, and nothing says so.
- **Where Omarchy itself is wrong, do not set it off.** Look at its default
  branch, `quattro`, too: the fix may be written and not yet released, and then
  what is wanted is a check that stops applying once it arrives.

## Prefer Omarchy's commands to reimplementing them

Where Omarchy ships a command, drive it. It usually knows something you don't:

- `omarchy-bluetooth-power` clears an **rfkill soft block** rather than setting
  BlueZ's `Powered`, because BlueZ forgets across reboots and rfkill doesn't.
- `omarchy-bluetooth-device` trusts a device before connecting it.
- `omarchy-network-band` pins the band the same way the bar widget does.
- `omarchy-default-agent` / `-browser` / `-editor` install what is missing.

The Omarchy **menu definition** (`omarchy-menu.jsonc`, defaults merged with
`~/.config/omarchy/extensions/`) is the source of truth for pick-one groups —
agents, browsers, DNS providers. `menu_group_state` reads a group, and
`menu_run <entry-id>` runs an entry's action exactly as the menu would. Never
keep a second copy of those lists; they drift.

