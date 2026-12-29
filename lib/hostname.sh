# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.
#
# What this computer is called. Changing it belongs to Omarchy's own command,
# and only to that: a browser's profile lock names the machine it was made on,
# and after a bare `hostnamectl` the browser will not start again. An Omarchy
# from before the command (4.6) is shown its name and offers no field, rather
# than one that breaks the browser.

hostname_state() {
  jq -cn --arg name "$(uname -n)" \
    --argjson canRename "$(command -v omarchy-setup-hostname >/dev/null 2>&1 && echo true || echo false)" \
    '{ name: $name, canRename: $canRename }'
}

# In a terminal, because the command asks sudo and sudo has to ask the reader.
# So this returns before anything is renamed, and never hears how it went: the
# page reads the name again, which is right whether they answered or walked away.
hostname_set() {
  local name=$1
  # Omarchy's own rule, asked here as well so that a bad name is an answer now
  # rather than a terminal that opens to refuse it. In C, because a range in a
  # bracket follows the locale and in some of them é is inside a-z.
  (LC_ALL=C; [[ $name =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]]) || die "'$name' cannot be a hostname"
  command -v omarchy-setup-hostname >/dev/null 2>&1 || die "this Omarchy has no command to rename the computer"
  setsid omarchy-launch-floating-terminal-with-presentation \
    "omarchy-setup-hostname $(printf '%q' "$name")" >/dev/null 2>&1 &
  disown 2>/dev/null || true
}

hostname_cmd() {
  local action=${1:-}
  case $action in
    poll) hostname_state ;;
    set) hostname_set "${2:-}" ;;
    *) die "unknown hostname action '$action'" ;;
  esac
}
