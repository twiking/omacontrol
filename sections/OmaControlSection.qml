import QtQuick
import "../ui" as Ui

// Injected by the window when the page is loaded: the state every
// row reads, and the calls every control makes.
//
// OmaControl's own settings, apart from the desktop's. How the window opens
// lives in OmaControl's store so it still applies with the gear out of the
// bar; the bar button switches live in the gear's entry in shell.json so
// `omarchy bar set` reaches them too.
Ui.SectionBody {
  id: page
  property var app: null

  readonly property string widgetId: "io.github.twiking.omacontrol"

  // A widget's settings are keys of its layout entry, so with the gear out of
  // the bar there is nowhere for them to go.
  readonly property bool inBar: {
    var layout = app.barState.layout !== undefined ? app.barState.layout : ({})
    for (let section in layout) {
      let list = layout[section] || []
      for (let i = 0; i < list.length; i++)
        if (String(list[i]) === widgetId) return true
    }
    return false
  }

  readonly property var gear: app.barState.gear !== undefined ? app.barState.gear : ({})

  Ui.SettingGroup {
    title: Ui.Strings.t("omaControl.window")

    Ui.ChoiceRow {
      label: Ui.Strings.t("omaControl.openAs")
      description: Ui.Strings.t("omaControl.openAsDescription")
      options: [
        { value: "popup", label: Ui.Strings.t("omaControl.openAsPopup") },
        { value: "window", label: Ui.Strings.t("omaControl.openAsWindow") }
      ]
      value: page.app.openAs
      onPicked: function(next) { page.app.set("open-as", next) }
      changed: page.app.isChanged("open-as")
      onResetRequested: page.app.resetSetting("open-as")
    }
  }

  Ui.SettingGroup {
    title: Ui.Strings.t("omaControl.barButton")
    note: page.inBar ? "" : Ui.Strings.t("omaControl.addToBar")

    Ui.SwitchRow {
      label: Ui.Strings.t("omaControl.showActiveSwitchCount")
      description: Ui.Strings.t("omaControl.showActiveSwitchCountDescription")
      enabled: page.inBar
      checked: page.gear.activeSwitchCount !== false
      onRequested: function(next) { page.app.set("bar-active-switch-count", next ? "true" : "false") }
      changed: page.app.isChanged("bar-active-switch-count")
      onResetRequested: page.app.resetSetting("bar-active-switch-count")
    }

    Ui.SwitchRow {
      label: Ui.Strings.t("omaControl.showNetworkWarning")
      description: Ui.Strings.t("omaControl.showNetworkWarningDescription")
      enabled: page.inBar
      checked: page.gear.networkWarning !== false
      onRequested: function(next) { page.app.set("bar-network-warning", next ? "true" : "false") }
      changed: page.app.isChanged("bar-network-warning")
      onResetRequested: page.app.resetSetting("bar-network-warning")
    }

    Ui.SwitchRow {
      label: Ui.Strings.t("omaControl.showBatteryWarnings")
      description: Ui.Strings.t("omaControl.showBatteryWarningsDescription")
      enabled: page.inBar
      checked: page.gear.batteryWarnings !== false
      onRequested: function(next) { page.app.set("bar-battery-warnings", next ? "true" : "false") }
      changed: page.app.isChanged("bar-battery-warnings")
      onResetRequested: page.app.resetSetting("bar-battery-warnings")
    }
  }
}
