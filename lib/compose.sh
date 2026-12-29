# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.

# ------------------------------------------------------------- .XCompose

# One JSON object per sequence: the keys as written, and the string produced.
compose_entries() {
  [[ -f $XCOMPOSE ]] || { echo '[]'; return; }
  read_file "$XCOMPOSE" | grep -E '^[[:space:]]*<[^#]*:' \
    | jq -Rn '[inputs
        | capture("^\\s*(?<keys>(<[^>]+>\\s*)+)\\s*:\\s*\"(?<text>([^\"\\\\]|\\\\.)*)\"(\\s*(?<name>\\S+))?\\s*$")
        | { keys: (.keys | gsub("\\s+$"; "")), text: (.text | gsub("\\\\(?<c>[\"\\\\])"; .c)), name: (.name // "") }]' 2>/dev/null \
    || echo '[]'
}

compose_add() {
  local keys=$1 text=$2 content=""
  [[ -n $keys && -n $text ]] || die "compose add needs both a key sequence and a result"
  [[ $keys == *"<"* ]] || die "key sequence must look like '<Multi_key> <a> <b>'"

  [[ ! -e $XCOMPOSE ]] || hold_file content "$XCOMPOSE"
  # A file that does not include the system rules yet needs the include line
  # first, or adding one sequence silently drops every default one.
  grep -q '^include ' <<<"$content" || content='include "%L"'$'\n'$content
  content=$(compose_without "$keys" "$content")

  text=${text//\\/\\\\}
  text=${text//\"/\\\"}
  printf '%s\n%s : "%s"\n' "$content" "$keys" "$text" | write_file "$XCOMPOSE" \
    || die "could not write $XCOMPOSE"
}

compose_without() {
  local escaped
  escaped=$(sed 's/[][\.*^$/]/\\&/g' <<<"$1")
  grep -vE "^[[:space:]]*$escaped[[:space:]]*:" <<<"$2"
}

compose_remove() {
  local content next
  [[ -f $XCOMPOSE ]] || return 0
  hold_file content "$XCOMPOSE"
  next=$(compose_without "$1" "$content")
  [[ $next != "$(cat <<<"$content")" ]] || return 0
  write_file "$XCOMPOSE" <<<"$next" || die "could not write $XCOMPOSE"
}
