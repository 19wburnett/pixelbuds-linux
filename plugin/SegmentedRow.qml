import QtQuick
import qs.Commons
import qs.Commons as Commons

Row {
  id: root

  property var options: []
  property string current: ""
  signal selected(string value)

  width: parent ? parent.width : implicitWidth
  spacing: Style.space(4)

  Repeater {
    model: root.options

    delegate: Rectangle {
      required property var modelData
      readonly property bool active: String(modelData.value) === root.current

      width: root.options.length > 0
        ? (root.width - root.spacing * (root.options.length - 1)) / root.options.length
        : 0
      height: Style.space(27)
      radius: Style.space(6)
      color: active ? Commons.Color.accent : Util.alpha(Commons.Color.popups.text, 0.08)

      Behavior on color { ColorAnimation { duration: 120 } }

      Text {
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: modelData.label
        color: parent.active ? Commons.Color.popups.background : Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.selected(String(modelData.value))
      }
    }
  }
}
