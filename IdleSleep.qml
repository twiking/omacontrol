import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// "Sleep after". Omarchy's idle service reads the screensaver and lock times
// out of shell.json and nothing else, so idle.suspend, beside them, is kept
// here, in the half of the plugin that runs with the window closed.
//
// The monitor is asked about a minute and not about the whole time, for two
// things it gets wrong over a longer one:
//
// - Stay Awake and an application's D-Bus inhibitor are invisible to it, so a
//   film ending just short of the deadline would have been followed by sleep
//   at once. A minute in which either was on starts the count again.
// - The lock screen coming up reads as somebody touching the machine. With
//   the lock at 5 minutes, "after 15" would have been after 20.
Scope {
  id: root

  property string helperPath: ""
  property int sleepAfter: 0

  readonly property int beat: 60
  // How far off its time something can be and still be the thing expected.
  readonly property int slack: 5000

  // All in milliseconds of the wall clock, and 0 for not at all.
  property double quietSince: 0
  property double lastBeat: 0
  property double stirredAt: 0
  property double lockedSince: 0

  // The shell gives its live configuration to its own services only.
  function readConfig(text) {
    var seconds = 0
    var config = {}
    try {
      config = JSON.parse(text)
      if (config.version === 1 && config.idle) seconds = Math.floor(Number(config.idle.suspend))
    } catch (e) {
      // Unreadable is off: the shell is on its defaults then, which have no
      // such key.
    }
    root.sleepAfter = seconds > 0 ? Math.max(root.beat, seconds) : 0
  }

  function wentQuiet() {
    var now = Date.now()
    // The count outlives a stir only if that was the lock, and only if nothing
    // came after it: then quiet is reported exactly one beat later.
    var carriesOn = root.quietSince > 0 && now - root.stirredAt < root.beat * 1000 + root.slack
    if (!carriesOn) root.quietSince = now - root.beat * 1000
    root.lastBeat = now
    ask.running = true
  }

  function stirred() {
    root.stirredAt = Date.now()
    if (root.quietSince > 0) stirCheck.restart()
  }

  function nextBeat() {
    // Timers stand still through a sleep, so a beat that took far longer than
    // one had a sleep in it. What was counted before it is spent, or the
    // machine would go straight back down on being opened.
    var now = Date.now()
    if (now - root.lastBeat > root.beat * 1000 + root.slack) root.quietSince = now
    root.lastBeat = now
    ask.running = true
  }

  function answered(text) {
    var state = { free: false, locked: false }
    // No answer holds the machine awake.
    try { state = JSON.parse(text) } catch (e) {}

    var now = Date.now()
    if (state.locked !== true) root.lockedSince = 0
    else if (root.lockedSince === 0) root.lockedSince = now

    if (root.sleepAfter === 0) return
    if (!monitor.isIdle) {
      // A beat's answer can arrive just after the stir, before the lock is up.
      if (stirCheck.running) return
      if (root.lockedSince === 0 || root.stirredAt - root.lockedSince > root.slack) root.quietSince = 0
      return
    }

    if (state.free !== true) root.quietSince = now
    // Beats land a few milliseconds either side of the minute.
    if (now - root.quietSince < root.sleepAfter * 1000 - 1000) return
    root.quietSince = now
    suspend.running = true
  }

  FileView {
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.readConfig(text())
    onLoadFailed: root.readConfig("")
    onFileChanged: reload()
  }

  IdleMonitor {
    id: monitor
    enabled: root.sleepAfter > 0
    timeout: root.beat
    respectInhibitors: true
    onIsIdleChanged: isIdle ? root.wentQuiet() : root.stirred()
  }

  Timer {
    interval: root.beat * 1000
    repeat: true
    running: root.sleepAfter > 0 && monitor.isIdle
    onTriggered: root.nextBeat()
  }

  // The stir arrives about a tenth of a second into locking, before the lock
  // says that it is on.
  Timer {
    id: stirCheck
    interval: 1500
    onTriggered: ask.running = true
  }

  Process {
    id: ask
    command: ["bash", root.helperPath, "power", "idle"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.answered(text)
    }
  }

  Process {
    id: suspend
    command: ["bash", root.helperPath, "power", "idle-suspend"]
    onExited: function(exitCode) {
      if (exitCode !== 0) console.info("omacontrol: something is keeping this computer awake, so it was not put to sleep")
    }
  }
}
