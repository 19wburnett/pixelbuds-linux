import QtQuick
import qs.Commons
import qs.Commons as Commons

Rectangle {
  id: root

  property string label: ""
  signal clicked

  width: parent ? parent.width : implicitWidth
  height: Style.space(30)
  radius: Style.space(6)
  color: Util.alpha(Commons.Color.popups.text, 0.08)

  Text {
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: root.label
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
  }

  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    onClicked: root.clicked()
  }
}
