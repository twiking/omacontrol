import QtQuick
import QtQuick.Templates as T
import qs.Commons
import "." as Local

// From Templates and not Controls: Controls exports a Button that collides
// with the one in qs.Ui, and its own bar is painted in Qt's greys.
T.ScrollBar {
  id: bar
  policy: T.ScrollBar.AsNeeded
  visible: size < 1
  padding: Style.space(2)
  implicitWidth: thumb.implicitWidth + leftPadding + rightPadding
  // A page of two hundred keybindings would otherwise leave a sliver nobody
  // can take hold of.
  minimumSize: height > 0 ? Math.min(1, Style.space(28) / height) : 0

  contentItem: Rectangle {
    id: thumb
    implicitWidth: Style.space(4)
    radius: width / 2
    color: bar.pressed ? Local.Palette.accent
      : bar.hovered ? Local.Palette.shade(0.45) : Local.Palette.shade(0.22)
  }
}
