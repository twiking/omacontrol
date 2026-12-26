import QtQuick
import qs.Commons as Commons

// Only ever loaded by Strings.qml, which says why it is a file of its own.
//
// A path rather than the URL Translations also takes: it does not decode one,
// so a home directory with a space in it would find no catalogs and the window
// would draw its keys.
Commons.Translations {
  directory: decodeURIComponent(String(Qt.resolvedUrl("../i18n")).replace(/^file:\/\//, ""))
}
