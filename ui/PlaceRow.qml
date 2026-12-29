pragma ComponentBehavior: Bound
import QtQuick
import qs.Commons
import qs.Ui
import "." as Local

// Something to add, and the question of where: the button asks, and the places
// answer.
Local.SettingRow {
  id: placeRow
  property string buttonText: ""
  // [{ key, title }]
  property var places: []
  signal picked(string place)

  property bool choosing: false
  navKeys: [{ key: "↵", label: placeRow.buttonText }]
  onNavActivate: placeRow.choosing = true

  leading: Row {
    id: buttons
    spacing: Style.space(6)

    Button {
      anchors.verticalCenter: parent.verticalCenter
      visible: !placeRow.choosing
      text: placeRow.buttonText
      bordered: true
      foreground: Local.Palette.foreground
      accent: Local.Palette.accent
      fontFamily: Local.Palette.fontFamily
      fontSize: Style.font.caption
      onClicked: placeRow.choosing = true
    }

    Repeater {
      model: placeRow.choosing ? placeRow.places : []
      delegate: Button {
        id: placeButton
        required property var modelData
        anchors.verticalCenter: buttons.verticalCenter
        text: placeButton.modelData.title
        bordered: true
        foreground: Local.Palette.foreground
        accent: Local.Palette.accent
        fontFamily: Local.Palette.fontFamily
        fontSize: Style.font.caption
        // The work first: closing the buttons destroys this delegate along
        // with the context every id here resolves through.
        onClicked: {
          placeRow.picked(placeButton.modelData.key)
          placeRow.choosing = false
        }
      }
    }

    Button {
      anchors.verticalCenter: parent.verticalCenter
      visible: placeRow.choosing
      text: "\uf00d"
      bordered: true
      foreground: Local.Palette.foreground
      accent: Local.Palette.accent
      fontFamily: Local.Palette.fontFamily
      fontSize: Style.font.caption
      onClicked: placeRow.choosing = false
    }
  }
}
