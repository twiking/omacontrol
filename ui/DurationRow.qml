import QtQuick
import qs.Commons
import qs.Ui
import "." as Local

// A length of time that can also be off, stored in seconds and written in
// hours and minutes. A slider would need a pixel per minute to reach a whole
// day, so the figures are typed.
Local.SettingRow {
  id: durationRow
  property int seconds: 0
  signal committed(int mins)

  readonly property int longest: 24 * 60
  // What switching on gives until a time has been picked here.
  property int lastMinutes: 30

  // A time someone wrote as under a minute is on, and nought would say off.
  readonly property int currentMinutes: seconds > 0 ? Math.max(1, Math.round(seconds / 60)) : 0

  // As in MinutesRow: what was asked for is what shows until the state
  // answers, and an answer that is neither that nor the old value wins.
  property int pending: currentMinutes
  property bool stepping: false
  property int basis: currentMinutes
  readonly property int effective: stepping ? pending : currentMinutes

  onCurrentMinutesChanged: {
    if (!stepping) return
    if (currentMinutes === pending || currentMinutes !== basis) stepping = false
  }

  onEffectiveChanged: {
    if (effective > 0) lastMinutes = effective
    if (!typing) fill()
  }
  Component.onCompleted: {
    if (effective > 0) lastMinutes = effective
    fill()
  }

  function fill() {
    hoursField.text = String(Math.floor(lastMinutes / 60))
    minutesField.text = String(lastMinutes % 60)
  }

  function commit(next) {
    var wanted = Math.max(0, Math.min(durationRow.longest, Math.round(next)))
    if (wanted === durationRow.effective) return
    durationRow.basis = durationRow.currentMinutes
    durationRow.pending = wanted
    durationRow.stepping = true
    durationRow.committed(wanted)
  }

  // "90" in the minutes is an hour and a half, and an empty box is nought.
  // Anything that is not a number puts back what was there.
  function typedMinutes() {
    var hours = hoursField.text.trim()
    var minutes = minutesField.text.trim()
    return /^\d*$/.test(hours) && /^\d*$/.test(minutes) ? Number(hours) * 60 + Number(minutes) : effective
  }
  function commitTyped() {
    commit(typedMinutes())
    fill()
  }

  // The two boxes are one value, written when the keyboard leaves the pair.
  // Written box by box, changing 1 h 0 min to 45 min would pass through
  // nought and switch the setting off half way.
  readonly property bool typing: hoursField.activeFocus || minutesField.activeFocus
  function leftBoxes() {
    if (durationRow.typing) return
    // Switched off from under the keyboard: the boxes went, and writing what
    // is still in them would switch it straight back on.
    if (durationRow.effective > 0) durationRow.commitTyped()
    else durationRow.fill()
    durationRow.before = -1
  }
  onTypingChanged: {
    if (!typing) Qt.callLater(durationRow.leftBoxes)
    else if (before < 0) before = effective
  }

  // A click elsewhere on the page leaves the keyboard in the box, so a pause
  // saves as well, or the box would go on showing a time that is not set.
  // Nought waits for the box to be left: it is on the way to most times.
  property int before: -1
  function typed() { if (durationRow.typing) pause.restart() }
  Timer {
    id: pause
    interval: 1000
    onTriggered: {
      if (durationRow.typing && durationRow.effective > 0 && durationRow.typedMinutes() > 0)
        durationRow.commit(durationRow.typedMinutes())
    }
  }

  navBlocking: typing
  onCurrentChanged: if (!current && typing) navRelease()

  navKeys: typing
    ? [{ key: "\u21b5", label: Local.Strings.t("ui.textRow.save") }, { key: "Tab", label: Local.Strings.t("ui.durationRow.nextBox") }, { key: "Esc", label: Local.Strings.t("common.cancel") }]
    : effective > 0
      ? [{ key: "\u21b5", label: Local.Strings.t("ui.textRow.edit") }, { key: "\u2190\u2192", label: Local.Strings.t("common.adjust") }]
      : [{ key: "\u21b5", label: Local.Strings.t("ui.durationRow.turnOn") }]

  onNavActivate: {
    if (held) return
    if (effective === 0) commit(lastMinutes)
    else enter(hoursField)
  }

  // Five minutes a press, landing on the fives, down to off.
  onNavStep: function(delta) {
    if (held) return
    var fives = delta > 0 ? Math.floor(effective / 5) : Math.ceil(effective / 5)
    commit((fives + delta) * 5)
  }

  function enter(field) {
    field.forceActiveFocus()
    field.selectAll()
  }

  // Handled and stopped at the box, or the window would read Enter as
  // "activate this row" and Tab as the next section.
  function boxKey(event, other) {
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      durationRow.commitTyped()
      durationRow.navRelease()
    } else if (event.key === Qt.Key_Escape) {
      durationRow.commit(durationRow.before)
      durationRow.fill()
      durationRow.navRelease()
    } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
      durationRow.enter(other)
    } else {
      return
    }
    event.accepted = true
  }

  Row {
    anchors.right: parent.right
    spacing: Style.space(8)

    TextField {
      id: hoursField
      anchors.verticalCenter: parent.verticalCenter
      visible: durationRow.effective > 0
      width: Style.space(48)
      foreground: Local.Palette.foreground
      accent: Local.Palette.accent
      onTextChanged: durationRow.typed()
      Keys.onPressed: function(event) { durationRow.boxKey(event, minutesField) }
    }

    Text {
      textFormat: Text.PlainText
      anchors.verticalCenter: parent.verticalCenter
      visible: hoursField.visible
      text: Local.Strings.t("ui.durationRow.hours")
      color: Local.Palette.muted
      font.family: Local.Palette.fontFamily
      font.pixelSize: Style.font.caption
    }

    TextField {
      id: minutesField
      anchors.verticalCenter: parent.verticalCenter
      visible: durationRow.effective > 0
      width: Style.space(48)
      foreground: Local.Palette.foreground
      accent: Local.Palette.accent
      onTextChanged: durationRow.typed()
      Keys.onPressed: function(event) { durationRow.boxKey(event, hoursField) }
    }

    Text {
      textFormat: Text.PlainText
      anchors.verticalCenter: parent.verticalCenter
      visible: minutesField.visible
      rightPadding: Style.space(6)
      text: Local.Strings.t("ui.durationRow.minutes")
      color: Local.Palette.muted
      font.family: Local.Palette.fontFamily
      font.pixelSize: Style.font.caption
    }

    ToggleSwitch {
      anchors.verticalCenter: parent.verticalCenter
      checked: durationRow.effective > 0
      foreground: Local.Palette.foreground
      accent: Local.Palette.accent
      interactive: durationRow.enabled && !durationRow.held
      onToggled: durationRow.commit(durationRow.effective > 0 ? 0 : durationRow.lastMinutes)
    }
  }
}
