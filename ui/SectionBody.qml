import QtQuick
import qs.Commons

Column {
  spacing: Style.space(18)
  width: parent ? parent.width : 0

  // What a page may put in the window's header. Declared here so that a name
  // misspelt in a page is a lint finding rather than a header that says less.
  // An empty title is the page's own name.
  property string headerTitle: ""
  property string headerNote: ""
  property bool headerBack: false
  signal headerBackTriggered()
  property Component headerControl: null
}
