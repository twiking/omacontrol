import QtQuick
import qs.Commons
import qs.Ui
import "." as Local

Local.SettingRow {
  id: textRow
  property string value: ""
  property string placeholder: ""
  signal committed(string next)

  // What is in the box right now, committed or not.
  //
  // `committed` fires when the field loses focus or Enter is pressed, which is
  // right for a setting — a half-typed layout name must not be applied one
  // character at a time. It is not enough for a form: a button elsewhere on
  // the page does not take the focus, so the last field anyone typed into has
  // still reported nothing when Create is pressed, and the form submits
  // without it.
  readonly property alias currentText: field.text

  // A field that is an entry box rather than a setting: what is typed is added
  // somewhere and the box goes back to empty, and a button says so where an
  // Enter nobody presses would not.
  property string buttonText: ""
  property bool clearOnCommit: false

  // What is wrong with what is in the box, by the caller's rule; empty means it
  // is good. A value with something wrong is never committed. The reason is
  // shown once the box has been left or saving was tried, and not before: on
  // the way to a good value most of what is typed is a bad one.
  property string error: ""
  property bool touched: false
  readonly property bool showsError: error !== "" && touched

  // Back to the setting's own value, and following it again: assigned to, the
  // field stops hearing about changes made elsewhere.
  function restore() {
    touched = false
    field.text = Qt.binding(function() { return textRow.value })
  }

  // Enter starts typing. Until then the row is navigated past like any other,
  // which is what makes Up/Down usable on a page full of fields; while the
  // field has focus it owns every key, so navigation stops rather than
  // stealing the arrows out of a half-typed value.
  // Editing is a state this row owns, not a reading of where the focus
  // happens to be: the field can take focus back on its own, and a stale
  // "still editing" would strand the keyboard in a row nobody is typing into.
  // The window handles keys before the field sees them, so this flag is what
  // decides who gets them.
  property bool editing: false

  navKeys: editing
    ? [{ key: "\u21b5", label: clearOnCommit ? Local.Strings.t("common.add") : Local.Strings.t("ui.textRow.save") }, { key: "Esc", label: Local.Strings.t("common.cancel") }]
    : [{ key: "\u21b5", label: Local.Strings.t("ui.textRow.edit") }]

  // One door for the button and the key, so the two cannot drift apart. False
  // when it was refused.
  function commit(next) {
    touched = true
    if (error !== "") return false
    if (clearOnCommit) {
      if (next === "") return true
      textRow.committed(next)
      field.text = ""
    } else if (next !== textRow.value) {
      textRow.committed(next)
    }
    return true
  }

  onNavActivate: {
    editing = true
    field.forceActiveFocus()
    field.selectAll()
  }
  navBlocking: editing
  onCurrentChanged: if (!current && editing) navStopEditing()

  // Leaving the selection behind would have the next Backspace eat the value
  // rather than reset the setting.
  function navStopEditing() {
    editing = false
    field.deselect()
    field.focus = false
    textRow.navRelease()
  }

  Column {
    // Never to the holder's verticalCenter: it sizes itself from its children,
    // and a child centred in it is a binding loop.
    anchors.left: parent.left
    anchors.right: saveButton.visible ? saveButton.left : parent.right
    anchors.rightMargin: saveButton.visible ? Style.space(8) : 0
    spacing: Style.space(6)

    TextField {
      id: field
      width: parent.width
      text: textRow.value
      placeholderText: textRow.placeholder
      foreground: Local.Palette.foreground
      accent: Local.Palette.accent
      // The kit draws the keyboard cursor on the control itself, so a field the
      // cursor is resting on looks different from one being typed into.
      hasCursor: textRow.current
      // Committing on Enter or focus loss keeps a half-typed layout string
      // from being applied one character at a time. Where there is a button,
      // leaving is not saving: that is what the button is there to say.
      onEditingFinished: {
        if (textRow.buttonText === "") textRow.commit(text)
        else if (text !== textRow.value) textRow.touched = true
      }
      // Enter and Escape are handled here and stopped here. The field emits
      // accepted without accepting the event, so an Enter left to bubble
      // reaches the window, which reads it as "activate this row" and drops
      // straight back into editing the field just left.
      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          event.accepted = true
          // Refused, it stays open: the fix is typed where the mistake is.
          if (textRow.buttonText !== "" && !textRow.commit(text)) return
          // Without a button, dropping focus is what commits: editingFinished
          // writes the value.
          textRow.navStopEditing()
        } else if (event.key === Qt.Key_Escape) {
          textRow.restore()
          textRow.navStopEditing()
          event.accepted = true
        }
      }

      // Drawn over the control rather than through it: the kit builds its own
      // border from the focus state, and a red one has to survive that.
      Rectangle {
        anchors.fill: parent
        visible: textRow.showsError
        color: "transparent"
        radius: Style.cornerRadius
        border.width: Style.normalBorderWidth
        border.color: Local.Palette.bad
      }
    }

    Text {
      textFormat: Text.PlainText
      visible: textRow.showsError
      width: parent.width
      text: textRow.error
      wrapMode: Text.WordWrap
      color: Local.Palette.bad
      font.family: Local.Palette.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  Button {
    id: saveButton
    anchors.right: parent.right
    visible: textRow.buttonText !== ""
    // Lit only when there is something to save.
    enabled: field.text !== textRow.value
    opacity: enabled ? 1 : 0.4
    text: textRow.buttonText
    bordered: true
    foreground: Local.Palette.foreground
    accent: Local.Palette.accent
    fontFamily: Local.Palette.fontFamily
    // Committing from here rather than dropping focus: the field may never
    // have had it, so there is no editingFinished to wait for.
    onClicked: textRow.commit(field.text)
  }
}
