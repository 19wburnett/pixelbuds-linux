import QtQuick
import qs.Commons
import qs.Commons as Commons

Item {
  id: root

  property string label: ""
  property bool checked: false
  signal toggled(bool value)

  width: parent ? parent.width : implicitWidth
  height: Math.max(labelText.implicitHeight, toggle.height) + Style.space(6)

  Text {
    id: labelText
    anchors.left: parent.left
    anchors.right: toggle.left
    anchors.rightMargin: Style.space(8)
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    text: root.label
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  Rectangle {
    id: toggle
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(34)
    height: Style.space(19)
    radius: height / 2
    color: root.checked ? Commons.Color.accent : Util.alpha(Commons.Color.popups.text, 0.18)

    Behavior on color { ColorAnimation { duration: 120 } }

    Rectangle {
      width: Style.space(13)
      height: width
      radius: width / 2
      anchors.verticalCenter: parent.verticalCenter
      x: root.checked ? parent.width - width - Style.space(3) : Style.space(3)
      color: root.checked ? Commons.Color.popups.background : Commons.Color.popups.text

      Behavior on x { NumberAnimation { duration: 120 } }
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: root.toggled(!root.checked)
    }
  }
}
