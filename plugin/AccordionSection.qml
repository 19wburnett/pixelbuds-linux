import QtQuick
import qs.Commons
import qs.Commons as Commons

Column {
  id: root

  property string title: ""
  property bool expanded: false
  default property alias content: body.data

  width: parent ? parent.width : implicitWidth
  spacing: Style.space(4)

  Item {
    width: parent.width
    height: Math.max(titleText.implicitHeight, chevron.implicitHeight) + Style.space(10)

    Text {
      id: titleText
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: root.title.toUpperCase()
      color: Util.alpha(Commons.Color.popups.text, 0.6)
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
      font.letterSpacing: 1
    }

    Text {
      id: chevron
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      text: root.expanded ? "▾" : "▸"
      color: Util.alpha(Commons.Color.popups.text, 0.6)
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: root.expanded = !root.expanded
    }
  }

  Column {
    id: body
    width: parent.width
    spacing: Style.space(8)
    clip: true
    height: root.expanded ? implicitHeight : 0
    visible: height > 0
    opacity: root.expanded ? 1 : 0

    Behavior on height {
      NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
    }
    Behavior on opacity {
      NumberAnimation { duration: 140 }
    }
  }
}
