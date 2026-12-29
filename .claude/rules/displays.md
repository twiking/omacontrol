---
paths:
  - "lib/monitors.sh"
  - "sections/DisplaysSection.qml"
  - "ui/DisplayCanvas.qml"
  - "ui/displays.js"
---

# Displays

> **Read this when:** you touch `lib/monitors.sh`, `sections/DisplaysSection.qml`, `ui/DisplayCanvas.qml` or `ui/displays.js`.

## Why a display is written down as well as applied

A display is unplugged and plugged back in, and Hyprland matches its monitor
rules again on every connect. So a resolution or a scale set on the Displays page becomes an
`hl.monitor` call in the managed file, and stays there while the display is
away so it is in force again the moment it is plugged back in.

**A display is only set up while it is in front of you.** There was a row for
typing the name of one that is not — the model, or a connector — and it asked
the reader to know how Hyprland spells a screen they cannot see, to configure
a resolution nothing could list, against an identity that was a guess until
the display finally arrived to prove it wrong. A display that has *been*
configured still keeps its group while it is unplugged, which is the half of
this worth having. `hyprctl keyword monitor`
was the original bug there — it answers "keyword can't work with non-legacy
parsers" on stderr while exiting 0, so both settings looked applied and never
were.

**A connector is not a display.** `DP-2` is whichever screen is in that socket:
the monitor at work and the one at home are both `DP-2`, so settings keyed by
connector followed the cable instead of the screen. A display is therefore
keyed by what it says about itself — `desc:Dell Inc. DELL U2724D 1A2B3C4`,
which Hyprland matches as a monitor rule the same way the hand-written
`monitor = desc:...` lines of a `.conf` setup always did. That key is what the
store is keyed by, what `output` says in the managed Lua, and what a setting
key (`monitor:<key>:scale`) names; a connector name is the fallback, for a
display that reports no description, and is still accepted as input. Entries
written against connectors are re-keyed once, to whatever is in that connector
now (`monitorsSchema` 3).

The one exception is `monitors.lua`, below: the clamshell watcher looks the
laptop panel up by the connector name `omarchy-hyprland-monitor-laptop` prints,
so a `desc:` rule there is a rule it cannot see.

**The whole of a monitor rule, and one place that renders it.** Beyond
resolution and scale a display carries a refresh rate, a rotation, variable
refresh, HDR, a mirror and a position — and two of those are not written the
way they are stored. `disabled` is the *whole* rule (a display that is off has
no mode or position to be given), and HDR is two Hyprland keys, `cm = "hdr"`
and `bitdepth = 10`. That translation lives in `MONITOR_FIELDS_JQ` and nowhere
else. It had to: the live apply and the generated file each rendered the store
their own way, and the file wrote `hdr = true`, which Hyprland does not know —
so the switch worked until the next reload and then quietly did not.

A rule of ours **replaces** Omarchy's rather than merging with it, so every
write fills in what the user did not set from what the display is doing now
(`monitor_in_force`). Position is the exception: pinning coordinates nobody
asked for would freeze a layout that currently follows whatever is plugged in,
so it joins the rule only once a display has actually been dragged. A display
that is off reports its mode as `0x0@60`, which is not a resolution and must
never reach a rule — it reads as `preferred` instead.

**Resolution, position, scale and rotation are saved in Omarchy's own record.**
Omarchy applies `~/.local/state/omarchy/monitors/settings` after our file, as a
rule named for the connector. Hyprland adds a rule to an earlier one only when
the two have the *same* name, and otherwise the last one that matches a display
is all it gets. Ours says `desc:`, so one scale saved from Omarchy's panel took
our resolution, HDR and variable refresh with it at the next reload.

- The four go through `omarchy-hyprland-monitor-persist`, and the page shows the
  record over our own rule. What it holds is what is in force.
- **Nothing of ours goes into a rule named for a connector.** Hyprland keeps
  such a rule when the display is unplugged, so the next one in that socket got
  the HDR of the last. "Off" is the worst: Hyprland never announces a display
  whose rule says off, so no handler can clean up after it. Instead
  `render_monitor_takeover_lua` wraps `hl.monitor`, as Omarchy's own
  `wide-gamut.lua` does for the same leak: a rule sent to a socket with one of
  our displays in it is added to that display's `desc:` rule. That is also what
  keeps HDR and variable refresh when Omarchy's panel changes a scale. At login
  no display is listed while the config is read, so such a rule is kept for the
  display that turns up. Without that, Omarchy's mirroring stopped at every login.
- `false`, `""` and `0` are rendered only when somebody chose them. A rule adds
  to an earlier one of the same name, so a display their config turned off stays
  off unless ours says `disabled = false`. A `vrr = 0` nobody chose would
  overrule `misc.vrr`.
- **A new size moves the neighbours**, through Omarchy's own
  `omarchy-hyprland-monitor-layout`, in the same step. A display dragged on its
  own takes everybody's place with it: Hyprland puts the ones without a place to
  the right of the ones with. A neighbour with nothing set here is treated as
  Omarchy's own panel treats it, and gets no rule of ours: one made from what it
  was doing lost the fields nobody reads back, and stopped later edits to
  `monitors.lua` from counting. The cost is Omarchy's too. One set up by hand
  under `desc:` loses its HDR and variable refresh to the connector's rule. And
  one that is off is not moved, so it can overlap when it comes back on.
- Our own rule still says everything. It is what counts when the record is not
  read: an older Omarchy, a config without the toggles, or
  `omarchy_monitor_panel_settings = false`, which can be added at any time.
  `monitor_records_ask` asks Hyprland, which has just run that config, instead
  of reading their Lua. **Silence is not a no**: with no answer, or a config that
  broke on the way, the four are refused and nothing is written. Whether to
  render the wrapper is read off the disk, so an unrelated setting saved at such
  a moment does not strip it.
