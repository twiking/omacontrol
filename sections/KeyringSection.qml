pragma ComponentBehavior: Bound
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../ui" as Ui

Ui.SectionBody {
  id: page
  required property var app

  readonly property var keyring: app.keyring
  readonly property var snapshot: keyring.snapshot
  readonly property var collection: snapshot
    ? snapshot.collections.find(ring => ring.path === snapshot.collection) || null : null
  readonly property var entries: snapshot ? snapshot.entries : []
  readonly property var entry: entries.find(item => item.path === entryPath) || null
  readonly property bool listing: entry === null && editor === ""
  readonly property bool canEdit: collection !== null && !collection.locked && !keyring.busy
  readonly property bool wantsName: editor === "add" || editor === "rename"
  readonly property bool wantsPassword: editor === "add" || editor === "replace"
  readonly property bool validName: nameField.text.trim() !== "" && nameField.text.length <= 256
    && (editor !== "rename" || (entry !== null && nameField.text.trim() !== entry.label))
  readonly property bool validPassword: passwordField.text !== "" && passwordField.text.length <= 4096

  property string entryPath: ""
  property string editor: ""
  property bool saved: false

  LayoutMirroring.enabled: Commons.I18n ? Commons.I18n.rightToLeft : false
  LayoutMirroring.childrenInherit: true

  headerTitle: editor === "add" ? Ui.Strings.t("keyring.addEntry")
    : editor === "rename" ? Ui.Strings.t("keyring.renameEntry")
    : editor === "replace" ? Ui.Strings.t("keyring.replacePassword")
    : entry !== null ? Ui.Strings.t("keyring.entry") : ""
  headerBack: !listing
  onHeaderBackTriggered: {
    if (page.editor !== "") page.closeEditor()
    else page.entryPath = ""
  }

  function entryName(item) {
    return item.label || Ui.Strings.t("keyring.unnamedEntry")
  }

  function itemRef(item) {
    return { item: item.path, revision: item.revision, currentLabel: item.label }
  }

  function edit(action) {
    closeEditor()
    saved = false
    editor = action
    if (action === "rename") nameField.text = entry.label
    Qt.callLater(focusEditor)
  }

  function focusEditor() {
    if (wantsName) nameField.focusInput()
    else if (wantsPassword) passwordField.focusInput()
  }

  function closeEditor() {
    editor = ""
    nameField.clearInput()
    passwordField.clearInput()
  }

  function save() {
    if (!canEdit || editor === "" || (wantsName && !validName) || (wantsPassword && !validPassword)) return
    if (editor !== "add" && (entry === null || entry.locked)) return

    const data = editor === "add" ? {} : itemRef(entry)
    if (wantsName) data.label = nameField.text
    if (wantsPassword) data.password = passwordField.text
    if (keyring.change(editor, data)) passwordField.clearInput()
  }

  function deleteEntry() {
    const source = keyring
    const target = itemRef(entry)
    const owner = snapshot.owner
    const ring = snapshot.collection
    app.askConfirm(Ui.Strings.t("keyring.deleteQuestion").arg(entryName(entry)), Ui.Strings.t("keyring.deleteEntry"), function() {
      if (source.snapshot && source.snapshot.owner === owner && source.snapshot.collection === ring)
        source.change("delete", target)
    })
  }

  function errorText() {
    switch (keyring.error) {
    case "": return ""
    case "unavailable": return Ui.Strings.t("keyring.unavailable")
    case "locked": return Ui.Strings.t("keyring.lockedDuringEdit")
    case "changed": return Ui.Strings.t("keyring.changedElsewhere")
    case "cancelled": return Ui.Strings.t("keyring.cancelled")
    case "invalid": return Ui.Strings.t("keyring.invalidRequest")
    case "tooManyCollections": return Ui.Strings.t("keyring.tooManyKeyrings")
    case "uncertain": return Ui.Strings.t("keyring.unconfirmed")
    default: return Ui.Strings.t("keyring.failed")
    }
  }

  // Drafts belong to an open page and one selected item.
  Connections {
    target: page.keyring
    function onActiveChanged() {
      if (page.keyring.active) return
      page.closeEditor()
      page.entryPath = ""
      page.saved = false
    }
    function onSaved(action) {
      if (action === "delete") page.entryPath = ""
      if (action === "add" || action === "rename" || action === "replace") {
        page.closeEditor()
        page.saved = true
      }
    }
    function onOperationChanged() {
      if (page.keyring.operation !== "" && page.keyring.operation !== "list") page.saved = false
    }
  }

  onSnapshotChanged: {
    const ring = snapshot && snapshot.collections.find(item => item.path === snapshot.collection)
    const stillHasEntry = snapshot && snapshot.entries.some(item => item.path === entryPath)
    if (!stillHasEntry) entryPath = ""
    if (editor !== "" && (!ring || ring.locked || (editor !== "add" && !stillHasEntry))) closeEditor()
  }

  component PageText: Text {
    width: page.width
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    font.family: Ui.Palette.fontFamily
    font.pixelSize: Style.fontToken("body", Style.fontBaseSize)
    color: Ui.Palette.muted
  }

  PageText {
    text: page.errorText()
    visible: text !== ""
    color: Ui.Palette.urgent
  }

  PageText {
    text: page.keyring.busy ? (page.keyring.operation === "list" ? Ui.Strings.t("window.loading") : Ui.Strings.t("window.applying"))
      : page.saved && page.keyring.error === "" ? Ui.Strings.t("keyring.saved") : ""
    visible: text !== ""
  }

  Ui.SettingGroup {
    visible: page.listing && !searchEmpty

    Ui.ActionRow {
      label: Ui.Strings.t("keyring.keyrings")
      description: page.snapshot && page.snapshot.collections.length === 0 ? Ui.Strings.t("keyring.noKeyrings") : ""
      buttonText: Ui.Strings.t("keyring.refresh")
      actionEnabled: !page.keyring.busy
      onTriggered: page.keyring.refresh()
    }

    Repeater {
      model: page.snapshot ? page.snapshot.collections : []

      delegate: Ui.PickableRow {
        id: ring
        required property var modelData
        label: ring.modelData.label || (ring.modelData.session ? Ui.Strings.t("keyring.session") : Ui.Strings.t("keyring.unnamedKeyring"))
        detail: ring.modelData.locked ? Ui.Strings.t("keyring.locked") : ""
        enabled: !page.keyring.busy
        selected: page.snapshot !== null && ring.modelData.path === page.snapshot.collection
        onPicked: if (enabled && !selected) {
          page.saved = false
          page.keyring.read(ring.modelData.path, "")
        }
      }
    }

    Ui.ActionRow {
      visible: page.collection !== null && (!page.collection.session || page.collection.locked) && !searchHidden
      label: page.collection && page.collection.locked ? Ui.Strings.t("keyring.locked") : Ui.Strings.t("keyring.unlocked")
      buttonText: page.collection && page.collection.locked ? Ui.Strings.t("keyring.unlock") : Ui.Strings.t("keyring.lock")
      actionEnabled: !page.keyring.busy
      onTriggered: page.keyring.change(page.collection.locked ? "unlock" : "lock", {})
    }
  }

  Ui.SettingGroup {
    visible: page.listing && page.collection !== null && !page.collection.locked && !searchEmpty
    title: Ui.Strings.t("keyring.entries")
    note: page.snapshot && page.snapshot.truncated ? Ui.Strings.t("keyring.moreEntries") : ""

    Ui.ActionRow {
      label: Ui.Strings.t("keyring.addEntry")
      buttonText: Ui.Strings.t("common.add")
      actionEnabled: page.canEdit
      onTriggered: page.edit("add")
    }

    Ui.TextRow {
      label: Ui.Strings.t("keyring.filterEntries")
      value: page.snapshot ? page.snapshot.query : ""
      enabled: page.canEdit
      onCommitted: function(value) {
        if (!page.canEdit) return
        page.saved = false
        page.keyring.read(page.snapshot.collection, value.trim().slice(0, 256))
      }
    }

    Ui.DataTable {
      enabled: page.canEdit
      navigable: true
      emptyNote: page.snapshot && page.snapshot.query !== "" ? Ui.Strings.t("keyring.noMatches") : Ui.Strings.t("keyring.noEntries")
      columns: [
        { title: Ui.Strings.t("common.name"), weight: 3 },
        { title: Ui.Strings.t("keyring.modified"), weight: 1 }
      ]
      rows: page.entries.map(item => ({ cells: [
        { text: page.entryName(item), tag: item.locked ? Ui.Strings.t("keyring.locked") : "" },
        { text: item.modified > 0 ? new Date(item.modified * 1000).toLocaleString(Ui.Strings.locale, Locale.ShortFormat) : "" }
      ] }))
      onActivated: function(index) {
        if (page.canEdit && page.entries[index]) {
          page.saved = false
          page.entryPath = page.entries[index].path
        }
      }
    }
  }

  Ui.SettingGroup {
    visible: page.entry !== null && !searchEmpty

    PageText {
      width: parent ? parent.width : 0
      text: page.entry ? page.entryName(page.entry) : ""
      font.bold: true
      color: Ui.Palette.foreground
    }

    Ui.ActionRow {
      visible: page.entry !== null && page.editor === "" && page.entry.locked && !searchHidden
      label: Ui.Strings.t("keyring.entryLocked")
      buttonText: Ui.Strings.t("keyring.unlock")
      actionEnabled: page.canEdit
      onTriggered: page.keyring.change("unlock", page.itemRef(page.entry))
    }

    Ui.ActionRow {
      visible: page.entry !== null && page.editor === "" && !page.entry.locked && !searchHidden
      label: Ui.Strings.t("keyring.renameEntry")
      buttonText: Ui.Strings.t("common.edit")
      actionEnabled: page.canEdit
      onTriggered: page.edit("rename")
    }

    Ui.ActionRow {
      visible: page.entry !== null && page.editor === "" && !page.entry.locked && !searchHidden
      label: Ui.Strings.t("keyring.replacePassword")
      buttonText: Ui.Strings.t("common.edit")
      actionEnabled: page.canEdit
      onTriggered: page.edit("replace")
    }

    Ui.ActionRow {
      visible: page.entry !== null && page.editor === "" && !page.entry.locked && !searchHidden
      label: Ui.Strings.t("keyring.deleteEntry")
      buttonText: Ui.Strings.t("common.remove")
      actionEnabled: page.canEdit
      onTriggered: page.deleteEntry()
    }
  }

  Item {
    id: formBody
    visible: page.editor !== ""
    width: page.width
    implicitHeight: form.implicitHeight

    Ui.NavCursor {
      anchors.fill: formBody
      navBlocking: nameField.inputFocused || passwordField.inputFocused
      onNavActivate: page.focusEditor()
    }

    Column {
      id: form
      width: formBody.width
      spacing: Style.space(14)
      Keys.onEscapePressed: page.closeEditor()

      PageText {
        width: form.width
        visible: page.editor === "replace"
        text: Ui.Strings.t("keyring.replaceDescription")
      }

      Ui.FormField {
        id: nameField
        visible: page.wantsName
        label: Ui.Strings.t("common.name")
        maximumLength: 257
        error: text.length > 256 ? Ui.Strings.t("keyring.nameTooLong") : ""
        onAccepted: page.wantsPassword ? passwordField.focusInput() : page.save()
      }

      Ui.FormField {
        id: passwordField
        visible: page.wantsPassword
        label: Ui.Strings.t("keyring.newPassword")
        password: true
        maximumLength: 4097
        error: text.length > 4096 ? Ui.Strings.t("keyring.passwordTooLong") : ""
        onAccepted: page.save()
      }

      Row {
        spacing: Style.space(8)

        Button {
          text: Ui.Strings.t("ui.textRow.save")
          bordered: true
          foreground: Ui.Palette.foreground
          accent: Ui.Palette.accent
          fontFamily: Ui.Palette.fontFamily
          enabled: page.canEdit && (!page.wantsName || page.validName) && (!page.wantsPassword || page.validPassword)
          onClicked: page.save()
        }

        Button {
          text: Ui.Strings.t("common.cancel")
          foreground: Ui.Palette.foreground
          accent: Ui.Palette.accent
          fontFamily: Ui.Palette.fontFamily
          onClicked: page.closeEditor()
        }
      }
    }
  }
}
