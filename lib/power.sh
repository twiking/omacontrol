# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.
#
# Power: what the battery is doing, and the profile the machine runs at. The
# profile is remembered per power source, the
# way omarchy-powerprofiles-set stores it: a laptop wants performance on the
# wall and power-saver on the train, and should not be asked twice a day.

POWERPROFILES_STATE="${OMARCHY_POWERPROFILES_STATE_DIR:-${XDG_STATE_HOME:-$HOME_DIR/.local/state}/omarchy/powerprofiles}"

power_battery_device() {
  capture upower -e | grep -m1 'BAT'
}

# upower writes its numbers the reader's way: under hr_HR a battery holds
# "52,276 Wh", which reads as 52 to one parser here and as nothing to the rest.
# LC_ALL, since a reader who sets that has overruled LC_NUMERIC, and C.UTF-8
# rather than C, which would take the accents out of a device's name.
upower_report() {
  capture env LC_ALL=C.UTF-8 upower -i "$1"
}

# upower's own report, reduced to the handful of facts worth showing.
power_battery_reading() {
  local device=$1
  [[ -n $device ]] || { echo '{}'; return; }

  # `energy-full-design` also matches /energy-full:/ and `energy-empty` matches
  # /energy:/, so every one of these is anchored on the whole field name.
  upower_report "$device" | awk -F': +' '
    function trim(v) { gsub(/^[ \t]+|[ \t]+$/, "", v); return v }
    function number(v) { gsub(/[^0-9.].*$/, "", v); return v }
    /state:/ { state = trim($2) }
    /percentage:/ { percentage = trim($2); sub(/%$/, "", percentage) }
    /time to empty:/ { remaining = trim($2) }
    /time to full:/ { untilFull = trim($2) }
    /^ +capacity:/ { health = trim($2); sub(/%$/, "", health) }
    /energy-rate:/ { rate = trim($2); sub(/ W$/, "", rate) }
    /^ +energy:/ { energy = number(trim($2)) }
    /^ +energy-full:/ { energyFull = number(trim($2)) }
    /^ +energy-full-design:/ { energyDesign = number(trim($2)) }
    # Not every firmware counts them, and the ones that do not say so in
    # several ways — a missing line, N/A, or -1.
    /charge-cycles:/ { cycles = trim($2) }
    /warning-level:/ { warning = trim($2) }
    END {
      printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n",
        state, percentage, remaining, untilFull, health, rate,
        energy, energyFull, energyDesign, cycles, warning
    }
  ' | jq -R -s -c 'split("\n") | .[0] | split("\t")
    | { state: .[0],
        percentage: ((.[1] | tonumber?) // null),
        remaining: (if .[0] == "charging" then .[3] else .[2] end),
        health: ((.[4] | tonumber?) // null),
        watts: ((.[5] | tonumber?) // null),
        energy: ((.[6] | tonumber?) // null),
        energyFull: ((.[7] | tonumber?) // null),
        energyDesign: ((.[8] | tonumber?) // null),
        cycles: ((.[9] | tonumber?) // null | if . == null or . < 0 then null else . end),
        # "none" is the answer on every healthy battery, which is a row that
        # says nothing on every day but the bad ones.
        warning: (if .[10] == "none" then "" else (.[10] // "") end) }'
}

power_state() {
  local device reading profiles current onbattery saved_ac saved_battery

  command -v powerprofilesctl >/dev/null 2>&1 || { echo '{"available": false}'; return; }

  device=$(power_battery_device)
  reading=$(power_battery_reading "$device")
  profiles=$(capture omarchy-powerprofiles-list | jq -R -s -c 'split("\n") | map(select(length > 0))')
  current=$(capture powerprofilesctl get)
  onbattery=$(busctl get-property org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower OnBattery 2>/dev/null)
  saved_ac=$(read_file "$POWERPROFILES_STATE/ac")
  saved_battery=$(read_file "$POWERPROFILES_STATE/battery")

  # A machine with no battery still has power profiles worth setting; the
  # battery half of the page simply has nothing to say.
  jq -cn --argjson reading "${reading:-{\}}" \
    --argjson profiles "${profiles:-[]}" \
    --arg current "${current:-}" \
    --argjson onBattery "$([[ $onbattery == "b true" ]] && echo true || echo false)" \
    --arg savedAc "${saved_ac:-}" \
    --arg savedBattery "${saved_battery:-}" \
    --argjson hasBattery "$([[ -n $device ]] && echo true || echo false)" \
    '{ available: true,
       hasBattery: $hasBattery,
       onBattery: $onBattery,
       battery: $reading,
       profiles: $profiles,
       current: $current,
       # What is remembered for each source, falling back to what
       # omarchy-powerprofiles-set would itself choose.
       ac: (if $savedAc != "" then $savedAc
            elif ($profiles | index("performance")) then "performance"
            else "balanced" end),
       forBattery: (if $savedBattery != "" then $savedBattery else "balanced" end) }'
}

# The two things that take Suspend out of Omarchy's own menu: a machine it
# cannot be trusted on, and the reader's Suspend toggle. An Omarchy without
# one of the commands is one that never turns sleep off that way.
power_can_suspend() {
  ! omarchy-sleep-disabled 2>/dev/null && ! omarchy-toggle-enabled suspend-off 2>/dev/null
}

# Omarchy's own word on whether it may count this machine as idle: Stay Awake
# is off, and no application has asked over D-Bus for the screen to stay on.
# A compositor idle monitor sees neither. No answer is a no, because the cost
# of being wrong is a machine asleep in the middle of something.
power_may_idle_suspend() {
  power_can_suspend || return 1
  [[ $(capture omarchy-shell idle status | jq -r '.enabled' 2>/dev/null) == true ]]
}

power_idle_state() {
  jq -cn --argjson free "$(power_may_idle_suspend && echo true || echo false)" \
    --argjson locked "$([[ $(capture omarchy-shell lock isLocked) == true ]] && echo true || echo false)" \
    '{ free: $free, locked: $locked }'
}

# The menu's own Suspend, so the lock that comes before it is the same one.
# Asked for by a clock and not by a person, though, so whatever holds a sleep
# inhibitor is let finish: systemctl looks for those only on a terminal
# unless it is told to.
power_idle_suspend() {
  power_may_idle_suspend || return 1
  systemctl suspend --check-inhibitors=yes
}

# The profile is not this window's alone: the bar's power plugin, the menu and
# powerprofilesctl itself all move it, and the battery drains regardless. Three
# things are worth waking for — the daemon's active profile, UPower's battery
# and AC readings, and the files omarchy-powerprofiles-set writes to remember a
# profile per power source — so all three feed one stream of state lines.
power_watch() {
  command -v powerprofilesctl >/dev/null 2>&1 || { echo '{"available": false}'; return; }

  mkdir -p "$POWERPROFILES_STATE" 2>/dev/null
  power_state

  local reader=$$
  {
    local pids=()
    # The monitors outlive nothing: when this subshell goes, so do they.
    trap 'kill "${pids[@]}" 2>/dev/null' EXIT

    gdbus monitor --system --dest net.hadess.PowerProfiles 2>/dev/null & pids+=($!)
    gdbus monitor --system --dest org.freedesktop.UPower 2>/dev/null & pids+=($!)
    inotifywait -q -m -e close_write,create,moved_to "$POWERPROFILES_STATE" 2>/dev/null & pids+=($!)

    # None of them notices the page closing, and a write to a gone reader is
    # only noticed at the next event — which may be hours away. Watch for the
    # reader instead, so the monitors never outlast the window.
    while kill -0 "$reader" 2>/dev/null; do sleep 2; done
  } | while read -r _; do
        # UPower is chatty and a profile change lands as several signals;
        # draining the burst keeps this to one state read per change.
        while read -r -t 0.2 _; do :; done
        power_state
      done
}

power_cmd() {
  local action=${1:-} source=${2:-} profile=${3:-}
  case $action in
    state) power_state ;;
    watch) power_watch ;;
    profile)
      [[ $source == ac || $source == battery ]] || die "expected ac or battery"
      [[ -n $profile ]] || die "no profile given"
      omarchy-powerprofiles-set "$source" "$profile" >/dev/null 2>&1 \
        || die "could not set the $source profile to $profile" ;;
    idle) power_idle_state ;;
    idle-suspend) power_idle_suspend ;;
    *) die "unknown battery action '$action'" ;;
  esac
}