- Settings from before this are converted when the display is next changed, never
  by opening the window. The values come from the record or the screen, not from
  the store, which may be the older word.
- `monitorRecords` is kept by the record's own name for a display. Two alike are
  told apart there by a number that can change hands, and the way back has to
  stay with the line it belongs to. It holds the line from before this window
  (`before`), the one it last left (`saved`), and the scale it ran at then: a
  line that has to stay is never left without one, or Hyprland guesses.
- **Whose a value is, is decided field by field.** Omarchy saves every display's
  line again whenever it moves one, so a changed line says nothing. A field that
  differs from `saved` is theirs: it loses its mark, and a reset of it says so
  and fails. Places go together, since half an old arrangement overlaps.
- A display that is not plugged in has no connector to save by. Without a record
  its settings wait in our rule. With one, a change is refused. It can go back
  while away unless other displays have been moved for ones still changed;
  Undo all always works.
- Two displays alike share one `desc:` rule, which cannot say which is where, so
  Omarchy's rules for them are passed through and HDR and variable refresh do
  not outlive a record. Turning one of them off is refused. Omarchy's command also breaks a name with a backslash in
  it, so such a display stays in our own rule.
- Saving a scale makes Omarchy set `GDK_SCALE` from the lowest one, as its own
  panel does.

**Letting go of a display leaves nothing behind.** The rule goes with the last
setting on it, whichever way that setting went back: its reset, the control set
to the old value by hand, or **Undo all**, plugged in or not. Before #50 only
the reset did it. The control left a whole rule in force with no change mark on
the page, and a display that was unplugged could not be put back at all.
**Forget** also puts back a panel scale changed in a line of theirs in
`monitors.lua`, unless they have edited it since. A rule with no record beside
it is from a version that kept none, so only Forget and Undo all may drop it.

**What a setting was is read off the rule, not off the screen, once there is a
rule.** A display that is off has taken nothing yet and answers with what it
had before.

**The arrangement is a picture because the question is one.** "Is the laptop
left of the monitor" cannot be answered from two pairs of coordinates. Dragging
snaps to the neighbours' edges, pushes out of any overlap along the cheapest
axis, and then *closes whatever gap is left* — that last step is the one worth
keeping: Hyprland will lay out two displays with a hole between them, and the
pointer then cannot cross. The geometry is in `ui/displays.js` so it can be
read, and tested, without a compositor. The approach is Fluffet's
`omarchy-advanced-displays` (MIT).

**Brightness is a reading, not a setting.** It is moved by the media keys and
Omarchy's own OSD, and on a desktop monitor asking means a DDC/CI round trip
over the video cable — two thirds of a second cold, which is not a price every
write on every other page should pay. So it is not in the state document: the
Displays page polls `display brightness` while it is the page on screen, the
way Network and Bluetooth do, and `omarchy-brightness-display` is what answers,
because it already knows that a laptop panel is the kernel backlight and
everything else is DDC.

**A switch is only offered when it can work.** HDR appears only for a display
whose EDID claims it, and the variable-refresh row shows the range the EDID
gives. Both come from `edid-decode`, and the output decides whether it worked,
not the status: an EDID with a mistake in it is common and mostly still
readable. **Not `di-edid-decode`**, which prints the same lines but segfaults on
a Dolby Vision block of a version it does not know (0.3.0 and 0.4.0 both,
libdisplay-info #62), with nothing printed and a core dump on every state read.
It is not a fallback for the same reason. `edid-decode` is in `v4l-utils`, which
every Omarchy has through `ffmpeg`.

**The laptop panel's scale is not ours to keep.** This is for an Omarchy that
keeps no record; where it does, the watcher reads that first and nothing goes
into `monitors.lua`. Omarchy watches the internal
display: while a laptop is docked, `omarchy-hyprland-monitor-clamshell` runs
every couple of seconds, reads the scale out of `monitors.lua`, and puts the
panel back to it. A scale set from this page survived about a second, silently.
So for the internal panel — and only for its scale — the number is written into
`monitors.lua` as well, in place, the way every other hand-written config here
is edited: the rule for the panel gets its `scale` replaced, or a marked rule is
appended if there is none. Then the watcher enforces what this page chose. Every
line added carries the `-- omacontrol` marker, comments included, so removing
the setting takes the whole block. An external display needs none of this.

**And turning it off is not ours either.** `omarchy-hyprland-monitor-internal
on|off` writes the rule that disables the panel into Omarchy's own toggles
directory, and the writing-down is the point: the clamshell watcher and
`omarchy-hw-recover-internal-monitor` clear that file again the moment the
external display goes away, so a lid closed on a dock is never left with no
screen at all. A `disabled = true` of ours had no way back — the panel stayed
dark through the undock and the next boot, with nothing on screen to turn it on
with. So the switch calls their command, our own `disabled` is dropped from the
store rather than left to fight it, and the `require` in `hyprland.lua` sits
above `require("default.hypr.toggles")` so their rule is the one read last.
Where that require is not there — a setup still on `.conf` — the toggle would
write a file nothing reads, so our own rule goes in instead.

**Most of what the store holds is not a setting**, only what is needed to say
what changed and put it back: `hypr` and `hyprOriginal` (Hyprland keys we
override and what they were), `written` (pre-change values for settings living
in other people's configs), `devices`, `monitors`, `bindings`, and `extras`
(animation speed, full opacity). The exceptions are the things that exist
nowhere else because nothing else owns them: `windowRules` and `workspaceRules`
(the Workspaces page), `barHidden` (a disabled widget's whole object and where
it sat), `newsRead` / `newsSeeded`, `dismissed`, and `monitorsSchema`. Delete
the store and no *setting* is lost — but those go with it.

