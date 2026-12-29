# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.

# --------------------------------------------------------- a widget's options
#
# A plugin's manifest declares what can be set on its bar widget, and Omarchy
# reads those out in its catalog. So the options here are the widget's own
# words, types and limits, and a widget that declares nothing has none.
#
# They are read for one widget at a time, when it is opened. An option can be
# a token, and the state document is read after every write in the window.

WIDGET_OPTION_TYPES='["boolean","integer","number","string","path","enum","multiselect"]'

# Two of Omarchy's own widgets declare nothing and have settings all the same,
# which its menu sets. The clock's formats are the menu's entries, read from
# there so there is no second list to fall behind it.
widget_options_builtin() {
  local id=$1 key shipped
  case $id in
    omarchy.clock)
      case $(setting_current bar-position) in
        left | right) key=verticalFormat ;;
        *) key=format ;;
      esac
      shipped=$(read_file "${OMARCHY_PATH:-/usr/share/omarchy}/config/omarchy/shell.json" | jq -c --arg k "$key" '
        [ .bar.layout[][] | select(.id == "omarchy.clock") | .[$k] ] | first' 2>/dev/null)
      # The value is the quoted end of the entry's command. Taken apart rather
      # than run: an entry written some other way is one format fewer.
      menu_group appearance.top-bar.indicators.clock | jq -c --arg k "$key" \
        --arg label "$(t bar.clockFormat)" --argjson shipped "${shipped:-null}" '
        ("omarchy-bar set omarchy.clock " + $k + " ") as $command
        | [ .[] | . as $entry | .action | select(startswith($command)) | .[($command | length):]
            | if startswith("$\u0027") then .[2:-1] | gsub("\\\\n"; "\n") | gsub("\\\\\u0027"; "\u0027")
              elif startswith("\"") then .[1:-1] else empty end
            | { value: ., label: $entry.label } ] as $formats
        | if ($formats | length) == 0 then []
          else [{ key: $k, type: "enum", label: $label, options: $formats }
                + (if $shipped == null then {} else { defaultValue: $shipped } end)] end' ;;
    omarchy.power)
      omarchy-hw-laptop 2>/dev/null || { echo '[]'; return; }
      jq -cn --arg label "$(t bar.batteryPercentage)" \
        '[{ key: "showPercentage", type: "boolean", label: $label, defaultValue: false }]' ;;
    *) echo '[]' ;;
  esac
}

