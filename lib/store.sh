# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.

# ---------------------------------------------------------------- our store

STORE_DOC=""
STORE_HELD=""
STORE_WAIT=${OMACONTROL_STORE_WAIT:-10}

# The store, or a failure when there is one that cannot be used. Nothing there
# yet and a blank file are both an empty store. A file that holds something
# else, or did not answer, is not: taken for empty, the next write puts one
# setting where all of them were.
store_doc() {
  # What the generated config is being rendered from, so that every part of it
  # comes from the same read.
  [[ -n $STORE_DOC ]] && { printf '%s\n' "$STORE_DOC"; return 0; }
  [[ -s $STORE ]] || { echo '{}'; return 0; }
  local raw
  # A file left full of zeros by a power cut reads as blank, and bash says so.
  { raw=$(read_file "$STORE"); } 2>/dev/null || return 1
  [[ $raw == *[![:space:]]* ]] || { echo '{}'; return 0; }
  jq -cse 'if length == 1 and (.[0] | type) == "object" then .[0] else empty end' \
    <<<"$raw" 2>/dev/null
}

# For showing. A store that cannot be used shows as nothing changed.
read_store() { store_doc || echo '{}'; }

store_unusable() {
  die "$STORE cannot be read as settings, so nothing was changed. Correct it, or move it away to start over"
}

# Before a change that reaches further than the store: a value applied and then
# refused by the store would be one nothing remembers how to put back.
store_check() { store_doc >/dev/null || store_unusable; }

# One change at a time, from the read to the end of the write. A state read
# writes here too, and so does the news, so two at once is ordinary, and each
# would put back a store without the other's change. The directory is what is
# locked, which leaves no lock file in someone's config.
with_store() {
  [[ -n $STORE_HELD ]] && { "$@"; return; }
  local STORE_HELD=1 lock dir rc
  dir=$(dirname "$STORE")
  mkdir -p "$dir" && exec {lock}<"$dir" || die "cannot open $dir"
  flock -w "$STORE_WAIT" "$lock" || die "another change to $STORE has not finished"
  "$@"
  rc=$?
  exec {lock}<&-
  return $rc
}

store_change() {
  local filter=$1 current next
  shift
  current=$(store_doc) || store_unusable
  next=$(jq -c "$filter" "$@" <<<"$current") && [[ -n $next ]] || die "failed to update $STORE"
  write_file "$STORE" managed <<<"$next" || die "failed to write $STORE"
}

store_change_and_render() { store_change "$@" && render_managed; }

# jq-edit the store, then re-render the generated Hyprland config from it.
edit_store() { with_store store_change_and_render "$@"; }

# The same edit without the re-render, for the things the store remembers that
# no Hyprland config is derived from — which notices have been waved away, say.
# Going through edit_store for those would rewrite and reload the generated
# config to record that someone clicked an x.
note_store() { with_store store_change "$@"; }

store_get() { jq -r --arg k "$1" '.hypr[$k] // empty' <<<"$(read_store)"; }
