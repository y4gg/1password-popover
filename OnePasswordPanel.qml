import QtQuick
import QtQuick.Controls as Controls
import Quickshell.Io
import qs.Commons
import qs.Ui
import "PopoverModel.js" as PopoverModel

// Bar-owned, anchored popover. Logins remain visible on the left while the
// selected login's fields appear in a details pane on the right, matching the
// desktop 1Password interaction model.
Panel {
  id: root
  moduleName: "y4gg.1password-popover"
  ipcTarget: "y4gg.1password-popover"
  manageIpc: false

  property string filterText: ""
  property int selectedIndex: 0
  property bool cursorActive: false

  readonly property var popover: bar && bar.shell
    ? bar.shell.serviceFor("y4gg.1password-popover") : null
  readonly property bool loading: popover ? popover.loading : false
  readonly property bool actionPending: popover ? popover.actionPending : false
  readonly property bool needsConfiguration: popover ? popover.needsConfiguration : false
  readonly property var items: popover ? popover.items : []
  readonly property var fields: popover ? popover.fields : []
  readonly property bool fieldsLoading: popover ? popover.fieldsLoading : false
  readonly property string fieldsError: popover ? popover.fieldsError : ""
  readonly property var activeItem: popover ? popover.activeItem : null
  readonly property string accountName: popover ? popover.accountName : ""
  readonly property string errorMessage: popover
    ? popover.errorMessage : "The shared 1Password service did not start."
  readonly property string statusMessage: popover ? popover.statusMessage : ""
  readonly property color fg: bar ? bar.foreground : Color.foreground
  readonly property color dim: Qt.darker(fg, 1.4)
  readonly property color selectedFill: Style.selectedFillFor(fg, Color.accent)
  readonly property color hoverFill: Style.hoverFillFor(fg, Color.accent)
  readonly property string family: bar ? bar.fontFamily : Style.font.family
  readonly property string heroMeta: {
    if (needsConfiguration) return "Not connected"
    if (accountName) return accountName
    if (loading) return "Refreshing…"
    if (errorMessage && displayModel.count === 0) return "Unavailable"
    return "1Password"
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: {
    if (opened) {
      filterText = ""
      selectedIndex = 0
      cursorActive = false
      rebuildDisplay(items)
      rebuildFields(fields)
      if (popover && !popover.hasSnapshot && !popover.loading) refresh()
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    } else {
      closeTimer.stop()
    }
  }

  function openSettings() {
    if (!bar || !bar.shell || typeof bar.shell.summon !== "function") return
    close()
    bar.shell.summon(moduleName, "{}")
  }

  function refresh() {
    if (popover) popover.refresh()
  }

  function rebuildDisplay(sourceRows) {
    displayModel.clear()
    var rows = PopoverModel.filterItems(sourceRows || [], filterText, 100)
    var activeIndex = -1
    for (var i = 0; i < rows.length; i++) {
      var row = rows[i]
      var subtitle = PopoverModel.subtitle(row)
      displayModel.append({
        itemId: row.itemId,
        vaultId: row.vaultId,
        title: row.title,
        username: row.username,
        vault: row.vault,
        domain: row.domain,
        subtitle: subtitle,
        url: row.url
      })
      if (activeItem && row.itemId === activeItem.itemId && row.vaultId === activeItem.vaultId)
        activeIndex = i
    }

    if (displayModel.count === 0) {
      selectedIndex = 0
      cursorActive = false
    } else if (activeIndex >= 0) {
      selectedIndex = activeIndex
      cursorActive = true
    } else {
      selectedIndex = Math.max(0, Math.min(selectedIndex, displayModel.count - 1))
    }
    Qt.callLater(function() {
      if (displayModel.count > 0)
        resultList.positionViewAtIndex(selectedIndex, ListView.Contain)
    })
  }

  function rebuildFields(rows) {
    var source = Array.isArray(rows) ? rows : []
    fieldModel.clear()
    for (var i = 0; i < source.length; i++) {
      var field = source[i]
      fieldModel.append({
        fieldId: field.id,
        fieldKind: field.kind,
        title: field.label,
        subtitle: fieldSubtitle(field.kind)
      })
    }
  }

  function setFilter(value) {
    filterText = value
    selectedIndex = 0
    cursorActive = true
    rebuildDisplay(items)
  }

  function select(delta) {
    if (displayModel.count === 0) return
    if (!cursorActive) {
      cursorActive = true
      selectedIndex = delta < 0 ? displayModel.count - 1 : 0
    } else {
      selectedIndex = (selectedIndex + delta + displayModel.count) % displayModel.count
    }
    resultList.positionViewAtIndex(selectedIndex, ListView.Contain)
  }

  function currentRow() {
    if (displayModel.count === 0 || selectedIndex < 0 || selectedIndex >= displayModel.count) return null
    return displayModel.get(selectedIndex)
  }

  function fieldSubtitle(kind) {
    if (kind === "otp") return "One-time password · Click to copy"
    if (kind === "concealed") return "Concealed field · Click to copy"
    if (kind === "username") return "Username · Click to copy"
    return "Text field · Click to copy"
  }

  function selectLogin(index) {
    if (!popover || index < 0 || index >= displayModel.count || actionPending) return
    selectedIndex = index
    cursorActive = true
    var row = displayModel.get(index)
    // ListModel rows are live proxies. Snapshot every value before the
    // asynchronous request so filtering cannot mutate the selected login.
    var selectedItem = {
      itemId: row.itemId,
      vaultId: row.vaultId,
      title: row.title,
      username: row.username,
      vault: row.vault,
      domain: row.domain,
      subtitle: row.subtitle,
      url: row.url
    }
    fieldModel.clear()
    popover.loadFields(selectedItem)
  }

  function activateCurrent() {
    selectLogin(selectedIndex)
  }

  function copyField(index) {
    if (!popover || index < 0 || index >= fieldModel.count || actionPending) return
    var field = fieldModel.get(index)
    popover.copySelectedField({ fieldId: field.fieldId, label: field.title })
  }

  function retryFields() {
    if (popover && activeItem) popover.loadFields(activeItem)
  }

  function openWebsite() {
    if (!popover || !activeItem || !activeItem.url || actionPending) return
    popover.runAction("open", activeItem)
  }

  IpcHandler {
    target: "y4gg.1password-popover"
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { root.refresh() }
    function settings(): void { root.openSettings() }
  }

  ListModel { id: displayModel }
  ListModel { id: fieldModel }

  Timer {
    id: closeTimer
    interval: 550
    onTriggered: root.close()
  }

  Connections {
    target: root.popover
    function onItemsUpdated(rows) { root.rebuildDisplay(rows) }
    function onFieldsLoaded(rows) { root.rebuildFields(rows) }
    function onActionSucceeded(message) {
      if (root.opened) closeTimer.restart()
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    iconComponent: Component {
      OnePasswordLogo {
        iconSize: Style.space(11)
        fallbackColor: root.dim
        fallbackFontFamily: root.family
      }
    }
    tooltipText: "1Password"
    onPressed: root.toggle()
  }

  KeyboardPanel {
    id: popup
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: popup.fittedContentWidth(Style.space(820))
    contentHeight: popup.fittedContentHeight(content.implicitHeight, Style.space(650))

    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: true
      Keys.priority: Keys.BeforeItem
      Keys.onPressed: function(event) {
        var control = (event.modifiers & Qt.ControlModifier) !== 0
        if (event.key === Qt.Key_Escape) {
          if (root.filterText) root.setFilter("")
          else root.close()
          event.accepted = true
        } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
          root.switchPanel(((event.modifiers & Qt.ShiftModifier) || event.key === Qt.Key_Backtab) ? -1 : 1)
          event.accepted = true
        } else if (control && event.key === Qt.Key_R) {
          root.refresh(); event.accepted = true
        } else if (control && event.key === Qt.Key_L) {
          root.openWebsite(); event.accepted = true
        } else if (Util.editsFilter(event, root.filterText)) {
          root.setFilter(Util.editedFilter(event, root.filterText)); event.accepted = true
        } else if (event.key === Qt.Key_Up) {
          root.select(-1); event.accepted = true
        } else if (event.key === Qt.Key_Down) {
          root.select(1); event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          root.activateCurrent(); event.accepted = true
        } else if (!control && event.text && event.text.length === 1
                   && event.text.charCodeAt(0) >= 32 && event.text.charCodeAt(0) !== 127) {
          root.setFilter(root.filterText + event.text); event.accepted = true
        }
      }

      Column {
        id: content
        anchors.fill: parent
        spacing: Style.spacing.panelGap

        PanelHero {
          width: parent.width
          title: "1Password"
          meta: root.heroMeta
          foreground: root.fg
          fontFamily: root.family
          iconComponent: Component {
            OnePasswordLogo {
              iconSize: Style.font.display
              fallbackColor: root.dim
              fallbackFontFamily: root.family
            }
          }
          trailingControl: Component {
            PanelActionButton {
              iconText: "󰒓"
              tooltipText: "Settings"
              foreground: root.dim
              fontFamily: root.family
              onClicked: root.openSettings()
            }
          }
        }

        PanelSeparator { width: parent.width; foreground: root.fg }

        Item {
          id: splitArea
          width: parent.width
          height: Style.space(448)

          Row {
            anchors.fill: parent
            spacing: 0

            Item {
              id: loginPane
              width: Math.round(parent.width * 0.43)
              height: parent.height
              clip: true

              Rectangle {
                id: searchBox
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.rightMargin: Style.spacing.lg
                height: Style.space(40)
                radius: Style.cornerRadius
                color: Style.selectedFillFor(root.fg, Color.accent)
                Row {
                  anchors.fill: parent
                  anchors.leftMargin: Style.spacing.md
                  anchors.rightMargin: Style.spacing.md
                  spacing: Style.spacing.md
                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰍉"
                    color: root.dim
                    font.family: root.family
                    font.pixelSize: Style.font.icon
                  }
                  Text {
                    width: parent.width - Style.space(36)
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.filterText || "Search logins…"
                    color: root.filterText ? root.fg : root.dim
                    font.family: root.family
                    font.pixelSize: Style.font.body
                    elide: Text.ElideRight
                  }
                }
              }

              Item {
                id: loginResults
                anchors.top: searchBox.bottom
                anchors.topMargin: Style.spacing.panelGap
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom

                ListView {
                  id: resultList
                  anchors.fill: parent
                  anchors.rightMargin: Style.spacing.lg
                  visible: displayModel.count > 0 && !root.needsConfiguration
                  model: displayModel
                  clip: true
                  spacing: Style.spacing.xxs
                  boundsBehavior: Flickable.StopAtBounds
                  Controls.ScrollBar.vertical: Controls.ScrollBar {
                    policy: Controls.ScrollBar.AsNeeded
                  }

                  delegate: Rectangle {
                    id: loginRow
                    required property int index
                    required property string itemId
                    required property string vaultId
                    required property string title
                    required property string subtitle
                    required property string url
                    readonly property bool selected: root.activeItem
                      && itemId === root.activeItem.itemId && vaultId === root.activeItem.vaultId
                    readonly property bool hasCursor: root.cursorActive && index === root.selectedIndex
                    width: ListView.view.width
                    height: Style.space(58)
                    radius: Style.cornerRadius
                    color: selected || hasCursor ? root.selectedFill
                      : (loginMouse.containsMouse ? root.hoverFill : "transparent")

                    Column {
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      anchors.leftMargin: Style.spacing.md
                      anchors.rightMargin: Style.spacing.md
                      spacing: Style.space(2)
                      Text {
                        width: parent.width
                        text: loginRow.title
                        color: root.fg
                        font.family: root.family
                        font.pixelSize: Style.font.body
                        font.weight: loginRow.selected ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                      }
                      Text {
                        width: parent.width
                        text: loginRow.subtitle || "Login"
                        color: root.dim
                        font.family: root.family
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                      }
                    }

                    MouseArea {
                      id: loginMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.selectLogin(loginRow.index)
                    }
                  }
                }

                Column {
                  anchors.centerIn: parent
                  width: Math.max(1, parent.width - Style.spacing.xl * 2)
                  spacing: Style.spacing.lg
                  visible: root.needsConfiguration || (displayModel.count === 0 && !root.loading)
                    || (root.loading && displayModel.count === 0)
                  Text {
                    width: parent.width
                    text: root.needsConfiguration
                      ? "Connect your 1Password account to search logins."
                      : (root.loading ? "Refreshing 1Password logins…"
                        : (root.errorMessage || (root.filterText ? "No matching logins." : "No Login items found.")))
                    color: root.errorMessage ? Color.urgent : root.dim
                    font.family: root.family
                    font.pixelSize: Style.font.bodySmall
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                  }
                  Button {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: root.needsConfiguration
                    bordered: true
                    text: "Open settings"
                    foreground: root.fg
                    fontFamily: root.family
                    onClicked: root.openSettings()
                  }
                  Button {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: root.errorMessage !== "" && !root.needsConfiguration
                    bordered: true
                    text: "Retry"
                    foreground: root.fg
                    fontFamily: root.family
                    onClicked: root.refresh()
                  }
                }
              }
            }

            Rectangle {
              width: Math.max(1, Style.normalBorderWidth)
              height: parent.height
              color: Util.alpha(root.fg, 0.22)
            }

            Item {
              id: detailsPane
              width: parent.width - loginPane.width - Style.normalBorderWidth
              height: parent.height
              clip: true

              Column {
                anchors.centerIn: parent
                width: Math.max(1, parent.width - Style.spacing.xl * 2)
                spacing: Style.spacing.md
                visible: !root.activeItem
                Text {
                  width: parent.width
                  text: "󰌆"
                  color: root.dim
                  font.family: root.family
                  font.pixelSize: Style.font.displayLarge
                  horizontalAlignment: Text.AlignHCenter
                }
                Text {
                  width: parent.width
                  text: "Select a login to view its fields"
                  color: root.dim
                  font.family: root.family
                  font.pixelSize: Style.font.body
                  horizontalAlignment: Text.AlignHCenter
                  wrapMode: Text.WordWrap
                }
              }

              Column {
                id: detailsContent
                anchors.fill: parent
                anchors.leftMargin: Style.spacing.xl
                visible: !!root.activeItem
                spacing: Style.spacing.md

                Item {
                  id: detailsHeader
                  width: parent.width
                  height: Style.space(54)
                  Column {
                    anchors.left: parent.left
                    anchors.right: websiteButton.visible ? websiteButton.left : parent.right
                    anchors.rightMargin: websiteButton.visible ? Style.spacing.md : 0
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(2)
                    Text {
                      width: parent.width
                      text: root.activeItem ? root.activeItem.title : ""
                      color: root.fg
                      font.family: root.family
                      font.pixelSize: Style.font.heading
                      font.weight: Font.DemiBold
                      elide: Text.ElideRight
                    }
                    Text {
                      width: parent.width
                      text: root.activeItem ? (root.activeItem.subtitle || root.activeItem.url || "Login") : ""
                      color: root.dim
                      font.family: root.family
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }
                  }
                  Button {
                    id: websiteButton
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !!root.activeItem && root.activeItem.url !== ""
                    bordered: true
                    iconText: "󰖟"
                    text: "Open"
                    foreground: root.fg
                    fontFamily: root.family
                    opacity: root.actionPending ? 0.42 : 1
                    onClicked: if (!root.actionPending) root.openWebsite()
                  }
                }

                PanelSeparator {
                  id: detailsSeparator
                  width: parent.width
                  foreground: root.fg
                }

                Item {
                  width: parent.width
                  height: parent.height - detailsHeader.height - detailsSeparator.height - Style.spacing.md * 2

                  ListView {
                    id: fieldsList
                    anchors.fill: parent
                    visible: !root.fieldsLoading && root.fieldsError === "" && fieldModel.count > 0
                    model: fieldModel
                    clip: true
                    spacing: Style.spacing.xxs
                    boundsBehavior: Flickable.StopAtBounds
                    Controls.ScrollBar.vertical: Controls.ScrollBar {
                      policy: Controls.ScrollBar.AsNeeded
                    }

                    delegate: Rectangle {
                      id: fieldRow
                      required property int index
                      required property string fieldId
                      required property string fieldKind
                      required property string title
                      required property string subtitle
                      width: ListView.view.width
                      height: Style.space(58)
                      radius: Style.cornerRadius
                      color: fieldMouse.containsMouse && !root.actionPending ? root.hoverFill : "transparent"
                      opacity: root.actionPending ? 0.42 : 1

                      Row {
                        anchors.fill: parent
                        anchors.leftMargin: Style.spacing.md
                        anchors.rightMargin: Style.spacing.md
                        spacing: Style.spacing.md
                        Column {
                          width: parent.width - copyIcon.width - parent.spacing
                          anchors.verticalCenter: parent.verticalCenter
                          spacing: Style.space(2)
                          Text {
                            width: parent.width
                            text: fieldRow.title
                            color: root.fg
                            font.family: root.family
                            font.pixelSize: Style.font.body
                            elide: Text.ElideRight
                          }
                          Text {
                            width: parent.width
                            text: fieldRow.subtitle
                            color: root.dim
                            font.family: root.family
                            font.pixelSize: Style.font.caption
                            elide: Text.ElideRight
                          }
                        }
                        Text {
                          id: copyIcon
                          anchors.verticalCenter: parent.verticalCenter
                          text: "󰆏"
                          color: root.dim
                          font.family: root.family
                          font.pixelSize: Style.font.icon
                        }
                      }

                      MouseArea {
                        id: fieldMouse
                        anchors.fill: parent
                        enabled: !root.actionPending
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.copyField(fieldRow.index)
                      }
                    }
                  }

                  Column {
                    anchors.centerIn: parent
                    width: Math.max(1, parent.width - Style.spacing.xl * 2)
                    spacing: Style.spacing.lg
                    visible: root.fieldsLoading || root.fieldsError !== ""
                      || (!root.fieldsLoading && root.fieldsError === "" && fieldModel.count === 0)
                    Text {
                      width: parent.width
                      text: root.fieldsLoading ? "Loading fields…"
                        : (root.fieldsError || "No copyable fields found.")
                      color: root.fieldsError ? Color.urgent : root.dim
                      font.family: root.family
                      font.pixelSize: Style.font.bodySmall
                      horizontalAlignment: Text.AlignHCenter
                      wrapMode: Text.WordWrap
                    }
                    Button {
                      anchors.horizontalCenter: parent.horizontalCenter
                      visible: root.fieldsError !== ""
                      bordered: true
                      text: "Retry"
                      foreground: root.fg
                      fontFamily: root.family
                      onClicked: root.retryFields()
                    }
                  }
                }
              }
            }
          }
        }

        PanelSeparator { width: parent.width; foreground: root.fg }

        Text {
          width: parent.width
          text: root.statusMessage || "Click a login to view fields · Click a field to copy · Ctrl+L opens the website"
          color: root.statusMessage ? root.fg : root.dim
          font.family: root.family
          font.pixelSize: Style.font.caption
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
        }
      }
    }
  }
}
