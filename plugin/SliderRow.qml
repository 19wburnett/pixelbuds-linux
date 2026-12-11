import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons

Item {
  id: root

  property string label: ""
  property real from: 0
  property real to: 100
  property real value: 0
  property real stepSize: 1
  property int decimals: 0

  signal committed(real value)

  width: parent ? parent.width : implicitWidth
  height: labelText.implicitHeight + slider.implicitHeight + Style.space(2)

  Text {
    id: labelText
    anchors.left: parent.left
    textFormat: Text.PlainText
    text: root.label
    color: Util.alpha(Commons.Color.popups.text, 0.8)
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
  }

  Text {
    anchors.right: parent.right
    textFormat: Text.PlainText
    text: root.value.toFixed(root.decimals)
    color: Util.alpha(Commons.Color.popups.text, 0.55)
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
  }

  Slider {
    id: slider
    anchors.top: labelText.bottom
    width: parent.width
    from: root.from
    to: root.to
    stepSize: root.stepSize
    value: root.value
    onPressedChanged: if (!pressed) root.committed(value)

    background: Rectangle {
      x: slider.leftPadding
      y: slider.topPadding + slider.availableHeight / 2 - height / 2
      width: slider.availableWidth
      height: Style.space(3)
      radius: height / 2
      color: Util.alpha(Commons.Color.popups.text, 0.15)

      Rectangle {
        width: slider.visualPosition * parent.width
        height: parent.height
        radius: parent.radius
        color: Commons.Color.accent
      }
    }

    handle: Rectangle {
      x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
      y: slider.topPadding + slider.availableHeight / 2 - height / 2
      width: Style.space(11)
      height: width
      radius: width / 2
      color: Commons.Color.accent
    }
  }
}