widget_schema() {
  local id=$1 declared
  declared=$(emit_json "$(capture omarchy-plugin-catalog | jq -c --arg id "$id" --argjson types "$WIDGET_OPTION_TYPES" '
    [ .[] | select(.id == $id) | .barWidget? | .schema? | arrays[] | objects
      | select((.key | type) == "string" and .key != "id" and (.type as $t | $types | index([$t]) != null)) ]')" '[]')
  if [[ $declared == '[]' ]]; then emit_json "$(widget_options_builtin "$id")" '[]'
  else printf '%s' "$declared"; fi
}

# One widget as its options page shows it. Only what it declares is handed
# over: an entry can hold other keys, and the page has no use for them.
bar_widget() {
  local section=$1 index=$2 id=${3:-} entry copies
  bar_check_at "$section" "$index" "$id"
  id=$(bar_entry_id_at "$section" "$index")
  i18n_load
  entry=$(read_shell_json | jq -c --arg s "$section" --argjson i "$index" '.bar.layout[$s][$i]')
  copies=$(bar_copies "$id")

  jq -cn --argjson entry "$entry" --argjson schema "$(widget_schema "$id")" \
    --argjson written "$(jq -c '.written // {}' <<<"$(read_store)")" \
    --argjson copies "$copies" --arg s "$section" --argjson i "$index" --arg id "$id" '
    { section: $s, index: $i, id: $id,
      options: [ $schema[] | .key as $k | {
        key: $k, type: .type,
        label: ((.label // $k) | tostring),
        description: ((.description // "") | tostring),
        none: ((.noSelectionText // "") | tostring),
        min: (.min | numbers // null), max: (.max | numbers // null), step: (.step | numbers // null),
        choices: [ (.options // []) | arrays[] | if type == "object"
          then { value: (.value | tostring), label: ((.label // .value) | tostring), description: ((.description // "") | tostring) }
          else { value: tostring, label: tostring, description: "" } end ],
        hasDefault: has("defaultValue"),
        isSet: ($entry | has($k)),
        value: (if $entry | has($k) then $entry[$k] else .defaultValue end),
        # Two copies of a widget are told apart by nothing that lasts, so what
        # one of them was before cannot be kept.
        changed: ($copies == 1 and ($written | has("bar-widget:" + $id + ":" + $k)))
      } ] }'
}

# How many of a widget there are, in the bar and put aside. What is put aside
# under a widget there is only one of is out of date once it is in the bar.
bar_copies() {
  local shown aside
  shown=$(bar_shown "$1")
  aside=$(bar_hidden | jq --arg id "$1" "$BAR_STASH_JQ"'if has($id) then .[$id] | stashed | length else 0 end')
  if (( shown > 0 && aside > 0 )) && ! bar_allows_copies "$1"; then aside=0; fi
  echo $(( shown + aside ))
}

bar_shown() {
  read_shell_json | jq --arg id "$1" '[ (.bar.layout // {})[][]? | select(.id == $id) ] | length'
}

# A second copy makes the records of the first about nobody in particular:
# whichever is left later on could be either, and putting back the wrong one's
# value is worse than having none to put back.
widget_options_forget() {
  note_store 'if .written then .written |= with_entries(select(.key | startswith("bar-widget:" + $id + ":") | not)) else . end' \
    --arg id "$1"
}

# ------------------------------------------------------------ setting one
#
# An option can also be absent, and absent is not the same as its default: a
# widget may read "unset" as "follow the system". So what is recorded and put
# back says whether there was a value as well as what it was.
WIDGET_OPTION_JQ='def option_of($k): if has($k) then { set: true, value: .[$k] } else { set: false } end;
  def with_option($k; $o): if $o.set then .[$k] = $o.value else del(.[$k]) end;'

# What the option is now, wherever the widget is: in the bar, or put aside.
# $1 is <id>:<key>. Nothing comes back for a widget there are two of.
bar_option_now() {
  local id=${1%%:*} key=${1#*:}
  (( $(bar_copies "$id") == 1 )) || return 0
  jq -cnS --argjson cfg "$(read_shell_json)" --argjson hidden "$(bar_hidden)" --arg id "$id" --arg k "$key" \
    "$WIDGET_OPTION_JQ"'
    ([ ($cfg.bar.layout // {})[][]? | select(.id == $id) ] | first) // $hidden[$id].widget | option_of($k)'
}

bar_option_put() {
  local id=${1%%:*} key=${1#*:} option=$2
  jq -e 'type == "object" and has("set")' <<<"$option" >/dev/null 2>&1 || die "that is not an option's value"
  # Before the count: of a file with a mistake in it that is the default bar's
  # answer, none, and the record of what to put back would be dropped as done.
  shell_json_check
  (( $(bar_copies "$id") == 1 )) || return 0
  if (( $(bar_shown "$id") == 1 )); then
    edit_shell_json --arg id "$id" --arg k "$key" --argjson o "$option" \
      "$WIDGET_OPTION_JQ"'(.bar.layout[]?[]? | select(.id == $id)) |= with_option($k; $o)'
  else
    note_store "$WIDGET_OPTION_JQ"'.barHidden[$id].widget |= with_option($k; $o)' \
      --arg id "$id" --arg k "$key" --argjson o "$option"
  fi
}

# What was typed is { "value": … } on stdin, or {} to leave it to the widget.
bar_option_set() {
  local section=$1 index=$2 id=$3 key=$4 asked field option before='' record
  [[ -n $id && -n $key ]] || die "expected <section> <index> <id> <key>"
  bar_check_at "$section" "$index" "$id"
  IFS= read -r asked || [[ -n $asked ]] || die "no value given"

  i18n_load
  field=$(widget_schema "$id" | jq -c --arg k "$key" 'map(select(.key == $k)) | first // empty')
  [[ -n $field ]] || die "'$id' has no option '$key'"

  option=$(jq -cS --argjson field "$field" --argjson had "$(read_shell_json | jq -c \
      --arg s "$section" --argjson i "$index" --arg k "$key" '[.bar.layout[$s][$i][$k] | arrays[]]')" '
    ($field.options // [] | map(if type == "object" then .value else . end)) as $choices
    | if type != "object" then empty
      elif has("value") | not then { set: false }
      else .value as $v | $field.type as $t
        | if $t == "boolean" then $v | booleans
          elif $t == "integer" or $t == "number" then $v | numbers
            | select($t == "number" or . == floor)
            | select(($field.min | type) != "number" or . >= $field.min)
            | select(($field.max | type) != "number" or . <= $field.max)
          elif $t == "enum" then first($choices[] | select(tostring == ($v | tostring)))
          # What was there already may stay, whether or not the plugin still
          # offers it. Refused, it would take every other choice down with it.
          elif $t == "multiselect" then $v | arrays
            | [.[] | . as $one | first(($choices + $had)[] | select(tostring == ($one | tostring)))] as $known
            | select(($known | length) == length) | $known
          else $v | strings end
        | { set: true, value: . }
      end' <<<"$asked" 2>/dev/null)
  [[ -n $option ]] || die "that is not a value '$key' can take"

  # Set back to its default where nothing was written before is back to how it
  # was, and the entry should say so.
  local copies was
  copies=$(bar_copies "$id")
  was=$(read_shell_json | jq -cS --arg s "$section" --argjson i "$index" --arg k "$key" \
    "$WIDGET_OPTION_JQ"'.bar.layout[$s][$i] | option_of($k)')
  if (( copies == 1 )); then
    before=$was
    record=$(jq -r --arg k "bar-widget:$id:$key" '(.written // {}) | if has($k) then .[$k] else empty end' <<<"$(read_store)")
    [[ -z $record ]] || was=$record
  fi
  option=$(jq -cS --argjson field "$field" --argjson was "$was" '
    if .set and ($was.set | not) and ($field | has("defaultValue")) and .value == $field.defaultValue
    then { set: false } else . end' <<<"$option")

  edit_shell_json --arg s "$section" --argjson i "$index" --arg k "$key" --argjson o "$option" \
    "$WIDGET_OPTION_JQ"'.bar.layout[$s][$i] |= with_option($k; $o)'
  (( copies != 1 )) || track_write "bar-widget:$id:$key" "$option" "$before"
}
