# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.

# ------------------------------------------------------------------- setters

# ------------------------------------------------- settings we can put back
#
# A Hyprland setting has an unset state: dropping our key hands it back to
# whatever Omarchy, the theme or the user's own config says. These do not.
# They are written into Omarchy's own config by Omarchy's own commands, so the
# only way to put one back is to remember what it was before the first write
# and write that. The window says "changed" for both, because from the outside
# they are the same thing: you changed it, and it can go back.
#
# The live pages are deliberately absent — audio, network, bluetooth, power
# move on their own, so "changed" would mean nothing there.
# The gear's own switches, by setting key. They are keys of its layout entry
# beside the id, which is where the bar hands a widget its settings.
gear_field() {
  case ${1:-} in
    bar-active-switch-count) echo showActiveSwitchCount ;;
    bar-network-warning) echo showNetworkWarning ;;
    bar-battery-warnings) echo showBatteryWarnings ;;
    *) return 1 ;;
  esac
}

setting_current() {
  local cfg
  case ${1:-} in
    theme) omarchy-theme-current 2>/dev/null | head -n1 ;;
    font) omarchy font current 2>/dev/null | head -n1 ;;
    text-scale) omarchy display text size 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)?' | head -n1 ;;
    workspace-layout) omarchy_keeps_layouts && omarchy-hyprland-workspace-layout-default 2>/dev/null | head -n1 ;;
    nightlight) nightlight_enabled ;;
    animations) omarchy_keeps_animations && hypr_read animations ;;
    bar-position) jq -r '.bar.position // "top"' <<<"$(read_shell_json)" ;;
    bar-background) bar_background ;;
    bar-visible) bar_visible ;;
    bar-id) bar_active ;;
    bar-active-switch-count|bar-network-warning|bar-battery-warnings)
      jq -r --arg field "$(gear_field "$1")" '[ (.bar.layout // {})[][]?
        | select(.id == "io.github.twiking.omacontrol") | .[$field] ] | first | . != false' \
        <<<"$(read_shell_json)" ;;
    idle-screensaver) jq -r '.idle.screensaver // 150' <<<"$(read_shell_json)" ;;
    idle-lock) jq -r '.idle.lock // 300' <<<"$(read_shell_json)" ;;
    idle-suspend) jq -r '.idle.suspend // 0' <<<"$(read_shell_json)" ;;
    open-as) jq -r 'if .openAs == "window" then "window" else "popup" end' <<<"$(read_store)" ;;
    *) return 1 ;;
  esac
}

# The pages that keep their settings in someone else's config file. Same shape
# as the block above — read the value, write it back to undo — but the keys
# are named by what they configure, so they carry a prefix.
setting_current_prefixed() {
  local key=${1:-} name=${key#*:}
  case $key in
    # A display carries which of its settings the key means, since it has
    # more than one that can be put back. The bare form is what earlier
    # versions wrote, when scale was the only one.
    monitor:*:*) monitor_value_now "${name%:*}" "${name##*:}" ;;
    monitor:*) monitor_value_now "$name" scale ;;
    tmux:*) jq -r --arg k "$name" '.values | if has($k) then .[$k] | tostring else empty end' <<<"$(tmux_state)" ;;
    nvim:*) jq -r --arg k "$name" '.values | if has($k) then .[$k] | tostring else empty end' <<<"$(nvim_state)" ;;
    bar-widget:*) bar_option_now "$name" ;;
    herdr:*) jq -r --arg k "$name" '.values | if has($k) then .[$k] | tostring else empty end' <<<"$(herdr_state)" ;;
    *) return 1 ;;
  esac
}

setting_tracked() {
  setting_current "$1" >/dev/null 2>&1 && return 0
  case ${1:-} in
    monitor:*) setting_current_prefixed "$1" >/dev/null 2>&1; return ;;
    tmux:*|nvim:*|herdr:*|bar-widget:*) return 0 ;;
  esac
  return 1
}

# Whatever a key is, this is what it is set to now.
setting_value_now() {
  setting_current "$1" 2>/dev/null || setting_current_prefixed "$1" 2>/dev/null
}

