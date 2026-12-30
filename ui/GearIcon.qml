import QtQuick
import QtQuick.Shapes
import "." as Local

// OmaControl's own mark: a gear with the maze of Omarchy's logo cut through
// it. The launcher's icon.svg.tpl is the same path at another size; change
// both or the app has two marks.
//
// The maze's edges sit on even steps of a 24-unit square, so at the bar's
// 12 px they land on whole pixels. Moved off that, the maze blurs to a gray
// smudge on a screen that is not scaled up. The three bars that hold the inner
// ring are the exception: centered, they can only straddle two.
Item {
  id: icon

  property color color: Local.Palette.foreground
  property real size: 12

  width: size
  height: size
  implicitWidth: size
  implicitHeight: size

  Shape {
    anchors.fill: parent
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
      scale: Qt.size(icon.size / 24, icon.size / 24)
      // Not -1, the usual way to say none: Qt then reports the shape smaller
      // than it is, and Omarchy, which sizes a bar icon by that, draws it an
      // eighth larger than its neighbors.
      strokeWidth: 0
      strokeColor: "transparent"
      fillColor: icon.color
      fillRule: ShapePath.OddEvenFill
      PathSvg {
        path: "M4.87 2.16L2.16 4.87L3.65 7.02A9.72 9.72 0 0 0 2.58 9.62L0 10.08V13.92L2.58 14.38A9.72 9.72 0 0 0 3.65 16.98L2.16 19.13L4.87 21.84L7.02 20.35A9.72 9.72 0 0 0 9.62 21.42L10.08 24H14V18H13V16H16V8H14V14H10V10H13V6H18V18H16V20.86A9.72 9.72 0 0 0 16.98 20.35L19.13 21.84L21.84 19.13L20.35 16.98A9.72 9.72 0 0 0 21.42 14.38L24 13.92V10.08L21.42 9.62A9.72 9.72 0 0 0 20.35 7.02L21.84 4.87L19.13 2.16L16.98 3.65A9.72 9.72 0 0 0 14.38 2.58L13.92 0H10.08L9.62 2.58A9.72 9.72 0 0 0 7.02 3.65ZM8 11H6V6H11V8H8ZM11 16V18H6V13H8V16Z"
      }
    }
  }
}
