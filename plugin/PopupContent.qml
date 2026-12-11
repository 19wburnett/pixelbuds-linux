import QtQuick
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Column {
  id: root

  property var strings
  property string deviceName: ""
  property bool online: true
  property int caseLevel: -1
  property int leftLevel: -1
  property int rightLevel: -1
  property bool caseCharging: false
  property bool caseStale: false
  property bool leftCharging: false
  property bool rightCharging: false
  property bool leftInCase: false
  property bool rightInCase: false

  spacing: Style.space(12)

  function t(key) {
    return root.strings ? root.strings.t(key) : key
  }

  function levelColor(level) {
    if (level < 0) return Util.alpha(Commons.Color.popups.text, 0.25)
    if (level <= 15) return Commons.Color.urgent
    if (level <= 35) return Commons.Color.warning
    return Commons.Color.accent
  }

  // Header: device name + connection status
  Item {
    width: parent.width
    height: Math.max(titleText.implicitHeight, statusRow.implicitHeight)

    Text {
      id: titleText
      anchors.left: parent.left
      anchors.right: statusRow.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: root.deviceName || root.t("title")
      color: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.subtitle
      font.bold: true
      elide: Text.ElideRight
    }

    Row {
      id: statusRow
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(5)

      Rectangle {
        width: Style.space(6)
        height: Style.space(6)
        radius: width / 2
        anchors.verticalCenter: parent.verticalCenter
        color: root.online ? Commons.Color.accent : Commons.Color.urgent
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.online ? root.t("connected") : root.t("disconnected")
        color: root.online ? Util.alpha(Commons.Color.popups.text, 0.7) : Commons.Color.urgent
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }
  }

  Rectangle {
    width: parent.width
    height: 1
    color: Util.alpha(Commons.Color.popups.text, 0.1)
  }

  // Case + Left Bud + Right Bud tiles
  Row {
    id: tilesRow
    width: parent.width
    spacing: Style.space(8)

    Repeater {
      model: [
        {
          kind: "case",
          label: root.t("caseShort"),
          level: root.caseLevel,
          charging: root.caseCharging,
          inCase: false,
          stale: root.caseStale
        },
        {
          kind: "left",
          label: root.t("leftShort"),
          level: root.leftLevel,
          charging: root.leftCharging,
          inCase: root.leftInCase
        },
        {
          kind: "right",
          label: root.t("rightShort"),
          level: root.rightLevel,
          charging: root.rightCharging,
          inCase: root.rightInCase
        }
      ]

      delegate: BorderSurface {
        id: tile
        required property var modelData
        readonly property bool hasLevel: modelData.level >= 0
        readonly property int clampedLevel: hasLevel ? Math.max(0, Math.min(100, modelData.level)) : 0
        readonly property string subStatus: {
          if (modelData.stale && hasLevel) return root.t("lastSeen")
          if (modelData.charging && hasLevel) return root.t("charging")
          if (modelData.inCase) return root.t("inCase")
          if (!hasLevel) return root.t("unknown")
          return ""
        }

        width: Math.floor((tilesRow.width - tilesRow.spacing * 2) / 3)
        height: tileCol.implicitHeight + Style.space(20)
        radius: Style.spacing.labelGap + 2
        color: Util.alpha(Commons.Color.popups.text, 0.05)
        borderSpec: Border.controlSpec(
          "normal",
          Commons.Color.popups.text,
          Commons.Color.accent
        )

        Column {
          id: tileCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Style.space(10)
          spacing: Style.space(6)

          PixelBudsIcon {
            anchors.horizontalCenter: parent.horizontalCenter
            kind: tile.modelData.kind
            width: Style.space(42)
            height: Style.space(42)
            color: Commons.Color.popups.text
            accentColor: Commons.Color.accent
            charging: tile.modelData.charging && tile.hasLevel
            opacity: root.online && tile.hasLevel ? (tile.modelData.stale ? 0.6 : 1.0) : 0.45
          }

          Text {
            anchors.horizontalCenter: parent.horizontalCenter
            textFormat: Text.PlainText
            text: tile.modelData.label
            color: Util.alpha(Commons.Color.popups.text, 0.72)
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
          }

          Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Style.space(3)

            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: tile.hasLevel ? Commons.I18n.formatNumber(tile.modelData.level) + "%" : "—"
              color: root.online && tile.hasLevel
                ? Commons.Color.popups.text
                : Util.alpha(Commons.Color.popups.text, 0.5)
              font.family: Style.font.family
              font.pixelSize: Style.font.title
              font.bold: true
            }

            // Crisp vector charging bolt
            Item {
              id: boltBox
              visible: !tile.modelData.stale && tile.modelData.charging && tile.hasLevel
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(10)
              height: Style.space(12)

              Shape {
                width: 10
                height: 12
                transform: Scale {
                  xScale: boltBox.width / 10
                  yScale: boltBox.height / 12
                }
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                  strokeWidth: 0
                  strokeColor: "transparent"
                  fillColor: Commons.Color.accent
                  PathSvg {
                    path: "M 6.2 0.8 L 1.6 6.8 L 4.8 6.8 L 3.8 11.2 L 8.4 5.2 L 5.2 5.2 Z"
                  }
                }
              }
            }
          }

          // Sleek horizontal battery bar
          Rectangle {
            id: track
            width: parent.width
            height: Style.space(5)
            radius: height / 2
            color: Util.alpha(Commons.Color.popups.text, 0.14)

            Rectangle {
              anchors.left: parent.left
              anchors.top: parent.top
              anchors.bottom: parent.bottom
              width: tile.hasLevel ? Math.max(height, Math.round(track.width * tile.clampedLevel / 100)) : 0
              visible: tile.hasLevel && tile.clampedLevel > 0
              radius: height / 2
              color: root.levelColor(tile.modelData.level)
              opacity: root.online ? 1.0 : 0.45
            }
          }

          Text {
            width: parent.width
            height: Style.font.caption + 4
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: tile.subStatus
            color: tile.modelData.charging && tile.hasLevel
              ? Commons.Color.accent
              : Util.alpha(Commons.Color.popups.text, tile.hasLevel ? 0.62 : 0.45)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
        }
      }
    }
  }
}