# Writing a prefixed key means handing it back to the page that owns it.
setting_write() {
  local key=${1:-} value=${2:-} name=${key#*:}
  # The page's own command records for itself; this call is the mechanism, not
  # a change of its own.
  local OMACONTROL_TRACKING=0
  case $key in
    monitor:*:*) monitor_set "${name%:*}" "${name##*:}" "$value" ;;
    monitor:*) monitor_set "$name" scale "$value" ;;
    tmux:*) app_cmd tmux set "$name" "$value" ;;
    nvim:*) app_cmd nvim set "$name" "$value" ;;
    herdr:*) herdr_cmd set "$name" "$value" ;;
    bar-widget:*) bar_option_put "$name" "$value" ;;
    *) set_key_apply "$key" "$value" ;;
  esac
}

# Remember what a key was before this window first wrote it, and forget it
# again the moment it is written back to that. Every page that writes through
# its own command calls this rather than reimplementing it.
# $3 is what the setting was *before* the write that prompted this. Reading it
# here instead would read what it has just become, and record the new value as
# the thing to go back to.
track_write() {
  local key=${1:-} value=${2:-} before=${3:-} store original
  store=$(read_store)
  if jq -e --arg k "$key" '(.written // {}) | has($k)' <<<"$store" >/dev/null; then
    original=$(jq -r --arg k "$key" '.written[$k]' <<<"$store")
  else
    original=$before
  fi
  # An original kept while Hyprland said two decimals is the same scale as the
  # exact one it is set back to: 1.07 and 1.066667.
  if [[ $key == monitor:*:scale ]] \
     && jq -en --arg a "$value" --arg b "$original" \
          '[$a, $b | tonumber?] | length == 2 and (.[0] - .[1] | fabs) < 0.0051' >/dev/null; then
    value=$original
  fi

  if [[ $value == "$original" ]]; then
    note_store 'if .written then .written |= del(.[$k]) else . end' --arg k "$key"
  else
    note_store '.written = ((.written // {}) | (if has($k) then . else .[$k] = $o end))' \
      --arg k "$key" --arg o "$original"
  fi
}

setting_written() {
  jq -e --arg k "$1" '(.written // {}) | has($k)' <<<"$(read_store)" >/dev/null
}

