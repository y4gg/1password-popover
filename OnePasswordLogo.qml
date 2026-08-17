import QtQuick
import qs.Commons

// Shared 1Password mark for the bar and popover hero. The chosen monochrome
// SVG is bundled with the plugin so both surfaces always render the same asset.
Item {
  id: root

  property real iconSize: Style.font.icon
  property color fallbackColor: Color.foreground
  property string fallbackFontFamily: Style.font.family
  readonly property url logoSource: Qt.resolvedUrl("assets/1password.svg")

  implicitWidth: iconSize
  implicitHeight: iconSize

  Image {
    id: officialLogo
    anchors.centerIn: parent
    width: Math.min(root.iconSize, parent.width)
    height: Math.min(root.iconSize, parent.height)
    source: root.logoSource
    fillMode: Image.PreserveAspectFit
    smooth: true
    mipmap: true
    visible: officialLogo.status === Image.Ready
  }

  Text {
    anchors.centerIn: parent
    visible: officialLogo.status === Image.Null || officialLogo.status === Image.Error
    text: "󰀆"
    color: root.fallbackColor
    font.family: root.fallbackFontFamily
    font.pixelSize: root.iconSize
  }
}
