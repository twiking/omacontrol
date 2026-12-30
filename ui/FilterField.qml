import QtQuick
import qs.Commons
import qs.Ui
import "." as Local
import "walk.js" as Walk

// The box over a list that narrows it by what the reader types. It owns the
// look and reports the words; which fields of a row they are asked of is the
// page's to say.
//
// A box of its own, and not the window's: that one searches *settings* and a
// term no page answers to takes the reader off the page being filtered. While
// that one is in use this one steps aside, words and all, or a match it hides
// would be a page the search opened with nothing on it.
//
// It tells the window it is there, the way a row does, so the window can give
// it the keyboard on `f` and say so in the legend. While it holds the keyboard
// it is the row the window is blocked on, which is what keeps j and k typing
// and Escape from closing the window out from under it.
Item {
  id: field

  property string placeholderText: ""
  readonly property bool searchHidden: field.nav !== null && field.nav.searching === true
  readonly property string query: field.searchHidden ? "" : input.text.trim()

  // What the legend says while the box holds the keyboard.
  readonly property var navKeys: [
    { key: "↵", label: Local.Strings.t("ui.filterField.toList") },
    { key: "esc", label: Local.Strings.t("ui.filterField.clear") }
  ]

  width: parent ? parent.width : 0
  implicitHeight: input.implicitHeight
  visible: !field.searchHidden

  property var nav: null

  function takeFocus() {
    input.forceActiveFocus()
    input.selectAll()
  }

  // A row clicked while the box has the keyboard opens over the list, and the
  // box would go on taking keys from behind it. Not when the window's search
  // is what hid it: that is being typed into, and `focus` here still says yes
  // long after the box was left, because the page is a focus scope of its own.
  onVisibleChanged: if (!visible && !field.searchHidden && input.focus && field.nav) field.nav.navTakeFocus()

  Component.onCompleted: {
    field.nav = Walk.controller(field)
    if (field.nav) field.nav.registerFilter(field)
  }

  Component.onDestruction: {
    if (!field.nav) return
    field.nav.setNavBlocked(field, false)
    field.nav.unregisterFilter(field)
  }

  TextField {
    id: input
    width: Math.min(field.width, Style.space(360))
    placeholderText: field.placeholderText
    foreground: Local.Palette.foreground
    accent: Local.Palette.accent

    onActiveFocusChanged: if (field.nav) field.nav.setNavBlocked(field, activeFocus)

    // Escape gives the keyboard back to the page, emptying the box first, and
    // never reaches the window's own Escape, which would close it.
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape) {
        input.text = ""
        if (field.nav) field.nav.navTakeFocus()
        event.accepted = true
      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                 || event.key === Qt.Key_Down) {
        if (field.nav) field.nav.navEnterBelow(field)
        event.accepted = true
      }
    }
  }
}
