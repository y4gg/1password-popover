import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Ui
import "PopoverModel.js" as PopoverModel

// Separate settings surface, summoned by OnePasswordPanel.qml's gear.
Item {
  id: root

  property var shell: null
  property var manifest: null
  property var service: null
  property bool opened: false
  property bool loading: false
  property bool saving: false
  property bool removing: false
  property bool configured: false
  property string configuredAccount: ""
  property string accountDraft: ""
  property string errorMessage: ""
  property string statusMessage: ""

  readonly property string helperPath: Qt.resolvedUrl("bin/op-popover").toString().replace(/^file:\/\//, "")
  readonly property string family: Style.font.menuFamily
  readonly property color background: Color.menu.background
  readonly property color foreground: Color.menu.text
  readonly property var borderSpec: Border.surfaceSpec(
    "menu", "border", Color.menu.border, Math.max(1, Style.space(2)))

  function open(payloadJson) {
    opened = true
    errorMessage = ""
    statusMessage = ""
    loadConfiguration()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() { opened = false }

  function dismiss() {
    opened = false
    if (shell && typeof shell.hide === "function")
      shell.hide((manifest && manifest.id) || "y4gg.1password-popover")
  }

  function loadConfiguration() {
    if (readProc.running) return
    loading = true
    readProc.responseSeen = false
    readProc.command = [helperPath, "configuration"]
    readProc.running = true
  }

  function saveConfiguration() {
    var name = String(accountDraft || "").trim()
    if (!name) {
      errorMessage = "Enter the account name shown at the top of the 1Password sidebar."
      accountInput.forceActiveFocus()
      return
    }
    if (writeProc.running) return
    saving = true
    errorMessage = ""
    statusMessage = "Saving…"
    writeProc.pendingAccount = name
    writeProc.responseSeen = false
    writeProc.command = [helperPath, "configure", name]
    writeProc.running = true
  }

  function removeConfiguration() {
    if (!configured || removeProc.running) return
    removing = true
    errorMessage = ""
    statusMessage = "Removing…"
    removeProc.responseSeen = false
    removeProc.command = [helperPath, "unconfigure"]
    removeProc.running = true
  }

  function handleRead(raw) {
    var response = PopoverModel.parseResponse(raw)
    loading = false
    if (!response.ok) {
      errorMessage = response.error || "Could not read the 1Password configuration."
      return
    }
    configured = response.configured
    configuredAccount = response.accountName
    accountDraft = response.accountName
    errorMessage = ""
  }

  function handleWrite(raw) {
    var response = PopoverModel.parseResponse(raw)
    saving = false
    if (!response.ok) {
      statusMessage = ""
      errorMessage = response.error || "Could not save the 1Password account."
      return
    }
    configured = true
    configuredAccount = writeProc.pendingAccount
    accountDraft = configuredAccount
    errorMessage = ""
    statusMessage = "Account saved. Open the popover to authorize with 1Password."
    if (service) service.invalidate()
  }

  function handleRemove(raw) {
    var response = PopoverModel.parseResponse(raw)
    removing = false
    if (!response.ok) {
      statusMessage = ""
      errorMessage = response.error || "Could not remove the 1Password account."
      return
    }
    configured = response.configured
    configuredAccount = response.accountName
    accountDraft = response.accountName
    errorMessage = ""
    statusMessage = response.message || "Account removed."
    if (service) service.invalidate()
  }

  Process {
    id: readProc
    property bool responseSeen: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        readProc.responseSeen = String(text || "").trim() !== ""
        if (readProc.responseSeen) root.handleRead(text)
      }
    }
    stderr: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      if (!responseSeen) {
        root.loading = false
        root.errorMessage = "The 1Password helper did not return a response."
      }
    }
  }

  Process {
    id: writeProc
    property bool responseSeen: false
    property string pendingAccount: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        writeProc.responseSeen = String(text || "").trim() !== ""
        if (writeProc.responseSeen) root.handleWrite(text)
      }
    }
    stderr: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      if (!responseSeen) {
        root.saving = false
        root.statusMessage = ""
        root.errorMessage = "The 1Password helper did not return a response."
      }
      pendingAccount = ""
    }
  }

  Process {
    id: removeProc
    property bool responseSeen: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        removeProc.responseSeen = String(text || "").trim() !== ""
        if (removeProc.responseSeen) root.handleRemove(text)
      }
    }
    stderr: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      if (!responseSeen) {
        root.removing = false
        root.statusMessage = ""
        root.errorMessage = "The 1Password helper did not return a response."
      }
    }
  }

  PanelWindow {
    id: window
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "onepassword-settings"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    Rectangle { anchors.fill: parent; color: Color.menu.scrim }
    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }

    BorderSurface {
      id: card
      anchors.centerIn: parent
      width: Math.min(Style.space(620), window.width - Style.gapsOut * 2)
      height: Math.min(Style.space(500), window.height - Style.gapsOut * 2)
      radius: Style.cornerRadius
      color: root.background
      borderSpec: root.borderSpec
      padding: Style.spacing.panelPadding

      MouseArea { anchors.fill: parent }

      PanelKeyCatcher {
        id: keyCatcher
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        anchors.rightMargin: card.contentRightInset
        blocked: accountInput.activeFocus
        onCloseRequested: root.dismiss()

        Item {
          id: header
          anchors { top: parent.top; left: parent.left; right: parent.right }
          implicitHeight: Math.max(heading.implicitHeight, tab.implicitHeight)
          height: implicitHeight
          Text {
            id: heading
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: "1Password settings"
            color: root.foreground
            font.family: root.family
            font.pixelSize: Style.font.title
            font.weight: Font.Medium
          }
          ButtonGroup {
            id: tab
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            foreground: root.foreground
            fontFamily: root.family
            fontSize: Style.font.caption
            options: [{ value: "connection", label: "Connection" }]
            value: "connection"
          }
        }

        PanelSeparator {
          id: rule
          anchors { top: header.bottom; left: parent.left; right: parent.right }
          anchors.topMargin: Style.space(12)
        }

        Column {
          id: form
          anchors { top: rule.bottom; left: parent.left; right: parent.right }
          anchors.topMargin: Style.space(18)
          spacing: Style.spacing.xxxl

          Column {
            width: parent.width
            spacing: Style.spacing.sm
            Text {
              text: "1Password account name"
              color: Color.muted
              font.family: root.family
              font.pixelSize: Style.font.bodySmall
            }
            TextField {
              id: accountInput
              width: parent.width
              text: root.accountDraft
              placeholderText: "Name shown at the top of the 1Password sidebar"
              enabled: !root.loading && !root.saving && !root.removing
              onTextChanged: root.accountDraft = text
              onAccepted: root.saveConfiguration()
              Keys.onEscapePressed: root.dismiss()
            }
            Text {
              width: parent.width
              text: "The account name is not a secret. SDK approval still happens in the 1Password desktop app."
              color: Color.muted
              font.family: root.family
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }
          }

          Row {
            spacing: Style.spacing.xl
            Button {
              bordered: true
              text: root.saving ? "Saving…" : "Save"
              opacity: (!root.loading && !root.saving && !root.removing
                        && root.accountDraft.trim().length > 0) ? 1 : 0.45
              foreground: root.foreground
              fontFamily: root.family
              onClicked: if (opacity === 1) root.saveConfiguration()
            }
            Button {
              bordered: true
              text: root.removing ? "Removing…" : "Remove"
              opacity: (root.configured && !root.loading && !root.saving && !root.removing) ? 1 : 0.45
              foreground: root.foreground
              fontFamily: root.family
              onClicked: if (opacity === 1) root.removeConfiguration()
            }
          }

          PanelSeparator { width: parent.width }

          Row {
            spacing: Style.spacing.lg
            Rectangle {
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(8)
              height: width
              radius: width / 2
              color: root.errorMessage ? Color.urgent
                : root.configured ? "#4caf50" : Color.muted
            }
            Text {
              anchors.verticalCenter: parent.verticalCenter
              width: form.width - Style.space(24)
              text: root.loading ? "Loading configuration…"
                : root.errorMessage ? root.errorMessage
                : root.statusMessage ? root.statusMessage
                : root.configured ? "Configured · " + root.configuredAccount
                : "Not configured"
              color: root.errorMessage ? Color.urgent : Color.muted
              font.family: root.family
              font.pixelSize: Style.font.bodySmall
              wrapMode: Text.WordWrap
            }
          }
        }
      }
    }
  }
}
