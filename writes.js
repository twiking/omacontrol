.pragma library

// What waits while a change is being written. Quickshell keeps one command
// for a process that is still running, the latest, so of three quick clicks
// the one in the middle never ran.

// The commands that say how one thing should be, and how many of their words
// name the thing; the rest is the value. Only the last of these matters, so a
// new one takes the place of one still waiting. Any other command does
// something, and waits its turn.
var settles = {
  "set": 2,
  "herdr set": 3, "tmux set": 3, "nvim set": 3,
  "devices set": 4,
  "overview toggle": 3,
  "audio volume": 3, "audio mute": 3, "audio default": 3,
  "display brightness": 3,
  "power profile": 3,
  "wifi radio": 2, "wifi band": 2,
  "bluetooth power": 2, "bluetooth discoverable": 2,
  "theme bg": 2,
  "workspaces set": 4, "workspaces setup set": 5,
  "bar option": 6, "bar spacer size": 5,
  // Under `set` for where it is sent, but a thing done to the display named.
  "set monitor-forget": 0
}

// The ones that are meant twice when they are asked for twice.
var repeats = ["bar spacer add", "bar add"]

function repeatable(args) {
  return repeats.indexOf(args.slice(0, 2).join(" ")) !== -1
    || repeats.indexOf(args.slice(0, 3).join(" ")) !== -1
}

function wordsNaming(args) {
  for (let n = Math.min(3, args.length); n > 0; n--) {
    let words = settles[args.slice(0, n).join(" ")]
    if (words !== undefined) return words
  }
  return 0
}

function sameWords(a, b) {
  return a.length === b.length && a.every(function(word, i) { return word === b[i] })
}

function sameTarget(a, b) {
  var words = wordsNaming(a)
  if (words === 0 || words !== wordsNaming(b)) return sameWords(a, b)
  return sameWords(a.slice(0, words), b.slice(0, words))
}

// Whether a change is about its own setting and nothing else. A theme brings
// its own look with it, and a reset undoes what came before it, so what is
// asked for after one of those is never folded into what was asked for before.
function standsAlone(args) {
  return wordsNaming(args) > 0 && !(args[0] === "set" && args[1] === "theme")
}

// The list of waiting writes once `next` has been asked for. Asking for what
// is already on its way adds nothing: a second click on Remove, before the row
// has gone, is the same Remove.
function join(running, waiting, next) {
  if (repeatable(next.args)) return waiting.concat([next])
  for (let i = waiting.length - 1; i >= -1; i--) {
    let one = i < 0 ? running : waiting[i]
    if (one === null) break
    if (sameTarget(one.args, next.args)) {
      if (sameWords(one.args, next.args) && one.input === next.input) return waiting
      return waiting.filter(function(_, at) { return at !== i }).concat([next])
    }
    if (!standsAlone(one.args)) break
  }
  return waiting.concat([next])
}

// A widget is named by its place in the bar, and a place is only good until
// something in the bar moves.
var placeUsers = ["shift-at", "move-at", "disable-at", "option", "spacer size", "spacer remove"]
var placeMovers = ["shift-at", "move-at", "disable-at", "move", "shift", "add", "enable", "disable",
                   "defaults", "spacer add", "spacer remove"]

function barAction(args) {
  if (args[0] !== "bar") return ""
  return args[1] === "spacer" ? "spacer " + args[2] : String(args[1])
}
function usesPlace(args) { return placeUsers.indexOf(barAction(args)) !== -1 }
function movesPlaces(args) { return placeMovers.indexOf(barAction(args)) !== -1 }
