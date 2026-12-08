import QtQuick
import qs.Commons
import qs.Ui
import "." as Local

// The box over a list that narrows it by what the reader types. It owns the
// look and reports the words; which fields of a row they are asked of, and how
// loosely, is the page's and `fuzzy.js`'s.
//
// A box of its own, and not the window's: that one searches *settings* and a
// term no page answers to takes the reader off the page being filtered.
//
// It tells the window it is there, the way a row does, so the window can give
// it the keyboard on `f` and say so in the legend. While it holds the keyboard
// it is the row the window is blocked on, which is what keeps j and k typing
// and Escape from closing the window out from under it.
Item {
  id: field

  property string placeholderText: "Filter"
  readonly property string query: input.text.trim()

  // What the legend says while the box holds the keyboard.
  readonly property var navKeys: [
    { key: "↵", label: "To list" },
    { key: "esc", label: "Clear" }
  ]

  width: parent ? parent.width : Style.space(360)
  implicitHeight: input.implicitHeight

  property var nav: null

  function controller() {
    var node = field.parent
    while (node) {
      if (node.registerFilter !== undefined) return node
      if (node.app !== undefined && node.app !== null
          && node.app.registerFilter !== undefined) return node.app
      node = node.parent
    }
    return null
  }

  function focusField() {
    input.forceActiveFocus()
    input.selectAll()
  }

  Component.onCompleted: {
    nav = controller()
    if (nav) nav.registerFilter(field)
  }

  Component.onDestruction: {
    var owner = controller()
    if (owner) {
      owner.setNavBlocked(field, false)
      owner.unregisterFilter(field)
    }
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
        if (text !== "") text = ""
        if (field.nav) field.nav.navTakeFocus()
        event.accepted = true
      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                 || event.key === Qt.Key_Down) {
        if (field.nav) { field.nav.navTakeFocus(); field.nav.navMove(1) }
        event.accepted = true
      }
    }
  }
}
