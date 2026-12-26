pragma Singleton

import QtQuick
import Quickshell.Io
import qs.Commons as Commons

// Every word the window shows, in the language picked for the desktop. Pages
// read `Ui.Strings.t("windows.innerGaps")`; the English is in i18n/en.json.
//
// One object for the whole window. A row that brought its own would parse
// every catalog again, and a page has fifty rows.
//
// The shell's Translations is loaded by name rather than written in as a type
// because an Omarchy from before 4.5 does not have it, and a type that does
// not exist fails every file that names it — the gear in the bar included.
// There the window reads English, which is all that Omarchy speaks.
QtObject {
  id: root

  property var catalogs: null

  // The language the window is actually in, which is English on a desktop in
  // one nobody has translated it to yet. The desktop's own would put Japanese
  // month names into English sentences.
  readonly property string language: catalogs
    && (Object.keys(catalogs.languageStrings).length > 0 || Object.keys(catalogs.baseStrings).length > 0)
    ? catalogs.language : "en"

  // For dates: month and day names as the language writes them. The order of
  // the parts comes from the catalog, with the pattern.
  readonly property var locale: Qt.locale(language !== "en" && Commons.I18n ? Commons.I18n.formatLocale : "en-US")

  function t(key) {
    if (catalogs) return catalogs.t(key)
    var value = english[key]
    if (value && typeof value === "object") value = value.other
    return value || key
  }

  // The form of a counted string for this many, by the language's own plural
  // rules. The caller still fills the number in.
  function tn(key, count) {
    if (catalogs) return catalogs.tn(key, count)
    var forms = english[key] || {}
    return (Number(count) === 1 ? forms.one : "") || forms.other || key
  }

  readonly property var english: {
    try { return JSON.parse(englishFile.text()) } catch (e) { return {} }
  }
  property FileView englishFile: FileView {
    path: decodeURIComponent(String(Qt.resolvedUrl("../i18n/en.json")).replace(/^file:\/\//, ""))
    preload: false
    blockAllReads: true
  }

  Component.onCompleted: {
    var component = Qt.createComponent(Qt.resolvedUrl("Catalogs.qml"))
    if (component.status === Component.Ready) root.catalogs = component.createObject(root)
  }
}
