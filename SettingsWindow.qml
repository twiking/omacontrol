pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "ui" as Ui
import "writes.js" as Writes

// OmaControl — one window for the settings that otherwise live scattered
// across ~/.config/omarchy/shell.json, the Hyprland config in ~/.config/hypr,
// and ~/.XCompose.
//
// The window never parses or rewrites those files itself. It reads one JSON
// document from bin/omacontrol and sends every change back as a `set` call;
// that script owns hyprctl, the omarchy commands, the generated Lua, and the
// one-time backup taken before any hand-written file is touched.
Item {
  id: root

  // ---------------- window lifecycle ---------------------------------------
  property bool opened: false
  readonly property bool shown: opened

  // Which surface hosts the card: the layer-shell popup over the desktop, or a
  // normal toplevel window managed by Hyprland. Read synchronously from the
  // store on open so the first frame lands in the chosen host rather than
  // flashing as an overlay until the async state read returns.
  property string openAs: "popup"
  readonly property bool openAsWindow: openAs === "window"
  readonly property Item cardHost: openAsWindow ? floatingWindow.contentItem : window.contentItem

  FileView {
    id: storeView
    path: Quickshell.env("OMACONTROL_STORE") || (Quickshell.env("HOME") + "/.config/omarchy/omacontrol.json")
    preload: false
    blockAllReads: true
    printErrors: false
  }

  function readStoredOpenAs() {
    storeView.reload()
    var raw = storeView.text()
    if (!raw) return "popup"
    try {
      const parsed = JSON.parse(raw)
      return parsed && parsed.openAs === "window" ? "window" : "popup"
    } catch (e) {
      return "popup"
    }
  }

  // A surface closed from outside, by SUPER+W or by its display going away,
  // sets visible to false directly and breaks a declarative binding, so both
  // are restored whenever the window opens or switches host, and keyboard
  // focus returns to the scope after reparenting.
  function syncWindowVisibility() {
    window.visible = Qt.binding(function() { return root.opened && !root.openAsWindow })
    floatingWindow.visible = Qt.binding(function() { return root.opened && root.openAsWindow })
    Qt.callLater(root.navTakeFocus)
  }

  onOpenAsWindowChanged: if (opened) syncWindowVisibility()

  // Unlike the popup, a window can be open and out of sight: on another
  // workspace, or behind something. Asking for it then has to bring it here,
  // and only one already in front is there to be closed. Without a handle on
  // it nothing can be brought anywhere, so it counts as in front and the gear
  // still closes it.
  readonly property var toplevel: {
    if (!opened || !openAsWindow) return null
    var all = ToplevelManager.toplevels.values
    for (let i = 0; i < all.length; i++)
      if (all[i].appId === "org.quickshell" && all[i].title === floatingWindow.title) return all[i]
    return null
  }
  readonly property bool inFront: shown && (toplevel === null || toplevel.activated)

  // While the search box is being typed into it owns the keyboard, the same
  // way an open dropdown or a field being edited does.
  readonly property bool searchFocused: searchInput ? searchInput.activeFocus : false
  readonly property TextField searchInput: searchField.item as TextField

  // Which screen the window was opened on. Hyprland knows which one has the
  // focus; Quickshell knows the screens by name, and the two are matched here.
  property var openedOn: null

  function focusedScreen() {
    var monitor = Hyprland.focusedMonitor
    var name = monitor ? String(monitor.name || "") : ""
    if (name === "") return null
    var screens = Quickshell.screens
    for (let i = 0; i < screens.length; i++)
      if (String(screens[i].name) === name) return screens[i]
    return null
  }

  function show() {
    openedOn = focusedScreen()
    openAs = readStoredOpenAs()
    opened = true
    syncWindowVisibility()
    if (toplevel) toplevel.activate()
    refresh()
    if (!selfCheckProcess.running) selfCheckProcess.running = true
  }
  function hide() { opened = false }
  function close() { hide() }

  // ---------------- palette ------------------------------------------------
  // Settings tracks the foundational palette rather than a themable surface of
  // its own, so it renders consistently under every theme.
  readonly property color foreground: Ui.Palette.foreground
  readonly property color background: Ui.Palette.background
  readonly property color accent: Ui.Palette.accent
  readonly property color muted: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.6)
  readonly property color hairline: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.16)
  // The rail beside the page, and the two strips of chrome that frame both
  // columns. Three steps off the window and no more: anything finer stops
  // being visible once a theme supplies the colours.
  readonly property color surface: Ui.Palette.surface
  readonly property color chrome: Ui.Palette.chrome
  readonly property string fontFamily: Style.font.family

  // Decoded, or a home directory with a space in it runs a path with %20 in it.
  readonly property string helperPath: decodeURIComponent(String(Qt.resolvedUrl("bin/omacontrol")).replace(/^file:\/\//, ""))

  // ---------------- state --------------------------------------------------
  property var stateDoc: ({})
  property bool loaded: false
  readonly property bool busy: writing !== null || wifiConnectProc.running
  property string lastError: ""

  readonly property var hypr: stateDoc.hypr !== undefined ? stateDoc.hypr : ({})
  readonly property var barState: stateDoc.bar !== undefined ? stateDoc.bar : ({})
  // The one bar widget whose options are on screen, and what it lets be set.
  // Read when it is opened and again after a write, never with the state: the
  // values can be private, and only the page showing them has a use for them.
  property var widgetAsked: null
  property var widgetLive: null
  function openWidgetOptions(section, index, id) {
    root.widgetLive = null
    root.widgetAsked = { section: section, index: index, id: id }
    pollWidgetOptions()
  }
  function closeWidgetOptions() { root.widgetAsked = null; root.widgetLive = null }
  function pollWidgetOptions() {
    var asked = root.widgetAsked
    if (asked !== null) pollInto(widgetPoll, ["bar", "widget", asked.section, String(asked.index), asked.id])
  }
  Poller {
    id: widgetPoll
    writes: root.writeCount
    onParsed: function(value) {
      // An answer about the widget before this one can still be on its way.
      // So can one from before a change that is still being written.
      var asked = root.widgetAsked
      if (root.optionWriting) return
      if (asked !== null && value.id === asked.id && value.section === asked.section
          && value.index === asked.index) root.widgetLive = value
    }
  }
  // Undefined leaves the option to the widget.
  function setWidgetOption(key, value) {
    var asked = root.widgetAsked
    if (asked === null) return
    if (!run(["bar", "option", asked.section, String(asked.index), asked.id, key],
             JSON.stringify(value === undefined ? {} : { value: value }))) return
    // Shown before it is written: the next switch of a list is thrown on top
    // of this one, and has to know about it. The read after the write is what
    // says whether it took.
    if (root.widgetLive !== null) {
      let next = Object.assign({}, root.widgetLive)
      next.options = next.options.map(function(one) {
        return one.key === key ? Object.assign({}, one, { value: value === undefined ? null : value }) : one
      })
      root.widgetLive = next
    }
  }
  readonly property bool optionWriting: (writing !== null && Writes.barAction(writing.args) === "option")
    || writesWaiting.some(function(one) { return Writes.barAction(one.args) === "option" })
  readonly property var idleState: stateDoc.idle !== undefined ? stateDoc.idle : ({})
  readonly property var monitors: stateDoc.monitors !== undefined ? stateDoc.monitors : []
  readonly property var composeEntries: stateDoc.compose !== undefined ? stateDoc.compose : []
  readonly property var plugins: stateDoc.plugins !== undefined ? stateDoc.plugins : []
  readonly property var agentsState: stateDoc.agents !== undefined ? stateDoc.agents : ({})
  readonly property var datetime: stateDoc.datetime !== undefined ? stateDoc.datetime : ({})
  readonly property var groups: stateDoc.groups !== undefined ? stateDoc.groups : ({})
  readonly property var branding: stateDoc.branding !== undefined ? stateDoc.branding : ({})

  // Mute and volume are the server's, not this window's: the media keys, the
  // bar widget and any other panel move them too. While the Audio page is up,
  // PulseAudio's event stream is followed directly so the switches and sliders
  // track what is actually happening rather than what was true at last read.
  property var audioLive: null
  readonly property var audio: audioLive !== null ? audioLive
    : (stateDoc.audio !== undefined ? stateDoc.audio : ({}))

  Process {
    id: audioWatchProcess
    command: ["bash", root.helperPath, "audio", "watch"]
    running: root.shown && root.pageId === "audio"
    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(line) {
        try {
          let next = JSON.parse(line)
          if (next && typeof next === "object") root.audioLive = next
        } catch (e) {
          // A half-written line is not worth acting on; the next event
          // brings the whole state again.
        }
      }
    }
    // A stale live reading is worse than none: the page falls back to the
    // state document once nothing is watching.
    onRunningChanged: if (!running) root.audioLive = null
  }

  // Input devices. Each page lists its own, one group per device, so the
  // Keyboard and Mouse pages never have to say which device a control means.
  readonly property var devices: stateDoc.devices !== undefined ? stateDoc.devices : ({})

  function setDevice(name, key, value, kind) {
    run(["devices", "set", name, key, String(value), kind])
  }

  function clearDevice(name) { run(["devices", "clear", name]) }

  // Removes everything for a device, including an hl.device the user wrote
  // themselves — that one is commented out rather than deleted.
  function removeDevice(name) { run(["devices", "remove", name]) }

  // The profile is moved by the bar's power plugin, the menu and the daemon
  // itself, and the battery reading changes on its own. While the Power page
  // is up, those events are followed directly rather than waited for.
  property var powerLive: null
  readonly property var power: powerLive !== null ? powerLive
    : (stateDoc.power !== undefined ? stateDoc.power : ({}))

  Process {
    id: powerWatchProcess
    command: ["bash", root.helperPath, "power", "watch"]
    running: root.shown && root.pageId === "power"
    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(line) {
        try {
          let next = JSON.parse(line)
          if (next && typeof next === "object") root.powerLive = next
        } catch (e) {
          // A half-written line is not worth acting on; the next event
          // brings the whole state again.
        }
      }
    }
    onRunningChanged: if (!running) root.powerLive = null
  }

  // Like Wi-Fi: the Bluetooth page keeps its own list current while it is on
  // screen, without re-reading the whole state to do it.
  // The page's poll is the only source: BlueZ is not read by the state
  // document at all, so nothing outside the Bluetooth page asks about it.
  property var bluetoothLive: null
  readonly property var bluetooth: bluetoothLive !== null ? bluetoothLive : ({})

  function pollBluetooth() { pollInto(bluetoothPoll, ["bluetooth", "poll"]) }
  Poller { id: bluetoothPoll; writes: root.writeCount; onParsed: function(value) { root.bluetoothLive = value } }

  // ---------------- live pages ---------------------------------------------
  //
  // Overview, Disk and Processes are readings rather than settings, and none of
  // them is in the state document: a state read happens after every write in
  // the window, and `df` on a machine with a network mount, or two frames of
  // `top`, would be paid for by every switch on every other page. Each polls
  // for itself while it is the page on screen.
  //
  // One shape, three pages. A reader that fails leaves the last good answer on
  // screen rather than blanking the page — the previous reading is a second
  // old and still true enough to look at, and a page that empties itself on a
  // dropped read flickers every time the machine is busy.
  property var overviewLive: null
  readonly property var overview: overviewLive !== null ? overviewLive : ({})
  function pollOverview() { pollInto(overviewPoll, ["overview", "poll"]) }
  Poller { id: overviewPoll; writes: root.writeCount; onParsed: function(value) { root.overviewLive = value } }

  property var diskLive: null
  readonly property var disk: diskLive !== null ? diskLive : ({})
  function pollDisk() { pollInto(diskPoll, ["disk", "poll"]) }
  Poller { id: diskPoll; writes: root.writeCount; onParsed: function(value) { root.diskLive = value } }

  // Asked once when the page opens, not on the poll: the only way to answer it
  // is to walk directories, and doing that every five seconds would be a
  // window that spins a disk for as long as the reader looks at it.
  property var diskBreakdown: null
  property bool diskBreakdownAsked: false
  function fetchDiskBreakdown() {
    if (diskBreakdownAsked) return
    diskBreakdownAsked = true
    pollInto(breakdownPoll, ["disk", "breakdown"])
  }
  // Not one a page waits for: it fills in a card that is already there, and
  // walking a home directory can take most of a minute.
  Poller { id: breakdownPoll; answered: true; onParsed: function(value) { root.diskBreakdown = value } }

  // Several hundred desktop entries, and what is in force for each. A list
  // this long re-read after every write anywhere in the window would be paid
  // for by every other page, so the page that wants it polls for it.
  property var appsLive: null
  readonly property var apps: appsLive !== null ? appsLive : []
  function pollApps() { pollInto(appsPoll, ["apps", "poll"]) }
  Poller { id: appsPoll; writes: root.writeCount; onParsed: function(value) { root.appsLive = value } }

  // The same asking, for anything a page cannot take back by being clicked
  // again. A page hands over the words and what to do, and the window owns
  // the dialog: a page is unloaded the moment the reader navigates, and a
  // question that leaves with its page is a question that answers itself.
  //
  // The callback is held in a plain var, never a property named `onSomething`
  // — that name is the signal-handler syntax, and the assignment is quietly
  // kept as null.
  property var pendingConfirm: null
  function askConfirm(message, confirmText, action) {
    root.pendingConfirm = action
    askDialog.message = message
    askDialog.confirmText = confirmText
    askDialog.selectedIndex = 0
    askDialog.opened = true
  }

  property var packagesLive: null
  readonly property var packages: packagesLive !== null ? packagesLive : ({})
  function pollPackages() { pollInto(packagesPoll, ["packages", "poll"]) }
  Poller { id: packagesPoll; writes: root.writeCount; onParsed: function(value) { root.packagesLive = value } }

  // A database sync, so it is asked for and never assumed: the page offers it,
  // and the poll above picks up whatever it wrote.
  property bool packagesSyncing: false
  function refreshPackages() {
    if (packagesSync.running) return
    packagesSyncing = true
    packagesSync.command = ["bash", root.helperPath, "packages", "refresh"]
    packagesSync.running = true
  }
  Process {
    id: packagesSync
    onRunningChanged: if (!running) { root.packagesSyncing = false; root.pollPackages() }
  }

  // Asking is free: `packages fetch` compares the cache's age itself and does
  // nothing if the last check is under a day old, so the page asks on open
  // without that being a sync. It goes through the same process as the button
  // so the page shows "Checking…" for an automatic check exactly as it does
  // for one the reader asked for.
  function fetchPackages() {
    if (packagesSync.running) return
    packagesSyncing = true
    packagesSync.command = ["bash", root.helperPath, "packages", "fetch"]
    packagesSync.running = true
  }

  // Every installed package — what it costs, why it is here, what version is
  // on the disk and which repository put it there — asked once when the page
  // opens rather than on its poll. It is 1339 rows and a read of the sync
  // databases, and none of it changes between two ticks of a ten-second timer.
  // The counts and the pending list stay on the poll, where they are cheap.
  property var packageList: []
  function pollPackageList() { pollInto(packageListPoll, ["packages", "list"]) }
  Poller { id: packageListPoll; onParsed: function(value) { root.packageList = value } }

  // One package, read when the reader opens it rather than on the poll. The
  // list already carries the name, the size and why it is there; the rest —
  // what it is, where it came from, what would break without it — is only
  // ever wanted for the one on screen, and asking for all 1339 of them every
  // ten seconds to have it ready would be the whole local database.
  property var packageInfo: ({})
  function pollPackageInfo(name) {
    if (String(name) === "") { packageInfo = ({}); return }
    pollInto(packageInfoPoll, ["packages", "info", String(name)])
  }
  Poller { id: packageInfoPoll; onParsed: function(value) { root.packageInfo = value } }

  // The Plugins page reports as much as it configures: what each plugin
  // declares, what it occupies, and what plugins.omarchy.org says about it.
  // None of that belongs in the state document — a state read happens after
  // every write anywhere in the window — so the page polls for it, like Disk,
  // Packages and Apps. `plugins` stays in the document for the Bar page's
  // widget ids, which is all the Bar page needs.
  property var pluginsReportLive: null
  readonly property var pluginsReport: pluginsReportLive !== null ? pluginsReportLive : ({})
  function pollPlugins() { pollInto(pluginsPoll, ["plugin", "poll"]) }
  Poller { id: pluginsPoll; writes: root.writeCount; onParsed: function(value) { root.pluginsReportLive = value } }

  // What the update cache says: which plugins have a job in flight, how the
  // last one went, and the verdicts the sweep left behind. Read here rather
  // than in the page, because a page calls `app` and does not shell out — the
  // Plugins page was the only one in the window that did.
  //
  // Two readers and not one. `pollInto` remembers a single owed command, so a
  // start sharing a reader with the one-second watch could be overwritten by
  // the next tick before it ran — the click would spin a spinner and begin
  // nothing. They share the property they write into, which is the same race
  // the two processes had and settles on the next tick.
  property var pluginUpdateCache: ({})
  function pollPluginUpdates() { pollInto(pluginUpdatesPoll, ["plugin", "updates-cached"]) }
  function startPluginUpdate(id) {
    pollInto(pluginUpdateStart, ["plugin", "update", String(id)])
  }
  // Both halves of adding one answer with the same document the update does,
  // so the page takes them in the same way and there is one thing to absorb.
  function startPluginAdd(url, enable) {
    pollInto(pluginUpdateStart,
             ["plugin", "add", String(url), enable ? "enable" : "leave"])
  }
  function clearPluginAdd() { pollInto(pluginUpdateStart, ["plugin", "add-clear"]) }
  Poller { id: pluginUpdatesPoll; onParsed: function(value) { root.pluginUpdateCache = value } }
  Poller { id: pluginUpdateStart; onParsed: function(value) { root.pluginUpdateCache = value } }

  // The marketplace is the network, so it is asked for and never assumed.
  // `directory-fetch` compares the cache's age itself and does nothing if the
  // last answer is under a day old, so the page may ask on open without that
  // being a request; the Check button is `directory-refresh`, which always
  // asks. Both go through the same process, so the page shows "Checking…" for
  // an automatic check exactly as it does for one the reader asked for.
  property bool pluginDirectorySyncing: false
  function refreshPluginDirectory() { pluginDirectory("directory-refresh") }
  function fetchPluginDirectory() { pluginDirectory("directory-fetch") }
  function pluginDirectory(action) {
    if (pluginDirectorySync.running) return
    pluginDirectorySyncing = true
    pluginDirectorySync.command = ["bash", root.helperPath, "plugin", action]
    pluginDirectorySync.running = true
  }
  Process {
    id: pluginDirectorySync
    onRunningChanged: if (!running) { root.pluginDirectorySyncing = false; root.pollPlugins() }
  }

  // Brightness is a reading, not a setting: the media keys and Omarchy's own
  // OSD move it, and on a desktop monitor asking costs a DDC round trip over
  // the video cable. So it is not in the state document — the Displays page
  // asks while it is the page on screen, exactly as Network and Bluetooth do.
  property var displayBrightness: ({})
  function pollBrightness() { pollInto(brightnessPoll, ["display", "brightness"]) }
  Poller { id: brightnessPoll; writes: root.writeCount; onParsed: function(value) { root.displayBrightness = value } }

  property var usageLive: null
  readonly property var usage: usageLive !== null ? usageLive : ({})
  function pollUsage() { pollInto(usagePoll, ["usage", "poll"]) }
  Poller { id: usagePoll; onParsed: function(value) { root.usageLive = value } }

  property var aboutLive: null
  readonly property var about: aboutLive !== null ? aboutLive : ({})
  function pollAbout() { pollInto(aboutPoll, ["about", "poll"]) }
  Poller { id: aboutPoll; onParsed: function(value) { root.aboutLive = value } }

  property var securityLive: null
  readonly property var security: securityLive !== null ? securityLive : ({})
  function pollSecurity() { pollInto(securityPoll, ["security", "poll"]) }
  Poller { id: securityPoll; onParsed: function(value) { root.securityLive = value } }

  // Read when the Network page opens and when the window comes back to it:
  // the file is only ever changed in an editor this window hands off to, and
  // the window is hidden for as long as that takes.
  property var hostsLive: null
  readonly property var hosts: hostsLive !== null ? hostsLive : ({})
  function pollHosts() { pollInto(hostsPoll, ["hosts", "list"]) }
  Poller { id: hostsPoll; onParsed: function(value) { root.hostsLive = value } }

  // Renaming asks for a password in a terminal, and nothing says when that is
  // over or how it went. The Network page keeps asking instead.
  property var hostnameLive: null
  readonly property var hostname: hostnameLive !== null ? hostnameLive : ({})
  function pollHostname() { pollInto(hostnamePoll, ["hostname", "poll"]) }
  Poller { id: hostnamePoll; onParsed: function(value) { root.hostnameLive = value } }

  // The one outbound request this window makes. Asking is free: `news fetch`
  // checks the cache's age itself and does nothing if it is still warm, so the
  // page can ask on every open and on a timer without either being a request.
  //
  // No "asked once" flag. There was one, and it made the half-hourly timer
  // ornamental — the second call returned early for the life of the window,
  // which is exactly the window this is for.
  function fetchNews() {
    if (newsFetch.running) return
    newsFetch.command = ["bash", root.helperPath, "news", "fetch"]
    newsFetch.running = true
  }
  Process {
    id: newsFetch
    onRunningChanged: if (!running) root.pollOverview()
  }

  property var processesLive: null
  readonly property var processes: processesLive !== null ? processesLive : ({})
  function pollProcesses() { pollInto(processPoll, ["processes", "poll"]) }
  Poller { id: processPoll; writes: root.writeCount; onParsed: function(value) { root.processesLive = value } }

  // A poll asked for while one is in flight is *owed*, not dropped. Dropped
  // was the first version, and it cost every action on every live page up to a
  // full poll interval of staleness: marking a headline read wrote the store
  // immediately and the star sat there for another five seconds, because the
  // poll that would have noticed was refused while the timer's own poll — which
  // had already read the old value — finished.
  //
  // The command is remembered rather than reissued, so a page whose reader
  // takes an argument (the package being looked at) re-runs with the argument it asked
  // for and not the one before it.
  function pollInto(process, argv) {
    var command = ["bash", root.helperPath]
    for (let i = 0; i < argv.length; i++) command.push(argv[i])
    if (process.running) { process.owedCommand = command; return }
    // Counted as it is asked for: `running` only turns once the process is up,
    // and a frame is drawn in between.
    if (!process.answered && !process.counted) {
      process.counted = true
      root.firstReads++
    }
    process.command = command
    process.began = process.writes
    process.running = true
  }

  // Readers still out on their first answer. Until they are back, a page with
  // nothing on it has not been read yet, which is not the same as empty.
  property int firstReads: 0

  // Whether the page just opened has had its chance to ask. Pages ask from a
  // timer that fires as it starts, which is a frame after the page is up; this
  // one is started the same way behind them, so it fires once they have.
  property bool pageAsked: true
  Timer { id: askedTimer; triggeredOnStart: true; onTriggered: root.pageAsked = true }

  // One reader: run it, parse what it printed, hand it over. A failed read
  // leaves the last good answer on screen rather than blanking the page.
  component Poller: Process {
    id: poller
    signal parsed(var value)
    property var owedCommand: null

    // For a reader whose answer a change made here can alter: the window's
    // count of those. An answer asked for before a change and arriving after
    // it is about how things were, and putting it on screen flips the switch
    // just clicked back. It is asked for again instead.
    property int writes: 0
    property int began: 0

    // Whether it has been read to the end once, whatever came of it.
    property bool answered: false
    property bool counted: false

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (poller.began !== poller.writes) {
          if (poller.owedCommand === null) poller.owedCommand = poller.command
          return
        }
        try {
          let next = JSON.parse(text)
          if (next !== null && typeof next === "object") poller.parsed(next)
        } catch (e) {
          // Left as it was.
        }
      }
    }

    onRunningChanged: {
      if (!running && poller.owedCommand === null && poller.counted && !poller.answered) {
        poller.answered = true
        root.firstReads--
      }
      if (running || poller.owedCommand === null) return
      var next = poller.owedCommand
      poller.owedCommand = null
      poller.command = next
      poller.began = poller.writes
      poller.running = true
    }
  }

  // ---------------- reading numbers out loud -------------------------------
  //
  // Sizes and spans, said the way a person would say them. Both live here
  // rather than in the pages because two pages ask the same questions of them
  // and the answers have to match: 1.4 GB on the Disk page and 1.4 GB on the
  // Processes page cannot be arrived at two different ways.
  function formatBytes(bytes) {
    var n = Number(bytes)
    if (!isFinite(n) || n < 0) return ""
    var units = ["B", "kB", "MB", "GB", "TB", "PB"]
    var unit = 0
    while (n >= 1000 && unit < units.length - 1) { n = n / 1000; unit++ }
    // One decimal up to a hundred, none past it: "255.2 GB" is a size someone
    // reads, "255.23 GB" is a measurement, and "1004 GB" should have been TB.
    var digits = unit === 0 ? 0 : (n < 100 ? 1 : 0)
    return n.toFixed(digits) + " " + units[unit]
  }

  // A span, said the way someone would say it: minutes until an hour, then
  // hours. Not the same question as formatWhen, which is about a moment.
  function formatSpan(seconds) {
    var n = Number(seconds)
    if (!isFinite(n) || n < 0) return "—"
    if (n < 60) return Ui.Strings.t("window.spanSeconds").arg(Math.round(n))
    if (n < 3600) return Ui.Strings.t("window.spanMinutes").arg(Math.floor(n / 60)).arg(Math.round(n % 60))
    var hours = Math.floor(n / 3600)
    return Ui.Strings.t("window.spanHours").arg(hours).arg(Math.round((n % 3600) / 60))
  }

  // A date in the reader's language. The pattern comes from the catalog too,
  // because "November 5, 2026" and "5 de noviembre de 2026" differ in more
  // than their words.
  function formatDate(date, format) {
    return date.toLocaleString(Ui.Strings.locale, format)
  }

  // How long ago something happened, said the way someone would say it. Takes
  // a unix stamp because that is what a shell reader can hand over without
  // committing to a format the window would then have to parse back.
  function formatWhen(stamp) {
    var seconds = Math.floor(Date.now() / 1000) - Number(stamp)
    if (!isFinite(seconds)) return ""
    if (seconds < 90) return Ui.Strings.t("window.justNow")
    if (seconds < 5400) return Ui.Strings.t("window.minutesAgo").arg(Math.round(seconds / 60))
    if (seconds < 172800) return Ui.Strings.t("window.hoursAgo").arg(Math.round(seconds / 3600))
    return Ui.Strings.tn("window.daysAgo", Math.round(seconds / 86400)).arg(Math.round(seconds / 86400))
  }

  // Token counts run to the hundreds of millions, and formatBytes would call
  // those gigabytes. Same shortening, different unit and no unit suffix — the
  // column heading already says what is being counted.
  function formatTokens(count) {
    var n = Number(count)
    if (!isFinite(n) || n < 0) return ""
    if (n < 1000) return String(Math.round(n))
    if (n < 1000000) return (n / 1000).toFixed(n < 100000 ? 1 : 0) + "k"
    if (n < 1000000000) return (n / 1000000).toFixed(n < 100000000 ? 1 : 0) + "M"
    return (n / 1000000000).toFixed(1) + "B"
  }

  // Whole units, largest first, and never more than two of them: "6 d 3 h" is
  // an uptime, "6 d 3 h 14 m 22 s" is a stopwatch.
  function formatDuration(seconds) {
    var total = Math.max(0, Math.floor(Number(seconds) || 0))
    var days = Math.floor(total / 86400)
    var hours = Math.floor((total % 86400) / 3600)
    var minutes = Math.floor((total % 3600) / 60)
    var inDays = Ui.Strings.t("window.days").arg(days)
    var inHours = Ui.Strings.t("window.hours").arg(hours)
    var inMinutes = Ui.Strings.t("window.minutes").arg(minutes)
    if (days > 0) return inDays + (hours > 0 ? " " + inHours : "")
    if (hours > 0) return inHours + (minutes > 0 ? " " + inMinutes : "")
    return inMinutes
  }

  // What the switch says underneath itself: the devices in hand, or why there
  // are none.
  readonly property string bluetoothSummary: {
    if (bluetooth.available === false) return Ui.Strings.t("window.noBluetoothAdapter")
    if (bluetooth.powered !== true) return Ui.Strings.t("common.off")
    var devices = bluetooth.devices !== undefined ? bluetooth.devices : []
    var names = []
    for (let i = 0; i < devices.length; i++)
      if (devices[i].connected) names.push(devices[i].name !== "" ? devices[i].name : devices[i].address)
    return names.length === 0 ? Ui.Strings.t("window.nothingConnected") : Ui.Strings.t("window.connectedTo").arg(names.join(", "))
  }

  // While the Network page is open it polls Wi-Fi on its own, far more often
  // than the whole state is worth re-reading. That poll's answer stands in
  // for the Wi-Fi part of the state until the next full read replaces it.
  // As with Bluetooth: the page's poll is the only source.
  property var wifiLive: null
  readonly property var wifi: wifiLive !== null ? wifiLive : ({})

  function pollWifi() { pollInto(wifiPoll, ["wifi", "poll"]) }
  Poller { id: wifiPoll; writes: root.writeCount; onParsed: function(value) { root.wifiLive = value } }

  // What the connection is doing, asked for by the Network page alone. It is
  // not in the state document for the same reason Disk and Processes are not:
  // it changes by the second, and a state read happens after every write
  // anywhere in the window.
  property var wifiLink: ({})
  // The sample before this one, which is the whole of what makes a rate out
  // of a counter. Two reads of a total since boot are a rate; one is a number
  // that never moves.
  property var wifiLinkPrev: null
  property real wifiRxRate: -1
  property real wifiTxRate: -1

  // The other half of a page called Network. Cheap, and read on the page's own
  // poll rather than with the state: a cable is not a setting.
  property var wifiWired: []
  function pollWifiWired() {
    if (wifiWiredProcess.running) return
    wifiWiredProcess.command = ["bash", root.helperPath, "wifi", "wired"]
    wifiWiredProcess.running = true
  }

  Process {
    id: wifiWiredProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          let next = JSON.parse(text)
          if (Array.isArray(next)) root.wifiWired = next
        } catch (e) {
          // Leaves the last answer on screen.
        }
      }
    }
  }

  // The themes and the wallpapers, as pictures. Read when their page opens and
  // again after one is set — a theme changes when somebody changes it, so
  // there is nothing here for a timer to watch.
  property var themeList: []
  property var wallpaperList: []

  // The theme a click claimed, until a read confirms it. It lives here rather
  // than on the page because applying a theme rewrites a dozen configs and
  // can take the page down and rebuild it — and a mark that dies with the
  // page is a ring that jumps back to the old theme half way through.
  property string themePending: ""
  property int themeTries: 0

  function setTheme(name) {
    themePending = name
    themeTries = 0
    set("theme", name)
  }

  // A font is applied the same way a theme is — a dozen configs rewritten —
  // so the mark it leaves behaves the same way: claimed on the click, cleared
  // only when the state read says that font is the one in force.
  property string fontPending: ""

  function setFont(name) {
    fontPending = name
    set("font", name)
  }

  function readThemes() { pollInto(themePoll, ["theme", "list"]) }

  // Asked again while the claim is unconfirmed. `omarchy-theme-set` returns
  // before everything it started has finished, so the first read back can
  // still name the old theme; clearing the mark on any answer at all is what
  // made the ring jump back and forth.
  Timer {
    id: themeConfirm
    interval: 500
    onTriggered: root.readThemes()
  }

  // The unlock screens, read the same way and for the same reason: it changes
  // when someone changes it. The claim a click makes lives here too, because
  // setting one runs in a terminal and answers long after the click.
  property var unlockList: []
  property string unlockPending: ""

  function readUnlocks() {
    if (unlockProcess.running) return
    unlockProcess.command = ["bash", root.helperPath, "theme", "unlock-list"]
    unlockProcess.running = true
  }

  function setUnlock(name) {
    unlockPending = name
    run(["theme", "unlock", name])
    unlockConfirm.restart()
  }

  // Rebuilding the initramfs takes a while and the terminal that does it is
  // not this window's to wait on, so the list is asked again a few times and
  // then left alone rather than sitting on a claim for ever.
  property int unlockTries: 0
  Timer {
    id: unlockConfirm
    interval: 2000
    onTriggered: root.readUnlocks()
  }

  Process {
    id: unlockProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          let next = JSON.parse(text)
          if (!Array.isArray(next)) return
          root.unlockList = next
          if (root.unlockPending === "") return
          for (let i = 0; i < next.length; i++)
            if (next[i].current === true && next[i].name === root.unlockPending) {
              root.unlockPending = ""
              root.unlockTries = 0
              return
            }
          if (root.unlockTries < 15) { root.unlockTries++; unlockConfirm.restart() }
          else { root.unlockPending = ""; root.unlockTries = 0 }
        } catch (e) {
          // Leaves the last good list on screen.
        }
      }
    }
  }

  function readWallpapers() { pollInto(wallpaperPoll, ["theme", "backgrounds"]) }

  Poller {
    id: themePoll
    writes: root.writeCount
    onParsed: function(next) {
      if (!Array.isArray(next)) return
      root.themeList = next
      if (root.themePending === "") return
      for (let i = 0; i < next.length; i++)
        if (next[i].current === true && next[i].name === root.themePending) {
          root.themePending = ""
          root.themeTries = 0
          return
        }
      // Not yet. Ask again — but not forever: a set that failed must not
      // leave the ring sitting on a theme this machine is not wearing.
      if (root.themeTries < 12) { root.themeTries++; themeConfirm.restart() }
      else { root.themePending = ""; root.themeTries = 0 }
    }
  }

  Poller {
    id: wallpaperPoll
    writes: root.writeCount
    onParsed: function(next) { if (Array.isArray(next)) root.wallpaperList = next }
  }

  // The address the internet sees. Asked for when the page opens and not on
  // the poll: the reader decides for itself whether its cache has aged out, so
  // this is a request at most once an hour however often the page is opened.
  property var publicIp: ({})
  function readPublicIp() {
    if (publicIpProcess.running) return
    publicIpProcess.command = ["bash", root.helperPath, "wifi", "publicip"]
    publicIpProcess.running = true
  }

  Process {
    id: publicIpProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          let next = JSON.parse(text)
          if (next && typeof next === "object") root.publicIp = next
        } catch (e) {
          // No answer leaves the row saying nothing, which is the truth.
        }
      }
    }
  }

  function pollWifiLink() {
    if (wifiLinkProcess.running) return
    wifiLinkProcess.command = ["bash", root.helperPath, "wifi", "link"]
    wifiLinkProcess.running = true
  }

  Process {
    id: wifiLinkProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          let next = JSON.parse(text)
          if (!next || typeof next !== "object") return
          let now = Date.now() / 1000
          let prev = root.wifiLinkPrev
          // A first sample, or a counter that went backwards because the
          // interface was reset, reports nothing rather than a spike.
          if (prev !== null && now > prev.at && next.rx !== null && next.tx !== null
              && next.rx >= prev.rx && next.tx >= prev.tx) {
            root.wifiRxRate = (next.rx - prev.rx) / (now - prev.at)
            root.wifiTxRate = (next.tx - prev.tx) / (now - prev.at)
          }
          root.wifiLinkPrev = { rx: next.rx, tx: next.tx, at: now }
          root.wifiLink = next
        } catch (e) {
          // A failed read leaves the last figures on screen.
        }
      }
    }
  }

  // Bytes per second, said with the window's own `formatBytes` rather than the
  // bar panel's: its steps are binary where this window's are decimal, and a
  // second byte formatter in here would put two answers to "how big" on two
  // pages of the same window. Bytes per second, never bits — which is what
  // the panel says too.
  function formatRate(bytesPerSecond) {
    return bytesPerSecond < 0 ? "\u2014" : formatBytes(bytesPerSecond) + "/s"
  }

  readonly property var wifiNetworks: wifi.networks !== undefined ? wifi.networks : []
  readonly property var wifiConnection: wifi.connection !== undefined ? wifi.connection : ({})

  // The network you are on, and the ones you are not. The page shows the first
  // as a block of its own, so leaving it in the list underneath would describe
  // the same connection twice, a few rows apart.
  readonly property var activeNetwork: {
    for (let i = 0; i < wifiNetworks.length; i++)
      if (wifiNetworks[i].active === true) return wifiNetworks[i]
    return null
  }
  readonly property var otherNetworks: {
    var out = []
    for (let i = 0; i < wifiNetworks.length; i++)
      if (wifiNetworks[i].active !== true) out.push(wifiNetworks[i])
    return out
  }
  readonly property var wifiBand: wifi.band !== undefined ? wifi.band : ({})

  // Automatic plus whichever bands this radio and access point actually
  // offer, so a 2.4-only network never shows a 5 GHz choice that cannot work.
  function bandOptions() {
    var out = [{ value: "auto", label: Ui.Strings.t("window.automatic") }]
    var available = wifiBand.available !== undefined ? wifiBand.available : []
    for (let i = 0; i < available.length; i++)
      out.push({ value: String(available[i]), label: String(available[i]) + " GHz" })
    return out
  }
  // The network whose password field is open, if any.
  property string wifiPrompting: ""

  // The network being joined. Association, DHCP and a wrong-password rejection
  // all take seconds, and a row that does not say so reads as a click that
  // missed.
  property string wifiConnecting: ""
  onWifiChanged: if (wifiConnecting !== "" && wifi.connected === wifiConnecting) wifiConnecting = ""

  function connectWifi(ssid, password) {
    wifiPrompting = ""
    wifiConnecting = ssid
    if (password !== undefined && password !== "") {
      // The passphrase goes over stdin, never argv: anything on the command
      // line is readable by every process on the machine for as long as the
      // connection takes.
      wifiConnectProc.secret = password
      wifiConnectProc.command = ["bash", root.helperPath, "wifi", "connect", ssid, "--password-stdin"]
      wifiConnectProc.running = true
    } else {
      run(["wifi", "connect", ssid])
    }
  }

  Process {
    id: wifiConnectProc
    property string secret: ""
    stdinEnabled: true
    onStarted: {
      write(secret + "\n")
      secret = ""
      stdinEnabled = false
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.lastError = text.trim()
    }
    onRunningChanged: if (!running) {
      root.wifiConnecting = ""
      root.writeCount++
      root.pollWifi()
      settleTimer.restart()
    }
  }

  readonly property var bindings: stateDoc.bindings !== undefined ? stateDoc.bindings : ({})

  // Which workspace an application opens on: the applications that can be
  // picked, and the rules in force for the ones already bound.
  readonly property var workspaces: stateDoc.workspaces !== undefined ? stateDoc.workspaces : ({})
  readonly property var workspaceApps: workspaces.apps !== undefined ? workspaces.apps : []
  readonly property var workspaceRules: workspaces.rules !== undefined ? workspaces.rules : []
  readonly property var workspaceSetups: workspaces.setups !== undefined ? workspaces.setups : []
  // Every workspace that can be picked or is already named, and whether each
  // display has its own, in which case none of them is moved to another.
  readonly property var workspacePlaces: workspaces.places !== undefined ? workspaces.places : []
  readonly property bool workspacesPerDisplay: workspaces.perDisplay === true

  function workspaceLabel(id) {
    if (String(id) === "special") return Ui.Strings.t("ui.appRules.scratchpad")
    let place = workspacePlaces.find(function(p) { return p.id === String(id) })
    return place !== undefined ? place.label : Ui.Strings.t("common.workspaceN").arg(id)
  }
  property string bindingFilter: ""

  // Matching on keys and description together is what people actually search
  // by: "super f" for the chord, "screenshot" for the thing it does.
  readonly property var visibleBindings: {
    var items = bindings.items !== undefined ? bindings.items : []
    var needle = bindingFilter.trim().toLowerCase()
    if (needle === "") return items
    var words = needle.split(/\s+/)
    var out = []
    for (let i = 0; i < items.length; i++) {
      let hay = (String(items[i].keys) + " " + String(items[i].description) + " " + String(items[i].command)).toLowerCase()
      let all = true
      for (let w = 0; w < words.length; w++)
        if (hay.indexOf(words[w]) === -1) { all = false; break }
      if (all) out.push(items[i])
    }
    return out
  }

  readonly property var herdr: stateDoc.herdr !== undefined ? stateDoc.herdr : ({})
  readonly property var herdrValues: herdr.values !== undefined ? herdr.values : ({})

  function herdrValue(key, fallback) {
    var value = herdrValues ? herdrValues[key] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function setHerdr(key, value) { run(["herdr", "set", key, String(value)]) }

  readonly property var tmux: stateDoc.tmux !== undefined ? stateDoc.tmux : ({})
  readonly property var tmuxValues: tmux.values !== undefined ? tmux.values : ({})

  function tmuxValue(key, fallback) {
    var value = tmuxValues ? tmuxValues[key] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function setTmux(key, value) { run(["tmux", "set", key, String(value)]) }

  readonly property var nvim: stateDoc.nvim !== undefined ? stateDoc.nvim : ({})
  readonly property var nvimValues: nvim.values !== undefined ? nvim.values : ({})

  function nvimValue(key, fallback) {
    var value = nvimValues ? nvimValues[key] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function setNvim(key, value) { run(["nvim", "set", key, String(value)]) }

  function editConfig(path) {
    editProcess.command = ["bash", "-lc", "omarchy-launch-config-editor \"" + path + "\""]
    editProcess.running = true
  }

  Process { id: editProcess }

  function group(name) {
    var g = groups ? groups[name] : undefined
    return g !== undefined && g !== null ? g : { items: [], current: "" }
  }

  function agentOptions() {
    var items = agentsState.items !== undefined ? agentsState.items : []
    var out = []
    for (let i = 0; i < items.length; i++)
      out.push({ value: String(items[i].id), label: String(items[i].label) })
    return out
  }

  // A menu group as dropdown options, labelled the way the menu labels them.
  function groupOptions(name) {
    var items = group(name).items || []
    var out = []
    for (let i = 0; i < items.length; i++)
      out.push({ value: String(items[i].id), label: String(items[i].label) })
    return out
  }

  // Menu entries can ask for Omarchy's own icon font. Asking Qt for the family
  // by name is not enough — a stale user-installed omarchy.ttf with a single
  // glyph shadows the complete system copy, and the icons come out blank — so
  // the helper resolves which file actually carries the glyphs and this loads
  // that file directly. Falling back to the family name keeps a system without
  // fontconfig from losing the icons entirely.
  readonly property string omarchyFontPath: stateDoc.iconFonts && stateDoc.iconFonts.omarchy
    ? String(stateDoc.iconFonts.omarchy) : ""
  readonly property string omarchyFontFamily: omarchyFontLoader.status === FontLoader.Ready
    && omarchyFontLoader.font.family !== "" ? omarchyFontLoader.font.family : "omarchy"

  FontLoader {
    id: omarchyFontLoader
    source: root.omarchyFontPath !== "" ? "file://" + root.omarchyFontPath : ""
  }

  // Which Hyprland settings this window has written, and the way to hand one
  // back. Anything not in this list is showing a value the system supplies,
  // which is not ours to reset.
  // Not "hyprChanged": the hypr property above already generates a signal of
  // that name, and the two would collide.
  readonly property var changedSettings: stateDoc.hyprChanged !== undefined ? stateDoc.hyprChanged : []
  function isChanged(key) { return changedSettings.indexOf(key) !== -1 }

  // Said the same way in both places it appears — beside the window's name and
  // beside the page's — so the two read as one fact rather than two counts.
  readonly property string changedLabel: changedSettings.length === 0 ? ""
    : Ui.Strings.tn("window.settingsChanged", changedSettings.length).arg(changedSettings.length)

  // The far end of the keyhint bar, and only when something is actually
  // happening. "Ready" was none of those — it reported that nothing was.
  readonly property string statusNote: busy ? Ui.Strings.t("window.applying") : (!loaded ? Ui.Strings.t("window.loading") : "")
  // Both families: a Hyprland key is dropped, anything else is written back
  // the way it was found. The helper knows which is which.
  function resetSetting(key) { run(["reset", key]) }

  // Whether this window is itself behind its remote. The cached answer draws
  // the header at once; the check behind it corrects the cache a moment later.
  readonly property var selfUpdate: stateDoc.selfUpdate !== undefined ? stateDoc.selfUpdate : ({})
  readonly property int selfBehind: selfUpdate.behind !== undefined ? Number(selfUpdate.behind) : 0
  readonly property string selfId: selfUpdate.id !== undefined ? String(selfUpdate.id) : ""
  // Read from the manifest, which is where a version is decided; the title
  // shows nothing until the state arrives rather than a number to correct.
  readonly property string selfVersion: selfUpdate.version !== undefined ? String(selfUpdate.version) : ""

  Process {
    id: selfCheckProcess
    command: ["bash", root.helperPath, "plugin", "self-check"]
    // Once per opening, and never on the path of anything the user is waiting
    // for: a fetch is a network round trip.
    running: false
    onRunningChanged: if (!running) Qt.callLater(function() { root.refresh() })
  }

  // ---------------- search --------------------------------------------------
  //
  // Only the open page exists, so what the other pages hold cannot be asked of
  // them. The index arrives with the state instead: what each page declares,
  // read from its source, plus the things a page is a list of — this keyboard,
  // that network, your bindings — which no source can know and only the
  // running system can say.
  property string searchQuery: ""
  readonly property var searchIndex: stateDoc.searchIndex !== undefined ? stateDoc.searchIndex : ({})
  readonly property string searchTerm: searchQuery.trim().toLowerCase()
  readonly property bool searching: searchTerm !== ""

  // Everything that names a setting counts, not just the setting: the heading
  // above it, the page it is on, and the heading that page sits under. So
  // "bluetooth" finds every setting on the Bluetooth page, none of which has
  // the word in its own name, and "blur" finds the eleven under Blur.
  function matchesTerm(label, description, group) {
    if (!searching) return true
    var hay = (String(label || "") + " " + String(description || "") + " " + String(group || "")).toLowerCase()
    return hay.indexOf(searchTerm) !== -1
  }

  // The menu names for a page: its own, the cluster it is drawn under, and
  // what it sits under in the header. All three are names a reader could
  // plausibly type — "configs" should find Tmux — and none of them is written
  // anywhere on the page itself.
  function pageNames(pageId) {
    var page = pageFor(pageId)
    // The rail's label counts as a name for every page under it: "system"
    // should find Disk, and "apps" should find Tmux, neither of which says so
    // anywhere on the page.
    return String(page.title || "") + " " + String(page.cluster || "")
  }

  function matchesOnPage(pageId, label, description, group) {
    return matchesTerm(label, description, String(group || "") + " " + pageNames(pageId))
  }

  // Rows ask about themselves, and are always on the open page.
  function rowMatches(label, description, group) {
    return matchesOnPage(pageId, label, description, group)
  }

  // A page whose own name matches is a match, whatever its settings are
  // called — and some pages, the device lists especially, have no names in
  // their source to match at all.
  function pageTitleMatches(pageId) {
    if (!searching) return false
    return matchesTerm("", "", pageNames(pageId))
  }

  // A page for an application you do not have is a page of settings with
  // nowhere to go. The binary is the test, not its config file: an application
  // can be installed and never yet configured, and a config can outlive the
  // thing it configured.
  function pageAvailable(id) {
    switch (id) {
    case "apps.tmux": return stateDoc.tmux === undefined || stateDoc.tmux.installed !== false
    case "apps.nvim": return stateDoc.nvim === undefined || stateDoc.nvim.installed !== false
    case "apps.herdr": return stateDoc.herdr === undefined || stateDoc.herdr.installed !== false
    default: return true
    }
  }

  function pageMatchCount(pageId) {
    if (!pageAvailable(pageId)) return 0
    if (!searching) return 0
    var entries = searchIndex[pageId]
    if (!entries) return 0
    var n = 0
    for (let i = 0; i < entries.length; i++)
      if (matchesOnPage(pageId, entries[i].label, entries[i].description, entries[i].group)) n++
    return n
  }

  // Everything that has to happen when a fresh state lands. One handler,
  // because a second one on the same object is not a second handler — it is
  // "Property value set multiple times", and the whole file fails to load.
  onStateDocChanged: {
    // An application removed while its page is open leaves the window on a
    // page that is no longer there; step off it.
    if (!pageAvailable(pageId)) pageId = "overview"
    // The claimed font, released once the state agrees it is in force.
    if (fontPending !== "" && String(stateDoc.font) === fontPending) fontPending = ""
  }

  function pageShows(pageId) {
    if (!pageAvailable(pageId)) return false
    return !searching || pageMatchCount(pageId) > 0 || pageTitleMatches(pageId)
  }

  // Searching onto a page with nothing on it would show an empty page; move to
  // the first page that has something instead.
  onSearchTermChanged: {
    if (!searching) return
    if (pageShows(pageId)) return
    // Walked from the nav model rather than from orderedPages: that list is a
    // binding on this very term, and read from inside the change it is still
    // the list for the term before, which lands you on a page that no longer
    // matches.
    for (let i = 0; i < navItems.length; i++) {
      let pages = navItems[i].pages
      for (let p = 0; p < pages.length; p++)
        if (pageShows(pages[p])) { pageId = pages[p]; return }
    }
  }

  // ---------------- keyboard navigation ------------------------------------
  //
  // One cursor runs down the settings of the open page, and a second one — the
  // sidebar — is reached with Alt. The vocabulary is the shell's own, the one
  // PanelKeyCatcher defines for every Omarchy panel: Up/Down or j/k to move,
  // Left/Right or h/l to change a value, Enter or Space to act, Tab to change
  // section, Escape to close.
  property var navRows: []
  property int navIndex: -1
  // The row itself, since its number is only good until a row above it comes or
  // goes. On the Network page that is every scan: the highlight stayed on one
  // row while Enter went to another.
  property var navAt: null
  // Alt puts the cursor on the sidebar; moving in the page takes it back, so
  // Enter always acts on whichever list was last moved.
  property bool navInSidebar: false
  property int sidebarIndex: 0

  function registerNavRow(row) {
    var rows = navRows.slice()
    rows.push(row)
    navRows = rows
    Qt.callLater(navRestore)
  }

  // The box over the open page's list, when it has one. At most one is on
  // screen, but a page being replaced can register before the old one has
  // unregistered, so it is released only by the one that holds it.
  property var filterField: null
  readonly property bool filterAvailable: filterField !== null && filterField.visible

  function registerFilter(field) { filterField = field }
  function unregisterFilter(field) { if (filterField === field) filterField = null }

  function focusFilter() {
    scrollIntoView(bodyScroll, filterField.mapToItem(bodyLoader, 0, 0).y, filterField.height)
    filterField.takeFocus()
  }

  // From the box over a list into the list, past whatever the page has above
  // it: the first row down from the top of Packages is a button.
  function navEnterBelow(item) {
    navTakeFocus()
    navLayOut()
    var ordered = navOrdered()
    var y = item.mapToItem(bodyLoader, 0, 0).y
    for (let i = 0; i < ordered.length; i++) {
      if (ordered[i].y <= y) continue
      navInSidebar = false
      navLand(ordered, i)
      navReveal(ordered[i])
      return
    }
  }

  function unregisterNavRow(row) {
    var rows = []
    for (let i = 0; i < navRows.length; i++)
      if (navRows[i] !== row && navRows[i] !== null) rows.push(navRows[i])
    navRows = rows
    if (navIndex >= rows.length) navIndex = rows.length - 1
    if (navAt === row) navAt = null
    Qt.callLater(navRestore)
  }

  // A list read again is new rows in the same places, so a cursor that was on
  // one of them is put back where it stood. Only then: a row that is merely
  // hidden, as a list is behind the thing opened from it, keeps the cursor for
  // when it comes back, or the next Enter would be on whatever took its place.
  function navRestore() {
    if (navIndex < 0) return
    navLayOut()
    var ordered = navOrdered()
    for (let i = 0; i < ordered.length; i++)
      if (ordered[i].row === navAt) { navIndex = i; return }
    if (navAt === null && navIndex < ordered.length) navLand(ordered, navIndex)
  }

  // New rows all sit at the top until something lays them out, which would
  // otherwise be a frame from now, with the highlight gone until then. Inner
  // ones first: how tall a group is decides where the next one starts.
  function navLayOut() {
    var holders = []
    for (let i = 0; i < navRows.length; i++) {
      let chain = []
      let seen = -1
      let node = navRows[i] ? navRows[i].parent : null
      while (node && node !== bodyLoader && (seen = holders.indexOf(node)) === -1) {
        chain.push(node)
        node = node.parent
      }
      holders.splice(seen === -1 ? holders.length : seen, 0, ...chain)
    }
    for (let i = 0; i < holders.length; i++)
      if (holders[i].forceLayout !== undefined) holders[i].forceLayout()
  }

  // Registration order follows construction, which is not reading order once a
  // page has groups that come and go. Sorting by where a row actually sits
  // keeps the cursor moving the way the page looks.
  function navOrdered() {
    var out = []
    for (let i = 0; i < navRows.length; i++) {
      let row = navRows[i]
      if (!row || !row.visible || !row.enabled) continue
      let point = row.mapToItem(bodyLoader, 0, 0)
      if (!point) continue
      out.push({ row: row, y: point.y })
    }
    out.sort(function(a, b) { return a.y - b.y })
    return out
  }

  // Where the cursor is now, or where it last was when its row has gone.
  function navPosition(ordered) {
    for (let i = 0; i < ordered.length; i++)
      if (ordered[i].row === navAt) return i
    return Math.min(navIndex, ordered.length - 1)
  }

  function navLand(ordered, at) {
    navIndex = at
    navAt = ordered[at].row
    navSync()
  }

  // Only ever the highlighted row: with none on screen, a key has nothing to
  // act on.
  function navCurrent() {
    return navAt && navAt.visible && navAt.enabled ? navAt : null
  }

  function navSync() {
    var ordered = navOrdered()
    for (let i = 0; i < ordered.length; i++)
      ordered[i].row.current = (!navInSidebar && ordered[i].row === navAt)
  }

  function navMove(delta) {
    var ordered = navOrdered()
    if (ordered.length === 0) return
    navInSidebar = false
    var at = navPosition(ordered)
    navLand(ordered, at < 0
      ? (delta > 0 ? 0 : ordered.length - 1)
      : Math.max(0, Math.min(ordered.length - 1, at + delta)))
    navReveal(ordered[navIndex])
  }

  function navJump(where) {
    var ordered = navOrdered()
    if (ordered.length === 0) return
    navInSidebar = false
    navLand(ordered, where < 0 ? 0 : ordered.length - 1)
    navReveal(ordered[navIndex])
  }

  // Keep the cursor on screen, with a margin so it never sits flush against
  // the edge it just arrived from.
  function navReveal(entry) {
    if (entry) scrollIntoView(bodyScroll, entry.y, entry.row.height)
  }

  function scrollIntoView(flick, y, height) {
    var margin = Style.space(24)
    if (y - margin < flick.contentY) scrollTo(flick, y - margin)
    else if (y + height + margin > flick.contentY + flick.height)
      scrollTo(flick, y + height + margin - flick.height)
  }

  function scrollTo(flick, y) {
    flick.contentY = Math.max(0, Math.min(Math.max(0, flick.contentHeight - flick.height), y))
  }

  // A page that opens one of the things on it starts that at the top, and
  // coming back finds the page where it was left.
  function enterView() {
    // A search is for what is on the page, and what it opens is something
    // else: its rows would be filtered by a word that was never about them.
    var searched = searching
    if (searched && searchInput) searchInput.text = ""
    var from = searched ? { y: 0, row: -1 } : { y: bodyScroll.contentY, row: navPosition(navOrdered()) }
    navIndex = -1
    navAt = null
    scrollTo(bodyScroll, 0)
    return from
  }
  function leaveView(from) {
    navIndex = from.row
    navAt = null
    returnTimer.y = from.y
    returnTimer.restart()
  }
  Timer {
    id: returnTimer
    property real y: 0
    // The rows coming back have no height until they have been laid out, and
    // there is nowhere to scroll to before that.
    interval: 30
    onTriggered: { root.scrollTo(bodyScroll, y); root.navAt = null; root.navRestore() }
  }

  // The cursor comes along, or the next arrow key would jump the page back to
  // the row it was left on. A page with no rows on screen, all readings, just
  // scrolls.
  function navPage(direction) {
    var before = bodyScroll.contentY
    scrollTo(bodyScroll, before + direction * bodyScroll.height * 0.85)
    if (bodyScroll.contentY === before) { navJump(direction); return }

    var ordered = navOrdered()
    var landed = -1
    for (let i = 0; i < ordered.length; i++) {
      if (ordered[i].y < bodyScroll.contentY
          || ordered[i].y + ordered[i].row.height > bodyScroll.contentY + bodyScroll.height) continue
      landed = i
      if (direction > 0) break
    }
    if (landed < 0) return
    navInSidebar = false
    navLand(ordered, landed)
  }

  // The sidebar is taller than the window on most screens, and a page opened
  // with Alt+Down, a search or the IPC can sit below its edge. The whole item
  // is brought in, so its sub-pages are on screen with it.
  property Item sidebarOpen: null

  function revealInSidebar() {
    if (sidebarOpen)
      scrollIntoView(sidebarScroll, sidebarOpen.mapToItem(sidebarColumn, 0, 0).y, sidebarOpen.height)
  }

  function navActivate() {
    if (navInSidebar) {
      let entry = listPages()[sidebarIndex]
      if (entry) pageId = entry
      // Enter on the sidebar takes the keyboard into the page it just opened,
      // which is the only thing left for it to mean once walking already
      // opened the page.
      navInSidebar = false
      navSync()
      return
    }
    var row = navCurrent()
    if (row && row.held !== true) row.navActivate()
  }

  // Backspace on a changed setting is the (reset) beside its name. A setting
  // this window has not written has nothing to hand back, so the key does
  // nothing rather than something surprising.
  function navReset() {
    if (navInSidebar) return
    var row = navCurrent()
    if (row && row.changed) row.resetRequested()
  }

  // A field that has finished editing hands the keyboard back here; clearing
  // the field's own focus is not enough, since the focus has to land
  // somewhere and this is where the navigation keys live.
  function navTakeFocus() { keySink.forceActiveFocus() }

  // The legend at the foot of the window. Everything the keyboard can do here
  // would be fourteen keys and unreadable, so it says what the keys do *here*:
  // the ones that always apply, plus whatever the cursor is resting on.
  // Rows name their keys the way they read them — "\u2190\u2192" for the pair of
  // arrows — and the foot of the window draws one cap per key. A pair of
  // arrows in a single cap is a cap with two keys printed on it, so a string
  // of nothing but arrows is taken apart into the keys it names. Anything
  // with a name of its own ("Space") is one key however long it is.
  function navCaps(entry) {
    if (entry.keys !== undefined) return entry
    var key = String(entry.key || "")
    if (!/^[\u2190-\u2193]+$/.test(key) || key.length < 2)
      return { keys: [key], label: entry.label }
    return { keys: key.split(""), label: entry.label }
  }

  readonly property var navLegend: {
    var keys = []

    if (searchFocused) {
      keys.push({ keys: ["\u21b5"], label: Ui.Strings.t("window.toSettings") })
      keys.push({ keys: ["esc"], label: Ui.Strings.t("window.clear") })
      return keys
    }

    var row = navBlocker !== null ? navBlocker : navCurrent()
    var own = row && row.navKeys && row.held !== true ? row.navKeys : []
    for (let i = 0; i < own.length; i++) keys.push(navCaps(own[i]))

    // Only offered when there is something to hand back.
    // A list row's ⌫ is not always a reset — a saved network's is Forget — so
    // the row names it, and "Reset" is only the default.
    if (row && row.changed === true)
      keys.push({ keys: ["\u232b"],
                  label: row.navResetLabel !== undefined && String(row.navResetLabel) !== ""
                    ? String(row.navResetLabel) : Ui.Strings.t("window.reset") })

    if (navBlocked) return keys

    keys.push({ keys: ["\u2191", "\u2193"], label: Ui.Strings.t("window.move") })
    if (orderedPages.length > 1) keys.push({ keys: ["alt", "\u2191", "\u2193"], label: Ui.Strings.t("window.changePage") })
    keys.push({ keys: ["/"], label: Ui.Strings.t("window.search") })
    if (filterAvailable) keys.push({ keys: ["f"], label: Ui.Strings.t("window.filter") })
    keys.push({ keys: ["esc"], label: Ui.Strings.t("window.close") })
    return keys
  }

  function navStep(delta) {
    if (navInSidebar) return
    var row = navCurrent()
    if (row && row.held !== true) row.navStep(delta)
  }

  // What Alt walks: every page in sidebar order, an item's own pages included
  // on the way through. The number keys reach only the first ten items, and
  // walking just the open item's pages left everything from Power down —
  // twelve pages — unreachable from the keyboard except by searching for it.
  function listPages() { return orderedPages }

  function navSidebar(delta) {
    var pages = listPages()
    if (pages.length === 0) return
    // From the page on screen, every time, and not from where the last walk
    // ended: a click, a number key or the IPC can change the page in between,
    // and the walk then jumped from wherever it had stopped before.
    navInSidebar = true
    for (let i = 0; i < pages.length; i++)
      if (pages[i] === pageId) { sidebarIndex = i; break }
    sidebarIndex = Math.max(0, Math.min(pages.length - 1, sidebarIndex + delta))
    navSync()
    pageId = pages[sidebarIndex]
  }

  // A row that has taken the keyboard — an open dropdown, a field being typed
  // into — keeps it until it says otherwise. The row reports it rather than
  // the window deducing it, so a list rebuilt mid-edit cannot lose track of
  // who is holding the keys.
  property var navBlocker: null
  readonly property bool navBlocked: navBlocker !== null

  function setNavBlocked(row, blocking) {
    if (blocking) navBlocker = row
    else if (navBlocker === row) navBlocker = null
  }

  // Empty on an Omarchy that keeps no default layout of its own.
  readonly property string layoutDefault: stateDoc.layoutDefault !== undefined ? String(stateDoc.layoutDefault) : ""

  function hyprValue(key, fallback) {
    var value = hypr ? hypr[key] : undefined
    return value === undefined || value === null ? fallback : value
  }

  // The settings one of Omarchy's own switches decides for now, and the
  // sentence that says which.
  readonly property var heldSettings: hyprValue("held", ({}))
  function isHeld(key) { return heldSettings[key] !== undefined }
  function heldNote(key) {
    var by = isHeld(key) ? heldSettings[key] : []
    var gapsKey = String(hyprValue("gaps-key", ""))
    return by.map(function(one) {
      switch (one) {
        case "animations": return Ui.Strings.t("held.animations")
        case "window-glassy": return Ui.Strings.t("held.glassyWindows")
        case "bar-glassy": return Ui.Strings.t("held.glassyBar")
        case "dock-glassy": return Ui.Strings.t("held.glassyDock")
        case "no-gaps": return gapsKey !== "" ? Ui.Strings.t("held.noGapsKey").arg(gapsKey)
          : Ui.Strings.t("held.noGaps")
      }
      return ""
    }).join(" ")
  }

  // A refresh asked for while one is already out used to be dropped. The read
  // in flight had left before the write it would have shown, so the second of
  // two quick presses moved the file and nothing on screen — which reads as a
  // window that ignored you, not one that was busy. One is owed instead, and
  // runs when this one lands. Owed, not queued: any number of presses during
  // a read are answered by a single re-read, since the state is whatever it
  // is by the time it is asked.
  property bool refreshOwed: false

  function refresh() {
    if (stateProc.running) { refreshOwed = true; return }
    refreshOwed = false
    stateProc.began = root.writeCount
    stateProc.command = ["bash", root.helperPath, "state"]
    stateProc.running = true
  }

  // The window's own words change with the language by themselves. The ones
  // that came with the state were written in the language of that read.
  Connections {
    target: Ui.Strings
    function onLanguageChanged() { if (root.shown) root.refresh() }
  }

  // A display that comes or goes takes its workspaces with it. Omarchy decides
  // which are its own on the same event, so this asks once that has settled.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (root.shown && /^monitor(added|removed)/.test(String(event.name))) displaysMoved.restart()
    }
  }

  Timer {
    id: displaysMoved
    interval: 1000
    onTriggered: root.refreshSlices(["workspaces", "monitors"])
  }

  // Every mutation is the same shape: hand the helper a command, then re-read
  // the world once it settles rather than guessing what changed.
  //
  // `input` is for what a command line would show to everyone on the machine.
  // The helper reads it as one line.
  //
  // One is written at a time and the rest wait their turn. False when it was
  // not taken: it named a place in the bar, and the bar is moving.
  function run(args, input) {
    var next = { args: args, input: input !== undefined ? input : null }
    if (barMoving && Writes.usesPlace(args)) return false
    if (Writes.movesPlaces(args)) barMoving = true
    if (writing !== null) { writesWaiting = Writes.join(writing, writesWaiting, next); return true }
    root.lastError = ""
    startWrite(next)
    return true
  }

  // The change being written, the ones after it, and the ones done since the
  // window last read anything back.
  property var writing: null
  property var writesWaiting: []
  property var writesDone: []
  // Goes up as each write starts and again as it ends. A read that finds it
  // moved while it was away has an answer from before.
  property int writeCount: 0
  // From a change that moves widgets until the bar has been read again: every
  // place on screen until then is where something used to be.
  property bool barMoving: false
  function barMovePending() {
    return (writing !== null && Writes.movesPlaces(writing.args))
      || writesWaiting.some(function(one) { return Writes.movesPlaces(one.args) })
  }

  function startWrite(next) {
    root.writing = next
    root.writeCount++
    applyProc.input = next.input !== null ? next.input : ""
    applyProc.stdinEnabled = next.input !== null
    applyProc.command = ["bash", root.helperPath].concat(next.args)
    applyProc.running = true
  }

  // Read back once, when the last of them is in. In between, each answer would
  // be out of date before it was drawn.
  function writeFinished() {
    root.writeCount++
    root.writesDone = root.writesDone.concat([root.writing.args])
    if (root.writesWaiting.length > 0) {
      let next = root.writesWaiting[0]
      root.writesWaiting = root.writesWaiting.slice(1)
      root.startWrite(next)
      return
    }
    var done = root.writesDone
    root.writesDone = []
    root.writing = null

    // What the changes were about, answered now; everything else a beat
    // later. The wait used to come first, so a click that had already landed
    // sat there for 400ms before the window even asked what it did.
    var names = []
    var polled = []
    for (let i = 0; i < done.length; i++) {
      names = names.concat(root.slicesFor(done[i]))
      let page = done[i].slice(0, done[i][0] === "set" ? 2 : 1).join(" ")
      if (polled.indexOf(page) === -1) { polled.push(page); root.pollFor(done[i]) }
    }
    root.refreshSlices(names)
    // Theme and font switches ripple through other processes; re-reading a
    // beat later picks up settled values rather than mid-switch ones — and
    // catches anything the slices above did not name. A command whose slice
    // is the whole story skips it: the full read costs seconds under load.
    if (!done.every(root.slicesSuffice)) settleTimer.restart()
    else root.readOwed()
  }

  // What was asked for while it could not be read, or was read too early.
  // During a write it keeps until the write is in.
  function readOwed() {
    if (root.writing !== null) return
    if (root.refreshOwed) root.refresh()
    if (root.sliceOwed.length > 0) root.refreshSlices([])
  }

  // ---------------- what a change is worth re-reading ----------------------
  //
  // A click used to be answered by re-reading everything: the theme, the
  // plugins, the battery, bluetoothctl — for moving a widget one place up.
  // Which parts a command can have changed is knowable, and it is knowable
  // *here*, from the command itself, rather than at the two hundred and eighty
  // places that call this. A page cannot forget to declare what it changed if
  // it never declares anything.
  //
  // Under-naming is safe by construction: the whole document is read a beat
  // behind every one of these, so a command whose effects are wider than its
  // slices leaves the window a moment late, never wrong. Anything not named
  // here — reset, a menu flow, whatever is added next — waits for that read
  // and is simply as fast as it was before.
  // A live page's own reader, re-run once the write it asked for has actually
  // finished. Pages used to call their poller on the line after `run`, which
  // races the write: `news read` marks a headline in the store while the poll
  // that would notice is already reading it, so the star cleared five seconds
  // later on the next tick instead of at once.
  function pollFor(args) {
    if (!args || args.length === 0) return
    switch (String(args[0])) {
      case "bar": pollWidgetOptions(); return
      case "reset": pollWidgetOptions(); return
      case "overview": pollOverview(); return
      case "news": pollOverview(); return
      case "disk": pollDisk(); return
      case "processes": pollProcesses(); return
      case "packages": pollPackages(); return
      // Switching one on or off changes the document as well, so this is the
      // page's own reading and not a substitute for the slices beside it.
      case "plugin": pollPlugins(); return
      case "apps": pollApps(); return
      case "usage": pollUsage(); return
      case "about": pollAbout(); return
      // The command has returned, so the wait is over either way.
      case "wifi": wifiConnecting = ""; pollWifi(); return
      // A new theme brings a new set of wallpapers with it, so both lists are
      // stale the moment either is set.
      case "theme": readThemes(); readWallpapers(); return
      case "set": if (args.length > 1 && String(args[1]) === "theme") {
          readThemes(); readWallpapers()
        }
        return
      case "bluetooth": pollBluetooth(); return
    }
  }

  function slicesFor(args) {
    if (!args || args.length === 0) return []
    switch (String(args[0])) {
      // An option set or the default bar put back can change what counts as
      // changed. Moving a widget about cannot.
      case "bar": return args[1] === "option" || args[1] === "defaults"
        ? ["bar", "hyprChanged"] : ["bar"]
      case "plugin": return ["plugins", "pluginUpdates", "selfUpdate"]
      case "keys": return ["bindings"]
      case "agents": return ["agents"]
      case "workspaces": return ["workspaces"]
      case "compose": return ["compose"]
      case "devices": return ["devices", "hyprChanged"]
      case "herdr": return ["herdr", "hyprChanged"]
      case "tmux": return ["tmux", "hyprChanged"]
      case "nvim": return ["nvim", "hyprChanged"]
      case "wifi": return ["wifi"]
      case "bluetooth": return ["bluetooth"]
      case "audio": return ["audio"]
      case "power": return ["power"]
      // The three live pages keep their own readings and poll for them, so a
      // command of theirs has nothing in the state document to re-read — bar
      // the night light, which the bar's own indicator shares with them.
      case "overview": return args.length > 2 && String(args[2]) === "nightlight"
        ? ["nightlight"] : []
      case "disk": return []
      case "processes": return []
      case "packages": return []
      case "apps": return []
      case "usage": return []
      case "news": return []
      case "about": return []
      case "set": return slicesForKey(args.length > 1 ? args[1] : "")
    }
    return []
  }

  // The commands whose slices name everything they can change. Only what has
  // been checked: a workspace rule touches the store and Hyprland's window
  // rules, and nothing else this window shows.
  function slicesSuffice(args) {
    if (!args || args.length === 0) return false
    var command = String(args[0])
    if (command === "workspaces") return true
    // Ending a process or trimming a drive changes nothing this window holds:
    // the page that asked for it polls, and it is the only thing that has to
    // hear back. Re-reading the whole document for a mount would be seconds
    // spent to learn nothing.
    return command === "overview" || command === "disk" || command === "processes"
      || command === "packages" || command === "apps" || command === "usage" || command === "news"
      || command === "about"
      // Opening an editor changes nothing until the editor is closed, nor a
      // terminal until its password is given.
      || command === "hosts" || command === "hostname"
      // Starting the migration only detaches it; the Overview poll is what
      // hears how it went.
      || command === "migrate"
      // Brightness is the screen in front of you and nothing this window holds.
      || command === "display"
  }

  // `set` is the one command that is many: what it touches is named by its
  // key. Every setting also carries whether it now differs from what it was,
  // which is why the changed list comes along with all of them.
  function slicesForKey(key) {
    var name = String(key || "")
    if (name.indexOf("bar-") === 0) return ["bar", "hyprChanged"]
    if (name.indexOf("idle-") === 0) return ["idle", "hyprChanged"]
    if (name.indexOf("monitor") === 0) return ["monitors", "hyprChanged"]
    if (name.indexOf("herdr:") === 0) return ["herdr", "hyprChanged"]
    if (name.indexOf("tmux:") === 0) return ["tmux", "hyprChanged"]
    if (name.indexOf("nvim:") === 0) return ["nvim", "hyprChanged"]
    if (name === "font") return ["font", "hyprChanged"]
    if (name === "text-scale") return ["textScale", "hyprChanged"]
    if (name === "workspace-layout") return ["layoutDefault", "workspaces", "hyprChanged"]
    if (name === "layout") return ["hypr", "layoutDefault", "hyprChanged"]
    if (name === "nightlight") return ["nightlight"]
    if (name === "open-as") return ["openAs", "hyprChanged"]
    // A theme moves more than it is asked to — colours, fonts, the bar — so
    // it is left to the whole read rather than guessed at in parts.
    if (name === "theme") return []
    return ["hypr", "hyprChanged"]
  }

  function refreshSlices(names) {
    var asked = root.sliceOwed.concat(names || [])
    asked = asked.filter(function(name, i) { return asked.indexOf(name) === i })
    root.sliceOwed = asked
    if (asked.length === 0 || sliceProc.running) return
    root.sliceOwed = []
    sliceProc.names = asked
    sliceProc.began = root.writeCount
    sliceProc.command = ["bash", root.helperPath, "state"].concat(asked)
    sliceProc.running = true
  }

  property var sliceOwed: []

  Process {
    id: sliceProc
    property var names: []
    property int began: 0
    stdout: StdioCollector {
      waitForEnd: true
      // The keys that came back replace the ones on the window; everything
      // else stays as it was. A fresh object, because assigning the same one
      // back tells no binding anything.
      onStreamFinished: {
        if (sliceProc.began !== root.writeCount) {
          root.sliceOwed = root.sliceOwed.concat(sliceProc.names)
          return
        }
        try {
          let part = JSON.parse(text)
          if (!part || typeof part !== "object") return
          let next = {}
          for (let k in root.stateDoc) next[k] = root.stateDoc[k]
          for (let j in part) next[j] = part[j]
          root.stateDoc = next
          if (part.openAs !== undefined)
            root.openAs = String(part.openAs)
          root.loaded = true
          if (part.bar !== undefined) root.barMoving = root.barMovePending()
          // Wi-Fi and Bluetooth are not in the document any more, so nothing
          // here can be newer than what their pages are already polling.
        } catch (e) {
          // The whole document is already on its way; it will say the same.
        }
      }
    }
    onRunningChanged: if (!running) root.readOwed()
  }

  function set(key, value) { run(["set", key, String(value)]) }
  function setHypr(key, value) { set(key, value) }

  Process {
    id: stateProc
    property int began: 0
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (stateProc.began !== root.writeCount) { root.refreshOwed = true; return }
        try {
          let next = JSON.parse(text)
          if (next && typeof next === "object") {
            root.stateDoc = next
            if (next.openAs !== undefined)
              root.openAs = String(next.openAs)
            root.loaded = true
            root.barMoving = root.barMovePending()
          }
        } catch (e) {
          // A partial read leaves the last good state on screen.
        }
      }
    }
    onRunningChanged: if (!running) root.readOwed()
  }

  Process {
    id: applyProc
    property string input: ""
    onStarted: {
      if (!stdinEnabled) return
      write(input + "\n")
      input = ""
      stdinEnabled = false
    }
    stderr: StdioCollector {
      waitForEnd: true
      // One that went well does not take back what one before it had to say.
      onStreamFinished: if (text.trim() !== "") root.lastError = text.trim()
    }
    // A font that could not be set is not the one to go on showing as chosen.
    onExited: function(exitCode) {
      var args = root.writing.args
      if (exitCode !== 0 && args[0] === "set" && args[1] === "font" && root.fontPending === args[2])
        root.fontPending = ""
    }
    onRunningChanged: if (!running) root.writeFinished()
  }

  Timer {
    id: settleTimer
    interval: 400
    onTriggered: root.refresh()
  }

  // ---------------- sections ----------------------------------------------
  // A section is either a page of its own or a parent holding pages; the
  // sidebar renders parents as headings and only pages are selectable.
  property string pageId: "overview"
  // A new page brings new rows, so the cursor starts at its top rather than
  // wherever it happened to be on the page before.
  onPageIdChanged: {
    navIndex = -1
    navAt = null
    navRows = []
    pageAsked = false
    bodyLoader.setSource(sectionSource(pageId), { app: root })
    askedTimer.restart()
  }

  // A page may say something truer about itself than its file path — what the
  // adapter is connected to, say. When it does, that is what the header shows.
  // A page that is a list of things can be open on one of them, and then the
  // page's own name is no longer where the reader is. The title is the page's
  // to override for exactly that case, with the way back beside it: back
  // belongs next to the name of the thing you are backing out of, not at the
  // top of the body under it.
  readonly property Ui.SectionBody openSection: bodyLoader.item as Ui.SectionBody
  readonly property string pageHeaderTitle: openSection && openSection.headerTitle !== ""
    ? openSection.headerTitle : pageFor(pageId).title
  readonly property bool pageHeaderBack: openSection !== null && openSection.headerBack
  function pageHeaderBackTriggered() { if (openSection) openSection.headerBackTriggered() }
  readonly property string pageHeaderNote: openSection ? openSection.headerNote : ""

  // Two levels, and the second one only when it has something to say.
  //
  // The rail is ten destinations, always on screen, each on a number key. Five
  // of them *are* a page — Overview, Network, Bluetooth, Sound, Displays — and
  // for those the list beside the rail is not there at all: a column holding
  // one row is a column asking to be clicked through for nothing. The other
  // five open a list of pages, and Apps splits its list under two headings.
  //
  // This replaced a single flat rail of twenty-six rows. Flat put every page
  // one click away and made none of them findable: the eye has no landmarks in
  // a list that long, so it read top-to-bottom every time. Ten icons are
  // *remembered* — the shape of the grid becomes the map — and the pages under
  // them are a short list you scan rather than a long one you search.
  // One sidebar, grouped under quiet headers, rather than a rail of ten icons
  // beside a list of that rail's pages.
  //
  // The rail made every page two keystrokes away and made none of them
  // visible: you had to know which of ten icons held Neovim before you could
  // see that it existed. Here every destination is on screen at once, in
  // clusters, and an item holding more than one page reveals them indented
  // beneath it while it is open — so the second column exists only where there
  // is something to put in it, and only for as long as you are there.
  //
  // Connectivity leads, because that is what people open this window for
  // mid-task; then the desktop they look at, the machine underneath, and the
  // software on top.
  readonly property var navBlocks: [
    { title: "", items: [
      { id: "overview", label: Ui.Strings.t("window.overview"), icon: "\uf0e4", pages: ["overview"] },
      { id: "net", label: Ui.Strings.t("window.network"), icon: "\uf1eb", pages: ["network"] },
      { id: "bt", label: Ui.Strings.t("page.bluetooth"), icon: "\uf293", pages: ["bluetooth"] }
    ] },
    { title: Ui.Strings.t("window.experience"), items: [
      { id: "look", label: Ui.Strings.t("window.appearance"), icon: "\uf1fc", pages: ["theme", "font", "wallpaper", "branding"] },
      { id: "fx", label: Ui.Strings.t("window.effects"), icon: "\uf0d0", pages: ["effects"] },
      { id: "bar", label: Ui.Strings.t("window.bar"), icon: "\uf0c9", pages: ["bar"] },
      { id: "wm", label: Ui.Strings.t("window.windows"), icon: "\uf2d0", pages: ["windows", "layout", "groups"] },
      { id: "ws", label: Ui.Strings.t("window.workspaces"), icon: "\uf00a", pages: ["workspaces"] },
      { id: "kb", label: Ui.Strings.t("window.keyboard"), icon: "\uf11c", pages: ["keyboard", "bindings", "compose"] },
      { id: "ptr", label: Ui.Strings.t("window.mouseTouchpad"), icon: "\uf245", pages: ["pointer"] },
      { id: "sound", label: Ui.Strings.t("window.sound"), icon: "\uf028", pages: ["audio"] },
      { id: "displays", label: Ui.Strings.t("window.displays"), icon: "\uf108", pages: ["displays"] }
    ] },
    { title: Ui.Strings.t("window.system"), items: [
      // A bolt: the page is the battery and the profile the machine runs at,
      // which a desktop has too. A power symbol read as shutting the machine
      // down, and a battery promised a page a desktop does not get.
      { id: "pwr", label: Ui.Strings.t("window.power"), icon: "\uf0e7", pages: ["power"] },
      { id: "idle", label: Ui.Strings.t("window.idleLock"), icon: "\uf023", pages: ["idle"] },
      { id: "security", label: Ui.Strings.t("window.security"), icon: "\uf132", pages: ["security"] },
      { id: "disk", label: Ui.Strings.t("window.storage"), icon: "\uf0a0", pages: ["disk"] },
      { id: "proc", label: Ui.Strings.t("window.processes"), icon: "\uf080", pages: ["processes"] },
      { id: "time", label: Ui.Strings.t("window.dateTime"), icon: "\uf017", pages: ["datetime"] },
      { id: "about", label: Ui.Strings.t("window.about"), icon: "\uf05a", pages: ["about"] }
    ] },
    { title: Ui.Strings.t("window.appsPackages"), items: [
      { id: "defaults", label: Ui.Strings.t("window.defaultApps"), icon: "\uf008", pages: ["apps.defaults"] },
      { id: "apps", label: Ui.Strings.t("window.apps"), icon: "\uf009", pages: ["apps.list"] },
      { id: "pkg", label: Ui.Strings.t("window.packages"), icon: "\uf187", pages: ["packages"] },
      { id: "plugins", label: Ui.Strings.t("window.plugins"), icon: "\uf1e6", pages: ["plugins"] },
      { id: "usage", label: Ui.Strings.t("window.usage"), icon: "\uf201", pages: ["usage"] },
      { id: "cfg", label: Ui.Strings.t("window.configs"), icon: "\uf121", pages: ["apps.herdr", "apps.tmux", "apps.nvim"] }
    ] },
    // Last and apart: everything above configures the desktop, and this is
    // the one block about the window itself.
    { title: "OmaControl", items: [
      { id: "omacontrol", label: Ui.Strings.t("window.settings"), icon: "\uf013", pages: ["omacontrol"] }
    ] }
  ]

  // Flat, for everything that walks items rather than blocks: the number keys,
  // and finding which item holds the open page.
  readonly property var navItems: {
    var out = []
    for (let b = 0; b < navBlocks.length; b++)
      for (let i = 0; i < navBlocks[b].items.length; i++) out.push(navBlocks[b].items[i])
    return out
  }

  function itemPages(item) {
    var out = []
    for (let i = 0; i < item.pages.length; i++)
      if (pageShows(item.pages[i])) out.push(item.pages[i])
    return out
  }

  function itemOf(id) {
    for (let i = 0; i < navItems.length; i++)
      if (navItems[i].pages.indexOf(id) !== -1) return navItems[i]
    return navItems[0]
  }


  // Every page's title, in the order the rail walks them. Most of the window
  // wants the pages and not the nesting, and walking two levels everywhere it
  // asked is how the tree version grew its bugs.
  readonly property var pageTitles: ({
    "overview": Ui.Strings.t("page.overview"),
    "network": Ui.Strings.t("page.network"),
    "bluetooth": Ui.Strings.t("page.bluetooth"),
    "audio": Ui.Strings.t("page.audio"),
    "displays": Ui.Strings.t("page.displays"),
    "bar": Ui.Strings.t("page.bar"),
    "effects": Ui.Strings.t("page.effects"),
    // "General", not "Windows": the rail is already called Windows, and a page
    // that repeats its rail's name tells the reader nothing — the crumb read
    // "WINDOWS / Windows". General is what it is: the settings that are about
    // windows in general rather than about the layout, the workspaces or the
    // groups beside it.
    "windows": Ui.Strings.t("page.windows"),
    "layout": Ui.Strings.t("page.layout"),
    "workspaces": Ui.Strings.t("page.workspaces"),
    "groups": Ui.Strings.t("page.groups"),
    "keyboard": Ui.Strings.t("page.keyboard"),
    "bindings": Ui.Strings.t("page.bindings"),
    "compose": Ui.Strings.t("page.compose"),
    "pointer": Ui.Strings.t("page.pointer"),
    "power": Ui.Strings.t("page.power"),
    "idle": Ui.Strings.t("page.idle"),
    "security": Ui.Strings.t("page.security"),
    "disk": Ui.Strings.t("page.disk"),
    "processes": Ui.Strings.t("page.processes"),
    "datetime": Ui.Strings.t("page.datetime"),
    "about": Ui.Strings.t("page.about"),
    "apps.list": Ui.Strings.t("page.appslist"),
    "apps.defaults": Ui.Strings.t("page.appsdefaults"),
    "packages": Ui.Strings.t("page.packages"),
    "plugins": Ui.Strings.t("page.plugins"),
    "usage": Ui.Strings.t("page.usage"),
    "apps.herdr": "Herdr",
    "apps.tmux": "Tmux",
    "apps.nvim": "Neovim",
    "theme": Ui.Strings.t("page.theme"),
    "font": Ui.Strings.t("page.font"),
    "wallpaper": Ui.Strings.t("page.wallpaper"),
    "branding": Ui.Strings.t("page.branding"),
    "omacontrol": Ui.Strings.t("page.omacontrol")
  })

  // Which item is open. Driven by the page rather than held on its own: an
  // item that could disagree with the page on screen is one that will.
  readonly property var openItem: itemOf(pageId)
  // The pages under it, shown indented while it is open — and only when there
  // is more than one, since an item that is a page needs no list of itself.
  readonly property var openItemPages: openItem.pages.length > 1 ? itemPages(openItem) : []

  // Every page in sidebar order, which is what the arrows walk.
  readonly property var orderedPages: {
    var out = []
    for (let i = 0; i < navItems.length; i++) {
      let pages = itemPages(navItems[i])
      for (let p = 0; p < pages.length; p++) out.push(pages[p])
    }
    return out
  }

  // What the sidebar draws: the blocks, emptied of items whose pages the
  // search or a missing application has taken away, and blocks emptied of the
  // items that went with them.
  readonly property var sidebarBlocks: {
    var out = []
    for (let b = 0; b < navBlocks.length; b++) {
      let items = []
      for (let i = 0; i < navBlocks[b].items.length; i++) {
        let item = navBlocks[b].items[i]
        let pages = itemPages(item)
        if (pages.length === 0) continue
        let hits = 0
        for (let p = 0; p < pages.length; p++) hits += pageMatchCount(pages[p])
        items.push({ id: item.id, label: item.label, icon: item.icon,
                     pages: pages, matches: hits })
      }
      if (items.length > 0) out.push({ title: navBlocks[b].title, items: items })
    }
    return out
  }

  // Picking an item opens its first page that has anything to show, so a
  // search narrowing an item to one page still lands on that page.
  function pickItem(id) {
    for (let i = 0; i < navItems.length; i++) {
      if (navItems[i].id !== id) continue
      let pages = itemPages(navItems[i])
      if (pages.length > 0) { pageId = pages[0]; return }
      // Nothing in it matches the search; open it anyway rather than
      // swallowing the keypress.
      if (navItems[i].pages.length > 0) pageId = navItems[i].pages[0]
      return
    }
  }

  function pageFor(id) {
    // The crumb is the item's label, and only where the item is a grouping
    // rather than a page: "Overview / Overview" says nothing twice.
    var item = itemOf(id)
    return {
      title: pageTitles[id] !== undefined ? pageTitles[id] : "",
      crumb: item.pages.length > 1 ? item.label : "",
      cluster: item.label
    }
  }

  // Pages live one to a file under sections/; the window only has to know
  // which file answers to which id.
  function sectionSource(id) {
    switch (id) {
    case "overview": return "sections/OverviewSection.qml"
    case "theme": return "sections/ThemeSection.qml"
    case "font": return "sections/FontSection.qml"
    case "wallpaper": return "sections/WallpaperSection.qml"
    case "branding": return "sections/BrandingSection.qml"
    case "packages": return "sections/PackagesSection.qml"
    case "usage": return "sections/UsageSection.qml"
    case "about": return "sections/AboutSection.qml"
    case "disk": return "sections/DiskSection.qml"
    case "processes": return "sections/ProcessesSection.qml"
    case "security": return "sections/SecuritySection.qml"
    case "bar": return "sections/BarSection.qml"
    case "workspaces": return "sections/WorkspacesSection.qml"
    case "windows": return "sections/WindowsSection.qml"
    case "keyboard": return "sections/KeyboardSection.qml"
    case "bindings": return "sections/BindingsSection.qml"
    case "pointer": return "sections/PointerSection.qml"
    case "displays": return "sections/DisplaysSection.qml"
    case "idle": return "sections/IdleSection.qml"
    case "plugins": return "sections/PluginsSection.qml"
    case "compose": return "sections/ComposeSection.qml"
    case "datetime": return "sections/DateTimeSection.qml"
    case "network": return "sections/NetworkSection.qml"
    case "bluetooth": return "sections/BluetoothSection.qml"
    case "layout": return "sections/LayoutSection.qml"
    case "effects": return "sections/EffectsSection.qml"
    case "groups": return "sections/GroupsSection.qml"
    case "power": return "sections/PowerSection.qml"
    case "audio": return "sections/AudioSection.qml"
    case "apps.list": return "sections/AppsSection.qml"
    case "apps.defaults": return "sections/DefaultsSection.qml"
    case "apps.tmux": return "sections/TmuxSection.qml"
    case "apps.nvim": return "sections/NvimSection.qml"
    case "omacontrol": return "sections/OmaControlSection.qml"
    // Named rather than left to the default: the search index reads these
    // cases to learn which file holds which page, and a page reachable only
    // through the default is a page it cannot see.
    case "apps.herdr": return "sections/HerdrSection.qml"
    default: return "sections/HerdrSection.qml"
    }
  }

  // Two hosts, one card: a layer-shell popup over the current desktop by
  // default, or a regular toplevel window when the user opts into one. The
  // card is declared once below and reparented into whichever host is active,
  // so switching modes keeps the current page and every internal reference.
  //
  // The popup is the default because a toplevel is the tiler's to place. On
  // the overlay layer the settings open above the current windows on any
  // machine, the same way the Omarchy menu and the bar panels do it.
  PanelWindow {
    id: window
    visible: root.opened && !root.openAsWindow
    // A layer surface goes to whichever screen it is given, and given none it
    // goes to the first one — so on two monitors the settings could open on
    // the one you are not looking at. Chosen when it opens rather than bound:
    // a window that hops to another screen while you are reading it is worse
    // than one that stays where it was opened.
    screen: root.openedOn !== null ? root.openedOn : null
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omacontrol"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore
    // The compositor closes a layer whose display goes away. Left unsaid, the
    // window still counts as open and the next click on the gear only hides it.
    onClosed: if (root.opened && !root.openAsWindow) root.hide()

    // Dimming what is behind says the settings are in front of it, and gives
    // the click-outside-to-close target somewhere to live.
    Rectangle {
      anchors.fill: parent
      color: Qt.rgba(0, 0, 0, 0.45)
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.hide()
    }
  }

  FloatingWindow {
    id: floatingWindow
    visible: root.opened && root.openAsWindow
    title: "OmaControl"
    color: root.background
    implicitWidth: Math.round(Style.space(1200))
    implicitHeight: Math.round(Style.space(820))
    minimumSize: Qt.size(Math.round(Style.space(760)), Math.round(Style.space(520)))
    // Guard on openAsWindow so hiding this host when switching back to popup
    // never dismisses the whole settings window.
    onClosed: if (root.opened && root.openAsWindow) root.hide()
  }

  Rectangle {
      id: card
      parent: root.cardHost
      anchors.centerIn: parent
      // One size, wherever it opens. It used to be nine tenths of the screen,
      // which reads right on a laptop panel and falls apart on anything
      // larger: a settings row is a name on the left and a value on the right,
      // and at 2300 points wide those two are half a metre apart with nothing
      // in between. So the window is the size a page of settings wants to be
      // read at, and only a screen smaller than that shrinks it.
      //
      // In logical points, not pixels, so a HiDPI screen gets the same window
      // at twice the density rather than half the size.
      // A width the settings are read at, and the height of the screen it is
      // on. Nine tenths either way: a settings row is a name and a value, and
      // at 2300 points wide those two are half a metre apart — but a page of
      // them is a list, and a list wants the room.
      //
      // In window mode the compositor owns the geometry, border and rounding,
      // so the card fills the toplevel edge to edge.
      readonly property real preferredWidth: Style.space(1200)
      width: root.openAsWindow
        ? floatingWindow.width
        : Math.round(Math.min(preferredWidth, window.width * 0.9))
      height: root.openAsWindow
        ? floatingWindow.height
        : Math.round(window.height * 0.9)
      color: root.background
      radius: root.openAsWindow ? 0 : Style.cornerRadius
      border.width: root.openAsWindow ? 0 : 1
      border.color: root.hairline

      // The card is not the scrim: a click that lands on it stays on it.
      MouseArea { anchors.fill: parent }

    // Asked, because this is the one thing here that cannot be undone by
    // clicking again.
    ConfirmDialog {
      id: resetAllDialog
      anchors.fill: parent
      z: 100
      message: root.changedSettings.length === 1
        ? Ui.Strings.t("window.resetOne")
        : Ui.Strings.t("window.resetAllQuestion").arg(root.changedSettings.length)
      confirmText: Ui.Strings.t("window.resetAll")
      cancelText: Ui.Strings.t("common.cancel")
      background: root.background
      foreground: root.foreground
      fontFamily: root.fontFamily
      onConfirmed: {
        opened = false
        root.run(["reset", "--all"])
      }
      onCanceled: opened = false
    }

    ConfirmDialog {
      id: askDialog
      anchors.fill: parent
      z: 100
      cancelText: Ui.Strings.t("common.cancel")
      background: root.background
      foreground: root.foreground
      fontFamily: root.fontFamily
      onConfirmed: {
        opened = false
        var action = root.pendingConfirm
        root.pendingConfirm = null
        if (action) action()
      }
      onCanceled: { opened = false; root.pendingConfirm = null }
    }

    FocusScope {
      id: keyScope
      anchors.fill: parent
      focus: true

      // Focus given back to the scope itself lands on whichever child held it
      // last — the very field being left — so it is given to a sink that
      // wants nothing, and the navigation keys are handled above it.
      Item { id: keySink; focus: true }

      // The vocabulary every Omarchy panel uses, plus Alt for the sidebar and
      // Home/End for the ends of a long page. Keys.BeforeItem is what lets
      // Up/Down drive the cursor rather than being eaten by the Flickable —
      // except when a row has taken the keyboard for itself.
      Keys.priority: Keys.BeforeItem
      Keys.onPressed: function(event) {
        var alt = (event.modifiers & Qt.AltModifier) !== 0
        var ctrl = (event.modifiers & Qt.ControlModifier) !== 0

        // A row holding the keyboard gets every key, Escape included: closing
        // an open dropdown is what Escape means while one is open.
        // The dialog has no keys of its own, so it borrows the window's while
        // it is up, and nothing else gets a look in.
        if (askDialog.opened) {
          if (event.key === Qt.Key_Escape) { askDialog.canceled(); event.accepted = true }
          else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right
                   || event.text === "h" || event.text === "l"
                   || event.key === Qt.Key_Tab) {
            askDialog.selectedIndex = askDialog.selectedIndex === 1 ? 0 : 1
            event.accepted = true
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                     || event.key === Qt.Key_Space) {
            if (askDialog.selectedIndex === 1) askDialog.confirmed()
            else askDialog.canceled()
            event.accepted = true
          }
          return
        }

        if (resetAllDialog.opened) {
          if (event.key === Qt.Key_Escape) { resetAllDialog.opened = false; event.accepted = true }
          else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right
                   || event.text === "h" || event.text === "l"
                   || event.key === Qt.Key_Tab) {
            resetAllDialog.selectedIndex = resetAllDialog.selectedIndex === 1 ? 0 : 1
            event.accepted = true
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                     || event.key === Qt.Key_Space) {
            if (resetAllDialog.selectedIndex === 1) resetAllDialog.confirmed()
            else resetAllDialog.opened = false
            event.accepted = true
          }
          return
        }

        if (root.navBlocked || root.searchFocused) return

        // Undoing everything is a big enough thing to want a key of its own,
        // and a modifier keeps it clear of the Backspace that resets one.
        if (event.key === Qt.Key_Backspace && ctrl) {
          if (root.changedSettings.length > 0) resetAllDialog.opened = true
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Escape) { root.close(); event.accepted = true; return }


        // The two things every search box answers to.
        if (event.text === "/" || (ctrl && event.key === Qt.Key_F)) {
          if (root.searchInput) {
            root.searchInput.forceActiveFocus()
            root.searchInput.selectAll()
          }
          event.accepted = true
          return
        }

        // The list on this page, as opposed to the settings of every page.
        if (event.text === "f" && !ctrl && !alt && root.filterAvailable) {
          // Accepted first: the field takes the focus, and an event still open
          // when that happens is delivered to it, so the key would be typed.
          event.accepted = true
          root.focusFilter()
          return
        }

        if (event.key === Qt.Key_Down || event.text === "j") {
          alt ? root.navSidebar(1) : root.navMove(1)
          event.accepted = true; return
        }
        if (event.key === Qt.Key_Up || event.text === "k") {
          alt ? root.navSidebar(-1) : root.navMove(-1)
          event.accepted = true; return
        }
        if (event.key === Qt.Key_Right || event.text === "l") {
          root.navStep(1); event.accepted = true; return
        }
        if (event.key === Qt.Key_Left || event.text === "h") {
          root.navStep(-1); event.accepted = true; return
        }
        if (event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          root.navActivate(); event.accepted = true; return
        }
        if (event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete) {
          root.navReset(); event.accepted = true; return
        }
        if (event.key === Qt.Key_Home) { root.navJump(-1); event.accepted = true; return }
        if (event.key === Qt.Key_End) { root.navJump(1); event.accepted = true; return }
        if (event.key === Qt.Key_PageUp) { root.navPage(-1); event.accepted = true; return }
        if (event.key === Qt.Key_PageDown) { root.navPage(1); event.accepted = true; return }
        // Tab moves between the two lists rather than through every control,
        // which is what the sidebar and a page of settings actually are.
        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
          if (root.navInSidebar) { root.navInSidebar = false; root.navSync() }
          else root.navSidebar(0)
          event.accepted = true; return
        }
      }

      ColumnLayout {
        anchors.fill: parent
        spacing: 0

      // ---------------- window header --------------------------------------
      // Above both columns, because what it holds belongs to the window and
      // not to either of them: what this window is, what it has changed, and
      // the two keys that are true on every page. The name used to sit at the
      // top of the sidebar, where it was read as a heading for the menu under
      // it rather than as the name of the window.
      Rectangle {
        Layout.fillWidth: true
        implicitHeight: Style.spacing.controlHeight + Style.space(8)
        color: root.chrome

        Row {
          anchors.left: parent.left
          anchors.leftMargin: Style.spacing.panelPadding
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(8)

          Ui.GearIcon {
            anchors.verticalCenter: parent.verticalCenter
            size: Style.space(24)
            color: root.foreground
          }

          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            text: "OmaControl"
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
            font.bold: true
          }

          // A number in the name's own weight would be read as part of it.
          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            visible: root.selfVersion !== ""
            text: root.selfVersion
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }

        Row {
          anchors.right: parent.right
          anchors.rightMargin: Style.spacing.panelPadding
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(8)

          // Beside the count rather than at the foot of the sidebar: being
          // behind is a fact about the window, like what it has changed, and
          // the foot of a long menu is the last place anyone reads.
          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            visible: !root.busy && root.loaded && root.selfBehind > 0
            text: "\uf0e7  " + Ui.Strings.tn("window.updateAvailable", root.selfBehind).arg(root.selfBehind)
            color: root.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
            font.underline: updateMouse.containsMouse
            rightPadding: Style.space(8)

            MouseArea {
              id: updateMouse
              anchors.fill: parent
              anchors.margins: -Style.space(4)
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: if (root.selfId !== "") root.run(["plugin", "update", root.selfId])
            }
          }

          // What has changed is a fact about the window, not about the page
          // on screen — the live pages change nothing this window tracks, and
          // a count beside their name read as though it were about them. So
          // the count and what undoes it sit here, together, once.
          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            visible: root.changedLabel !== ""
            text: root.changedLabel
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Ui.Chip {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.changedSettings.length > 0
            text: Ui.Strings.t("window.undoAll")
            onClicked: resetAllDialog.opened = true
          }

          Ui.KeyCap {
            anchors.verticalCenter: parent.verticalCenter
            key: "esc"
          }
        }
      }

      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: Style.spacing.hairline
        color: root.hairline
      }

      RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 0

        // ---------------- sidebar ------------------------------------------
        // One column, not two. Every destination is on screen at once, in
        // clusters under quiet headers, and the pages of the open item appear
        // indented beneath it — so a second column exists only where there is
        // something to put in it, and only while you are there.
        Rectangle {
          Layout.fillHeight: true
          Layout.preferredWidth: Style.space(262)
          color: root.surface

          ColumnLayout {
            anchors.fill: parent
            anchors.topMargin: Style.space(12)
            anchors.leftMargin: Style.space(10)
            anchors.rightMargin: Style.space(10)
            anchors.bottomMargin: Style.space(14)
            spacing: Style.space(10)

            // At the top of the column it filters. It lived in the window
            // header on the argument that a search crosses every rail — but
            // the rail is gone, and what a search now narrows is this one
            // sidebar, item by item, in front of you.
            Item {
              Layout.fillWidth: true
              Layout.preferredHeight: searchField.implicitHeight

              Text {
                id: searchGlyph
                textFormat: Text.PlainText
                anchors.left: parent.left
                anchors.leftMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf002"
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.iconSmall
                z: 1
              }

              // Built only while the window is shown. A live text field reads
              // the clipboard whenever another application changes it, with no
              // size limit and no deadline, so a hidden window that kept one
              // would let any application stall the whole shell without a
              // paste. The query outlives the field, so reopening still shows
              // the last search.
              Loader {
                id: searchField
                anchors.fill: parent
                active: root.shown
                sourceComponent: searchFieldComponent
              }

              Component {
                id: searchFieldComponent

                TextField {
                  Component.onCompleted: text = root.searchQuery
                  // The kit's own knob, not an override of the `leftPadding` it
                  // derives from it — that binding also carries the border
                  // inset, and replacing it means re-deriving something the kit
                  // already gets right.
                  horizontalPadding: Style.space(26)
                  placeholderText: Ui.Strings.t("window.searchSettings")
                  foreground: root.foreground
                  accent: root.accent
                  font.family: root.fontFamily
                  onTextChanged: root.searchQuery = text
                  // Escape gives the keyboard back to the page rather than
                  // closing the window out from under a search.
                  Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Escape) {
                      if (text !== "") text = ""
                      root.navTakeFocus()
                      event.accepted = true
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                               || event.key === Qt.Key_Down) {
                      root.navTakeFocus()
                      root.navMove(1)
                      event.accepted = true
                    }
                  }
                }
              }
            }

            Flickable {
              id: sidebarScroll
              Layout.fillWidth: true
              Layout.fillHeight: true
              clip: true
              contentWidth: width
              contentHeight: sidebarColumn.implicitHeight
              boundsBehavior: Flickable.StopAtBounds
              // An item's sub-pages arrive a moment after it opens, and the
              // window has no height until it is shown.
              onContentHeightChanged: Qt.callLater(root.revealInSidebar)
              onHeightChanged: Qt.callLater(root.revealInSidebar)

              Ui.WheelScroll { flickable: sidebarScroll }

              Column {
                id: sidebarColumn
                width: parent.width
                spacing: Style.space(11)

                Repeater {
                  model: root.sidebarBlocks

                  delegate: Column {
                    id: block
                    required property var modelData
                    required property int index
                    width: sidebarColumn.width
                    spacing: Style.space(2)

                    Text {
                      textFormat: Text.PlainText
                      visible: block.modelData.title !== ""
                      leftPadding: Style.space(11)
                      bottomPadding: Style.space(2)
                      text: block.modelData.title
                      color: root.muted
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      font.capitalization: Font.AllUppercase
                      font.letterSpacing: Style.space(1)
                    }

                    Repeater {
                      model: block.modelData.items

                      delegate: Column {
                        id: entry
                        required property var modelData
                        readonly property bool current: modelData.id === root.openItem.id
                        onCurrentChanged: entry.markOpen()
                        Component.onCompleted: entry.markOpen()
                        function markOpen() {
                          if (!entry.current) return
                          root.sidebarOpen = entry
                          Qt.callLater(root.revealInSidebar)
                        }
                        width: block.width
                        spacing: Style.space(1)

                        Rectangle {
                          width: parent.width
                          implicitHeight: Style.spacing.controlHeight + Style.space(4)
                          radius: Style.cornerRadius
                          color: entry.current ? root.accent
                            : (itemMouse.containsMouse ? Ui.Palette.hover : "transparent")

                          MouseArea {
                            id: itemMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.pickItem(entry.modelData.id)
                          }

                          // A fixed column for the glyph, with the glyph
                          // centred in it by its ink. See ui/GlyphIcon.qml:
                          // these glyphs share neither an advance nor an ink
                          // width, so a label anchored to the glyph's own
                          // right edge starts at a different x on every row.
                          Ui.GlyphIcon {
                            id: itemIcon
                            anchors.left: parent.left
                            anchors.leftMargin: Style.space(11)
                            anchors.verticalCenter: parent.verticalCenter
                            glyph: entry.modelData.icon
                            size: Style.font.body
                            // On the accent fill the glyph is struck from
                            // accentText, never from white: a light accent would
                            // swallow it.
                            color: entry.current ? Ui.Palette.accentText : root.muted
                          }

                          Text {
                            textFormat: Text.PlainText
                            anchors.left: itemIcon.right
                            anchors.leftMargin: Style.space(11)
                            anchors.right: itemCount.left
                            anchors.rightMargin: Style.space(8)
                            anchors.verticalCenter: parent.verticalCenter
                            text: entry.modelData.label
                            elide: Text.ElideRight
                            color: entry.current ? Ui.Palette.accentText : root.foreground
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.subtitle
                            font.bold: true
                          }

                          // How many settings under this item the search
                          // found. Only while searching: a count beside every
                          // item at rest is a number nobody asked for.
                          Text {
                            id: itemCount
                            textFormat: Text.PlainText
                            anchors.right: parent.right
                            anchors.rightMargin: Style.space(11)
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.searching && entry.modelData.matches > 0
                            text: entry.modelData.matches
                            color: entry.current ? Ui.Palette.accentText : root.accent
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption
                            font.bold: true
                          }
                        }

                        // The pages under the open item, and only when it
                        // holds more than one: an item that is a page needs no
                        // list of itself.
                        Repeater {
                          model: entry.current && entry.modelData.pages.length > 1
                            ? entry.modelData.pages : []

                          delegate: Rectangle {
                            id: subPage
                            required property var modelData
                            readonly property bool current: modelData === root.pageId
                            width: entry.width
                            implicitHeight: Style.spacing.controlHeight
                            radius: Style.cornerRadius
                            color: pageMouse.containsMouse ? Ui.Palette.hover : "transparent"

                            MouseArea {
                              id: pageMouse
                              anchors.fill: parent
                              hoverEnabled: true
                              cursorShape: Qt.PointingHandCursor
                              onClicked: root.pageId = subPage.modelData
                            }

                            // A tick rather than a fill: the item above is
                            // already filled, and two filled things one under
                            // the other read as two selections.
                            Rectangle {
                              anchors.left: parent.left
                              anchors.leftMargin: Style.space(18)
                              anchors.verticalCenter: parent.verticalCenter
                              width: Style.space(3)
                              height: Style.space(15)
                              radius: width
                              color: parent.current ? root.accent : "transparent"
                            }

                            Text {
                              textFormat: Text.PlainText
                              anchors.left: parent.left
                              anchors.leftMargin: Style.space(32)
                              anchors.right: parent.right
                              anchors.rightMargin: Style.space(10)
                              anchors.verticalCenter: parent.verticalCenter
                              text: root.pageTitles[subPage.modelData] !== undefined
                                ? root.pageTitles[subPage.modelData] : subPage.modelData
                              elide: Text.ElideRight
                              color: parent.current ? root.foreground : root.muted
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.body
                              font.bold: parent.current
                            }
                          }
                        }
                      }
                    }

                    // The line the design draws under each cluster. Between
                    // blocks only: a rule under the last one separates the
                    // list from nothing.
                    Item {
                      width: parent.width
                      implicitHeight: Style.space(12)
                      visible: block.index < root.sidebarBlocks.length - 1

                      Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: Style.spacing.hairline
                        color: root.hairline
                      }
                    }
                  }
                }

                // Said about the search rather than about any one item: an
                // emptied sidebar is otherwise a blank column that reads as a
                // window which failed to load.
                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  visible: root.searching && root.sidebarBlocks.length === 0
                  padding: Style.space(10)
                  text: Ui.Strings.t("window.noMatches")
                  wrapMode: Text.WordWrap
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
            }

          }
        }

        Rectangle {
          Layout.fillHeight: true
          Layout.preferredWidth: Style.spacing.hairline
          color: root.hairline
        }


        // ---------------- body ---------------------------------------------
        ColumnLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: 0

          // The page names itself once, here, under the thing it belongs to.
          // The crumb is not decoration: a flat rail of twenty-six rows tells
          // the reader where they can go and nothing about where they are, and
          // this is the line that answers it.
          Item {
            Layout.fillWidth: true
            Layout.preferredHeight: Style.space(64)

            Column {
              anchors.left: parent.left
              anchors.leftMargin: Style.spacing.panelPadding
              anchors.verticalCenter: parent.verticalCenter
              width: parent.width * 0.5
              spacing: Style.space(2)

              // Only where the rail is a grouping rather than a page.
              // "Overview / Overview" and "Network / Network" say nothing
              // twice, and a crumb that is always there stops being read.
              Text {
                textFormat: Text.PlainText
                visible: text !== ""
                text: root.pageFor(root.pageId).crumb || ""
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                // Small caps is what makes it read as a label rather than as
                // a first line of the page.
                font.capitalization: Font.AllUppercase
                font.letterSpacing: Style.space(1)
              }

              Row {
                spacing: Style.space(10)

                // The arrow is the title's, sized with it and on its
                // baseline: a chip here would be a control beside a heading
                // rather than the heading saying where it came from.
                Text {
                  textFormat: Text.PlainText
                  visible: root.pageHeaderBack
                  anchors.baseline: pageTitleText.baseline
                  text: "\u2039"
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.display
                  font.bold: true

                  MouseArea {
                    anchors.fill: parent
                    anchors.margins: -Style.space(6)
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.pageHeaderBackTriggered()
                  }
                }

                Text {
                  id: pageTitleText
                  textFormat: Text.PlainText
                  text: root.pageHeaderTitle
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.display
                  font.bold: true
                }

                // On the title's baseline rather than centred on it: two
                // sizes centred against each other read as two things, and
                // this is the page said once and then qualified.
                Text {
                  textFormat: Text.PlainText
                  anchors.baseline: pageTitleText.baseline
                  visible: root.pageHeaderNote !== ""
                  text: root.pageHeaderNote
                  color: root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }

            Row {
              anchors.right: parent.right
              anchors.rightMargin: Style.spacing.panelPadding
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(9)

              // A control that governs the whole page belongs beside the page
              // name rather than repeated as the first row of the body.
              Loader {
                anchors.verticalCenter: parent.verticalCenter
                sourceComponent: root.openSection ? root.openSection.headerControl : null
              }

            }
          }

          Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: Style.spacing.hairline
            color: root.hairline
          }

          // The clip runs a gutter outside the page, and the page sits back
          // in by the same gutter, so nothing moves on screen. A row's cursor
          // band reaches into the margin to give its text room, and clipped at
          // the page edge it was cut back to flush with the words.
          Flickable {
            id: bodyScroll
            readonly property real gutter: Math.min(Style.space(10), Style.spacing.panelPadding)
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: Style.spacing.panelPadding - gutter
            clip: true
            contentWidth: width
            contentHeight: bodyLoader.implicitHeight + gutter * 2
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick

            Ui.WheelScroll { flickable: bodyScroll }
            T.ScrollBar.vertical: Ui.PageScrollBar {}

            Loader {
              id: bodyLoader
              x: bodyScroll.gutter
              y: bodyScroll.gutter
              width: bodyScroll.width - bodyScroll.gutter * 2
              // setSource passes `app` in as an initial property, so a page's
              // bindings never evaluate against a null window.
              Component.onCompleted: setSource(root.sectionSource(root.pageId), { app: root })
            }

            // A page is found by every setting it can have, and this machine
            // may not have the one that was typed: a drive that keeps its
            // health to itself has no temperature to show.
            Text {
              textFormat: Text.PlainText
              x: bodyScroll.gutter
              y: bodyScroll.gutter
              width: bodyLoader.width
              visible: root.searching && root.loaded && root.pageAsked && root.firstReads === 0
                && bodyLoader.implicitHeight === 0
              text: Ui.Strings.t("window.noMatches")
              wrapMode: Text.WordWrap
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          Text {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            Layout.margins: Style.spacing.panelPadding
            Layout.topMargin: 0
            visible: root.lastError !== ""
            text: root.lastError
            color: Ui.Palette.urgent
            wrapMode: Text.WordWrap
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }
      }

      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: Style.spacing.hairline
        color: root.hairline
      }

      // ---------------- keyhint bar ----------------------------------------
      // Across the foot of the window, under both columns. It follows the
      // cursor rather than listing everything: the keys that always apply,
      // and whatever the row under the cursor answers to. What is happening
      // right now — a write in flight, the first state still loading — goes
      // at the far end, where a status line goes.
      Rectangle {
        Layout.fillWidth: true
        implicitHeight: Style.spacing.controlHeight + Style.space(4)
        color: root.chrome

        Row {
          anchors.left: parent.left
          anchors.leftMargin: Style.spacing.panelPadding
          anchors.verticalCenter: parent.verticalCenter
          // Wide enough between entries that each key and what it does read as
          // one thing, rather than the whole bar reading as one long line.
          spacing: Style.space(18)

          Repeater {
            model: root.navLegend

            delegate: Row {
              id: legendKey
              required property var modelData
              spacing: Style.space(5)

              // A hint can answer to more than one key — the arrows, or Alt
              // and an arrow — and a cap per key is what says they are
              // pressed together rather than one key called "alt ↑".
              Repeater {
                model: legendKey.modelData.keys

                delegate: Ui.KeyCap {
                  required property var modelData
                  anchors.verticalCenter: legendKey.verticalCenter
                  key: modelData
                }
              }

              Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: legendKey.modelData.label
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          anchors.right: parent.right
          anchors.rightMargin: Style.spacing.panelPadding
          anchors.verticalCenter: parent.verticalCenter
          visible: root.statusNote !== ""
          text: root.statusNote
          color: root.muted
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }
      }
    }
    }

  // ---------------- sections ----------------------------------------------


  // The bar's centre section is anchored on a widget id; offer the ids the
  // user actually has in their bar rather than a hardcoded list.
  function barWidgetIds() {
    var ids = []
    if (!plugins) return ids
    for (let i = 0; i < plugins.length; i++) {
      let kinds = plugins[i].kinds || []
      if (kinds.indexOf("bar-widget") !== -1) ids.push(plugins[i].id)
    }
    return ids
  }

  // ---------------- shared row components ----------------------------------


}
