#!/usr/bin/env bash
# One desktop, several people changing the plugin at once. Editing needs no
# coordination, each works in a git worktree; seeing a change does, because
# there is one shell, it loads the plugin through one symlink, and a restart
# takes everybody's window down.
#
# So a turn is more than a lock. Taking it points that symlink at the taker's
# tree: verify.sh run from a worktree otherwise restarts the shell onto the
# main checkout and calls a change clean that was never loaded. Giving it back
# points the symlink home and leaves a note, which the next one is shown.
#
# It is a lease in a file rather than an flock held open, because a turn spans
# many commands — restart, look, type, look again — and each is its own
# process. Every command renews it; one left behind runs out.
set -uo pipefail
umask 077

usage() {
  cat >&2 <<'MSG'
usage: turn.sh take NAME TREE     wait for the desktop, then load TREE into it
       turn.sh verify NAME        run TREE's verify.sh; TREE must be what is loaded
       turn.sh renew NAME         keep the turn through a long look
       turn.sh give NAME NOTE [--left WHY]
                                  hand over; NOTE is what the next one should know
       turn.sh status             who has it, who is waiting, the last notes
exit: 0 done · 1 failed · 2 usage · 3 not your turn · 4 settings differ
      75 not now, run the same command again
MSG
  exit 2
}

id=io.github.twiking.omacontrol
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
common=$(git -C "$here" rev-parse --path-format=absolute --git-common-dir) || exit 1
main_tree=$(dirname "$common")

link=${OMACONTROL_PLUGIN_LINK:-$HOME/.config/omarchy/plugins/$id}
dir=${OMACONTROL_TURN_DIR:-${XDG_RUNTIME_DIR:-/tmp}/omacontrol-turn}
lease=${OMACONTROL_TURN_LEASE:-1200}
# Under the ten minutes a single tool call is allowed to last.
wait_for=${OMACONTROL_TURN_WAIT:-540}
# A waiter touches its place in the queue; one that stopped is stepped over.
# Long enough to run `take` again after it returned 75.
abandoned=180

mkdir -p "$dir/queue"
now() { date +%s; }
holder() { jq -r "$1 // empty" "$dir/holder.json" 2>/dev/null; }
expired() { [ "$(($(now) - $(stat -c %Y "$dir/holder.json" 2>/dev/null || echo 0)))" -gt "$lease" ]; }
log() { printf '%s  %s\n' "$(date '+%H:%M:%S')" "$*" >> "$dir/log"; }

mine() {
  [ "$(holder .name)" = "$1" ] || {
    echo "not $1's turn: the desktop is with '$(holder .name)'. Run take again." >&2
    exit 3
  }
  touch "$dir/holder.json"
}

# What a test can change behind the reader's back. Compared, never written
# back: they are using this machine, and a difference may be theirs.
snapshot() {
  local into=$1 path
  rm -rf "$into"; mkdir -p "$into"
  # Hyprland's own files and not what sits below them: a shader collection is
  # hundreds of links, some to nothing.
  for path in $(cd "$HOME" && find -L .config/hypr -maxdepth 1 -type f -name '*[!0-9]' 2>/dev/null) \
              .config/omarchy/shell.json .config/omarchy/omacontrol.json \
              .XCompose .config/herdr/config.toml .config/tmux/tmux.conf \
              .config/nvim/lua/config/options.lua \
              .local/state/omarchy/toggles .local/state/omarchy/workspace-layouts \
              .local/state/omarchy/monitors; do
    [ -e "$HOME/$path" ] || continue
    (cd "$HOME" && cp -aL --parents "$path" "$into/")
  done
}
drift() {
  snapshot "$dir/after"
  diff -rq "$dir/before" "$dir/after" | sed "s|$dir/before|(before)|g; s|$dir/after|(now)|g"
}

point_at() {
  # The shell watches this directory, so a link already right is left alone.
  [ "$(readlink -f "$link")" = "$(readlink -f "$1")" ] || ln -sfn "$1" "$link"
}

