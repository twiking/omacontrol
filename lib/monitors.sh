# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.

# ------------------------------------------------------------------ displays
#
# `hyprctl keyword monitor` does nothing on a Lua config: it answers "keyword
# can't work with non-legacy parsers. Use eval." on stderr while still exiting
# 0, so a resolution looked applied and never was. Everything here goes
# through `hyprctl eval 'hl.monitor({...})'`, which takes a partial table.
#
# A display is also the one setting on this page worth writing down: it is
# unplugged and plugged back in, and Hyprland matches its monitor rules again
# each time. So what is set here lands in the managed Lua like the rest, and a
# display that is not connected can be configured for the next time it is.
#
# ------------------------------------------------------ which display is which
#
# A connector is not an identity. DP-2 is whichever screen is in that socket:
# the work monitor at the desk and the one at home are both DP-2, and settings
# written against the connector followed the cable rather than the screen — a
# 4K desktop panel handed the laptop dock's scale the moment it was plugged in.
#
# So a display is keyed by what it says about itself. Hyprland matches monitor
# rules on `desc:<description>` as well as on connector name, which is what the
# hand-written `monitor = desc:Dell Inc. DELL U2724D 1A2B3C4, ...` lines in a
# .conf setup have always used. A key here is therefore:
#
#   desc:Dell Inc. DELL U2724D 1A2B3C4   — a display with an EDID description
#   DP-2                                  — the fallback, for a display that
#                                           reports no description at all
#
# The key is what the store is keyed by, what `output` says in the managed Lua,
# and what a setting key (`monitor:<key>:scale`) names. The connector name is
# kept alongside it for the page to show, and for the one place that still has
# to speak connectors: see monitor_lua_scale.
MONITOR_NAME_RE='^[A-Za-z][A-Za-z0-9]*(-[A-Za-z0-9]+)+$'

MONITOR_SCHEMA=3

# What an earlier version of this page wrote down.
#
# Schema 2: it recorded a scale and the mode it read off the display, then
# applied both with `hyprctl keyword monitor` — which does nothing on a Lua
# config. So every entry it left is a setting that never took effect: this
# machine's store asked for scale 1.80 while both displays ran at 1.6. Now that
# these entries are rendered into the managed file, keeping them would apply
# years-old fiction to someone's screens on the next reload. They are dropped
# once instead, and the page starts from what the displays are actually doing.
#
# Schema 3: entries were keyed by connector name. Those are re-keyed to the
# description of whatever is in that connector now — the best guess there is,
# and the same one the user was making when they set it.
monitor_migrate() {
  local schema store
  # A state read comes through here, and a store it cannot use is not one from
  # an earlier version. The displays are still there to be shown.
  store=$(store_doc) || return 0
  schema=$(jq -r '(.monitorsSchema // 0)' <<<"$store")
  [[ $schema =~ ^[0-9]+$ ]] || schema=0
  ((schema >= MONITOR_SCHEMA)) && return 0

  # On a .conf setup the keyword worked, so those entries are real settings and
  # not fiction — they are kept, and only the flag is written.
  if ((schema < 2)) && [[ -f $HYPR_DIR/hyprland.lua ]]; then
    # Asked again with the store held: a second read arriving here late would
    # drop what has been set since.
    edit_store 'if (.monitorsSchema // 0) >= 2 then . else .monitors = {}
      | if .written then .written |= with_entries(select(.key | startswith("monitor:") | not)) else . end end'
  fi

  ((schema < 3)) && monitor_rekey_to_description

  note_store '.monitorsSchema = $v' --argjson v "$MONITOR_SCHEMA"
}

