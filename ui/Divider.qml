import QtQuick
import qs.Commons
import "." as Local
import "walk.js" as Walk

// A hairline between two rows of a card, running to the card's edges rather
// than stopping at its padding: rows of facts that read as one ruled list
// rather than as lines that happen to be near each other.
//
// It goes while a search is narrowing the page. The rows it sits between come
// and go with the search and the rules would not, so a card with two rows left
// in it would be left wearing every rule it had.
Rectangle {
  id: divider

  property var nav: null
  Component.onCompleted: divider.nav = Walk.controller(divider)

  readonly property bool searchHidden: divider.nav !== null && divider.nav.searching === true
  visible: !searchHidden

  readonly property real inset: Walk.pad(divider)

  x: -inset
  width: (parent ? parent.width : 0) + inset * 2
  implicitHeight: Style.spacing.hairline
  height: implicitHeight
  color: Local.Palette.divider
}
