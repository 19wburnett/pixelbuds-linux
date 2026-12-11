import QtQuick
import qs.Commons
import qs.Commons as Commons

Text {
  property string title: ""
  width: parent ? parent.width : implicitWidth
  topPadding: Style.space(8)
  text: title.toUpperCase()
  color: Util.alpha(Commons.Color.popups.text, 0.55)
  font.family: Style.font.family
  font.pixelSize: Style.font.caption
  font.bold: true
  font.letterSpacing: 1
  elide: Text.ElideRight
}
