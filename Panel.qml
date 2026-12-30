pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.UPower
import qs.Commons
// A bare `Color` is QtQuick's own value type on Qt 6.12, not the theme.
import qs.Commons as Commons
import qs.Ui
import "ui" as Ui
import "ui/switches.js" as Switches

// The bar's way into OmaControl: a gear that opens the window.
//
// Nothing but the button lives here. The window and the IPC route are the
// service's (Service.qml), which runs whenever the plugin is enabled, with or
// without a bar entry — so removing the button from the bar costs you the
// button and nothing else.
BarWidget {
  id: root
  moduleName: "io.github.twiking.omacontrol"

  // Either name of Omarchy's theme singleton, as in Palette.qml.
  readonly property var theme: Commons.ShellColor || Commons.Color

  readonly property var service: bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor(moduleName) : null

  // Shape contract for shell.summon/hide/toggle routing: Bar.findPanelWidget
  // requires open/close/opened on the bar-widget root, so the widget stands in
  // for the window it does not own.
  readonly property bool opened: service ? service.opened : false

  // A replacement bar hands its widgets a facade scoped to the bar plugin, so
  // serviceFor() answers null and a gear forwarding only to the service did
  // nothing at all. The IPC route is the service's own and answers under any
  // bar, so it stands in when the direct path is not there.
  function ipc(args) { Quickshell.execDetached(["omarchy-shell", "omacontrol"].concat(args)) }

  function show() { if (service) service.show(); else ipc(["show"]) }
  function showPage(page) { if (service) service.showPage(page); else ipc(["showPage", String(page || "")]) }
  function hide() { if (service) service.hide(); else ipc(["hide"]) }
  function open() { show() }
  function close() { hide() }
  function toggle() { if (service) service.toggle(); else ipc(["toggle"]) }

  // What the Overview page switches, kept current by the service so that one
  // watcher serves every bar. The gear says it is here, and gone, so the
  // watcher runs only while something is showing the badge.
  readonly property var switches: service && service.switches ? service.switches : ({})
  readonly property var switchedOn: {
    var on = []
    if (switches.nightlight === true) on.push({ id: "nightlight", label: Ui.Strings.t("gear.nightLight") })
    if (switches.dnd === true) on.push({ id: "dnd", label: Ui.Strings.t("gear.doNotDisturb") })
    if (switches.awake === true) on.push({ id: "awake", label: Ui.Strings.t("gear.stayAwake") })
    return on
  }

  // Each part of the badge can be turned off, because the bar may already say
  // it — Omarchy's indicators, its battery and network widgets. The tooltip
  // stays complete either way: hovering is asking.
  // The key still says "count" from when the badge was a number: renaming it
  // would turn the badge back on for everyone who had turned it off.
  readonly property var badgeSwitches: setting("showActiveSwitchCount", true) !== false
    ? switchedOn : []
  readonly property bool warnNetwork: setting("showNetworkWarning", true) !== false
  readonly property bool warnBattery: setting("showBatteryWarnings", true) !== false

  // Offline outranks the switches: it is the one thing on the badge that is a
  // problem rather than a choice. Null means NetworkManager could not be
  // asked, which says nothing about the connection, so it marks nothing.
  readonly property bool offline: switches.online === false
  // The laptop's own battery, by Omarchy's rule for its "Time to recharge!"
  // warning (BatteryModel.js in its battery service): present, on battery,
  // discharging, and at 10 % or under. Read from UPower directly, as that
  // service does — Quickshell's binding is live and gated to nobody, so this
  // half needs no watcher at all. A desktop has no battery present and never
  // shows it.
  readonly property var battery: UPower.displayDevice
  readonly property int batteryLevel: battery && battery.isPresent
    ? Math.round(Number(battery.percentage || 0) * 100) : -1
  readonly property bool batteryLow: batteryLevel >= 0 && UPower.onBattery
    && battery.state === UPowerDeviceState.Discharging && batteryLevel <= 10

  // Bluetooth devices about to run flat, from the same list the Overview page
  // warns from. After the laptop's own battery, which takes the whole machine
  // down with it; before the switches, since a choice is never as urgent as a
  // keyboard about to drop off.
  readonly property var lowDevices: Array.isArray(switches.lowDevices) ? switches.lowDevices : []

  // What the badge and the click act on. A warning switched off must not send
  // the click to its page either, or the gear opens Network for no reason the
  // reader can see.
  readonly property bool markOffline: offline && warnNetwork
  readonly property bool markBattery: batteryLow && warnBattery
  readonly property bool markDevices: lowDevices.length > 0 && warnBattery

  property var watching: null
  onServiceChanged: {
    if (watching) watching.watchSwitches(false)
    watching = service
    if (watching) watching.watchSwitches(true)
  }
  Component.onDestruction: if (watching) watching.watchSwitches(false)

  // Omarchy before 4.5 has no iconSize; there its default size stands in.
  readonly property real iconSize: button.iconSize || Style.space(12)

  // The bar's slot is an odd 27 and the icon an even 12, so centered it starts
  // on half a pixel. A font's gear survives that; the maze in ours turns gray
  // on a screen that is not scaled up. One pixel more, along the bar only,
  // puts it back on the grid.
  function evened(slot) { return slot + Math.abs(Math.round(slot) - Math.round(iconSize)) % 2 }
  implicitWidth: button.vertical ? button.implicitWidth : evened(button.implicitWidth)
  implicitHeight: button.vertical ? evened(button.implicitHeight) : button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // A gear, because that is what anyone looks for when they want settings,
    // named as the app is: "Settings" could be any of a dozen things on a
    // desktop. Sliders were tried and read as an audio mixer beside the sound
    // widget. Ours rather than the font's, so it is not mistaken for any other
    // app's settings.
    iconComponent: Component {
      // The slot stretches whatever it is handed on some versions of Omarchy,
      // so it gets a wrapper and the icon keeps its size.
      Item {
        Ui.GearIcon {
          anchors.centerIn: parent
          size: root.iconSize
          color: button.active && button.useActiveColor ? button.activeColor : button.foreground
        }
      }
    }
    tooltipText: {
      var parts = []
      if (root.offline) parts.push(Ui.Strings.t("gear.noNetwork"))
      if (root.batteryLow) parts.push(Ui.Strings.t("gear.batteryAt").arg(root.batteryLevel))
      for (let i = 0; i < root.lowDevices.length; i++)
        parts.push(Ui.Strings.t("gear.deviceAt").arg(root.lowDevices[i].name).arg(root.lowDevices[i].percent))
      if (root.switchedOn.length > 0) parts.push(Ui.Strings.t("gear.switchedOn").arg(root.switchedOn.map(function(s) { return s.label }).join(", ")))
      return parts.length > 0 ? "OmaControl — " + parts.join(" · ") : "OmaControl"
    }
    active: root.opened
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) root.bar.run("omarchy-menu")
      // A problem on the badge sends the click where it can be fixed.
      else if (root.markOffline && !root.opened) root.showPage("network")
      else if (root.markBattery && !root.opened) root.showPage("power")
      else if (root.markDevices && !root.opened) root.showPage("bluetooth")
      else root.toggle()
    }
  }

  readonly property bool markProblem: markOffline || markBattery || markDevices

  // In the shape OmaIndicators uses beside it so the bar has one kind of
  // badge. Over the glyph's top edge rather than beside it: the
  // bar gives a widget one icon slot, and widening it for a badge would shove
  // the whole section sideways every time one came on.
  Rectangle {
    visible: root.markProblem
    anchors.top: button.top
    anchors.left: button.horizontalCenter
    anchors.leftMargin: Style.space(1)
    width: Math.max(height, problem.implicitWidth + Style.space(8))
    height: Style.space(16)
    radius: height / 2
    color: root.theme.bar.active

    Text {
      id: problem
      anchors.centerIn: parent
      // nf-md-wifi_off, U+F05AA, as its surrogate pair: the solid one, since
      // the outlined Wi-Fi-off thins to nothing at a badge's size.
      // nf-md-battery_alert (U+F0083) for the laptop, and its Bluetooth
      // variant (U+F094B) for a device, so the two read apart at a glance.
      text: root.markOffline ? "\udb81\uddaa"
        : root.markBattery ? "\udb80\udc83"
        : "\udb82\udd4b"
      textFormat: Text.PlainText
      color: root.theme.bar.background
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
    }
  }

  // One disc for each switch that is on. The stack grows back across the gear
  // rather than onwards, because the next widget starts where the slot ends.
  Repeater {
    model: root.markProblem ? [] : root.badgeSwitches

    Rectangle {
      id: disc
      required property var modelData
      required property int index
      readonly property int behind: root.badgeSwitches.length - 1 - index

      anchors.top: button.top
      anchors.left: button.horizontalCenter
      anchors.leftMargin: Style.space(4) - behind * Style.space(9)
      // Smaller than the warning's pill, and stepped by most of a disc, so that
      // the icons underneath can still be told apart and the gear still seen.
      width: Style.space(12)
      height: width
      radius: height / 2
      color: root.theme.bar.active

      // The discs share one colour, so without an edge in the bar's own a
      // stack of them reads as a single blob.
      Rectangle {
        z: -1
        visible: root.badgeSwitches.length > 1
        anchors.fill: parent
        anchors.margins: -Style.space(1)
        radius: height / 2
        color: root.theme.bar.background
      }

      Ui.GlyphIcon {
        anchors.fill: parent
        glyph: Switches.glyphs[disc.modelData.id]
        color: root.theme.bar.background
        size: Style.space(8)
      }
    }
  }
}