# Connector name → description key, for everything already written down. Only
# the displays plugged in right now can be re-keyed: nothing else says what was
# ever in that socket. An entry for a display that is not here keeps its
# connector key and goes on working as one.
monitor_rekey_to_description() {
  local map
  map=$(jq -c '
    map(select(.key != .name)) | map({ (.name): .key }) | add // {}' <<<"$(monitor_live)")
  [[ -z $map || $map == "{}" ]] && return 0

  edit_store '
    def rekey($k): $map[$k] // $k;
    .monitors = ((.monitors // {}) | with_entries(.key |= rekey(.)))
    | if .written then
        .written |= with_entries(
          if (.key | startswith("monitor:")) then
            ((.key | ltrimstr("monitor:")) | split(":")) as $parts
            | if ($parts | length) >= 2
              then .key = "monitor:" + rekey($parts[:-1] | join(":")) + ":" + $parts[-1]
              else .key = "monitor:" + rekey($parts | join(":"))
              end
          else . end)
      else . end' --argjson map "$map"
}

# What Hyprland reports, including the displays it knows about but has turned
# off. Modes arrive as "3840x2160@60.00Hz" and go back as "3840x2160@60.00",
# so the "Hz" comes off here rather than in the page.
#
# `mode` is the entry from that same list the display is running, not a string
# built from its width and height: the picker compares what it is set to
# against the options it offers, and 59.99700 matches none of them.
monitor_live() {
  capture hyprctl -j monitors all | jq -c '
    (map({ key: (.id | tostring), value: .name }) | from_entries) as $names
    | [ .[] | . as $m
      | ([$m.availableModes[]? | sub("Hz$"; "")]
         | reduce .[] as $x ([]; if index($x) then . else . + [$x] end)) as $modes
      | ($m.description // "") as $desc
      | { name: $m.name,
          key: (if $desc == "" then $m.name else "desc:" + $desc end),
          description: $desc,
          disabled: ($m.disabled // false),
          focused: ($m.focused // false),
          scale: $m.scale,
          width: $m.width,
          height: $m.height,
          refreshRate: ($m.refreshRate | floor),
          transform: ($m.transform // 0),
          # Hyprland reports vrr as a boolean when it is off and as the mode
          # number when it is on, so both shapes have to come back as a number.
          vrr: (($m.vrr // 0) | if . == true then 1 elif . == false then 0 else . end),
          hdr: ((($m.colorManagementPreset // "") | ascii_downcase) == "hdr"),
          # "none" is Hyprland saying a display mirrors nothing, which is not
          # the name of a display. The one it does mirror comes as a number,
          # and a rule takes a name.
          mirror: (($m.mirrorOf // "none") | tostring
                   | if . == "none" then "" else ($names[.] // .) end),
          # Where the display sits in the layout, in logical pixels. A disabled
          # display reports -1x-1, which is not a position.
          x: (if ($m.disabled // false) then 0 else ($m.x // 0) end),
          y: (if ($m.disabled // false) then 0 else ($m.y // 0) end),
          modes: $modes,
          # A display that is off reports no mode at all — 0x0 at 60 Hz, which
          # is not a resolution and must never be written into a rule. What it
          # will do when it comes back on is whatever it asks for.
          mode: (if ($m.width // 0) > 0 and ($m.height // 0) > 0
                 then (($modes
                        | map(select(startswith("\($m.width)x\($m.height)@")))
                        | sort_by((split("@")[1] | tonumber) - $m.refreshRate | fabs)
                        | first)
                       // "\($m.width)x\($m.height)@\($m.refreshRate | floor)")
                 else "preferred" end),
          connected: true } ]' 2>/dev/null || echo '[]'
}

# What a display says about itself that Hyprland does not pass on: whether it
# can do HDR at all, and the refresh range it will accept as variable. Both are
# in the EDID the kernel keeps, and neither is worth offering a switch for when
# the answer is no — an HDR switch on a monitor without HDR is a switch that
# does nothing and says nothing about why.
#
# Keyed by connector, which is what /sys names, and folded onto displays by the
# caller. Missing edid-decode is not an error: every row it feeds is optional.
#
# Not di-edid-decode, and not as a fallback either: it crashes on a Dolby Vision
# block of a version it does not know, before printing any of what it had read,
# so the display lost its HDR switch and every state read left a core dump.
monitor_edid() {
  command -v edid-decode >/dev/null 2>&1 || { echo '{}'; return 0; }
  local out
  out=$(for dir in /sys/class/drm/card*-*/; do
          [[ -r $dir/edid ]] || continue
          local decoded connector
          # An EDID with a mistake in it is common and mostly still readable,
          # so the output decides whether it worked, not the status.
          decoded=$(timeout 2 edid-decode "$dir/edid" 2>/dev/null)
          [[ -n $decoded ]] || continue
          connector=${dir%/}; connector=${connector##*/}; connector=${connector#*-}
          local hdr=false range
          grep -q 'HDR Static Metadata' <<<"$decoded" && hdr=true
          range=$(grep -o -m1 '[0-9]*-[0-9]* Hz V' <<<"$decoded" | sed 's/ Hz V//')
          printf '%s\t%s\t%s\n' "$connector" "$hdr" "$range"
        done)
  emit_json "$(jq -Rc -s '[ split("\n")[] | select(length > 0) | split("\t")
                           | { key: .[0],
                               value: { hdrCapable: (.[1] == "true"),
                                        vrrRange: (.[2] // "") } } ] | from_entries' <<<"$out")" '{}'
}

# The live display a key names, or `null`. A key matches its own display, and a
# connector name still matches the display in that socket, so a setting written
# before this file knew about descriptions goes on finding its screen.
#
# `desc:` is a prefix match, the way Hyprland matches it: a hand-written
# `desc:Dell Inc. DELL U2724D` names the display whose full description
# carries a serial the user did not type.
#
# $2 is the live list when the caller already has it — one page load asks about
# every display, and `hyprctl monitors all` is not free.
monitor_find() {
  local key=$1 live=${2:-}
  [[ -n $live ]] || live=$(monitor_live)
  jq -c --arg n "$key" '
    def matches($e):
      $e.key == $n
      or $e.name == $n
      or (($n | startswith("desc:")) and $e.description != ""
          and ($e.description | startswith($n[5:])));
    (map(select(matches(.))) | first) // null' <<<"$live"
}

# The key this window should file a display under, given whatever it was handed:
# a connector name, a partial description, or a key already. A display that is
# not connected cannot be resolved, so what was typed stands as the key.
monitor_key() {
  local found
  found=$(monitor_find "$1" "${2:-}")
  [[ $found == null ]] && { printf '%s\n' "$1"; return 0; }
  jq -r '.key' <<<"$found"
}

# The connector a key is plugged into, or nothing. Only for talking to things
# that deal in connectors — Hyprland itself takes the key.
monitor_output_name() {
  local found
  found=$(monitor_find "$1" "${2:-}")
  [[ $found == null ]] && return 0
  jq -r '.name' <<<"$found"
}

# Their own hl.monitor lines. Read, never written: a display already set up in
# monitors.lua would otherwise read as unconfigured here, and a resolution
# picked from this page would silently fight the line they wrote.
#
# One call per line is what Omarchy's own template writes, and all that is
# read: a table split over several lines is left to say nothing rather than be
# half understood. The global rule (`output = ""`) is not a display.
#
# Their output string is put through monitor_key, so a rule they wrote against
# DP-2 and one this window wrote against the description of the screen in DP-2
# are recognised as being about the same display.
monitor_config_settings() {
  local file line name mode scale live out='{}'
  live=$(monitor_live)
  while IFS= read -r line; do
    name=$(sed -nE 's/.*output *= *"([^"]+)".*/\1/p' <<<"$line")
    [[ -n $name ]] || continue
    name=$(monitor_key "$name" "$live")
    mode=$(sed -nE 's/.*mode *= *"([^"]+)".*/\1/p' <<<"$line")
    scale=$(sed -nE 's/.*scale *= *([0-9]+(\.[0-9]+)?).*/\1/p' <<<"$line")
    out=$(jq -c --arg n "$name" --arg m "$mode" --arg s "$scale" \
      '.[$n] = ((.[$n] // {})
        | (if $m == "" then . else .mode = $m end)
        | (if $s == "" then . else .scale = ($s | tonumber) end))' <<<"$out")
  done < <(for file in "$HYPR_DIR"/*.lua; do
             [[ -f $file ]] || continue
             [[ $file == "$MANAGED_LUA" ]] && continue
             read_file "$file" | grep -E '^[^-]*hl\.monitor'
           done)
  printf '%s\n' "$out"
}

# Every display worth a group on the page: the ones plugged in, the ones this
# window has settings for, and the ones their own config names. A display you
# own is not always plugged in, so the ones that are not are listed too rather
# than losing their settings the moment they are unplugged.
#
# `name` is the key — it is what a setting key is built from, so the page keeps
# calling it the display's name. `label` is what to put on the group, since
# "desc:Dell Inc. DELL U2724D 1A2B3C4" is an identity and not a title.
monitor_state() {
  monitor_migrate
  local live records identities='{}' name
  live=$(monitor_live)
  records=$(monitor_records)
  if [[ $records != "{}" ]]; then
    while IFS= read -r name; do
      identities=$(jq -c --arg n "$name" --arg i "$(monitor_identity "$name" "$live")" '.[$n] = $i' <<<"$identities")
    done < <(jq -r --argjson live "$live" '((.monitors // {} | keys) + ($live | map(.key))) | unique[]' <<<"$(read_store)")
  fi
  jq -c -n \
    --argjson live "$live" --argjson records "$records" --argjson identities "$identities" \
    --argjson stored "$(jq -c '.monitors // {}' <<<"$(read_store)")" \
    --argjson configured "$(monitor_config_settings)" \
    --argjson edid "$(monitor_edid)" "$MONITOR_RECORD_JQ"'
    def entry($name; $live):
      # Where Omarchy has a record it is the one in force, so what our own rule
      # says of the four it keeps is not what the display does.
      recorded($records[$identities[$name] // ""]; $live.modes // []) as $record
      | (($stored[$name] // {})
         | if $record == null then . else del(.mode, .scale, .transform, .position) + $record end) as $ours
      | ($configured[$name] // {}) as $theirs
      | ($live.description // (if ($name | startswith("desc:")) then $name[5:] else "" end)) as $desc
      | { name: $name,
          output: ($live.name // ""),
          description: $desc,
          # The description alone: the connector has a row of its own, and a
          # description out of Hyprland is long enough without it. No
          # apostrophe in this comment: the whole filter is one shell string.
          label: (if $desc != "" then $desc
                  elif $live != null then $live.name
                  else $name end),
          connected: ($live != null),
          disabled: ($live.disabled // false),
          modes: ($live.modes // []),
          width: $live.width,
          height: $live.height,
          refreshRate: $live.refreshRate,
          # What is in force: what was set here, else what their config gives
          # it, else what it is actually running.
          mode: ($ours.mode // $live.mode // $theirs.mode // "preferred"),
          scale: ($ours.scale // $live.scale // $theirs.scale // 1),
          # The rest of a monitor rule, each read the same way: what was set
          # here, else what the display is actually doing. A display that is
          # not here answers only from what we wrote down.
          transform: (($ours.transform // $live.transform // 0) | tonumber? // 0),
          vrr: (($ours.vrr // $live.vrr // 0) | tonumber? // 0),
          hdr: (($ours.hdr // $live.hdr // false) == true),
          mirror: (($ours.mirror // $live.mirror // "") | tostring),
          # A disabled display is the one setting here that is a fact about
          # the rule rather than about the screen: Hyprland reports a display
          # it was told to turn off as disabled, which is the same answer.
          off: (($ours.disabled // $live.disabled // false) == true),
          position: ($ours.position // (if $live == null then "" else "\($live.x)x\($live.y)" end)),
          # What the display can do, rather than what it is doing. Both come
          # off its EDID, and neither is worth a control when the answer is no.
          hdrCapable: ((($edid[$live.name // ""] // {}).hdrCapable // false) == true),
          vrrRange: ((($edid[$live.name // ""] // {}).vrrRange // "") | tostring),
          settings: ($stored[$name] // {}),
          configured: $theirs };
    ($live | map(.key)) as $connected
    | ($connected + (($stored | keys) + ($configured | keys) | sort | unique)
       | reduce .[] as $n ([]; if index($n) then . else . + [$n] end)) as $names
    | [ $names[] as $n
        | entry($n; ($live | map(select(.key == $n)) | first)) ]'
}

# The fields a display's settings make, in the order and the spelling Hyprland
# takes them — one definition, because the live apply and the generated file
# have to say exactly the same thing and once did not: the file rendered its
# own `hdr = true`, which is not a Hyprland key at all.
#
# Two fields are not written the way they are stored. `disabled` is the whole
# rule — a display that is off has no mode, position or scale to be given —
# and HDR is two Hyprland keys rather than one, so it is kept as the switch
# the page shows and rendered as what Hyprland takes.
#
# Off, none and 0 are said only where somebody chose them ($chosen): Hyprland
# adds a rule to an earlier one of the same name, so one their config turned off
# stays off unless ours says otherwise. The ones filled in to keep a rule whole
# are left out, or a 0 nobody picked would overrule their `misc.vrr`.
MONITOR_FIELDS_JQ='
  def monitor_fields($s; $chosen):
    if ($s.disabled // false) == true then [["disabled", true]]
    else
      [ $s | to_entries[]
        | select(.key != "hdr")
        | select((.key | IN("disabled", "mirror", "vrr") | not)
                 or (.value | . != false and . != "" and . != 0)
                 or (.key | IN($chosen[])))
        | [.key, .value] ]
      + (if ($s.hdr // false) == true then [["cm", "hdr"], ["bitdepth", 10]]
         elif "hdr" | IN($chosen[]) then [["cm", "srgb"], ["bitdepth", 8]] else [] end)
    end;
  def monitor_field_text($pair):
    $pair[0] + " = "
    + (if ($pair[1] | type) == "string" then ($pair[1] | @json) else ($pair[1] | tostring) end);
  def monitor_chosen($store; $n):
    ("monitor:" + $n + ":") as $mark
    | [ ($store.written // {}) | keys[] | select(startswith($mark)) | ltrimstr($mark) ];
'

# One `hl.monitor({...})` table on a single line, for `hyprctl eval`. $2 is a
# field that is being set now and may not have its mark yet.
monitor_lua_table() {
  jq -r --arg n "$1" --arg f "${2:-}" "$MONITOR_FIELDS_JQ"'
    "{ output = " + ($n | @json)
    + ([monitor_fields(.monitors[$n]; monitor_chosen(.; $n) + [$f])[] | ", " + monitor_field_text(.)] | join(""))
    + " }"' <<<"$(read_store)"
}

# The same rule as the block the managed file carries, from the store given.
monitor_lua_block() {
  jq -r --arg n "$1" "$MONITOR_FIELDS_JQ"'
    "hl.monitor({\n  output = " + ($n | @json) + ","
    + ([monitor_fields(.monitors[$n]; monitor_chosen(.; $n))[] | "\n  " + monitor_field_text(.) + ","] | join(""))
    + "\n})\n"' <<<"$2"
}

# ------------------------------------------------ what Omarchy keeps for itself
#
# Omarchy saves a display's mode, position, scale and rotation in one file, by
# the physical display, and applies them after everything of ours. The rule it
# makes is named for the connector and a rule wins whole, so one scale saved
# from its display panel took our resolution, HDR and variable refresh with it
# at the next reload. Those four are therefore saved there too, with its own
# command, and its panel, Station and this window all speak of one record.
#
# Our own rule goes on saying all of it, because it is the one that counts
# where the record is not read. It is also the one that wins: see
# render_monitor_takeover_lua.
#
# `monitorRecords` is what this window has to put back in that file, by the
# name the record itself uses, which for two displays alike can change hands:
#   name     the display's key here
#   before   its line before this window saved anything, or nothing
#   saved    the line as this window last left it
#   scale    what it ran at then, for a line that has to stay: the rule Omarchy
#            makes from one without a scale is a display at Hyprland's own guess,
#            and not at the one their monitors.lua gives to every display
MONITOR_SAVED="${XDG_STATE_HOME:-$HOME_DIR/.local/state}/omarchy/monitors/settings"
MONITOR_SAVED_FIELDS='^(mode|scale|transform|position)$'
MONITOR_RECORDS=""
MONITOR_HANDED='[]'

# Whether this Omarchy has the record at all, which the disk can say.
monitor_records_shipped() {
  [[ -f $HYPR_DIR/hyprland.lua \
     && -f ${OMARCHY_PATH:-/usr/share/omarchy}/default/hypr/monitor-settings.lua ]] \
    && command -v omarchy-hyprland-monitor-persist >/dev/null 2>&1
}

# Whether the running config applies it: `yes`, `off` for somebody who has asked
# for monitors.lua alone to be in charge, `no` where the toggles are not loaded.
# Hyprland knows, having just run all of it, and an error is the one thing an
# eval can answer with.
#
# Silence is not a no. Taken for one, a scale went into our own rule while
# Omarchy's record went on overruling it. Nor is a config that loads the toggles
# and yet has nothing from them: that one broke on the way.
monitor_records_ask() {
  [[ -z $MONITOR_RECORDS ]] || return 0
  MONITOR_RECORDS=no
  monitor_records_shipped || return 0
  case $(capture hyprctl eval 'if not (o and o.monitor_settings and o.workspaces) then error("not loaded", 0) elseif _G.omarchy_monitor_panel_settings == false then error("switched off", 0) end') in
    ok) MONITOR_RECORDS=yes ;;
    *"switched off"*) MONITOR_RECORDS=off ;;
    *"not loaded"*) read_file "$HYPR_DIR/hyprland.lua" | grep -E "$HYPR_TOGGLES_RE" >/dev/null \
      && MONITOR_RECORDS=unknown ;;
    *) MONITOR_RECORDS=unknown ;;
  esac
  return 0
}

monitor_records_kept() {
  monitor_records_ask
  [[ $MONITOR_RECORDS == yes ]]
}

monitor_records_answered() {
  monitor_records_ask
  [[ $MONITOR_RECORDS != unknown ]] || die "Hyprland did not answer, so nothing was changed"
}

# A record that is there and cannot be read says nothing about whose it is, and
# saving over it would lose what it says of every other display.
monitor_records_readable() {
  [[ ! -s $MONITOR_SAVED ]] || read_file "$MONITOR_SAVED" >/dev/null \
    || die "could not read $MONITOR_SAVED, so it was left as it was"
}

# The record's lines, and one line taken apart and put together. A line from
# before rotation was saved is one field shorter, and stays that way.
#
# A scale is the same when Omarchy would call it the same: it saves the number
# back as Hyprland reports it, 1.6666666 for our 1.66667.
MONITOR_LINE_JQ='
  def four: ["mode", "position", "scale", "transform"];
  def cells: split("\t") as $c
    | { mode: ($c[0] // ""), position: ($c[1] // ""), scale: ($c[2] // ""),
        transform: (if ($c | length) > 4 then $c[3] else "" end) };
  def line($identity; $was):
    if all(.[]; . == "") then ""
    else [.mode, .position, .scale]
      + (if .transform == "" and ($was | split("\t") | length) == 4 then [] else [.transform] end)
      + [$identity] | join("\t") end;
  def same($f; $a; $b): $a == $b
    or ($f == "scale" and ([$a, $b | tonumber?] | length == 2 and (.[0] - .[1] | fabs) < 0.001));
  def marked($store; $n; $re): ("monitor:" + $n + ":") as $mark
    | any(($store.written // {}) | keys[]; startswith($mark) and (ltrimstr($mark) | test($re)));
'

# { "<identity>": "<line>" }
monitor_record_lines() {
  [[ -s $MONITOR_SAVED ]] || { echo '{}'; return 0; }
  emit_json "$(read_file "$MONITOR_SAVED" | jq -R -s -c '
    [ split("\n")[] | . as $line | split("\t") | select(length >= 4 and .[-1] != "")
      | { key: .[-1], value: $line } ] | from_entries')" '{}'
}

# { "<identity>": { mode, position, scale, transform } }, each only where one
# was saved, for what the record has in force.
monitor_records() {
  monitor_records_kept || { echo '{}'; return 0; }
  jq -c "$MONITOR_LINE_JQ"'map_values(cells
    | with_entries(select(.value != ""))
    | with_entries(if .key | IN("scale", "transform") then .value |= tonumber? else . end))' \
    <<<"$(monitor_record_lines)"
}

# What the record calls a display. Omarchy numbers displays that describe
# themselves alike, so for one that is here only its own command knows.
monitor_identity() {
  local output known
  output=$(monitor_output_name "$1" "${2:-}")
  if [[ -n $output ]]; then
    known=$(omarchy-hyprland-monitor-identity "$output" 2>/dev/null)
  else
    known=$(jq -r --arg n "$1" '[ (.monitorRecords // {}) | to_entries[] | select(.value.name == $n) | .key ]
      | first // ""' <<<"$(read_store)")
  fi
  printf '%s\n' "${known:-${1#desc:}}"
}

# A rate is saved rounded, and the page has to find it among the modes the
# display lists.
MONITOR_RECORD_JQ='
  def recorded($r; $modes):
    if $r == null or $r.mode == null then $r else
      ($r.mode | split("@")) as $want
      | def off: if ($want | length) < 2 then 0
          else (split("@")[1] // "0" | tonumber) - ($want[1] | tonumber) | fabs end;
        $r + { mode: ([ $modes[] | select(split("@")[0] == $want[0]) | select(off < 0.5) ]
                      | sort_by(off) | first // $r.mode) }
    end;
'

# The record in force for one display, or `null`.
monitor_record() {
  monitor_records_kept || { echo null; return 0; }
  local live
  live=$(monitor_live)
  jq -c --arg i "$(monitor_identity "$1" "$live")" --argjson found "$(monitor_find "$1" "$live")" \
    "$MONITOR_RECORD_JQ"'.[$i] as $r | recorded($r; $found.modes // [])' <<<"$(monitor_records)"
}

# Whether this window has anything in the record under a display's name.
monitor_tracked() {
  jq -e --arg n "$1" '(.monitorRecords // {}) | any(.[]; .name == $n)' <<<"$(read_store)" >/dev/null
}

# Which of the four this window has changed on a display and not put back.
monitor_saved_marks() {
  jq -r --arg n "$1" --arg re "$MONITOR_SAVED_FIELDS" '("monitor:" + $n + ":") as $mark
    | (.written // {}) | keys[] | select(startswith($mark)) | ltrimstr($mark) | select(test($re))' \
    <<<"$(read_store)"
}

# Lines exchanged, given [{from, to}]. Omarchy's command only ever adds or
# replaces, so going back is the one thing that writes the file here, and each
# line only while it still says, byte for byte, what it was just read to say.
# Every other line is copied as it stands. Omarchy takes no lock, so the file is
# read as late as it can be; what cannot be read is not written.
monitor_record_swap() {
  local pairs target tmp raw whole
  pairs=$(jq -r '.[] | select(.from != .to and .from != "") | .from, "=" + .to' <<<"$1")
  [[ -n $pairs && -f $MONITOR_SAVED ]] || return 0
  target=$(readlink -f -- "$MONITOR_SAVED") || return 1
  tmp=$(mktemp "$target.XXXXXX") || return 1
  chmod --reference="$target" "$tmp" 2>/dev/null
  whole=$(hold_file raw "$target" && printf '%sx' "$raw") || { rm -f "$tmp"; return 1; }
  printf '%s' "${whole%x}" | LC_ALL=C awk '
      NR == FNR { if (FNR % 2) from = $0; else to[from] = substr($0, 2); next }
      $0 in to { if (to[$0] != "") print to[$0]; next }
      { print }' <(printf '%s\n' "$pairs") - >"$tmp" && mv "$tmp" "$target" \
    || { rm -f "$tmp"; return 1; }
}

# What somebody else has saved since: Omarchy's panel, or Station. Taken field
# by field, because Omarchy saves every display's line again when it moves one.
# A field that no longer says what this window left there is theirs. It loses its
# mark, and what they chose is what there is to go back to from now on. The rest
# of the line is still ours to put back. A field that was emptied is nobody's
# choice: our own rule is in force again there, and keeps its mark.
#
# Places are one arrangement, so one that was moved makes all of them theirs:
# putting only some back would lay displays over each other.
#
# Leaves the marks that went in MONITOR_HANDED, for a reset that must not claim
# to have put back what it left alone.
monitor_records_handover() {
  local store found
  MONITOR_HANDED='[]'
  store=$(read_store)
  jq -e '(.monitorRecords // {}) != {}' <<<"$store" >/dev/null || return 0
  monitor_records_readable
  found=$(jq -c --argjson lines "$(monitor_record_lines)" "$MONITOR_LINE_JQ"'
    . as $store | (.monitorRecords // {}) as $ledger
    | [ $ledger | to_entries[] | .key as $i | .value as $e
        | ($lines[$i] // "" | cells) as $now | ($e.saved | cells) as $saved
        | four[] as $f | select(same($f; $saved[$f]; $now[$f]) | not)
        | { i: $i, name: $e.name, f: $f, now: $now[$f] } ] as $theirs
    | select($theirs != [])
    | any($theirs[]; .f == "position") as $moved
    | { theirs: ($theirs | map(select(.now != ""))),
        handed: ([ $theirs[] | select(.now != "") | "monitor:" + .name + ":" + .f
                   | select(. as $k | ($store.written // {}) | has($k)) ] | unique),
        ledger: ($ledger | with_entries(
          .key as $i | .value as $e | ($lines[$i] // "") as $line | ($line | cells) as $now
          | (.value.before | cells) as $before | (.value.saved | cells) as $saved
          | (reduce four[] as $f ($before;
              if (same($f; $saved[$f]; $now[$f]) | not) or ($moved and $f == "position")
              then .[$f] = $now[$f] else . end)
             | if .scale == "" and any(.[]; . != "") then .scale = $e.scale else . end) as $next
          | .value += { saved: $line,
              before: (if $next == $before then .value.before else $next | line($i; $line) end) })) }' \
    <<<"$store")
  [[ -n $found ]] || return 0
  MONITOR_HANDED=$(jq -c '.handed' <<<"$found")
  edit_store '.monitorRecords = $r.ledger
    | reduce $r.theirs[] as $t (.; if (.monitors // {})[$t.name] | has($t.f)? // false
        then .monitors[$t.name][$t.f] = ($t.now | if $t.f | IN("scale", "transform") then tonumber? // . else . end) else . end)
    | if .written then .written |= with_entries(select(.key | IN($r.handed[]) | not)) else . end' \
    --argjson r "$found"
}

# One of the four on one display is back at what it was, or all of them on
# every display with no name given. With the last of them every line goes back.
# As long as another display is still changed the places depend on each other,
# so the lines stay: this one was just written back to what it was and is now a
# neighbour like the rest. One that is away could not be, and its line goes back
# by itself.
monitor_records_release() {
  local name=${1:-} plan away=false
  [[ -n $name && -z $(monitor_output_name "$name") ]] && away=true
  plan=$(jq -c --arg n "$name" --argjson away "$away" --arg re "$MONITOR_SAVED_FIELDS" \
    --argjson lines "$(monitor_record_lines)" "$MONITOR_LINE_JQ"'
    . as $store | (.monitorRecords // {}) as $ledger
    | any($ledger[]; .name as $o | marked($store; $o; $re)) as $held
    | { gone: [ $ledger | to_entries[] | select(($held | not) or ($away and .value.name == $n)) | .key ],
        lines: [ $ledger | to_entries[] | select(($held | not) or ($away and .value.name == $n))
          | .key as $i | .value as $e | ($lines[$i] // "") as $from | ($from | cells) as $now
          | ($e.saved | cells) as $saved | ($e.before | cells) as $before
          | (reduce four[] as $f ($now;
              if same($f; $saved[$f]; $now[$f]) then .[$f] = $before[$f] else . end)) as $next
          | { from: $from, to: (if $next == $before then $e.before else $next | line($i; $from) end) } ] }' \
    <<<"$(read_store)")
  monitor_record_swap "$(jq -c '.lines' <<<"$plan")" || die "could not write $MONITOR_SAVED"

  edit_store "$MONITOR_LINE_JQ"'. as $store
    | if .monitorRecords then .monitorRecords |= with_entries(select(.key | IN($gone[]) | not)) else . end
    | if .monitorRecords == {} then del(.monitorRecords) else . end
    | if (.monitors // {}) | has($n) | not then .
      elif marked($store; $n; "") | not then del(.monitors[$n])
      elif marked($store; $n; "^position$") then . else del(.monitors[$n].position) end' \
    --arg n "$name" --argjson gone "$(jq -c '.gone' <<<"$plan")"
  hyprctl reload >/dev/null 2>&1 || true
}

# The nearest scale at or above one that divides the mode into whole pixels,
# worked out as Omarchy does: Hyprland snaps any other to one of its own, and
# the neighbours would have been moved for a size the display never took.
monitor_clean_scale() {
  awk -v scale="$1" -v width="${2%x*}" -v height="${2#*x}" '
    function gcd(a, b, t) { while (b) { t = a % b; a = b; b = t } return a }
    BEGIN {
      g = gcd(width * 120, height * 120)
      k = int(scale * 120 + 0.5)
      if (k > g) k = g
      if (k < 1) { print scale; exit }
      while (g % k != 0) k++
      printf "%g\n", k / 120
    }'
}

# One of the four, into the record. The others stay as they are in it, or where
# it says nothing become what the display is doing now, so that saving one
# changes nothing else on screen. Leaves what the display was given in
# MONITOR_TAKEN, since a resolution can ask for another scale.
#
# Beside other displays a new size goes through Omarchy's layout, which moves
# them in the same step and saves their places. It does to them what its own
# panel does, and what it writes for them is taken back with the rest.
MONITOR_TAKEN='{}'
monitor_record_save() {
  local name=$1 field=$2 value=$3 live found plan output size old lines after names failed="" rescaled=""
  monitor_records_readable
  live=$(monitor_live)
  found=$(monitor_find "$name" "$live")
  output=$(jq -r '.name' <<<"$found")

  # Omarchy saves a resolution and never "preferred". The kernel lists the one
  # a display prefers first.
  if [[ $field == mode && $value == preferred ]]; then
    value=$(jq -r '.modes[0] // ""' <<<"$found")
    [[ -n $value ]] || die "$name does not say which resolution it prefers"
  fi

  plan=$(jq -c --arg f "$field" --arg v "$value" --argjson live "$live" \
    --argjson record "$(monitor_record "$name")" --argjson ours "$(monitor_settings "$name")" '
    . as $now
    # One that is off is doing nothing, and what it comes back to is what was
    # written down for it.
    | (if .disabled then $ours else {} end) as $kept
    | { mode: ($record.mode // $kept.mode // .mode),
        # Omarchy places a display that has no position saved, so one is only
        # saved when somebody has chosen it.
        position: ($record.position // (if $record == null then $ours.position else null end)),
        scale: ($record.scale // $kept.scale // .scale),
        transform: ($record.transform // $kept.transform // .transform) }
    | .[$f] = $v
    | map_values(if . == null or . == "auto" or . == "preferred" then "" else tostring end)
    | . + { size: (.mode | split("@")[0] // ""),
            others: (if $now.disabled or $now.mirror != "" then []
                     else [ $live[] | select(.name != $now.name and (.disabled | not) and .mirror == "") ] end) }' \
    <<<"$found")
  size=$(jq -r '.size' <<<"$plan")
  old=$(jq -r '"\(.width)x\(.height)"' <<<"$found")

  if [[ $field == scale || $field == mode ]] && [[ -n $size ]]; then
    local asked clean
    asked=$(jq -r '.scale' <<<"$plan")
    clean=$(monitor_clean_scale "$asked" "$size")
    # The same scale in Omarchy's spelling is not another one.
    awk -v a="$asked" -v b="$clean" 'BEGIN { exit !((a - b) ^ 2 > 0.000001) }' || [[ $field == scale ]] || clean=$asked
    # Not what was asked for, so it gets a mark and a way back of its own.
    [[ $field == mode && $clean != "$asked" ]] && rescaled=$asked
    plan=$(jq -c --arg s "$clean" '.scale = $s' <<<"$plan")
  fi
  MONITOR_TAKEN=$(jq -c '{ mode, scale: (.scale | tonumber? // null), transform: (.transform | tonumber? // null) }
    | with_entries(select(.value != null and .value != ""))' <<<"$plan")

  # Nobody has to move for a display that stays the size it is.
  if [[ $field != position ]] && jq -e --argjson now "$found" '
       def about($a; $b): ($a - $b | fabs) < 0.001;
       (.size == "\($now.width)x\($now.height)") and about(.scale | tonumber? // 0; $now.scale)
       and ((.transform | tonumber? // 0) % 2 == $now.transform % 2)' <<<"$plan" >/dev/null; then
    plan=$(jq -c '.others = []' <<<"$plan")
  fi

  lines=$(monitor_record_lines)
  names=$(jq -c '[ .[] | { name, key, scale: (.scale | tostring) } ]' <<<"$live")
  while IFS= read -r connector; do
    names=$(jq -c --arg c "$connector" --arg i "$(monitor_identity "$connector" "$live")" \
      'map(if .name == $c then .identity = $i else . end)' <<<"$names")
  done < <(jq -r '.[].name' <<<"$live")
  # Omarchy cannot save a display whose name has a backslash in it, and the
  # layout would save every one of them.
  jq -e 'any(.[]; .identity | contains("\\"))' <<<"$names" >/dev/null && plan=$(jq -c '.others = []' <<<"$plan")

  local mode position scale transform
  # `|` between them, since the shell reads two tabs as one and any of these
  # may be empty.
  IFS='|' read -r mode position scale transform \
    < <(jq -r '[.mode, .position, .scale, .transform] | join("|")' <<<"$plan")
  if ! omarchy-hyprland-monitor-persist "$output" "$scale" "$mode" "$position" "$transform" >/dev/null 2>&1; then
    failed="Omarchy could not save the settings of $name"
  elif jq -e '.others != []' <<<"$plan" >/dev/null; then
    local layout=()
    if [[ $field == position ]]; then
      # Everybody's place with it: Hyprland puts whoever has none of their own
      # to the right of the ones that do, so the laptop beside a display that
      # was nudged down ended up on its other side.
      mapfile -t layout < <(jq -r --arg o "$output" '"\($o)=\(.position)", (.others[] | "\(.name)=\(.x)x\(.y)")' <<<"$plan")
    else
      # It reads the size through the turn the display has now, so a quarter
      # turn goes in with the sides changed over.
      (( ${transform:-0} % 2 != $(jq -r '.transform' <<<"$found") % 2 )) && size="${size#*x}x${size%x*}"
      layout=(--resized "$output" "$old" "$(jq -r '.scale' <<<"$found")" "$size" "$scale" "$mode" ${transform:+"$transform"})
    fi
    omarchy-hyprland-monitor-layout "${layout[@]}" >/dev/null 2>&1 \
      || failed="Omarchy could not move the displays beside $name"
  fi
  after=$(monitor_record_lines)
  jq -e --argjson names "$names" --arg o "$output" '. as $l
    | $names[] | select(.name == $o) | $l[.identity] != null' <<<"$after" >/dev/null \
    || failed=${failed:-"Omarchy did not save the settings of $name"}

  if [[ -n $failed ]]; then
    monitor_record_swap "$(jq -c --argjson was "$lines" \
      '[ to_entries[] | { from: .value, to: ($was[.key] // "") } ]' <<<"$after")"
    hyprctl reload >/dev/null 2>&1
    die "$failed"
  fi

  note_store 'reduce $names[] as $m (.;
      ($lines[$m.identity] // "") as $was | ($after[$m.identity] // "") as $now
      | (.monitorRecords // {})[$m.identity] as $e
      | if $now == "" or ($e == null and $was == $now) then .
        else .monitorRecords = ((.monitorRecords // {}) | .[$m.identity] =
          { name: $m.key, before: (if $e then $e.before else $was end), saved: $now,
            scale: ($e.scale // (.written // {})["monitor:" + $m.key + ":scale"] // $m.scale) })
        end)
    | if $rescaled == "" then . else ("monitor:" + $n + ":scale") as $k
        | .written = ((.written // {}) | if has($k) then . else .[$k] = $rescaled end) end' \
    --arg rescaled "$rescaled" --arg n "$name" --argjson names "$names" --argjson lines "$lines" --argjson after "$after"
}

# A place taken back out of the record, which has no word for "wherever it
# fits" except having none.
monitor_record_unplace() {
  local plan
  plan=$(jq -c --arg i "$(monitor_identity "$1")" --argjson lines "$(monitor_record_lines)" "$MONITOR_LINE_JQ"'
    ($lines[$i] // "") as $from | (.monitorRecords // {})[$i] as $e
    | if ($from | cells).position == "" then { none: true }
      elif $e == null or ($e.before | cells).position != "" then { theirs: true }
      else { i: $i, from: $from, to: ($from | cells | .position = "" | line($i; $from)) } end' <<<"$(read_store)")
  jq -e '.none' <<<"$plan" >/dev/null && return 0
  jq -e '.theirs' <<<"$plan" >/dev/null && die "Omarchy keeps a place for that display, so it was left there"
  monitor_record_swap "[$plan]" || die "could not write $MONITOR_SAVED"
  note_store '.monitorRecords[$p.i].saved = $p.to' --argjson p "$plan"
}

# Whether a setting is the record's to hold. A display that is not here has no
# connector to save it by, so ours waits in our own rule, unless the record
# speaks for that display already and would overrule it. One with a backslash in
# its name stays there too: Omarchy's command writes a line nothing reads.
monitor_field_recorded() {
  local name=$1 field=$2
  [[ $field =~ $MONITOR_SAVED_FIELDS ]] && monitor_records_kept || return 1
  if [[ -n $(monitor_output_name "$name") ]]; then
    [[ $(monitor_identity "$name") != *\\* ]]
    return
  fi
  [[ $(monitor_record "$name") == null ]] && return 1
  die "plug the display in to change that"
}

# The last word on a display that has settings here. Omarchy speaks to the
# socket: its record, its panel and its layout all send rules named for the
# connector. Hyprland applies the last rule that matches and only that one, so
# such a rule took our HDR and variable refresh off, and putting ours into it
# left them in the socket for the next display plugged in there. One left "off"
# is the worst of them: Hyprland never announces a display whose rule says off,
# so nothing could have cleaned up after it.
#
# So a rule for a socket with one of our displays in it goes to that display's
# own rule instead. Omarchy wraps hl.monitor for the same leak, in
# wide-gamut.lua. And a rule moves to the end when it is sent again, which is
# all it takes when the display returns to a socket that has had another since.
#
# At login the config is read before any display is there, so a rule for a socket
# cannot be told apart yet. It goes through, and is kept for the display that
# turns up: Omarchy's mirroring is one, and our own rule, coming last, had the
# display extend the desktop instead.
#
# Two displays alike share one rule of ours, which cannot say which is where.
# Theirs go through as they are. So does everything if this goes wrong: it stands
# in the way of every rule in their config.
render_monitor_takeover_lua() {
  local ours
  monitor_records_shipped || return 0
  ours=$(jq -r '(.monitors // {}) | to_entries | map(select(.value != {}) | .key | @json) | join(", ")' <<<"$1")
  [[ -n $ours ]] || return 0
  cat <<LUA

-- Omarchy sends its rules to the socket, and the last rule wins whole. One for
-- a display that has settings here is added to the display's own rule instead.
do
  local state = rawget(_G, "omacontrol_displays") or {}
  omacontrol_displays = state
  state.ours = { $ours }
LUA
  cat <<'LUA'
  if not state.send then
    state.send = hl.monitor
    state.early = {}

    local function matches(monitor, output)
      local described = output:match("^desc:%s*(.-)%s*$")
      if described then
        return (monitor.description or ""):sub(1, #described) == described
      end
      return monitor.name == output
    end

    local function merged(first, second)
      local both = {}
      for key, value in pairs(first or {}) do both[key] = value end
      for key, value in pairs(second) do both[key] = value end
      return both
    end

    local function redirected(rule)
      local connector, here, found = rule.output, nil, nil
      local monitors = hl.get_monitors({ all = true })
      for _, monitor in ipairs(monitors) do
        if monitor.name == connector then here = monitor end
      end
      if not here then
        state.early[connector] = merged(state.early[connector], rule)
        return nil
      end
      for _, output in ipairs(state.ours) do
        if matches(here, output) then found = output end
      end
      for _, monitor in ipairs(found and monitors or {}) do
        if monitor.name ~= connector and matches(monitor, found) then return nil end
      end
      if not found then return nil end
      local sent = merged(state.early[connector], rule)
      state.early[connector] = nil
      sent.output = found
      return sent
    end

    hl.monitor = function(rule)
      local ok, sent = pcall(redirected, rule)
      return state.send(ok and sent or rule)
    end

    hl.on("monitor.added", function(monitor)
      local ok, sent = pcall(redirected, { output = monitor and monitor.name })
      if ok and sent then state.send(sent) end
    end)
  end
end
LUA
}

# Our rules for some displays, now, and Omarchy's record over them.
monitor_send() {
  local names=$1 field=${2:-} name code=""
  while IFS= read -r name; do
    [[ -n $name ]] && code+="hl.monitor($(monitor_lua_table "$name" "$field"))"$'\n'
  done < <(jq -r '.[]' <<<"$names")
  if monitor_records_shipped; then
    code+="$(render_monitor_takeover_lua "$(read_store)")"$'\n'
    code+='if o and o.monitor_settings then o.monitor_settings.apply(true) end'
  fi
  hyprctl eval "$code" >/dev/null 2>&1
}

monitor_settings() {
  jq -c --arg n "$1" '(.monitors // {}) | .[$n] // {}' <<<"$(read_store)"
}

# A display that is not plugged in has nothing to apply to; the managed file
# already holds the rule, and Hyprland matches it again on the next connect.
monitor_apply_live() {
  local name=$1 settings
  settings=$(monitor_settings "$name")
  [[ $settings == "{}" ]] && return 0
  # A rule that says nothing about `disabled` still turns a display that is off
  # back on the moment it is evalled — and the display may be off because
  # Omarchy's toggle says so, which nothing but a reload puts back. Changing a
  # scale is not a reason to light a screen up. So the rule is left to the
  # generated file and the reload that follows it, unless turning the display
  # on is what was asked for.
  if ! jq -e 'has("disabled")' <<<"$settings" >/dev/null \
     && [[ $(monitor_value_now "$name" disabled) == true ]]; then
    return 0
  fi
  monitor_send "$(jq -cn --arg n "$name" '[$n]')" "${2:-}"
}

# Hyprland takes a mode the display cannot do without complaining and quietly
# keeps something else, so the window would show a resolution the screen is
# not running. The list the display itself reports is the check.
monitor_mode_supported() {
  local name=$1 mode=$2 found
  [[ $mode == preferred ]] && return 0
  found=$(monitor_find "$name")
  [[ $found == null ]] && return 0
  jq -e --arg m "$mode" '.modes | index($m) != null' <<<"$found" >/dev/null
}

monitor_set() {
  local name=$1 field=$2 value=$3 json taken='{}' now
  [[ -n $name ]] || die "no display given"
  monitor_migrate
  # Whatever the caller named the display, the store speaks keys: a rule filed
  # under DP-2 would be handed to the next screen in that socket.
  name=$(monitor_key "$name")

  case $field in
    mode)
      [[ $value == preferred || $value =~ ^[0-9]+x[0-9]+@[0-9]+(\.[0-9]+)?$ ]] \
        || die "'$value' is not a resolution"
      monitor_mode_supported "$name" "$value" || die "$name cannot run $value"
      json=$(jq -Rn --arg v "$value" '$v') ;;
    scale)
      [[ $value =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "'$value' is not a scale"
      json=$value ;;
    transform)
      [[ $value =~ ^[0-7]$ ]] || die "'$value' is not a rotation"
      json=$value ;;
    # 0 off, 1 on, 2 only while something is fullscreen — Hyprland's own
    # numbering, kept rather than renamed so the generated Lua reads like the
    # documentation for it.
    vrr)
      [[ $value =~ ^[0-2]$ ]] || die "'$value' is not a variable refresh mode"
      json=$value ;;
    hdr|disabled)
      [[ $value == true || $value == false ]] || die "'$value' is not true or false"
      # A display cannot be the only one and be turned off: the desktop would
      # have nowhere to be, and nothing on screen could turn it back on.
      [[ $field == disabled && $value == true ]] && monitor_last_one_on "$name" \
        && die "this is the only display that is on"
      # Two alike answer to one rule, and Omarchy's record tells them apart: it
      # lit both up again, until a reset much later turned the two off.
      [[ $field == disabled && $value == true ]] \
        && jq -e --arg n "$name" 'map(select(.key == $n)) | length > 1' <<<"$(monitor_live)" >/dev/null \
        && die "two displays here are the same model, and both would go off"
      # Turning the laptop panel off is Omarchy's, not ours.
      [[ $field == disabled ]] && monitor_is_internal "$name" && monitor_toggles_loaded \
        && { monitor_internal_power "$name" "$value"; return; }
      json=$value ;;
    mirror)
      if [[ -n $value ]]; then
        # Hyprland mirrors by the name of another output, and a display cannot
        # mirror itself.
        local target
        target=$(monitor_output_name "$(monitor_key "$value")")
        [[ -n $target ]] || die "'$value' is not a display that is plugged in"
        [[ $target == "$(monitor_output_name "$name")" ]] && die "a display cannot mirror itself"
        value=$target
      fi
      json=$(jq -Rn --arg v "$value" '$v') ;;
    position)
      [[ $value == auto || $value =~ ^-?[0-9]+x-?[0-9]+$ ]] \
        || die "'$value' is not a position"
      json=$(jq -Rn --arg v "$value" '$v') ;;
    *) die "unknown display setting '$field'" ;;
  esac

  # Read before anything is sent: Omarchy's layout speaks to the socket, and a
  # display that has no rule of ours yet loses its HDR to that for a moment.
  now=$(monitor_in_force "$name")
  if monitor_field_recorded "$name" "$field"; then
    if [[ $field:$value == position:auto ]]; then
      monitor_record_unplace "$name"
    else
      monitor_record_save "$name" "$field" "$value"
      taken=$MONITOR_TAKEN
      [[ $field == scale ]] && json=$(jq -c '.scale' <<<"$taken")
    fi
    # The watcher reads the record ahead of monitors.lua, so a scale an earlier
    # version left in that file for it has no more to do there.
    if [[ $field == scale ]] && monitor_is_internal "$name"; then
      local ours original
      IFS='|' read -r ours original < <(monitor_scale_ours "$name")
      monitor_lua_scale "$name" -- "$ours" "$original"
    fi
  fi

  # A monitor rule is not merged with the ones before it: ours is more specific
  # than Omarchy's `output = ""` and loads last, so it replaces that rule whole.
  # Sending a mode on its own therefore took the scale with it — DP-2 dropped to
  # 1.0 the moment a resolution was picked. Whatever the user did not set is
  # filled in with what the display is doing now, so the rule says all of it.
  edit_store '.monitors = ((.monitors // {})
    | .[$n] = ($now + (.[$n] // {}) + $taken + { ($f): $v }))' \
    --arg n "$name" --arg f "$field" --argjson v "$json" --argjson taken "$taken" --argjson now "$now"
  monitor_apply_live "$name" "$field"

  # Hyprland takes a scale it cannot do exactly, snaps to the nearest one that
  # gives whole pixels, and says so only in its own log. Recording what it
  # asked for would leave the page showing a number the screen is not using.
  #
  # A display that is off has taken nothing, and answers with the scale it had
  # when it was last on — so a scale chosen for a screen to come back to is
  # kept as it was chosen rather than read back from a screen that is dark.
  if [[ $field == scale ]]; then
    local applied
    applied=$(monitor_find "$name" \
      | jq -r 'if (. == null or .disabled) then empty else (.scale | tostring) end')
    [[ -n $applied && $applied != "$value" ]] \
      && edit_store '.monitors = ((.monitors // {}) | .[$n] = (.[$n] + { scale: $s }))' \
           --arg n "$name" --argjson s "$applied"
  fi

  # Where the record is read the watcher reads it too, ahead of monitors.lua.
  [[ $field == scale ]] && ! monitor_records_kept && monitor_is_internal "$name" \
    && monitor_lua_scale "$name" "$(monitor_settings "$name" | jq -r '.scale')"
  return 0
}

# What a display is running, in the shape a rule takes — because our rule
# replaces Omarchy's whole, rather than merging with it. Sending a mode on its
# own therefore used to take the scale with it.
#
# Position is deliberately absent unless the arrangement is already ours:
# Omarchy places every display with `position = "auto"`, and pinning
# coordinates nobody asked for would freeze a layout that currently follows
# whatever is plugged in. Once a display has been dragged, its position is in
# the store and stays in the rule like anything else.
monitor_in_force() {
  local found
  found=$(monitor_find "$1")
  [[ $found == null ]] && { echo '{}'; return 0; }
  # A display that is off has no mode and no position to record, and a rule
  # carrying the 0x0 it reports would hand it that when it came back on.
  jq -c '(if .mode == "preferred" then {} else { mode: .mode } end)
         + { scale: .scale, transform: .transform, vrr: .vrr }
         + (if .hdr then { hdr: true } else {} end)
         + (if .mirror == "" then {} else { mirror: .mirror } end)' <<<"$found"
}

# Whether turning this display off would leave nothing on. Counted from what
# is plugged in and not already off, since a display in a drawer is not a
# screen the desktop can move to — and asked only of a display that is on
# right now, or setting up a monitor that is still in its box would be refused
# for taking away a screen it is not providing.
monitor_last_one_on() {
  local key=$1 live found on
  live=$(monitor_live)
  found=$(monitor_find "$key" "$live")
  [[ $found == null ]] && return 1
  jq -e '.disabled == true' <<<"$found" >/dev/null && return 1
  on=$(jq -r '[ .[] | select(.disabled != true) ] | length' <<<"$live")
  (( ${on:-0} <= 1 ))
}

# Putting one back writes the value the display had and then drops the rule:
# a monitor rule is an override like a Hyprland key, and one left behind saying
# what the display already does would go on overriding a mode their config —
# or the display's own EDID — changes later.
monitor_unset() {
  local name=$1 field=$2 now
  name=$(monitor_key "$name")
  # What is left has to be a whole rule, and in one write: Hyprland reloads a
  # config file the moment it changes, so a partial rule on disk is applied
  # before anything can fill it back in — which put the display at scale 1.0
  # between the two writes. So the value in force is read first, and the field
  # the user is dropping is replaced by it rather than deleted.
  now=$(monitor_in_force "$name")
  # A display that is not here is running nothing to fill the gap with, and
  # what is written down for it already holds the value that was put back.
  [[ $now == "{}" ]] && return 0
  edit_store '.monitors = ((.monitors // {})
    | .[$n] = ($now + ((.[$n] // {}) | del(.[$f])))
    | with_entries(select(.value != {})))' \
    --arg n "$name" --arg f "$field" --argjson now "$now"
  monitor_apply_live "$name" "$field"
  [[ $field == scale ]] && monitor_is_internal "$name" && monitor_lua_scale "$name" --
  return 0
}

# ------------------------------------------------- the laptop panel is theirs
#
# Omarchy watches the internal panel and puts its scale back. While a laptop is
# docked, `omarchy-hyprland-monitor-clamshell` runs every couple of seconds,
# reads the scale out of ~/.config/hypr/monitors.lua, and re-applies it if the
# panel is running anything else — so a scale set from here survived about a
# second. It won every time, and no error said so.
#
# The way to set the internal panel's scale is therefore to make that file say
# it too: the rule for the panel, in the file Omarchy reads, edited in place the
# way every other hand-written config here is. Then the watcher enforces the
# number this page chose instead of fighting it.
#
# Only the scale, and only the internal panel: an external display is nobody
# else's business, and stays in the managed file alone.
#
# This is also the one place that has to write a connector name rather than a
# description key. The watcher looks the panel's rule up by the output name
# `omarchy-hyprland-monitor-laptop` prints, so a `desc:` rule in that file is a
# rule it cannot see — it would read no scale, fall back, and fight us again.
monitor_internal() {
  command -v omarchy-hyprland-monitor-laptop >/dev/null 2>&1 || return 0
  omarchy-hyprland-monitor-laptop 2>/dev/null
}

monitor_is_internal() {
  local internal output
  internal=$(monitor_internal)
  [[ -n $internal ]] || return 1
  output=$(monitor_output_name "$1")
  # A key that resolves to nothing may still be the panel's own connector,
  # written down before it knew about descriptions.
  [[ -z $output ]] && output=$1
  [[ $output == "$internal" ]]
}

# Turning it off is theirs as well, and for a better reason than the scale.
#
# Omarchy writes the rule that disables the panel into its own toggles
# directory, and it is the writing-down that matters: the clamshell watcher
# and `omarchy-hw-recover-internal-monitor` clear that file again the moment
# the external display goes away, so a lid closed on a dock is never left with
# no screen at all. A `disabled = true` of ours has no such way back — the
# panel would stay dark through the undock and the next boot, with nothing on
# screen to turn it on with.
#
# So their toggle does it, and whatever we wrote about the panel being off goes
# with it: ours is read before the toggles and would put the panel straight
# back on.
monitor_internal_power() {
  local key=$1 off=$2 action=on
  [[ $off == true ]] && action=off

  if jq -e --arg n "$key" '(((.monitors // {})[$n]) // {}) | has("disabled")' \
       <<<"$(read_store)" >/dev/null; then
    edit_store '.monitors = ((.monitors // {})
      | .[$n] |= del(.disabled)
      | with_entries(select(.value != {})))' --arg n "$key"
  fi

  omarchy-hyprland-monitor-internal "$action" >/dev/null 2>&1 \
    || die "the laptop display could not be turned $action"
}

# Their toggles are Lua files loaded by a require in `hyprland.lua`. Where that
# require is not there — a setup still on `.conf`, or a config that dropped it
# — the toggle would write a file nothing reads, which is a switch that does
# nothing and says nothing about why. Our own rule goes in instead.
monitor_toggles_loaded() {
  command -v omarchy-hyprland-monitor-internal >/dev/null 2>&1 || return 1
  [[ -f $HYPR_DIR/hyprland.lua ]] || return 1
  read_file "$HYPR_DIR/hyprland.lua" | grep -qE "$HYPR_TOGGLES_RE"
}

MONITOR_LUA_MARKER="-- omacontrol"

# `--` removes what this window added; a number writes it. A rule the user wrote
# themselves only ever has its scale replaced — the rest of their line, comment
# included, is copied through. With `--` come the scale this window gave the
# panel and the one it had before, so a rule of theirs still holding ours gets
# its own back, and one they have edited since is left as they left it.
#
# Every line this adds carries the marker, the comments as well as the rule, so
# removing it takes the whole block rather than leaving three lines of
# explanation for a rule that is no longer there.
monitor_lua_scale() {
  local name=$1 value=$2 ours=${3:-} original=${4:-} file="$HYPR_DIR/monitors.lua" previous next
  [[ -f $file ]] || return 0

  # The watcher reads this file by connector name, so that is what goes in it —
  # see the block above. A key that names no connected display cannot be
  # written here at all.
  local output
  output=$(monitor_output_name "$name")
  [[ -n $output ]] || output=$name
  [[ $output =~ $MONITOR_NAME_RE ]] || return 0
  name=$output

  previous=$(read_file "$file") || die "could not read $file, so it was left as it was"
  # The pattern is built here rather than inside awk: a quoted output name in
  # an awk string literal inside a shell single-quoted program is three levels
  # of quoting, and it collapsed silently — every rule read as no rule.
  local pattern="output[ \t]*=[ \t]*\"$name\""
  next=$(awk -v value="$value" -v name="$name" -v marker="$MONITOR_LUA_MARKER" -v pattern="$pattern" \
    -v ours="$ours" -v original="$original" '
    function flush() {
      for (i = 1; i <= held; i++) print holding[i]
      held = 0
    }
    # Lines this window wrote are held back until it is clear whether the rule
    # they explain is staying.
    index($0, marker ":") == 1 { holding[++held] = $0; next }
    /^[ \t]*--/ { flush(); print; next }
    $0 ~ /hl\.monitor/ && $0 ~ pattern {
      if (value == "--") {
        # Ours goes, comments and all; theirs stays.
        if (index($0, marker)) { held = 0; next }
        flush()
        if (original != "" && match($0, /scale[ \t]*=[ \t]*[0-9.]+/)) {
          written = substr($0, RSTART, RLENGTH)
          sub(/^[^=]*=[ \t]*/, "", written)
          if (written + 0 == ours + 0)
            $0 = substr($0, 1, RSTART - 1) "scale = " original substr($0, RSTART + RLENGTH)
        }
        print
        found = 1
        next
      }
      flush()
      if ($0 ~ /scale[ \t]*=/) sub(/scale[ \t]*=[ \t]*[^,;} \t]+/, "scale = " value)
      else sub(/\}[ \t]*\)/, ", scale = " value " })")
      print
      found = 1
      next
    }
    { flush(); print }
    END {
      flush()
      if (!found && value != "--") {
        print marker ": the internal panel'"'"'s scale is kept here as well, because"
        print marker ": omarchy-hyprland-monitor-clamshell reads this file and puts"
        print marker ": the panel back to it every couple of seconds while docked."
        printf "hl.monitor({ output = \"%s\", mode = \"preferred\", position = \"auto\", scale = %s })  %s\n", name, value, marker
      }
    }' <<<"$previous")

  [[ -n $next ]] || return 0
  [[ $next == "$previous" ]] && return 0

  backup_once "$file" || return 1
  write_file "$file" <<<"$next" || return 1

  # Their config, so the edit is checked in their terms and put back if it
  # broke: an unparseable monitors.lua is a session that does not come up.
  if ! luac -p "$file" >/dev/null 2>&1; then
    write_file "$file" <<<"$previous"
    die "the edit to monitors.lua would not compile; nothing was changed"
  fi
}

# The scale our own rule gives a display, and the one it had before.
monitor_scale_ours() {
  jq -r --arg n "$1" '
    [ ((.monitors // {})[$n].scale // ""), ((.written // {})["monitor:" + $n + ":scale"] // "") ]
    | map(tostring) | join("|")' <<<"$(read_store)"
}

# Handing a display back: our rule goes, and the reload is what makes their
# config — or the display's own preferred mode — take effect again.
monitor_forget() {
  local name=$1 ours original handed='[]' field
  [[ -n $name ]] || die "no display given"
  # Only a key that is actually in the store is resolved: forgetting must be
  # able to reach an entry whose display is long gone.
  jq -e --arg n "$name" '(.monitors // {}) | has($n)' <<<"$(read_store)" >/dev/null \
    || name=$(monitor_key "$name")
  [[ -z $(monitor_saved_marks "$name") ]] || monitor_records_answered
  monitor_records_handover
  handed=$MONITOR_HANDED
  IFS='|' read -r ours original < <(monitor_scale_ours "$name")

  if monitor_tracked "$name"; then
    monitor_put_back "$name"
    edit_store 'if .written then .written |= with_entries(select(.key | startswith("monitor:" + $n + ":") | not)) else . end' \
      --arg n "$name"
    monitor_records_release "$name"
  else
    edit_store '.monitors = ((.monitors // {}) | del(.[$n]))
      | if .written then .written |= with_entries(select(.key | startswith("monitor:" + $n + ":") | not)) else . end' \
      --arg n "$name"
    monitor_is_internal "$name" && monitor_lua_scale "$name" -- "$ours" "$original"
    hyprctl reload >/dev/null 2>&1 || true
  fi
  monitor_said_theirs "$handed" "$name"
}

# The four written back through the front door while the display is here, so that
# the ones beside it move back with it. One that is away has nobody to move, and
# can only go back when that leaves it a place: its own, with nothing else moved,
# or none, for Hyprland to find it one.
monitor_put_back() {
  local name=$1 field
  if [[ -z $(monitor_output_name "$name") ]]; then
    jq -e --arg n "$name" --arg re "$MONITOR_SAVED_FIELDS" "$MONITOR_LINE_JQ"'. as $store
      | (.monitorRecords // {}) as $ledger
      | any($ledger[]; .name != $n and (.name as $o | marked($store; $o; $re)))
        and any($ledger[]; .name == $n and ((.before, .saved) | cells | .position != ""))' \
      <<<"$(read_store)" >/dev/null && die "plug the display in to change that"
    return 0
  fi
  monitor_records_kept || return 0
  while IFS= read -r field; do
    [[ -n $field ]] || continue
    monitor_set "$name" "$field" "$(jq -r --arg k "monitor:$name:$field" '.written[$k]' <<<"$(read_store)")"
  done < <(monitor_saved_marks "$name")
}

# Everything about every display, for Undo all. The record first and in one go;
# what is left is ours alone, and Forget knows how to drop that.
monitor_forget_all() {
  local handed name failed=false
  jq -e --arg re ':(mode|scale|transform|position)$' '(.monitorRecords // {}) != {}
    or any((.written // {}) | keys[]; startswith("monitor:") and test($re))' <<<"$(read_store)" >/dev/null \
    && monitor_records_answered
  monitor_records_handover
  handed=$MONITOR_HANDED
  if jq -e '(.monitorRecords // {}) != {}' <<<"$(read_store)" >/dev/null; then
    # With no place to go back to, Hyprland arranges them by itself.
    if jq -e "$MONITOR_LINE_JQ"'any(.monitorRecords[]; .before | cells | .position != "")' <<<"$(read_store)" >/dev/null; then
      while IFS= read -r name; do
        [[ -n $(monitor_output_name "$name") ]] && { ( monitor_put_back "$name" ) || failed=true; }
      done < <(jq -r '[ .monitorRecords[].name ] | unique[]' <<<"$(read_store)")
      [[ $failed == false ]] || return 1
    fi
    edit_store '[ .monitorRecords[] | "monitor:" + .name + ":" ] as $ours
      | if .written then .written |= with_entries(select(.key as $k
          | any($ours[]; . as $m | $k | startswith($m) and (ltrimstr($m) | test($re))) | not)) else . end' \
      --arg re "$MONITOR_SAVED_FIELDS"
    monitor_records_release
  fi
  while IFS= read -r name; do
    [[ -n $name ]] || continue
    ( monitor_forget "$name" ) || failed=true
  done < <(jq -r '((.monitors // {}) | keys)
    + [ (.written // {}) | keys[] | select(test("^monitor:.*:")) | ltrimstr("monitor:") | sub(":[^:]*$"; "") ]
    | unique[]' <<<"$(read_store)")
  [[ $failed == false ]] || return 1
  monitor_said_theirs "$handed"
}

# A reset that left something alone says so, and is not a success.
monitor_said_theirs() {
  jq -e --arg n "${2:-}" 'any(.[]; $n == "" or startswith("monitor:" + $n + ":"))' <<<"$1" >/dev/null || return 0
  die "changed outside this window since, so it was left as it is"
}

# The key a display's setting is filed under. A mark written against a connector
# by an earlier version is still found by the name it has.
monitor_setting_key() {
  local rest=${1#monitor:}
  if setting_written "$1"; then printf '%s\n' "$1"
  else printf 'monitor:%s:%s\n' "$(monitor_key "${rest%:*}")" "${rest##*:}"; fi
}

# One setting of one display, back to what it was.
monitor_setting_reset() {
  local key name field original
  key=$(monitor_setting_key "$1")
  name=${key#monitor:}
  field=${name##*:}
  name=${name%:*}
  [[ $field =~ $MONITOR_SAVED_FIELDS ]] && setting_written "$key" && monitor_records_answered
  monitor_records_handover
  if jq -e --arg k "$key" 'index($k) != null' <<<"$MONITOR_HANDED" >/dev/null; then
    monitor_records_release "$name"
    monitor_said_theirs "$MONITOR_HANDED"
  fi
  setting_written "$key" || return 0
  original=$(jq -r --arg k "$key" '.written[$k]' <<<"$(read_store)")

  if ! monitor_tracked "$name"; then
    # The last of a display's settings takes the rule with it, and there is
    # nothing to write first: what applies without the rule is what was there.
    # So a display can go back while it is not plugged in. Off is the exception,
    # since on a laptop panel that is Omarchy's switch and not in the rule.
    if [[ $field != disabled ]] && jq -e --arg n "$name" '[ .written | keys[]
         | select(startswith("monitor:" + $n + ":")) ] | length == 1' <<<"$(read_store)" >/dev/null; then
      monitor_forget "$name"
      note_store '.written |= del(.[$k])' --arg k "$key"
      return
    fi
  elif [[ $field =~ $MONITOR_SAVED_FIELDS && -z $(monitor_output_name "$name") ]]; then
    # Away, the record can only go back whole.
    [[ $(monitor_saved_marks "$name") == "$field" ]] || die "plug the display in to change that"
    monitor_put_back "$name"
    edit_store '.written[$k] as $was
      | (if (.monitors // {}) | has($n) then .monitors[$n][$f] = ($was | tonumber? // $was) else . end)
      | .written |= del(.[$k])' --arg k "$key" --arg n "$name" --arg f "$field"
    monitor_records_release "$name"
    return
  fi
  setting_write "$key" "$original"
  note_store 'if .written then .written |= del(.[$k]) else . end' --arg k "$key"
  monitor_settle "$name" "$field"
}

# What the rule for a display says about one setting, given "<display>:<setting>",
# or nothing where it says nothing.
monitor_value_kept() {
  local record
  if [[ ${1##*:} =~ $MONITOR_SAVED_FIELDS ]]; then
    record=$(monitor_record "${1%:*}")
    [[ $record != null ]] && { jq -r --arg f "${1##*:}" '.[$f] // "" | tostring' <<<"$record"; return; }
  fi
  monitor_settings "${1%:*}" | jq -r --arg f "${1##*:}" 'if has($f) then .[$f] | tostring else empty end'
}

# After one of a display's settings is back at what it was: the rule goes with
# the last of them, and not before. What is left in it is the mode or scale
# filled in to keep it whole, which nobody asked for and which would go on
# overriding their config. A display with nothing written down has nothing to
# hand back.
monitor_settle() {
  local name=$1 field=$2 store has='(.monitors // {}) | has($n)'
  store=$(read_store)
  jq -e --arg n "$name" "$has" <<<"$store" >/dev/null || name=$(monitor_key "$name")
  jq -e --arg n "$name" "$has" <<<"$store" >/dev/null || return 0
  if monitor_tracked "$name"; then
    [[ $field =~ $MONITOR_SAVED_FIELDS ]] || monitor_unset "$name" "$field"
    [[ -n $(monitor_saved_marks "$name") ]] || monitor_records_release "$name"
  elif jq -e --arg n "$name" '(.written // {}) | keys | any(startswith("monitor:" + $n + ":"))' \
       <<<"$store" >/dev/null; then
    monitor_unset "$name" "$field"
  else
    monitor_forget "$name"
  fi
}

# What a display is set to now, for the change marks and the way back. One that
# is not connected answers with what the page shows for it, which is what was
# written down.
#
# Position and disabled are asked for in the words a rule uses; the live
# reading spells them as coordinates and as a flag, so they are translated
# here rather than leaving two fields that silently never match.
monitor_value_now() {
  local name=$1 field=$2 found
  [[ $field =~ ^(mode|scale|transform|vrr|hdr|disabled|mirror|position)$ ]] || return 1
  found=$(monitor_find "$name")
  if [[ $found == null ]]; then
    found=$(monitor_state | jq -c --arg n "$name" \
      '.[] | select(.name == $n) | if .position == "" then .position = "auto" else . end')
    [[ -n $found ]] || return 1
    [[ $field == disabled ]] && field=off
    jq -r --arg f "$field" '.[$f] | tostring' <<<"$found"
    return
  fi
  case $field in
    position) jq -r 'if .disabled then "auto" else "\(.x)x\(.y)" end' <<<"$found" ;;
    disabled) jq -r '.disabled | tostring' <<<"$found" ;;
    *) jq -r --arg f "$field" 'if has($f) then .[$f] | tostring else empty end' <<<"$found" ;;
  esac
}

# ------------------------------------------------------------------ brightness
#
# Not a monitor rule and not in the state document: brightness is a live
# reading like volume, moved by the media keys and by Omarchy's own OSD, and
# on a desktop monitor it is a DDC/CI round trip over the video cable — two
# thirds of a second the first time, which is not a price every write on every
# other page should pay. The Displays page asks for it while it is open.
#
# omarchy-brightness-display already knows that a laptop panel is the kernel
# backlight and everything else is DDC, and that an Apple display is neither.
monitor_brightness() {
  command -v omarchy-brightness-display >/dev/null 2>&1 || { echo '{}'; return 0; }
  local outputs
  outputs=$(monitor_live | jq -r '.[] | select(.disabled != true) | .name')
  [[ -n $outputs ]] || { echo '{}'; return 0; }

  par_begin || { echo '{}'; return 0; }
  local output
  while read -r output; do
    [[ -n $output ]] || continue
    par_run "$output" monitor_brightness_of "$output"
  done <<<"$outputs"
  par_wait

  local out='{}' value
  while read -r output; do
    [[ -n $output ]] || continue
    value=$(par_get "$output" '')
    [[ $value =~ ^[0-9]+$ ]] || continue
    out=$(jq -c --arg n "$output" --argjson v "$value" '.[$n] = $v' <<<"$out")
  done <<<"$outputs"
  par_end
  printf '%s\n' "$out"
}

monitor_brightness_of() {
  timeout 5 omarchy-brightness-display --no-osd --monitor "$1" 2>/dev/null \
    | grep -oE '^[0-9]+' | head -n1
}

# The percentage goes to the display in front of the reader, so it is applied
# and never written down: nothing here is undoing it later, and the next read
# asks the screen rather than the store.
monitor_brightness_set() {
  local key=$1 value=$2 output
  [[ $value =~ ^[0-9]+$ ]] || die "'$value' is not a brightness"
  (( value >= 0 && value <= 100 )) || die "brightness is a percentage"
  output=$(monitor_output_name "$(monitor_key "$key")")
  [[ -n $output ]] || die "that display is not plugged in"
  omarchy-brightness-display --no-osd --monitor "$output" "$value%" >/dev/null 2>&1
}

monitor_cmd() {
  case ${1:-state} in
    state) monitor_state ;;
    brightness) shift
      if (( $# >= 2 )); then monitor_brightness_set "$1" "$2"; else monitor_brightness; fi ;;
    *) die "usage: omacontrol display state|brightness [<display> <percent>]" ;;
  esac
}