# A rule with no record of what it changed: one from a version that kept none.
# Nothing says which of its values were asked for, so only Forget and Undo all
# may drop it.
monitor_rule_unrecorded() {
  jq -e --arg n "${1%:*}" '((.monitors // {}) | has($n))
    and ((.written // {}) | keys | any(startswith("monitor:" + $n + ":")) | not)' \
    <<<"$(read_store)" >/dev/null
}

# The keys this window has written and what they were before it did. A
# bar-transparent record is a background changed before the background had
# three values, and the page shows it as one; a bar-center-anchor record is
# about a setting nothing reads any more, so it is not a change to show.
written_changed() {
  jq -c '(.written // {}) | keys
    | map(select(. != "bar-center-anchor"))
    | map(if . == "bar-transparent" then "bar-background" else . end) | unique' <<<"$(read_store)"
}

# Up to 1.2.0 the bar had an on/off Transparent switch and a centred-widget
# picker, and a change to either was recorded as bar-transparent or
# bar-center-anchor. Both settings are gone, so a record left under either
# could never be put back and stopped Undo all short.
# - bar-transparent becomes the background it stood for, the way Omarchy reads
#   transparent: true is clear, false is opaque. Where both exist the older
#   record holds the value from before either change, so it is the one kept.
# - bar-center-anchor is dropped. Omarchy no longer reads centerAnchor, so
#   there is nothing to put back.
written_migrate_bar_settings() {
  jq -e '(.written // {}) | has("bar-transparent") or has("bar-center-anchor")' \
    <<<"$(read_store)" >/dev/null || return 0
  note_store '.written |= (
      del(.["bar-center-anchor"])
      | if has("bar-transparent") then
          (if .["bar-transparent"] == "true" then "none" else "opaque" end) as $background
          | del(.["bar-transparent"]) | .["bar-background"] = $background
        else . end)'
}

set_key() {
  local key=${1:-} value=${2:-}

  store_check
  # Before the write, so a background set back to what an old record says it
  # was clears the mark instead of leaving that record behind.
  [[ $key == bar-background ]] && written_migrate_bar_settings

  if setting_tracked "$key"; then
    # Unlike a Hyprland key there is nothing to delete — the value has to be
    # written either way. What goes is only the record that it differs.
    local before after="" ours=false
    before=$(setting_value_now "$key")
    if [[ $key == monitor:*:* ]]; then
      # A rule says everything about a display, so writing down a value it has
      # already would pin all the others.
      local kept
      kept=$(monitor_value_kept "${key#monitor:}")
      [[ $value == "$before" && ${kept:-$value} == "$value" ]] && ! setting_written "$key" && return 0
      monitor_rule_unrecorded "${key#monitor:}" || ours=true
    fi
    setting_write "$key" "$value"
    # What took, not what was asked for: Hyprland snaps a scale it cannot do
    # exactly, and a mark saying "changed" beside the value it already had is
    # a mark that cannot be cleared.
    #
    # A display answers from its rule: one that is off has taken nothing yet,
    # and would answer with what it had before.
    [[ $key == monitor:*:* ]] && after=$(monitor_value_kept "${key#monitor:}")
    [[ -n $after ]] || after=$(setting_value_now "$key")
    track_write "$key" "${after:-$value}" "$before"
    if [[ $ours == true ]] && ! setting_written "$key"; then
      local display=${key#monitor:}
      monitor_settle "${display%:*}" "${display##*:}"
    fi
    return
  fi

  set_key_apply "$key" "$value"
}

set_key_apply() {
  local key=${1:-} value=${2:-}
  case $key in
    monitor:*:*) local rest=${key#monitor:}; monitor_set "${rest%:*}" "${rest##*:}" "$value" ;;
    animation-speed)
      [[ $value =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "'$value' is not a speed"
      # As a number: the slider says 1.00, and that is no change.
      extras_set animation-speed "$(jq -cn --arg v "$value" '$v | tonumber * 1')" 1 ;;
    animations) animations_set "$value" ;;
    rounding|rounding-power) corners_set "$key" "$value" ;;
    opaque-windows)
      [[ $value == true || $value == false ]] || die "'$value' is not true or false"
      extras_set opaque-windows "$value" false ;;
    theme) [[ -n $value ]] || die "no theme given"; omarchy-theme-set "$value" ;;
    font) [[ -n $value ]] || die "no font given"; omarchy font set "$value" ;;
    text-scale) [[ -n $value ]] || die "no text size given"; omarchy display text size "$value" ;;
    workspace-layout) workspace_layout_default_set "$value" ;;
    nightlight)
      # The toggle script has no absolute set, so only flip when the requested
      # state differs from the live one — repeated clicks stay idempotent.
      #
      # Off is not the toggle's off. That sets 6500, which is still a matrix on
      # the screen; unfiltered is `identity`. Identity alone will not do either:
      # --status reads the last temperature *set*, which identity leaves alone,
      # so the switch would go on saying on over an unfiltered screen and the
      # guard would refuse the next request for on. (Omarchy's shipped
      # hyprsunset.conf sends identity at 07:00 and lands in exactly that.)
      # So off writes 6500 for the reading, then identity for the screen. The
      # bar's indicator never polls; the toggle tells it to look, so must this.
      if [[ $value == false && $(nightlight_enabled) != false ]]; then
        hyprctl hyprsunset temperature 6500 >/dev/null 2>&1
        hyprctl hyprsunset identity >/dev/null 2>&1
        omarchy-shell -q nightlight refresh >/dev/null 2>&1
      else
        # The toggle starts hyprsunset without redirecting it, and a daemon
        # left holding our stdout keeps bin/omacontrol's output open for ever.
        [[ $(nightlight_enabled) == "$value" ]] || omarchy-toggle-nightlight >/dev/null 2>&1
      fi ;;
    bar-position)
      case $value in
        top|bottom|left|right) shell_json_check; omarchy bar position "$value" ;;
        *) die "bad bar position '$value'" ;;
      esac ;;
    # Omarchy's toggle is named for the bar being hidden, so on hides it.
    bar-visible)
      case $value in
        true) omarchy-toggle-bar off >/dev/null 2>&1 ;;
        false) omarchy-toggle-bar on >/dev/null 2>&1 ;;
        *) die "'$value' is not true or false" ;;
      esac ;;
    bar-id) [[ -n $value ]] || die "no bar given"; shell_json_check; omarchy bar use "$value" >/dev/null ;;
    bar-background)
      case $value in
        opaque|glassy|none) shell_json_check; bar_background_set "$value" ;;
        *) die "bad bar background '$value'" ;;
      esac ;;
    bar-active-switch-count|bar-network-warning|bar-battery-warnings)
      [[ $value == true || $value == false ]] || die "'$value' is not true or false"
      edit_shell_json '(.bar.layout[]?[]? | select(.id == "io.github.twiking.omacontrol"))
        |= (.[$field] = $enabled)' --arg field "$(gear_field "$key")" --argjson enabled "$value" ;;
    idle-screensaver|idle-lock)
      local field=${key#idle-}
      [[ $value =~ ^[0-9]+$ ]] || die "'$value' is not a number of seconds"
      edit_shell_json '.idle = ((.idle // {}) | .[$field] = ($seconds | tonumber))' \
        --arg field "$field" --arg seconds "$value" ;;
    # Omarchy has no such timeout, so off is the key not being there and a
    # reset leaves shell.json as it was found.
    idle-suspend)
      [[ $value =~ ^[0-9]+$ ]] || die "'$value' is not a number of seconds"
      edit_shell_json '($seconds | tonumber) as $s
        | if $s > 0 then .idle = ((.idle // {}) | .suspend = $s) else del(.idle.suspend) end' \
        --arg seconds "$value" ;;
    open-as)
      case $value in
        window) note_store '.openAs = "window"' ;;
        # The default is what an unset key means, so it is left unset and a
        # reset puts the store back exactly as it was.
        popup) note_store 'del(.openAs)' ;;
        *) die "bad open mode '$value'" ;;
      esac ;;
    # "<output>=<value>": both are per display, and the window sends the one
    # the user picked rather than assuming a single screen.
    monitor-scale|monitor-mode)
      local output=${value%%=*} setting=${value#*=}
      [[ -n $output && $output != "$value" ]] || die "expected <output>=<value>"
      monitor_set "$output" "${key#monitor-}" "$setting" ;;
    monitor-forget) monitor_forget "$value" ;;
    *)
      hypr_set "$key" "$value" || die "unknown key '$key'" ;;
  esac
}

