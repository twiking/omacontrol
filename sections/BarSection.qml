pragma ComponentBehavior: Bound
import QtQuick
import qs.Commons
import qs.Ui
import "../ui" as Ui

// Injected by the window when the page is loaded: the state every
// row reads, and the calls every control makes.
Ui.SectionBody {
  id: page
  property var app: null

  readonly property var layout: (app.barState.layout !== undefined ? app.barState.layout : ({}))

  function widgets(section) {
    var list = layout[section]
    return list !== undefined && list !== null ? list : []
  }

  // Widths, in step with the ids above: a spacer is nothing but its width, so
  // its row cannot describe itself without this. Null everywhere else.
  readonly property var layoutSizes: (app.barState.sizes !== undefined ? app.barState.sizes : ({}))
  function sizeAt(section, index) {
    var list = layoutSizes[section]
    var size = list !== undefined && list !== null ? list[index] : null
    return size === undefined || size === null ? -1 : Number(size)
  }

  // Blank space is the one bar widget you add rather than own — its manifest
  // allows more than one — so it is added to a section here and removed from
  // it, and never sits in the Disabled group waiting to come back.
  readonly property string spacerId: "omarchy.spacer"

  // One width for every row's controls, so the names after them line up down
  // the whole page. Wide enough in English for the longest set — two arrows,
  // Move and Disable — and as much wider as the longest set turns out to be in
  // a language with longer words for them, or the buttons run over the name.
  property real widestControls: 0
  readonly property real controlsWidth: Math.max(Style.space(200), widestControls)

  // The bar's sections in the order Omarchy draws them (4.5+). centerBegin and
  // centerEnd hang off either edge of the centred group; tray lives inside the
  // tray widget's drawer. An older bar has three and draws nothing in the
  // others, so one of those is listed only to get a widget out of it.
  readonly property bool split: app.barState.split !== false
  function drawn(key) { return split || ["left", "center", "right"].indexOf(key) !== -1 }
  readonly property var sections: [
    { key: "left", title: Ui.Strings.t("bar.left") },
    { key: "centerBegin", title: Ui.Strings.t("bar.centerBegin") },
    { key: "center", title: Ui.Strings.t("bar.center") },
    { key: "centerEnd", title: Ui.Strings.t("bar.centerEnd") },
    { key: "right", title: Ui.Strings.t("bar.right") },
    { key: "tray", title: Ui.Strings.t("bar.tray") }
  ].filter(function(s) { return page.drawn(s.key) || page.widgets(s.key).length > 0 })
  readonly property var places: sections.filter(function(s) { return page.drawn(s.key) })
  readonly property var sectionKeys: sections.map(function(s) { return s.key })
  function sectionTitle(key) {
    for (let i = 0; i < sections.length; i++)
      if (sections[i].key === key) return sections[i].title
    return key
  }

  // The bar stores ids; the plugin list is where everything else is.
  function plugin(id) {
    var list = app.plugins
    for (let i = 0; i < list.length; i++)
      if (list[i].id === id) return list[i]
    return null
  }
  function widgetName(id) {
    var found = plugin(id)
    return found !== null ? found.name : id
  }

  // ---------------- one widget's options -----------------------------------
  readonly property var openWidget: app.widgetAsked
  readonly property var openOptions: app.widgetLive !== null ? app.widgetLive.options : []
  property var cameFrom: null

  headerTitle: openWidget !== null ? widgetName(openWidget.id) : ""
  headerBack: openWidget !== null
  onHeaderBackTriggered: {
    // A field commits when it loses the keyboard, and has to do it while
    // there is still a widget to commit to.
    app.navTakeFocus()
    app.closeWidgetOptions()
    app.leaveView(cameFrom)
  }
  function openOptionsOf(section, index, id) {
    cameFrom = app.enterView()
    app.openWidgetOptions(section, index, id)
  }
  Component.onDestruction: if (app) app.closeWidgetOptions()

  Ui.SettingGroup {
    visible: !searchEmpty && page.openWidget !== null

    Repeater {
      // By count and not by the list: a new list after every write would take
      // the field being typed into away with the row it is in.
      model: page.openOptions.length
      delegate: Ui.OptionRow {
        id: optionRow
        required property int index
        option: page.openOptions[index] || ({})
        onChosen: function(next) { page.app.setWidgetOption(optionRow.option.key, next) }
        onCleared: page.app.setWidgetOption(optionRow.option.key, undefined)
        onResetRequested: page.app.resetSetting("bar-widget:" + page.openWidget.id + ":" + optionRow.option.key)
      }
    }
  }

  // The bars there are to choose from. Omarchy ships one, and a plugin can
  // bring another.
  readonly property var bars: (app.plugins || []).filter(function(one) {
    return (one.kinds || []).indexOf("bar") !== -1
  }).map(function(one) { return { value: one.id, label: one.name } })

  Ui.SettingGroup {
    title: Ui.Strings.t("bar.placement")
    visible: !searchEmpty && page.openWidget === null

    Ui.SwitchRow {
      label: Ui.Strings.t("bar.show")
      checked: page.app.barState.visible !== false
      onRequested: function(next) { page.app.set("bar-visible", next) }
      changed: page.app.isChanged("bar-visible")
      onResetRequested: page.app.resetSetting("bar-visible")
    }

    Ui.PickerRow {
      visible: !searchHidden && page.bars.length > 1
      label: Ui.Strings.t("bar.activeBar")
      value: page.app.barState.id !== undefined ? String(page.app.barState.id) : "omarchy.bar"
      options: page.bars
      onPicked: function(next) { page.app.set("bar-id", next) }
      changed: page.app.isChanged("bar-id")
      onResetRequested: page.app.resetSetting("bar-id")
    }

    Ui.PickerRow {
      label: Ui.Strings.t("bar.position")
      value: page.app.barState.position !== undefined ? String(page.app.barState.position) : "top"
      options: [
        { value: "top", label: Ui.Strings.t("bar.positionTop") },
        { value: "bottom", label: Ui.Strings.t("bar.positionBottom") },
        { value: "left", label: Ui.Strings.t("bar.positionLeft") },
        { value: "right", label: Ui.Strings.t("bar.positionRight") }
      ]
      onPicked: function(next) { page.app.set("bar-position", next) }
      changed: page.app.isChanged("bar-position")
      onResetRequested: page.app.resetSetting("bar-position")
    }

    Ui.PickerRow {
      label: Ui.Strings.t("bar.background")
      description: Ui.Strings.t("bar.backgroundDescription")
      value: page.app.barState.background !== undefined ? String(page.app.barState.background) : "none"
      // Named as Omarchy's own menu names them; none is what it stores for clear.
      options: [
        { value: "opaque", label: Ui.Strings.t("bar.opaque") },
        { value: "glassy", label: Ui.Strings.t("bar.glassy") },
        { value: "none", label: Ui.Strings.t("bar.clear") }
      ].filter(function(one) { return page.split || one.value !== "glassy" })
      onPicked: function(next) { page.app.set("bar-background", next) }
      changed: page.app.isChanged("bar-background")
      onResetRequested: page.app.resetSetting("bar-background")
    }
  }

  // Every bar widget appears once on this page: under the section it sits in,
  // or — if it is disabled — in the group at the foot. A list of switches
  // beside the section lists would have named each widget twice and left
  // the reader to work out which of the two lists to believe.
  readonly property var barWidgets: {
    var all = app.plugins !== undefined ? app.plugins : []
    var out = []
    for (let i = 0; i < all.length; i++)
      if ((all[i].kinds || []).indexOf("bar-widget") !== -1) out.push(all[i])
    return out
  }

  function inBar(id) {
    var keys = sectionKeys
    for (let s = 0; s < keys.length; s++) {
      let list = widgets(keys[s])
      for (let i = 0; i < list.length; i++)
        if (String(list[i]) === String(id)) return true
    }
    return false
  }

  // A widget there can be two of can be in the bar and here as well: one copy
  // on, and one put aside with settings of its own. So can a command or a file
  // of the reader's own, which no plugin list knows the name of.
  readonly property var asideIds: (app.barState.hidden || []).filter(function(one) {
    var known = page.plugin(one.id)
    return known !== null ? known.multiple === true : one.custom === true
  }).map(function(one) { return one.id })
  readonly property var offWidgets: barWidgets.filter(function(widget) {
    return widget.id !== page.spacerId
      && (!page.inBar(widget.id) || page.asideIds.indexOf(widget.id) !== -1)
  }).concat(asideIds.filter(function(id) { return page.plugin(id) === null })
    .map(function(id) { return { id: id, name: id } })).sort(function(a, b) { return String(a.name).localeCompare(String(b.name)) })

  // ---------------- layout -------------------------------------------------
  // One group per section, in the order the bar draws them. A widget moves
  // sideways between sections and up or down within one, which is the whole
  // vocabulary the bar has: there is no position beyond which section and
  // which place in it.
  Repeater {
    model: page.sections

    delegate: Ui.SettingGroup {
      id: sectionGroup
      required property var modelData
      readonly property string sectionKey: modelData.key
      title: modelData.title
      visible: !searchEmpty && page.openWidget === null
      note: page.widgets(modelData.key).length === 0 ? Ui.Strings.t("bar.nothingHere") : ""

      Repeater {
        model: page.widgets(sectionGroup.modelData.key)
        delegate: Ui.SettingRow {
          id: widgetRow
          required property var modelData
          required property int index
          readonly property string section: sectionGroup.sectionKey
          readonly property int total: page.widgets(section).length
          // An entry with no id is one the bar skips. It keeps its place in the
          // list, since every edit here is by place.
          visible: !searchHidden && String(modelData) !== ""

          readonly property bool isSpacer: String(modelData) === page.spacerId
          readonly property var about: page.plugin(modelData)
          readonly property bool hasOptions: about !== null && about.options === true
          function openOptions() { page.openOptionsOf(section, index, String(modelData)) }
          onNavActivate: if (hasOptions) openOptions()

          // A width takes a state refresh to come back, so two presses inside
          // that window would both compute from the same stale number and the
          // second would be swallowed. What was asked for stands until the
          // answer arrives.
          readonly property int size: page.sizeAt(section, index)
          property int pending: -1
          readonly property int effective: pending >= 0 ? pending : size
          onSizeChanged: if (size === pending) pending = -1

          function setSize(next) {
            var wanted = Math.max(0, Math.min(400, next))
            if (wanted === effective) return
            // Not taken while the bar is moving, and then nothing is on its way.
            if (page.app.run(["bar", "spacer", "size", section, String(index), String(wanted)]))
              pending = wanted
          }

          label: isSpacer ? Ui.Strings.t("bar.spacer") : page.widgetName(modelData)
          // The width was the description while there was nowhere else to
          // say it. The slider reads it out now, so the row says what every
          // other row in the list says: which widget this is.
          description: modelData

          // The width is the only thing a spacer has, so the cursor edits it
          // directly rather than making the reader reach for the buttons.
          navKeys: isSpacer ? [{ key: "←→", label: Ui.Strings.t("common.width") }]
            : hasOptions ? [{ key: "↵", label: Ui.Strings.t("bar.options") }] : []
          onNavStep: function(delta) {
            if (widgetRow.isSpacer) widgetRow.setSize(widgetRow.effective + delta * 4)
          }

          // Which section a widget belongs to is one decision, so it is one
          // button: Move asks, and the sections it is not in answer.
          property bool choosing: false
          readonly property var elsewhere: page.sectionKeys.filter(function(s) {
            // The tray's drawer is inside the tray, so it cannot hold it.
            return s !== widgetRow.section && page.drawn(s)
              && !(s === "tray" && widgetRow.about !== null && widgetRow.about.tray === true)
          })

          // Everything you can do to a row sits in front of its name, in the
          // order you reach for it: where it sits, then which section, then
          // whether it is in the bar at all. One width for the lot, so every
          // name in the list starts in the same place.
          leadingWidth: page.controlsWidth
          leading: Row {
            id: widgetButtons
            spacing: Style.space(6)
            // Every one of these names the widget by its place, and until the
            // bar has been read again the places here are the old ones.
            enabled: !page.app.barMoving
            // Not while it is asking where to: the sections take the name's room
            // for as long as the question stands.
            onImplicitWidthChanged: if (!widgetRow.choosing)
              page.widestControls = Math.max(page.widestControls, implicitWidth)

            // Its place within the section is a straight nudge.
            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: !widgetRow.choosing
              enabled: widgetRow.index > 0
              opacity: enabled ? 1 : 0.35
              text: "\uf062"
              bordered: true
              foreground: Ui.Palette.foreground
              accent: Ui.Palette.accent
              fontFamily: Ui.Palette.fontFamily
              fontSize: Style.font.caption
              onClicked: page.app.run(["bar", "shift-at", widgetRow.section, String(widgetRow.index),
                                       "up", String(widgetRow.modelData)])
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: !widgetRow.choosing
              enabled: widgetRow.index < widgetRow.total - 1
              opacity: enabled ? 1 : 0.35
              text: "\uf063"
              bordered: true
              foreground: Ui.Palette.foreground
              accent: Ui.Palette.accent
              fontFamily: Ui.Palette.fontFamily
              fontSize: Style.font.caption
              onClicked: page.app.run(["bar", "shift-at", widgetRow.section, String(widgetRow.index),
                                       "down", String(widgetRow.modelData)])
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: !widgetRow.choosing
              opacity: enabled ? 1 : 0.35
              text: Ui.Strings.t("bar.move")
              bordered: true
              foreground: Ui.Palette.foreground
              accent: Ui.Palette.accent
              fontFamily: Ui.Palette.fontFamily
              fontSize: Style.font.caption
              onClicked: widgetRow.choosing = true
            }

            // Which section a widget belongs to is one decision, so it is one
            // button: Move asks, and the sections it is not in answer.
            Repeater {
              model: widgetRow.choosing ? widgetRow.elsewhere : []
              delegate: Button {
                required property var modelData
                anchors.verticalCenter: widgetButtons.verticalCenter
                opacity: enabled ? 1 : 0.35
                text: page.sectionTitle(modelData)
                bordered: true
                foreground: Ui.Palette.foreground
                accent: Ui.Palette.accent
                fontFamily: Ui.Palette.fontFamily
                fontSize: Style.font.caption
                // The move goes first and the buttons close after it. Closing
                // them empties this Repeater's model, which destroys this
                // delegate and invalidates the context every id in here is
                // resolved through — `page` included, so the line that did the
                // work came after the line that took away its ability to do it,
                // and the move was silently dropped.
                //
                // By place, not by id: two spacers in a section are the same
                // id twice, and only where they sit tells them apart. The id
                // rides along to be checked against the slot.
                onClicked: {
                  page.app.run(["bar", "move-at", widgetRow.section, String(widgetRow.index),
                                modelData, String(widgetRow.modelData)])
                  widgetRow.choosing = false
                }
              }
            }

            // Asking and then thinking better of it has to be possible.
            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: widgetRow.choosing
              text: "\uf00d"
              bordered: true
              foreground: Ui.Palette.foreground
              accent: Ui.Palette.accent
              fontFamily: Ui.Palette.fontFamily
              fontSize: Style.font.caption
              onClicked: widgetRow.choosing = false
            }

            // A spacer is removed rather than disabled: there is nothing of it
            // to keep, and nothing waiting in the Disabled group to come back.
            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: widgetRow.isSpacer && !widgetRow.choosing
              opacity: enabled ? 1 : 0.35
              text: Ui.Strings.t("common.remove")
              bordered: true
              foreground: Ui.Palette.foreground
              accent: Ui.Palette.accent
              fontFamily: Ui.Palette.fontFamily
              fontSize: Style.font.caption
              onClicked: page.app.run(["bar", "spacer", "remove", widgetRow.section, String(widgetRow.index)])
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: !widgetRow.isSpacer && !widgetRow.choosing
              opacity: enabled ? 1 : 0.35
              text: Ui.Strings.t("bar.disable")
              bordered: true
              foreground: Ui.Palette.foreground
              accent: Ui.Palette.accent
              fontFamily: Ui.Palette.fontFamily
              fontSize: Style.font.caption
              onClicked: page.app.run(["bar", "disable-at", widgetRow.section, String(widgetRow.index),
                                       String(widgetRow.modelData)])
            }
          }

          Button {
            anchors.right: parent.right
            visible: widgetRow.hasOptions && !widgetRow.choosing
            text: Ui.Strings.t("bar.options")
            bordered: true
            foreground: Ui.Palette.foreground
            accent: Ui.Palette.accent
            fontFamily: Ui.Palette.fontFamily
            fontSize: Style.font.caption
            onClicked: widgetRow.openOptions()
          }

          // The width is read and set the way every other number in this
          // window is: the slider fills the control side of the row and says
          // what it is worth beside it, the same shape NumberRow gives a
          // setting on any other page. It is a value, not something you do to
          // the row, so it stays on the right while the controls lead.
          Row {
            width: parent.width
            visible: widgetRow.isSpacer && !widgetRow.choosing
            enabled: !page.app.barMoving
            opacity: enabled ? 1 : 0.35
            spacing: Style.space(10)

            // Written when the drag ends, like every other slider here, so
            // crossing the row is one write rather than a hundred.
            PanelSlider {
              id: widthSlider
              width: parent.width - widthReadout.width - Style.space(10)
              anchors.verticalCenter: parent.verticalCenter
              integer: true
              step: 2
              minimum: 0
              maximum: 400
              value: widgetRow.effective
              onReleased: function(next) { widgetRow.setSize(next) }
            }

            Text {
              id: widthReadout
              textFormat: Text.PlainText
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(76)
              horizontalAlignment: Text.AlignRight
              text: (widthSlider.dragging ? Math.round(widthSlider.liveValue) : widgetRow.effective) + " px"
              color: Ui.Palette.muted
              font.family: Ui.Palette.fontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }
      }

    }
  }

  // One row rather than one under each section: three of these said the same
  // thing three times, and where a spacer goes is a question the row can ask
  // once it is pressed — the same way Move asks it.
  Ui.SettingGroup {
    visible: !searchEmpty && page.openWidget === null

    Ui.PlaceRow {
      label: Ui.Strings.t("bar.addSpacer")
      description: Ui.Strings.t("bar.addSpacerDescription")
      buttonText: Ui.Strings.t("common.add")
      places: page.places
      // The same column as the rows above, so this name lines up with theirs.
      leadingWidth: page.controlsWidth
      onPicked: function(place) { page.app.run(["bar", "spacer", "add", place]) }
    }

    // The widgets the bar can have two of, once it has one. Before that, the
    // way to the first is Enable, further down.
    Repeater {
      model: page.barWidgets.filter(function(widget) {
        return widget.multiple === true && widget.id !== page.spacerId && page.inBar(widget.id)
      })
      delegate: Ui.PlaceRow {
        id: anotherRow
        required property var modelData
        label: Ui.Strings.t("bar.addAnother").arg(String(modelData.name))
        buttonText: Ui.Strings.t("common.add")
        places: page.places
        leadingWidth: page.controlsWidth
        onPicked: function(place) { page.app.run(["bar", "add", place, String(anotherRow.modelData.id)]) }
      }
    }
  }

  // Not settings, but the other half of the layout: what the bar could show
  // and does not.
  Ui.SettingGroup {
    rowSpacing: Style.space(2)
    visible: !searchEmpty && page.openWidget === null
    title: Ui.Strings.t("bar.disabled")
    note: page.offWidgets.length === 0
      ? Ui.Strings.t("bar.allInBar")
      : Ui.Strings.t("bar.disabledNote")

    Repeater {
      model: page.offWidgets

      delegate: Ui.WidgetRow {
        required property var modelData
        buttonText: Ui.Strings.t("bar.enable")
        label: String(modelData.name)
        detail: String(modelData.id)
        onTriggered: page.app.run(["bar", "enable", String(modelData.id)])
      }
    }
  }

  Ui.SettingGroup {
    visible: !searchEmpty && page.openWidget === null

    Ui.ActionRow {
      label: Ui.Strings.t("bar.defaults")
      description: Ui.Strings.t("bar.defaultsDescription")
      buttonText: Ui.Strings.t("bar.defaultsRestore")
      onTriggered: page.app.askConfirm(Ui.Strings.t("bar.defaultsQuestion"),
        Ui.Strings.t("bar.defaultsRestore"), function() { page.app.run(["bar", "defaults"]) })
    }
  }
}
