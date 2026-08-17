import QtQuick
import Quickshell.Io
import "PopoverModel.js" as PopoverModel

// Mounted once per shell session. Bar widgets are mounted once per monitor,
// so the SDK process and its per-process 1Password authorization belong here.
QtObject {
  id: root

  property bool loading: false
  property bool actionPending: false
  property bool needsConfiguration: false
  property bool hasSnapshot: false
  property string accountName: ""
  property var items: []
  property bool fieldsLoading: false
  property var fields: []
  property var activeItem: null
  property string fieldsError: ""
  property string errorMessage: ""
  property string statusMessage: ""
  property bool bridgeReady: false
  property int nextRequestId: 1
  property int activeFieldsRequestId: 0
  property var queuedRequests: []
  property var requestKinds: ({})

  readonly property string helperPath: Qt.resolvedUrl("bin/op-popover").toString().replace(/^file:\/\//, "")

  signal actionSucceeded(string message)
  signal itemsUpdated(var rows)
  signal fieldsLoaded(var rows)

  function replaceItems(rows) {
    items = rows || []
    itemsUpdated(items)
  }

  function refresh() {
    if (loading) return
    loading = true
    needsConfiguration = false
    errorMessage = ""
    statusMessage = "Refreshing logins; approve 1Password if prompted…"
    sendBridgeRequest("list", { command: "list" })
  }

  function invalidate() {
    hasSnapshot = false
    needsConfiguration = false
    accountName = ""
    replaceItems([])
    fieldsLoading = false
    activeFieldsRequestId = 0
    fields = []
    activeItem = null
    fieldsError = ""
    errorMessage = ""
    statusMessage = ""
  }

  function loadFields(row) {
    if (!row || actionPending) return
    activeItem = {
      itemId: row.itemId,
      vaultId: row.vaultId,
      title: row.title,
      username: row.username || "",
      vault: row.vault || "",
      domain: row.domain || "",
      subtitle: row.subtitle || "",
      url: row.url
    }
    fields = []
    fieldsError = ""
    fieldsLoading = true
    statusMessage = "Loading fields…"
    activeFieldsRequestId = sendBridgeRequest("fields", {
      command: "fields",
      itemId: row.itemId,
      vaultId: row.vaultId
    })
  }

  function copySelectedField(field) {
    if (!field || !activeItem || actionPending) return
    actionPending = true
    fieldsError = ""
    statusMessage = "Copying " + field.label + "…"
    sendBridgeRequest("action", {
      command: "copy-field",
      fieldId: field.fieldId,
      itemId: activeItem.itemId,
      vaultId: activeItem.vaultId
    })
  }

  function runAction(action, row) {
    if (!row || actionPending) return
    if (action === "open" && !row.url) return

    actionPending = true
    errorMessage = ""
    statusMessage = action === "open" ? "Opening website…" : "Requesting " + action + "…"
    sendBridgeRequest(action === "open" ? "open" : "action", action === "open"
      ? { command: "open", url: row.url }
      : { command: "copy", field: action, itemId: row.itemId, vaultId: row.vaultId })
  }

  function handleList(raw) {
    var response = PopoverModel.parseResponse(raw)
    loading = false
    statusMessage = ""
    if (!response.ok) {
      needsConfiguration = response.needsConfiguration
      errorMessage = response.needsConfiguration ? "" : (response.error || "Could not load 1Password logins.")
      replaceItems([])
      return
    }
    needsConfiguration = false
    accountName = response.accountName
    replaceItems(response.items)
    hasSnapshot = true
    errorMessage = ""
  }

  function handleAction(raw) {
    var response = PopoverModel.parseResponse(raw)
    actionPending = false
    if (!response.ok) {
      statusMessage = ""
      fieldsError = response.error || "The selected action failed."
      return
    }
    errorMessage = ""
    statusMessage = response.message || "Done."
    actionSucceeded(statusMessage)
  }

  function handleFields(raw) {
    var response = PopoverModel.parseResponse(raw)
    fieldsLoading = false
    statusMessage = ""
    if (!response.ok) {
      fields = []
      fieldsError = response.error || "Could not load fields for this login."
      return
    }
    rememberUsername(response.username)
    fields = response.fields || []
    fieldsError = ""
    fieldsLoaded(fields)
  }

  function rememberUsername(username) {
    if (!activeItem) return
    var value = String(username || "")
    activeItem = {
      itemId: activeItem.itemId,
      vaultId: activeItem.vaultId,
      title: activeItem.title,
      username: value,
      vault: activeItem.vault || "",
      domain: activeItem.domain || "",
      subtitle: PopoverModel.subtitle({
        username: value,
        domain: activeItem.domain || "",
        vault: activeItem.vault || ""
      }),
      url: activeItem.url
    }

    var updated = []
    for (var i = 0; i < items.length; i++) {
      var item = items[i]
      if (item.id === activeItem.itemId && item.vaultId === activeItem.vaultId) {
        var replacement = {}
        for (var key in item) replacement[key] = item[key]
        replacement.username = value
        updated.push(replacement)
      } else {
        updated.push(item)
      }
    }
    replaceItems(updated)
  }

  function handleOpen(raw) {
    var response = PopoverModel.parseResponse(raw)
    actionPending = false
    if (!response.ok) {
      statusMessage = ""
      errorMessage = response.error || "Could not open this login's website."
      return
    }
    errorMessage = ""
    statusMessage = response.message || "Opening website."
    actionSucceeded(statusMessage)
  }

  function sendBridgeRequest(kind, values) {
    var request = {}
    for (var key in values) request[key] = values[key]
    request.id = nextRequestId++
    requestKinds[request.id] = kind
    var line = JSON.stringify(request) + "\n"
    if (bridgeReady && bridge.running) {
      bridge.write(line)
      return request.id
    }
    queuedRequests = queuedRequests.concat([line])
    if (!bridge.running) bridge.running = true
    return request.id
  }

  function flushBridgeRequests() {
    var waiting = queuedRequests
    queuedRequests = []
    for (var i = 0; i < waiting.length; i++) bridge.write(waiting[i])
  }

  function handleBridgeLine(raw) {
    var response
    try {
      response = JSON.parse(String(raw || ""))
    } catch (error) {
      bridgeFailed("The 1Password helper returned an invalid response.")
      return
    }
    var kind = requestKinds[response.id]
    delete requestKinds[response.id]
    if (kind === "list") handleList(raw)
    else if (kind === "fields" && response.id === activeFieldsRequestId) handleFields(raw)
    else if (kind === "action") handleAction(raw)
    else if (kind === "open") handleOpen(raw)
  }

  function bridgeFailed(message) {
    bridgeReady = false
    queuedRequests = []
    requestKinds = ({})
    loading = false
    actionPending = false
    fieldsLoading = false
    activeFieldsRequestId = 0
    fieldsError = message
    statusMessage = ""
    errorMessage = message
  }

  property Process bridge: Process {
    command: [root.helperPath, "serve"]
    running: true
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(value) { root.handleBridgeLine(value) }
    }
    stderr: SplitParser {}
    onStarted: {
      root.bridgeReady = true
      root.flushBridgeRequests()
    }
    onExited: function(exitCode) {
      root.bridgeFailed("The 1Password helper exited (code " + exitCode + "). Retry to restart it.")
    }
  }
}
