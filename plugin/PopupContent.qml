import QtQuick
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Flickable {
  id: root
  contentWidth: width
  contentHeight: contentColumn.implicitHeight
  implicitHeight: contentColumn.implicitHeight
  clip: true
  boundsBehavior: Flickable.StopAtBounds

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
  property bool leftInEar: false
  property bool rightInEar: false
  property bool channelBusy: false
  property bool daemonRunning: true
  property var settings: ({})
  property var behavior: ({})
  property var software: ({})
  property var hardware: ({})
  property var history: []
  property var wellness: ({})

  signal setSetting(string name, var value)

  readonly property var s: root.settings || ({})
  readonly property var eq: Array.isArray(root.s.eq) ? root.s.eq : [0, 0, 0, 0, 0]
  readonly property var gestureLeft: root.s.gesture_control ? String(root.s.gesture_control.left || "anc") : "anc"
  readonly property var gestureRight: root.s.gesture_control ? String(root.s.gesture_control.right || "anc") : "anc"

  readonly property var ancOptions: [
    { value: "active", label: "ANC" },
    { value: "aware", label: root.t("aware") },
    { value: "adaptive", label: root.t("adaptive") },
    { value: "off", label: root.t("off") }
  ]
  readonly property var gestureOptions: [
    { value: "anc", label: "ANC" },
    { value: "assistant", label: root.t("assistant") }
  ]

  function boolOf(key) { return root.s[key] === true }
  function behaviorBool(key, fallback) {
    return root.behavior[key] === undefined ? fallback : root.behavior[key] === true
  }
  function eqValue(index) { return Number(root.eq[index] || 0) }
  function setEqBand(index, value) {
    var next = []
    for (var i = 0; i < 5; i++) next.push(i === index ? value : root.eqValue(i))
    root.setSetting("eq", next)
  }
  function setGesture(side, value) {
    root.setSetting("gesture_control", {
      left: side === "left" ? value : root.gestureLeft,
      right: side === "right" ? value : root.gestureRight
    })
  }

  function t(key) {
    return root.strings ? root.strings.t(key) : key
  }

  function levelColor(level) {
    if (level < 0) return Util.alpha(Commons.Color.popups.text, 0.25)
    if (level <= 15) return Commons.Color.urgent
    if (level <= 35) return Commons.Color.warning
    return Commons.Color.accent
  }

  Column {
    id: contentColumn
    width: root.width
    spacing: Style.space(12)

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
        color: root.online ? Commons.Color.accent
          : (root.channelBusy ? Commons.Color.warning : Commons.Color.urgent)
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.online ? root.t("connected")
          : (root.channelBusy ? root.t("busy") : root.t("disconnected"))
        color: root.online ? Util.alpha(Commons.Color.popups.text, 0.7)
          : (root.channelBusy ? Commons.Color.warning : Commons.Color.urgent)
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
          inCase: root.leftInCase,
          inEar: root.leftInEar
        },
        {
          kind: "right",
          label: root.t("rightShort"),
          level: root.rightLevel,
          charging: root.rightCharging,
          inCase: root.rightInCase,
          inEar: root.rightInEar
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
          if (modelData.inEar) return root.t("inEar")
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

  AccordionSection { title: root.t("sound")

  SegmentedRow {
    options: root.ancOptions
    current: String(root.s.anc || "")
    onSelected: function(value) { root.setSetting("anc", value) }
  }

  SliderRow {
    label: root.t("lowBass")
    from: -6
    to: 6
    stepSize: 0.5
    decimals: 1
    value: root.eqValue(0)
    onCommitted: function(value) { root.setEqBand(0, value) }
  }

  SliderRow {
    label: root.t("bass")
    from: -6
    to: 6
    stepSize: 0.5
    decimals: 1
    value: root.eqValue(1)
    onCommitted: function(value) { root.setEqBand(1, value) }
  }

  SliderRow {
    label: root.t("mid")
    from: -6
    to: 6
    stepSize: 0.5
    decimals: 1
    value: root.eqValue(2)
    onCommitted: function(value) { root.setEqBand(2, value) }
  }

  SliderRow {
    label: root.t("treble")
    from: -6
    to: 6
    stepSize: 0.5
    decimals: 1
    value: root.eqValue(3)
    onCommitted: function(value) { root.setEqBand(3, value) }
  }

  SliderRow {
    label: root.t("upperTreble")
    from: -6
    to: 6
    stepSize: 0.5
    decimals: 1
    value: root.eqValue(4)
    onCommitted: function(value) { root.setEqBand(4, value) }
  }

  ToggleRow {
    label: root.t("mono")
    checked: root.boolOf("mono")
    onToggled: function(value) { root.setSetting("mono", value) }
  }

  ToggleRow {
    label: root.t("volumeEq")
    checked: root.boolOf("volume_eq")
    onToggled: function(value) { root.setSetting("volume_eq", value) }
  }

  SliderRow {
    label: root.t("balance")
    from: -100
    to: 100
    stepSize: 5
    decimals: 0
    value: Number(root.s.balance || 0)
    onCommitted: function(value) { root.setSetting("balance", Math.round(value)) }
  }

  }

  AccordionSection { title: root.t("controls")

  Text {
    width: parent.width
    visible: !root.daemonRunning
    textFormat: Text.PlainText
    text: root.t("daemonMissing")
    color: Commons.Color.warning
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
    wrapMode: Text.Wrap
  }

  ToggleRow {
    label: root.t("inEarDetection")
    checked: root.boolOf("ohd")
    onToggled: function(value) { root.setSetting("ohd", value) }
  }

  ToggleRow {
    label: root.t("multipoint")
    checked: root.boolOf("multipoint")
    onToggled: function(value) { root.setSetting("multipoint", value) }
  }

  ToggleRow {
    label: root.t("speechDetection")
    checked: root.boolOf("speech_detection")
    onToggled: function(value) { root.setSetting("speech_detection", value) }
  }

  ToggleRow {
    label: root.t("volumeAlerts")
    checked: root.boolOf("volume_exposure")
    onToggled: function(value) { root.setSetting("volume_exposure", value) }
  }

  ToggleRow {
    label: root.t("gestures")
    checked: root.boolOf("gestures")
    onToggled: function(value) { root.setSetting("gestures", value) }
  }

  ToggleRow {
    label: root.t("resumeOnInsert")
    checked: root.behaviorBool("resume_on_insert", true)
    onToggled: function(value) { root.setSetting("resume_on_insert", value) }
  }

  ToggleRow {
    label: root.t("muteOnRemoval")
    checked: root.behaviorBool("mute_on_removal", false)
    onToggled: function(value) { root.setSetting("mute_on_removal", value) }
  }

  ToggleRow {
    label: root.t("lockOnRemoval")
    checked: root.behaviorBool("lock_on_removal", false)
    onToggled: function(value) { root.setSetting("lock_on_removal", value) }
  }

  ToggleRow {
    label: root.t("healAudio")
    checked: root.behaviorBool("heal_audio", false)
    onToggled: function(value) { root.setSetting("heal_audio", value) }
  }

  Row {
    width: parent.width
    spacing: Style.space(8)

    Column {
      width: (parent.width - parent.spacing) / 2
      spacing: Style.space(3)

      Text {
        textFormat: Text.PlainText
        text: root.t("holdLeft")
        color: Util.alpha(Commons.Color.popups.text, 0.8)
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      SegmentedRow {
        width: parent.width
        options: root.gestureOptions
        current: root.gestureLeft
        onSelected: function(value) { root.setGesture("left", value) }
      }
    }

    Column {
      width: (parent.width - parent.spacing) / 2
      spacing: Style.space(3)

      Text {
        textFormat: Text.PlainText
        text: root.t("holdRight")
        color: Util.alpha(Commons.Color.popups.text, 0.8)
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      SegmentedRow {
        width: parent.width
        options: root.gestureOptions
        current: root.gestureRight
        onSelected: function(value) { root.setGesture("right", value) }
      }
    }
  }
  }

  AccordionSection {
    title: root.t("wellness")

    ActionButton {
      label: root.t("measure")
      onClicked: root.setSetting("dosimeter", true)
    }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: (root.wellness.db === undefined || root.wellness.db === null)
        ? root.t("noReading")
        : root.t("liveDb").arg(Number(root.wellness.db).toFixed(1))
      color: Util.alpha(Commons.Color.popups.text, 0.8)
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
      wrapMode: Text.Wrap
    }

    ActionButton {
      label: root.t("fitTest")
      onClicked: root.setSetting("eartip", true)
    }

    Text {
      width: parent.width
      visible: root.wellness.eartip !== undefined
      textFormat: Text.PlainText
      text: root.wellness.eartip && root.wellness.eartip.length
        ? root.t("fitResults").arg(root.wellness.eartip.join(", "))
        : root.t("fitNoResults")
      color: Util.alpha(Commons.Color.popups.text, 0.8)
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
      wrapMode: Text.Wrap
    }
  }

  AccordionSection {
    title: root.t("device")

    Repeater {
      model: [
        { label: root.t("caseShort"), fw: root.software.case, sn: root.hardware.case },
        { label: root.t("leftShort"), fw: root.software.left, sn: root.hardware.left },
        { label: root.t("rightShort"), fw: root.software.right, sn: root.hardware.right }
      ]

      delegate: Text {
        required property var modelData
        width: parent.width
        textFormat: Text.PlainText
        text: modelData.label + "  ·  " + root.t("firmware") + " " + (modelData.fw || "—")
          + "  ·  " + root.t("serial") + " " + (modelData.sn || "—")
        color: Util.alpha(Commons.Color.popups.text, 0.8)
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }
    }
  }

  AccordionSection {
    title: root.t("history")

    Canvas {
      id: historyCanvas
      width: parent.width
      height: Style.space(64)

      onPaint: {
        var ctx = getContext("2d")
        ctx.clearRect(0, 0, width, height)

        var points = root.history || []
        if (points.length < 2) {
          ctx.fillStyle = String(Util.alpha(Commons.Color.popups.text, 0.4))
          ctx.font = "11px sans-serif"
          ctx.fillText(root.t("historyEmpty"), 2, height / 2)
          return
        }

        function draw(index, color) {
          ctx.beginPath()
          var started = false
          for (var i = 0; i < points.length; i++) {
            var value = points[i][index]
            if (value === null || value === undefined) continue
            var x = (i / (points.length - 1)) * width
            var y = height - Math.max(0, Math.min(100, value)) / 100 * height
            if (started) ctx.lineTo(x, y)
            else { ctx.moveTo(x, y); started = true }
          }
          if (started) {
            ctx.strokeStyle = color
            ctx.lineWidth = 1.5
            ctx.stroke()
          }
        }

        draw(1, String(Commons.Color.accent))
        draw(2, String(Commons.Color.accent))
        draw(3, String(Commons.Color.warning))
      }
    }

    Connections {
      target: root
      function onHistoryChanged() { historyCanvas.requestPaint() }
    }
  }
  }
}
