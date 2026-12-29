import QtQuick
import qs.Commons

// The wheel and the touchpad over a Flickable, at the speed Omarchy's own
// panels scroll. Hyprland hands a layer surface touchpad deltas already cut
// down by its scroll_factor, without the boost a window gets, so a page left
// to Qt crawls.
//
// Omarchy 4.6 has a component for this, not used here for two reasons: an older
// shell lacks it, and a type the shell does not have fails the whole window. It
// also takes any pixel delta for a touchpad's, and Qt sends one with a mouse
// notch too, which made a notch shorter than Qt's own.
WheelHandler {
  id: scroller
  required property Flickable flickable
  // How far one notch of a mouse wheel goes.
  property real notch: Style.space(120)

  acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
  target: null

  onWheel: function(event) {
    // A sideways swipe is not ours to swallow.
    if (event.angleDelta.y === 0 && event.angleDelta.x !== 0) { event.accepted = false; return }
    // Only a swipe has phases; a notch does not.
    var delta = event.phase === Qt.NoScrollPhase
      ? event.angleDelta.y / 120 * scroller.notch
      : event.pixelDelta.y * (Style.touchpadScrollFactor || 3)
    var bottom = Math.max(0, scroller.flickable.contentHeight - scroller.flickable.height)
    scroller.flickable.contentY = Math.max(0, Math.min(bottom, scroller.flickable.contentY - delta))
    event.accepted = true
  }
}
