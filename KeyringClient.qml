import QtQuick
import Quickshell.Io

QtObject {
  id: client

  required property string helperPath
  required property bool active

  property var snapshot: null
  property string error: ""
  property string operation: ""
  property bool prompting: false
  property string pendingInput: ""
  property var pendingReply: null
  readonly property bool busy: operation !== "" || transport.running

  signal saved(string action)

  function read(collection, query) {
    if (!active || busy) return false
    error = ""
    return send("list", { collection: collection, query: query })
  }

  function refresh() {
    return read(snapshot ? snapshot.collection : "", snapshot ? snapshot.query : "")
  }

  function change(action, details) {
    if (!active || busy || !snapshot || snapshot.collection === "") return false
    error = ""
    return send(action, Object.assign({
      owner: snapshot.owner,
      collection: snapshot.collection
    }, details))
  }

  function send(action, fields) {
    pendingInput = JSON.stringify(Object.assign({ action: action }, fields))
    operation = action
    transport.stdinEnabled = true
    transport.running = true
    return true
  }

  function finish() {
    if (transport.running) return

    const action = operation
    const reply = pendingReply
    pendingInput = ""
    pendingReply = null
    operation = ""
    promptDelay.stop()
    prompting = false

    if (!active) return
    if (action === "") {
      // Reopened before the old process finished stopping.
      refresh()
    } else if (action === "list") {
      if (reply && reply.snapshot) snapshot = reply.snapshot
      else {
        snapshot = null
        error = error || (reply && reply.error ? reply.error : "failed")
      }
    } else {
      if (reply && reply.ok === true) saved(action)
      else error = reply && reply.error ? reply.error : "uncertain"
      // A failed refresh is separate from a write that already succeeded.
      send("list", { collection: snapshot.collection, query: snapshot.query })
    }
  }

  onActiveChanged: {
    if (active) Qt.callLater(client.refresh)
    else {
      operation = ""
      error = ""
      snapshot = null
      pendingInput = ""
      pendingReply = null
      promptDelay.stop()
      prompting = false
      if (transport.running) transport.running = false
    }
  }

  property Timer promptDelay: Timer {
    // Most providers complete add/delete/lock immediately. Yield the overlay
    // only if a call that can prompt is still waiting.
    interval: 300
    onTriggered: if (client.active && client.operation !== "") client.prompting = true
  }

  property Process transport: Process {
    command: ["/usr/bin/bash", client.helperPath, "keyring"]

    onStarted: {
      if (client.active && client.pendingInput !== "") write(client.pendingInput)
      client.pendingInput = ""
      stdinEnabled = false
    }

    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(line) {
        if (!client.active || client.operation === "" || line.length > 640 * 1024) return
        try {
          const response = JSON.parse(line)
          if (!response || typeof response !== "object") return
          if (response.mayPrompt === true) client.promptDelay.restart()
          else client.pendingReply = response
        } catch (e) {
          // An incomplete result is handled as a failed read or unconfirmed write.
        }
      }
    }

    onRunningChanged: if (!running) Qt.callLater(client.finish)
  }
}
