# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.

# ------------------------------------------------------------- shell.json

# Read the way the shell reads it: a file that parses and says version 1 is the
# whole answer, and otherwise the bar on screen is Omarchy's default one. An
# entry can be a bare id as well as an object, and is an object from here on.
# Anything else is one the bar skips: null here, so it still holds its place.
# jq reads NaN and Infinity, which the shell's own parser refuses.
SHELL_DEFAULTS="${OMARCHY_PATH:-/usr/share/omarchy}/config/omarchy/shell.json"
SHELL_JSON_JQ='select(length == 1) | .[0] | select(type == "object" and .version == 1)
  | select(any(.. | numbers; isnan or isinfinite) | not)
  | if (.bar | type) == "object" and (.bar.layout | type) == "object" then
      .bar.layout |= map_values(if type == "array"
        then map(if type == "string" then { id: . } elif type == "object" then . else null end) else . end)
    else . end'

shell_json_from() {
  [[ -f $1 ]] && read_file "$1" | jq -cs "$SHELL_JSON_JQ" 2>/dev/null
}

read_shell_json() {
  local doc
  doc=$(shell_json_from "$SHELL_JSON")
  [[ -n $doc ]] || doc=$(shell_json_from "$SHELL_DEFAULTS")
  [[ -n $doc ]] || doc='{"version":1}'
  printf '%s\n' "$doc"
}

# Something is written there that the shell cannot use: a stray comma, most
# often. Omarchy will not write over that and nor may we, or one click trades
# the reader's whole bar for whatever that click was about.
shell_json_check() {
  [[ -f $SHELL_JSON ]] && grep -q '[^[:space:]]' -- "$SHELL_JSON" || return 0
  [[ -n $(shell_json_from "$SHELL_JSON") ]] ||
    die "$SHELL_JSON has a mistake in it, so Omarchy is showing its default bar and the file was left as it is. Fix it and try again."
}

edit_shell_json() {
  local filter=$1
  shift
  local next
  shell_json_check
  next=$(jq "$filter" "$@" <<<"$(read_shell_json)") || die "failed to update $SHELL_JSON"
  write_file "$SHELL_JSON" <<<"$next" || die "failed to write $SHELL_JSON"
}

# ------------------------------------------------------------- bar layout
#
# A bar widget lives in one of the bar's sections, in a definite order, and carries
# its own settings in the same object. Every edit here moves that object whole:
# rebuilding it from the id alone would quietly drop the widget's settings.

# The order the bar draws them in (Omarchy 4.5). centerBegin and centerEnd hang
# off either edge of center; tray is drawn inside the tray's drawer.
BAR_SECTIONS='["left","centerBegin","center","centerEnd","right","tray"]'

# Before 4.5 the bar had left, center and right, and an on/off transparent flag
# for a background. It draws nothing it finds anywhere else, so a widget moved
# to a newer section would vanish.
bar_is_split() {
  [[ ! -f $SHELL_DEFAULTS ]] || grep -q '"centerBegin"' -- "$SHELL_DEFAULTS"
}

# Unset is clear since 4.5 and opaque before it. Saying the wrong one would show
# it on the page, and a reset would put back a look the bar never had.
bar_background() {
  if bar_is_split; then
    jq -r '.bar | (.background | strings) // (if .transparent == false then "opaque" else "none" end)'
  else
    jq -r 'if .bar.transparent == true then "none" else "opaque" end'
  fi <<<"$(read_shell_json)"
}

bar_background_set() {
  if bar_is_split; then
    omarchy bar background "$1"
    return
  fi
  case $1 in
    opaque) omarchy bar transparent false ;;
    none) omarchy bar transparent true ;;
    *) die "this version of Omarchy has no $1 bar" ;;
  esac
}