search_cmd() { search_index; }

plugin_cmd() {
  local action=${1:-} id=${2:-}
  # The update sweep is about every plugin at once, so it is the one action
  # that takes no id.
  [[ $action == updates ]] && { plugin_updates; return; }
  [[ $action == updates-cached ]] && { plugin_updates_cache; return; }
  # Everything the page reads, and the two halves of the marketplace lookup:
  # `directory` is the cache, `directory-fetch` asks only if a check is owed,
  # and `directory-refresh` is the button that always asks.
  [[ $action == poll ]] && { plugins_report; return; }
  [[ $action == directory ]] && { plugin_directory_cached; return; }
  [[ $action == directory-fetch ]] && { plugin_directory_fetch; return; }
  [[ $action == directory-refresh ]] && { plugin_directory_refresh; return; }
  [[ $action == self ]] && { self_update_state; return; }
  [[ $action == self-check ]] && { self_check; return; }
  # Adding is the one action whose argument is a git URL rather than an id:
  # there is no id until the clone has been read and validated. `add-run` is
  # the detached half, re-entering after the shell's rescan has torn the
  # caller down. See plugin_add_start.
  [[ $action == add ]] && { plugin_add_start "${2:-}" "${3:-}"; return; }
  [[ $action == add-run ]] && { plugin_add_run "${2:-}" "${3:-}" "${4:-0}"; return; }
  [[ $action == add-clear ]] && { plugin_add_clear; return; }
  [[ -n $id ]] || die "no plugin id given"
  case $action in
    enable) shell_json_check; omarchy plugin enable "$id" ;;
    disable) shell_json_check; omarchy plugin disable "$id" ;;
    # Removal asks for confirmation and prints what it deleted, so it belongs
    # in a terminal of its own — and one that outlives this window.
    remove)
      setsid bash -lc "omarchy-launch-floating-terminal-with-presentation $(printf '%q' "omarchy-plugin-remove $(printf '%q' "$id")")" >/dev/null 2>&1 &
      disown 2>/dev/null || true ;;
    # Updating asks nothing this window has not already asked — the row says
    # how many commits are coming and what they say — so no terminal. It does
    # detach, because upstream's last act reloads every plugin's QML and would
    # otherwise kill the update it started. See plugin_update_start.
    update) plugin_update_start "$id" ;;
    site) plugin_site "$id" ;;
    # Not for the window to call: this is the detached half, re-entering to do
    # the work after rescanPlugins has torn the caller down.
    update-run) plugin_update_run "$id" "${3:-0}" ;;
    *) die "unknown plugin action '$action'" ;;
  esac
}

