pragma ComponentBehavior: Bound
import QtQuick
import qs.Commons
import "." as Local

// One option a plugin declares, drawn as the row its type calls for. The words
// and the limits are the plugin's; this only picks the control.
Loader {
  id: optionRow

  // { type, label, description, choices, min, max, step, value, isSet,
  //   hasDefault, none, changed }
  property var option: ({})

  signal chosen(var next)
  // Left to the plugin, which is not always the same as its default.
  signal cleared()
  signal resetRequested()

  readonly property string label: String(option.label || "")
  readonly property string description: String(option.description || "")
  readonly property bool changed: option.changed === true
  readonly property bool empty: option.value === undefined || option.value === null

  // The group asks this of whatever it holds to know if a search left anything.
  readonly property Local.NavRow row: item as Local.NavRow
  property bool severalHidden: false
  readonly property bool searchHidden: row !== null ? row.searchHidden : severalHidden

  width: parent ? parent.width : 0
  visible: !searchHidden

  function wholeNumber(value) { return typeof value === "number" && Math.floor(value) === value }
  readonly property bool sliding: wholeNumber(option.min) && wholeNumber(option.max)
    && (option.step === null || wholeNumber(option.step)) && wholeNumber(option.value)

  // What is there now belongs in the list even when the plugin does not name
  // it, or the row would show a value the setting does not have.
  readonly property var choices: {
    var out = (option.choices || []).slice()
    var set = empty ? [] : (Array.isArray(option.value) ? option.value : [option.value])
    for (let i = 0; i < set.length; i++) {
      let value = String(set[i])
      if (!out.some(function(one) { return one.value === value }))
        out.push({ value: value, label: value.replace(/\n/g, " ") })
    }
    return out
  }
  readonly property bool sideBySide: {
    var letters = 0
    for (let i = 0; i < choices.length; i++) letters += String(choices[i].label).length
    return choices.length <= 4 && letters <= 28
  }

  // A clock for a bar down the side has line breaks in its format, and a field
  // is one line.
  function written(value) { return String(value).replace(/\n/g, "\\n") }
  function unwritten(text) { return text.replace(/\\n/g, "\n") }

  sourceComponent: {
    switch (option.type) {
      case "boolean": return option.hasDefault === true ? switchComponent : unsetComponent
      case "integer":
      case "number": return sliding ? sliderComponent : fieldComponent
      case "enum": return sideBySide ? choiceComponent : pickerComponent
      case "multiselect": return severalComponent
      case "string":
      case "path": return fieldComponent
    }
    return null
  }

  Component {
    id: switchComponent
    Local.SwitchRow {
      label: optionRow.label
      description: optionRow.description
      checked: optionRow.option.value === true
      changed: optionRow.changed
      onRequested: function(next) { optionRow.chosen(next) }
      onResetRequested: optionRow.resetRequested()
    }
  }

  // Some plugins read "not set" as an answer of its own, which a switch
  // cannot show.
  Component {
    id: unsetComponent
    Local.ChoiceRow {
      label: optionRow.label
      description: optionRow.description
      options: [
        { value: "", label: Local.Strings.t("ui.optionRow.unset") },
        { value: "true", label: Local.Strings.t("common.on") },
        { value: "false", label: Local.Strings.t("common.off") }
      ]
      value: optionRow.empty ? "" : String(optionRow.option.value)
      changed: optionRow.changed
      onPicked: function(next) {
        if (next === "") optionRow.cleared()
        else optionRow.chosen(next === "true")
      }
      onResetRequested: optionRow.resetRequested()
    }
  }

  Component {
    id: sliderComponent
    Local.NumberRow {
      label: optionRow.label
      description: optionRow.description
      // The option is gone a moment before the row is when the page closes.
      from: optionRow.option.min || 0
      to: optionRow.option.max || 0
      step: optionRow.option.step || 1
      value: optionRow.option.value || 0
      changed: optionRow.changed
      onCommitted: function(next) { optionRow.chosen(next) }
      onResetRequested: optionRow.resetRequested()
    }
  }

  Component {
    id: fieldComponent
    Local.TextRow {
      readonly property bool numeric: optionRow.option.type === "integer" || optionRow.option.type === "number"
      label: optionRow.label
      description: optionRow.description
      value: optionRow.empty ? "" : optionRow.written(optionRow.option.value)
      placeholder: optionRow.empty ? Local.Strings.t("ui.optionRow.unset") : ""
      changed: optionRow.changed
      onCommitted: function(next) {
        if (next === "" && (numeric || !optionRow.option.hasDefault)) optionRow.cleared()
        else if (numeric) optionRow.chosen(isNaN(Number(next)) ? next : Number(next))
        else optionRow.chosen(optionRow.unwritten(next))
      }
      onResetRequested: optionRow.resetRequested()
    }
  }

  Component {
    id: choiceComponent
    Local.ChoiceRow {
      label: optionRow.label
      description: optionRow.description
      options: optionRow.choices
      value: optionRow.empty ? "" : String(optionRow.option.value)
      changed: optionRow.changed
      onPicked: function(next) { optionRow.chosen(next) }
      onResetRequested: optionRow.resetRequested()
    }
  }

  Component {
    id: pickerComponent
    Local.PickerRow {
      label: optionRow.label
      description: optionRow.description
      options: optionRow.choices
      value: optionRow.empty ? "" : String(optionRow.option.value)
      changed: optionRow.changed
      onPicked: function(next) { optionRow.chosen(next) }
      onResetRequested: optionRow.resetRequested()
    }
  }

  // Any number of a list. The option has a line of its own, which carries the
  // way back, and the list is switches under it.
  Component {
    id: severalComponent
    Column {
      id: several
      readonly property var picked: Array.isArray(optionRow.option.value)
        ? optionRow.option.value.map(String) : []
      readonly property bool allHidden: {
        if (!heading.searchHidden) return false
        for (let i = 0; i < switches.count; i++) {
          let row = switches.itemAt(i) as Local.NavRow
          if (row && !row.searchHidden) return false
        }
        return true
      }
      onAllHiddenChanged: optionRow.severalHidden = allHidden
      spacing: Style.space(14)

      Local.SettingRow {
        id: heading
        label: optionRow.label
        description: optionRow.description
        changed: optionRow.changed
        onResetRequested: optionRow.resetRequested()

        Text {
          textFormat: Text.PlainText
          anchors.right: parent.right
          text: several.picked.length === 0 ? String(optionRow.option.none || "")
            : Local.Strings.tn("ui.optionRow.picked", several.picked.length).arg(several.picked.length)
          color: Local.Palette.muted
          font.family: Local.Palette.fontFamily
          font.pixelSize: Style.font.caption
        }
      }

      Repeater {
        id: switches
        model: optionRow.choices.length
        delegate: Local.SwitchRow {
          id: choiceSwitch
          required property int index
          readonly property var choice: optionRow.choices[index] || ({})
          label: String(choice.label || "")
          description: String(choice.description || "")
          checked: several.picked.indexOf(choice.value) !== -1
          onRequested: function(next) {
            var rest = several.picked.filter(function(one) { return one !== choiceSwitch.choice.value })
            if (next) rest.push(choiceSwitch.choice.value)
            optionRow.chosen(rest)
          }
        }
      }
    }
  }
}