bar_widget_section() {
  local id=$1
  # Inside the map, . is the section name, so the document has to be held
  # onto separately to look the section up in it.
  read_shell_json | jq -r --arg id "$id" --argjson sections "$BAR_SECTIONS" '
    . as $doc
    | ($sections | map(select((($doc.bar.layout[.]) // []) | any(.id == $id))) | first) // ""' 2>/dev/null
}

# ---------------------------------------------------- addressing an entry
#
# A widget is normally named by its id, which is unique — except for the ones
# whose manifest says `allowMultiple`, the spacer among them. Those have no
# identity of their own at all: two spacers in a section are the same object
# twice, and the bar tells them apart by nothing but where they sit. So the
# edits a spacer needs are addressed by section and place in it, and the id is
# carried alongside only to be checked, so a page working from a list read a
# moment ago cannot resize the widget that has since moved into that slot.
bar_check_section() {
  case $1 in
    left | center | right) return 0 ;;
    centerBegin | centerEnd | tray) bar_is_split && return 0 ;;
  esac
  if bar_is_split; then die "expected left, centerBegin, center, centerEnd, right or tray"; fi
  die "expected left, center or right"
}

bar_entry_id_at() {
  local section=$1 index=$2
  read_shell_json | jq -r --arg s "$section" --argjson i "$index" \
    '((.bar.layout[$s] // [])[$i] // {}) | .id // ""' 2>/dev/null
}

# Every positional edit starts here, so none of them can act on a slot that is
# not there or no longer holds what the caller thought it did.
bar_check_at() {
  local section=$1 index=$2 want=${3:-} found
  # Any section there is, drawn by this version or not: a widget left in one
  # from a newer Omarchy has to be able to come out of it.
  jq -e --arg s "$section" 'index($s)' <<<"$BAR_SECTIONS" >/dev/null || die "the bar has no section '$section'"
  [[ $index =~ ^[0-9]+$ ]] || die "'$index' is not a place in the bar"
  found=$(bar_entry_id_at "$section" "$index")
  [[ -n $found ]] || die "there is no widget $index places into $section"
  [[ -z $want || $found == "$want" ]] ||
    die "$section $index holds '$found', not '$want'"
}

# The first place an id sits, as "<section> <index>".
bar_place_of() {
  read_shell_json | jq -r --arg id "$1" --argjson sections "$BAR_SECTIONS" '
    [ $sections[] as $s | (.bar.layout[$s] // []) | to_entries[]
      | select(.value.id == $id) | "\($s) \(.key)" ] | first // ""' 2>/dev/null
}

# By id is by place too, once the place is found. A widget can be in the bar
# more than once, and an edit that matched on the id took every copy with it.
bar_move() {
  local id=$1 target=$2 place
  [[ -n $id ]] || die "no widget id given"
  place=$(bar_place_of "$id")
  [[ -n $place ]] || die "'$id' is not in the bar"
  bar_move_at "${place% *}" "${place#* }" "$target" "$id"
}

bar_shift() {
  local id=$1 direction=$2 place
  [[ -n $id ]] || die "no widget id given"
  place=$(bar_place_of "$id")
  [[ -n $place ]] || die "'$id' is not in the bar"
  bar_shift_at "${place% *}" "${place#* }" "$direction" "$id"
}

# The tray's drawer is drawn inside the tray, so a tray put there would be
# drawn nowhere. A tray from the marketplace says what it is in its aliases,
# a clone in what it was cloned from.
bar_is_tray() {
  [[ $1 == omarchy.tray ]] && return 0
  capture omarchy-plugin-catalog | jq -e --arg id "$1" '
    any(.[]; .id == $id and ((.barWidget? | .aliases? | arrays) // [] | index("tray")))' >/dev/null 2>&1 && return 0
  capture omarchy plugin list --json | jq -e --arg id "$1" '
    any(.[]; .id == $id and .clonedFrom == "omarchy.tray")' >/dev/null 2>&1
}

# Move a widget to the end of a section. The object moves whole.
bar_move_at() {
  local section=$1 index=$2 target=$3 id=${4:-}
  bar_check_at "$section" "$index" "$id"
  bar_check_section "$target"
  if [[ $target == tray ]] && bar_is_tray "$(bar_entry_id_at "$section" "$index")"; then
    die "the tray cannot go in its own drawer"
  fi

  edit_shell_json --arg s "$section" --argjson i "$index" --arg t "$target" '
    .bar.layout[$s][$i] as $widget
    | .bar.layout[$s] = (.bar.layout[$s] | del(.[$i]))
    | .bar.layout[$t] = ((.bar.layout[$t] // []) + [$widget])'
}

# Move a widget one place within its own section. Asking to go past either end
# is a no-op rather than an error: the button is simply at the end of its run.
bar_shift_at() {
  local section=$1 index=$2 direction=$3 id=${4:-}
  bar_check_at "$section" "$index" "$id"
  case $direction in
    up | down) ;;
    *) die "expected up or down" ;;
  esac

  edit_shell_json --arg s "$section" --argjson i "$index" --arg d "$direction" '
    (.bar.layout[$s] // []) as $list
    | ($i + (if $d == "up" then -1 else 1 end)) as $to
    | if $to < 0 or $to >= ($list | length) then .
      else .bar.layout[$s] = ($list | .[$i] as $moved | .[$to] as $displaced
                                    | .[$i] = $displaced | .[$to] = $moved)
      end'
}

# ------------------------------------------------------------- the spacer
#
# Blank space is the one bar widget you add rather than own: its manifest says
# `allowMultiple`, so there is no list of spacers you have and none to enable
# — there is only how many you have put in the bar and how wide each is. That
# is why it is added and removed here rather than enabled and disabled, and
# why it is kept out of the Disabled group: nothing is waiting there to come
# back.
BAR_SPACER_ID="omarchy.spacer"
BAR_SPACER_DEFAULT=12
BAR_SPACER_MAX=400

bar_spacer_size_valid() {
  [[ $1 =~ ^[0-9]+$ ]] && (( $1 >= 0 && $1 <= BAR_SPACER_MAX ))
}

bar_spacer_add() {
  # Passed through empty by the router when the caller said nothing, which is
  # not the same as unset.
  local section=$1 size=${2:-}
  [[ -n $size ]] || size=$BAR_SPACER_DEFAULT
  bar_check_section "$section"
  bar_spacer_size_valid "$size" || die "'$size' is not a width in pixels"

  edit_shell_json --arg s "$section" --arg id "$BAR_SPACER_ID" --argjson size "$size" '
    .bar //= {}
    | .bar.layout //= {}
    | .bar.layout[$s] = ((.bar.layout[$s] // []) + [{ id: $id, size: $size }])'
}

# A widget's settings are its layout entry, every key of it except `id` — so
# the width is written beside the id and not under a `settings` key of its
# own. Nested, it arrives at the widget as `settings.settings.size`, which is
# not a number it can read: it falls back to its default and the width silently
# does nothing, at every value, which is exactly how that looks from outside.
#
# This is the one bar edit that changes an object rather than moving one.
bar_spacer_size() {
  local section=$1 index=$2 size=$3
  bar_check_at "$section" "$index" "$BAR_SPACER_ID"
  bar_spacer_size_valid "$size" || die "'$size' is not a width in pixels"

  edit_shell_json --arg s "$section" --argjson i "$index" --argjson size "$size" '
    .bar.layout[$s][$i].size = $size'
}

# Removal is deletion, with nothing kept: a spacer has no settings worth
# remembering beyond the width, and no identity to put back. Only a spacer can
# be removed this way — for anything else, taking it out of the bar is
# `bar disable`, which keeps the widget's settings and its place.
bar_spacer_remove() {
  local section=$1 index=$2
  bar_check_at "$section" "$index" "$BAR_SPACER_ID"

  edit_shell_json --arg s "$section" --argjson i "$index" '
    .bar.layout[$s] = ((.bar.layout[$s] // []) | del(.[$i]))'
}

# --------------------------------------------------------- turning one off
#
# A widget is in the bar or it is not: the layout is the whole of its enabled
# state, and Omarchy's own `plugin disable` says so by removing the entry.
#
# It is not used here, though, and this is the reason: it removes the entry and
# nothing else, so the widget's own settings go with it. Omatop came back from
# a disable/enable round trip without its `showValues`, and Spotify would come
# back without its account, its playlists and its session. `plugin enable` also
# appends, so a widget switched off and on again walks to the end of its
# section.
#
# So the object is kept — whole, the way every other edit here moves it —
# along with where it was, and putting the widget back is putting that object
# back in its place.
#
# A widget can be in the bar twice, each copy with settings of its own, so what
# is put aside under an id is a list. The first is stored the way a single one
# always was, and any others beside it in `copies`.
BAR_STASH_JQ='def stashed: [del(.copies)] + (.copies // []);
  def stash: .[0] + (if length > 1 then { copies: .[1:] } else {} end);'

bar_hidden() {
  jq -c '.barHidden // {}' <<<"$(read_store)"
}

bar_drop_stash() {
  note_store 'if .barHidden then .barHidden |= del(.[$id]) else . end' --arg id "$1"
}

# Whether two of a widget can be in the bar. One that no plugin answers for is
# a command or a QML file of the reader's own, which can be.
bar_allows_copies() {
  [[ $1 == "$BAR_SPACER_ID" ]] && return 0
  capture omarchy-plugin-catalog | jq -e --arg id "$1" '
    [.[] | select(.id == $id)] | first | . == null or .barWidget.allowMultiple == true' >/dev/null 2>&1
}

# $2 is the entries to put aside, in the order the bar has them. They are kept
# last first, so that putting back from the end finds every index as it was.
bar_stash() {
  local id=$1 entries=$2 keep=false
  # For a widget there is only one of, what is already there is from a time
  # before this one, and only this one is current.
  bar_allows_copies "$id" && keep=true
  note_store "$BAR_STASH_JQ"'
    .barHidden = ((.barHidden // {})
      | .[$id] = ((if $keep and has($id) then .[$id] | stashed else [] end) + ($entries | reverse) | stash))' \
    --arg id "$id" --argjson keep "$keep" --argjson entries "$entries"
}

BAR_ENTRIES_JQ='def entries: [ $sections[] as $s | (.bar.layout[$s] // []) | to_entries[]
    | { section: $s, index: .key, widget: .value } ];'

# Every copy of a widget.
bar_disable() {
  local id=$1 entries
  [[ -n $id ]] || die "no widget id given"
  entries=$(read_shell_json | jq -c --arg id "$id" --argjson sections "$BAR_SECTIONS" \
    "$BAR_ENTRIES_JQ"' entries | map(select(.widget.id == $id))')
  [[ -n $entries && $entries != '[]' ]] || return 0

  bar_stash "$id" "$entries"
  edit_shell_json --arg id "$id" '
    .bar.layout |= with_entries(
      if (.value | type) == "array" then .value |= map(select(.id != $id)) else . end)'
}

# One copy, named by its place.
bar_disable_at() {
  local section=$1 index=$2 id=${3:-} entries
  bar_check_at "$section" "$index" "$id"
  id=$(bar_entry_id_at "$section" "$index")
  # A copy nobody has set anything on, with another still in the bar, is worth
  # no more than the next one added, so there is nothing to put aside.
  entries=$(read_shell_json | jq -c --arg s "$section" --argjson i "$index" --arg id "$id" '
    .bar.layout[$s][$i] as $widget
    | ([(.bar.layout // {})[][]? | select(.id == $id)] | length) as $copies
    | if $copies > 1 and ($widget | keys) == ["id"] then []
      else [{ section: $s, index: $i, widget: $widget }] end')

  [[ $entries == '[]' ]] || bar_stash "$id" "$entries"
  edit_shell_json --arg s "$section" --argjson i "$index" '.bar.layout[$s] |= del(.[$i])'
}

bar_enable() {
  local id=$1 stash
  [[ -n $id ]] || die "no widget id given"
  stash=$(bar_hidden | jq -c --arg id "$id" "$BAR_STASH_JQ"'if has($id) then .[$id] | stashed else empty end')

  if [[ -n $(bar_widget_section "$id") ]]; then
    [[ -n $stash ]] || return 0
    # Already there — put back by hand, or by Omarchy — so what this remembered
    # about where it used to sit is no longer about anything.
    bar_allows_copies "$id" || { bar_drop_stash "$id"; return 0; }
  fi

  # A widget this window never switched off has no place to go back to, so the
  # question of where it belongs is Omarchy's to answer, not ours to invent.
  if [[ -z $stash ]]; then
    capture omarchy plugin enable "$id" >/dev/null 2>&1 \
      || die "could not enable '$id'"
    return 0
  fi

  edit_shell_json --argjson stash "$stash" '
    .bar //= {}
    | .bar.layout //= {}
    | reduce ($stash | reverse)[] as $one (.;
        (.bar.layout[$one.section] // []) as $list
        # Its old place, unless the section has since grown shorter than it.
        | ([$one.index, ($list | length)] | min) as $at
        | .bar.layout[$one.section] = ($list[0:$at] + [$one.widget] + $list[$at:]))'

  bar_drop_stash "$id"
}

# Another of a widget that allows more than one, as its manifest ships it.
bar_add() {
  local section=$1 id=$2
  bar_check_section "$section"
  [[ -n $id ]] || die "no widget id given"
  capture omarchy-plugin-catalog | jq -e --arg id "$id" \
    'any(.[]; .id == $id and .barWidget.allowMultiple == true)' >/dev/null 2>&1 \
    || die "'$id' cannot be in the bar more than once"
  edit_shell_json --arg s "$section" --arg id "$id" '
    .bar //= {}
    | .bar.layout //= {}
    | .bar.layout[$s] = ((.bar.layout[$s] // []) + [{ id: $id }])'
  widget_options_forget "$id"
}

# ------------------------------------------------------------ which bar, shown
#
# Omarchy keeps a hidden bar as a flag file, and names the flag for the bar
# being off.
bar_visible() {
  if omarchy-toggle-enabled bar-off 2>/dev/null; then echo false; else echo true; fi
}

bar_active() { jq -r '.bar.id // "" | if . == "" then "omarchy.bar" else . end' <<<"$(read_shell_json)"; }

# ---------------------------------------------------------- Omarchy's own bar
#
# `omarchy bar defaults` replaces the whole bar, and OmaControl counts as
# enabled only for as long as something in shell.json names it: run on the real
# file, it switches off the window that asked. So it runs on a file of its own,
# and what it makes of that goes into the real one in a single write, with the
# gear still in it and every widget it took out put aside like any other.
BAR_GEAR_ID="io.github.twiking.omacontrol"

bar_defaults() {
  local scratch before next plan key now
  local position background active
  scratch=$(mktemp -d) || die "could not make a scratch folder"
  before=$(read_shell_json)
  position=$(setting_current bar-position)
  background=$(setting_current bar-background)
  active=$(bar_active)

  mkdir -p "$scratch/.config/omarchy"
  printf '{}' >"$scratch/.config/omarchy/shell.json"
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$scratch" \
    OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}" omarchy-bar defaults >/dev/null 2>&1
  next=$(jq -c '.bar | select((.layout | type) == "object")' "$scratch/.config/omarchy/shell.json" 2>/dev/null)
  rm -rf "$scratch"
  [[ -n $next ]] || die "Omarchy could not say what its default bar is"

  plan=$(jq -c --argjson next "$next" --argjson sections "$BAR_SECTIONS" \
    --arg gear "$BAR_GEAR_ID" --arg spacer "$BAR_SPACER_ID" "$BAR_ENTRIES_JQ"'
      entries as $old
      | ($old | map(select(.widget.id == $gear)) | first) as $kept
      | ($next | if $kept == null then .
          else ($kept.section) as $s | (.layout[$s] // []) as $list
            | .layout[$s] = ($list[0:$kept.index] + [$kept.widget] + $list[$kept.index:]) end) as $bar
      | [ $bar.layout[][]?.id ] as $stays
      | { bar: $bar,
          aside: ($old | group_by(.widget.id) | map(
            .[0].widget.id as $id
            | ([ $stays[] | select(. == $id) ] | length) as $left
            | select($id != null and $id != $spacer and $id != $gear)
            | { id: $id, entries: (sort_by(.section as $s | [($sections | index([$s])), .index])[$left:]
                | if $left > 0 then map(select((.widget | keys) != ["id"])) else . end) }
            | select(.entries | length > 0))) }' <<<"$before") || die "failed to work out the default bar"

  while IFS= read -r key; do
    [[ -n $key ]] || continue
    bar_stash "$(jq -r '.id' <<<"$key")" "$(jq -c '.entries' <<<"$key")"
  done < <(jq -c '.aside[]' <<<"$plan")

  edit_shell_json --argjson plan "$plan" '.bar = $plan.bar'
  # The blur behind a glassy bar is a Hyprland rule Omarchy keeps in step with
  # this setting, and only its own command does.
  bar_background_set "$(setting_current bar-background)" >/dev/null 2>&1

  track_write bar-position "$(setting_current bar-position)" "$position"
  track_write bar-background "$(setting_current bar-background)" "$background"
  track_write bar-id "$(bar_active)" "$active"
  while IFS= read -r key; do
    [[ -n $key ]] || continue
    now=$(bar_option_now "${key#bar-widget:}")
    if [[ -n $now ]]; then track_write "$key" "$now"
    else widget_options_forget "$(cut -d: -f2 <<<"$key")"; fi
  done < <(jq -r '(.written // {}) | keys[] | select(startswith("bar-widget:"))' <<<"$(read_store)")
}

bar_cmd() {
  local action=${1:-}
  shift || true
  # Asked before anything is noted in the store, not only at the write.
  case $action in
    widget | hidden) ;;
    *) shell_json_check; store_check ;;
  esac
  case $action in
    move) bar_move "${1:-}" "${2:-}" ;;
    shift) bar_shift "${1:-}" "${2:-}" ;;
    # The positional forms. The id is optional and only checked, so a stale
    # list cannot move the widget that has taken that place since.
    move-at) bar_move_at "${1:-}" "${2:-}" "${3:-}" "${4:-}" ;;
    shift-at) bar_shift_at "${1:-}" "${2:-}" "${3:-}" "${4:-}" ;;
    spacer)
      case ${1:-} in
        add) bar_spacer_add "${2:-}" "${3:-}" ;;
        size) bar_spacer_size "${2:-}" "${3:-}" "${4:-}" ;;
        remove) bar_spacer_remove "${2:-}" "${3:-}" ;;
        *) die "unknown spacer action '${1:-}'" ;;
      esac ;;
    add) bar_add "${1:-}" "${2:-}" ;;
    enable) bar_enable "${1:-}" ;;
    disable) bar_disable "${1:-}" ;;
    disable-at) bar_disable_at "${1:-}" "${2:-}" "${3:-}" ;;
    defaults) bar_defaults ;;
    widget) bar_widget "${1:-}" "${2:-}" "${3:-}" ;;
    # The value arrives on stdin: a widget's options can be a token.
    option) bar_option_set "${1:-}" "${2:-}" "${3:-}" "${4:-}" ;;
    hidden) bar_hidden ;;
    *) die "unknown bar action '$action'" ;;
  esac
}