try_take() {
  local name=$1 tree=$2 ticket=$3 place previous=""
  exec 9>"$dir/lock"; flock 9
  touch "$ticket"
  if [ -e "$dir/holder.json" ] && [ "$(holder .name)" != "$name" ]; then
    expired || { flock -u 9; return 1; }
    previous=$(holder .name)
  fi
  # Whoever has the turn and asks for another tree is not in the queue: behind
  # somebody who is waiting for them, neither would ever move.
  for place in "$dir/queue"/*; do
    [ "$(holder .name)" = "$name" ] && break
    [ "$place" = "$ticket" ] && break
    if [ "$(($(now) - $(stat -c %Y "$place" 2>/dev/null || echo 0)))" -gt "$abandoned" ]; then
      rm -f "$place"
    else
      flock -u 9; return 1
    fi
  done
  # A turn that ran out keeps its own "before": what it changed is still
  # there, and a fresh snapshot would record it as how the reader had it.
  if [ -n "$previous" ]; then
    log "$previous ran out of time; $name takes over. Nothing was handed over."
  elif [ "$(holder .name)" != "$name" ]; then
    snapshot "$dir/before"
  fi
  jq -n --arg name "$name" --arg tree "$tree" '{$name, $tree}' > "$dir/holder.json"
  rm -f "$ticket"
  point_at "$tree"
  log "$name takes the desktop ($tree)"
  flock -u 9
}

take() {
  local name=$1 tree ticket until
  tree=$(readlink -f "$2") || exit 2
  jq -e --arg id "$id" '.id == $id' "$tree/manifest.json" >/dev/null 2>&1 \
    || { echo "$tree is not a tree of this plugin" >&2; exit 2; }
  # An installed copy is the reader's, not a checkout to swap for another.
  [ -L "$link" ] || { echo "$link is not a symlink to a checkout, so it is left alone" >&2; exit 1; }
  # Unless it points at the tree of whoever has the turn, which may be a copy
  # kept elsewhere. Under the lock, since both change together.
  local loads
  exec 9>"$dir/lock"; flock 9
  loads=$(readlink -f "$link")
  [ "$loads" = "$(holder .tree)" ] \
    || git -C "$main_tree" worktree list --porcelain | grep -qxF "worktree $loads" \
    || { echo "$link points outside this repository, so it is left alone" >&2; exit 1; }
  flock -u 9

  ticket=$(find "$dir/queue" -name "*-$name" | head -1)
  [ -n "$ticket" ] || { ticket="$dir/queue/$(date +%s%N)-$name"; touch "$ticket"; }
  until=$(($(now) + wait_for))
  while ! try_take "$name" "$tree" "$ticket"; do
    if [ "$(now)" -ge "$until" ]; then
      echo "still waiting for '$(holder .name)'. Your place is kept for $((abandoned / 60)) minutes: run the same command again."
      exit 75
    fi
    sleep 2
  done

  echo "The desktop is yours, $name, for $((lease / 60)) minutes from your last command."
  echo "The shell still runs what was loaded before: run 'verify $name' first."
  echo; echo "Last notes:"; tail -n 8 "$dir/log"
  local left; left=$(drift)
  [ -z "$left" ] || { echo; echo "Already different from before the turn that ran out:"; echo "$left"; }
  omarchy-notification-send "OmaControl: $name is testing" \
    "The bar will be gone for a few seconds" >/dev/null 2>&1 || true
}

verify() {
  local name=$1 tree status
  mine "$name"
  tree=$(holder .tree)
  point_at "$tree"
  # omarchy refuses to restart a locked session, and a refusal reads as a
  # broken build.
  if omarchy-hyprland-session-locked 2>/dev/null; then
    echo "the screen is locked, so nothing can be seen working. Nothing was restarted."
    exit 75
  fi
  "$tree/.claude/skills/omacontrol-testing/scripts/verify.sh"; status=$?
  # The turn can run out, or the link be moved, while the shell restarts.
  mine "$name"
  [ "$(readlink -f "$link")" = "$tree" ] \
    || { echo "the shell was not loading $tree — this result is not about it" >&2; exit 1; }
  echo "tested: $tree"
  exit "$status"
}

give() {
  local name=$1 note=$2 why=${3:-} left waiting
  mine "$name"
  omarchy-shell omacontrol hide >/dev/null 2>&1 || true
  left=$(drift)
  if [ -n "$left" ] && [ -z "$why" ]; then
    echo "These differ from when the turn began:"; echo "$left"
    echo
    echo "Compare $dir/before with $dir/after. Put back what you changed, the way"
    echo "the window would. If a difference is not yours, say so: --left 'why'."
    exit 4
  fi
  exec 9>"$dir/lock"; flock 9
  point_at "$main_tree"
  log "$name hands over: $note"
  [ -z "$left" ] || log "$name leaves settings different: $why"
  rm -f "$dir/holder.json"
  waiting=$(find "$dir/queue" -type f -newermt "-$abandoned seconds" | wc -l)
  flock -u 9
  # The next one restarts the shell anyway. With nobody waiting it is the
  # reader's again, and it still runs the QML of the tree just tested.
  if [ "$waiting" -eq 0 ]; then
    omarchy restart shell || { echo "the shell did not come back on $main_tree" >&2; exit 1; }
    echo "handed over; nobody is waiting, so the shell is back on $main_tree"
  else
    echo "handed over; $waiting waiting"
  fi
}

status() {
  if [ -e "$dir/holder.json" ]; then
    echo "with: $(holder .name) ($(holder .tree)), last heard from $(($(now) - $(stat -c %Y "$dir/holder.json")))s ago"
  else
    echo "with: nobody"
  fi
  echo "loads: $(readlink -f "$link")"
  echo "waiting: $(find "$dir/queue" -type f -printf '%f\n' | sort | sed 's/^[0-9]*-//' | paste -sd' ')"
  [ -s "$dir/log" ] && tail -n 12 "$dir/log"
  return 0
}

case ${2:-} in *[!a-zA-Z0-9_-]*) echo "a name is letters, digits, - and _" >&2; exit 2 ;; esac
case ${1:-} in
  take) [ $# -eq 3 ] || usage; take "$2" "$3" ;;
  verify) [ $# -eq 2 ] || usage; verify "$2" ;;
  renew) [ $# -eq 2 ] || usage; mine "$2" ;;
  give)
    case $# in
      3) give "$2" "$3" ;;
      5) [ "$4" = --left ] && [ -n "$5" ] || usage; give "$2" "$3" "$5" ;;
      *) usage ;;
    esac ;;
  status) status ;;
  *) usage ;;
esac