compose_cmd() {
  local action=${1:-}
  shift || true
  case $action in
    list) compose_entries ;;
    add) compose_add "${1:-}" "${2:-}" ;;
    remove) compose_remove "${1:-}" ;;
    *) die "unknown compose action '$action'" ;;
  esac
}

# Putting one back: write what it was before, and forget it was ever changed.
# A Hyprland key goes the other way — see hypr_reset, which drops the key and
# lets the value come from wherever it came from before.
setting_reset() {
  local key=${1:-}
  [[ -n $key ]] || die "no setting given"

  store_check
  case $key in
    --all|bar-background|bar-transparent|bar-center-anchor) written_migrate_bar_settings ;;
  esac
  [[ $key == bar-center-anchor ]] && return 0
  [[ $key == bar-transparent ]] && key=bar-background

  # Everything this window has a hand in, each by its own way back. The
  # per-device overrides go through the same door as the rest rather than
  # being cleared behind their backs.
  if [[ $key == --all ]]; then
    local k failed=false said
    said=$(mktemp) || die "could not make a scratch file"
    # Each on its own, so that one which cannot go back does not keep the rest
    # from it. A file for what they say and not $(…), which would wait for any
    # daemon a setting starts.
    while read -r k; do
      [[ -n $k ]] || continue
      ( setting_reset "$k" ) </dev/null 2>>"$said" || failed=true
    done < <(jq -r '(.written // {}) | keys[]' <<<"$(read_store)"; devices_changed | jq -r '.[]')
    while read -r k; do
      [[ -n $k ]] && monitor_rule_unrecorded "$k:" || continue
      ( monitor_forget "$k" ) </dev/null 2>>"$said" || failed=true
    done < <(jq -r '(.monitors // {}) | keys[]' <<<"$(read_store)")
    ( hypr_reset --all ) 2>>"$said" || failed=true
    # Several settings in one broken file have one thing to say between them.
    awk '!seen[$0]++' "$said" >&2
    rm -f "$said"
    [[ $failed == false ]] || exit 1
    return 0
  fi

  # A per-device setting is an override like a Hyprland key: clearing it hands
  # the device back to the global setting, so there is nothing to write back.
  if [[ $key == animation-speed ]]; then extras_set animation-speed 1 1; return; fi
  if [[ $key == opaque-windows ]]; then extras_set opaque-windows false false; return; fi

  if [[ $key == device:* ]]; then
    local rest=${key#device:} name option
    name=${rest%:*}
    option=${rest##*:}
    device_clear "$name" "$option"
    return
  fi

  if setting_tracked "$key"; then
    [[ $key == animations ]] && animations_override_fold
    local original
    original=$(jq -r --arg k "$key" '(.written // {}) | if has($k) then .[$k] else empty end' <<<"$(read_store)")
    # Up to 1.2.0 an idle time that was not in the file was recorded as nothing.
    case $key:$original in
      idle-screensaver:) original=150 ;;
      idle-lock:) original=300 ;;
    esac
    # Mirroring nothing is an answer, and it is written as nothing.
    [[ -n $original || $key == monitor:*:mirror ]] && setting_written "$key" || return 0
    setting_write "$key" "$original"
    note_store 'if .written then .written |= del(.[$k]) else . end' --arg k "$key"
    if [[ $key == monitor:*:* ]]; then
      local rest=${key#monitor:}
      monitor_settle "${rest%:*}" "${rest##*:}"
    fi
    return
  fi

  case $key in
    rounding|rounding-power) corners_reset "$key" ;;
    *) hypr_reset "$key" ;;
  esac
}
