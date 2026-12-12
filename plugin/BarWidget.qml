import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell.Services.Mpris
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "weston.pixelbuds"

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  property bool hasData: false
  property bool online: true
  property int leftLevel: -1
  property int rightLevel: -1
  property int caseLevel: -1
  property bool leftCharging: false
  property bool rightCharging: false
  property bool caseCharging: false
  property bool caseStale: false
  property bool channelBusy: false
  property var settings: ({})
  property var behavior: ({})
  property var software: ({})
  property var hardware: ({})
  property var history: []
  property var wellness: ({})
  property bool leftInEar: false
  property bool rightInEar: false
  property var commandQueue: []
  property bool leftInCase: false
  property bool rightInCase: false
  property bool caseInCase: false
  property string deviceName: ""
  property bool popupOpen: false

  // Pause media when the buds disconnect (put back in the case, powered off,
  // out of range). The buds' in-ear wear sensor is not exposed over BlueZ,
  // so disconnect is the closest signal Linux gets to "headphones removed".
  property string budAddress: ""
  property string stateMac: ""
  property bool daemonRunning: true
  property bool pauseOnDisconnect: true
  property bool budsWereConnected: false

  readonly property var budsDevice: {
    var list = Bluetooth.devices ? Bluetooth.devices.values : []
    var wanted = String(root.budAddress || root.stateMac).toUpperCase()
    if (!wanted) return null
    for (var i = 0; i < list.length; i++) {
      if (String(list[i].address || "").toUpperCase() === wanted) return list[i]
    }
    return null
  }

  readonly property bool budsConnected: root.budsDevice ? !!root.budsDevice.connected : false

  onBudsConnectedChanged: {
    if (root.pauseOnDisconnect && root.budsWereConnected && !root.budsConnected) root.pauseMedia()
    root.budsWereConnected = root.budsConnected
  }

  Component.onCompleted: {
    root.budsWereConnected = root.budsConnected
    root.poll()
  }

  function pauseMedia() {
    var players = Mpris.players ? Mpris.players.values : []
    for (var i = 0; i < players.length; i++) {
      var player = players[i]
      if (!player || !player.isPlaying) continue
      if (player.canPause) player.pause()
      else if (player.canTogglePlaying) player.togglePlaying()
    }
  }

  readonly property string pluginDir: {
    var dir = String(Qt.resolvedUrl("."))
    if (dir.indexOf("file://") === 0) dir = dir.substring(7)
    return dir.replace(/\/$/, "")
  }
  readonly property string helperPath: pluginDir + "/battery.py"

  function pct(value) {
    return value < 0 ? "—" : Commons.I18n.formatNumber(value)
  }

  function chargingText(value, charging, inCase) {
    if (value < 0) return ""
    if (charging) return "+"
    if (inCase) return " (" + strings.t("inCase") + ")"
    return ""
  }

  readonly property string barNumbers: {
    if (!root.hasData || !root.online) return ""
    return root.pct(root.leftLevel) + " " + root.pct(root.rightLevel) + " " + root.pct(root.caseLevel)
  }

  readonly property string tipText: {
    if (!root.hasData) return ""
    if (!root.online) return root.channelBusy ? strings.t("tooltipBusy") : strings.t("tooltipOffline")
    return strings.t("tooltip")
      .arg(root.pct(root.leftLevel) + root.chargingText(root.leftLevel, root.leftCharging, root.leftInCase))
      .arg(root.pct(root.rightLevel) + root.chargingText(root.rightLevel, root.rightCharging, root.rightInCase))
      .arg(root.pct(root.caseLevel) + root.chargingText(root.caseLevel, root.caseCharging, root.caseInCase))
  }

  readonly property int lowest: {
    if (!root.online) return 100
    var values = [root.leftLevel, root.rightLevel].filter(function(value) { return value >= 0 })
    return values.length ? Math.min.apply(null, values) : 100
  }

  readonly property bool isAlerting: root.hasData && root.online && root.lowest <= 15

  visible: root.hasData
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function applyState(raw) {
    var text = String(raw || "").trim()
    if (!text) return
    var parsed
    try { parsed = JSON.parse(text) } catch (e) { return }
    if (!parsed || typeof parsed !== "object") return

    root.leftLevel = parsed.left === undefined ? -1 : Number(parsed.left)
    root.rightLevel = parsed.right === undefined ? -1 : Number(parsed.right)
    root.caseLevel = parsed.case === undefined ? -1 : Number(parsed.case)
    root.leftCharging = parsed.leftCharging === true
    root.rightCharging = parsed.rightCharging === true
    root.caseCharging = parsed.caseCharging === true
    root.caseStale = parsed.caseStale === true
    root.channelBusy = parsed.channelBusy === true
    root.stateMac = typeof parsed.mac === "string" ? parsed.mac : ""
    root.daemonRunning = parsed.daemon !== false
    root.settings = (parsed.settings && typeof parsed.settings === "object") ? parsed.settings : ({})
    root.behavior = (parsed.behavior && typeof parsed.behavior === "object") ? parsed.behavior : ({})
    root.software = (parsed.software && typeof parsed.software === "object") ? parsed.software : ({})
    root.hardware = (parsed.hardware && typeof parsed.hardware === "object") ? parsed.hardware : ({})
    root.history = Array.isArray(parsed.history) ? parsed.history : []
    root.wellness = (parsed.wellness && typeof parsed.wellness === "object") ? parsed.wellness : ({})
    root.leftInEar = parsed.leftInEar === true
    root.rightInEar = parsed.rightInEar === true
    root.leftInCase = parsed.leftInCase === true
    root.rightInCase = parsed.rightInCase === true
    root.caseInCase = parsed.caseInCase === true
    root.online = parsed.online === true
    root.deviceName = typeof parsed.name === "string" ? parsed.name.slice(0, 64) : ""
    root.hasData = true
  }

  function clearState() {
    root.hasData = false
    root.online = true
    root.leftLevel = -1
    root.rightLevel = -1
    root.caseLevel = -1
    root.leftCharging = false
    root.rightCharging = false
    root.caseCharging = false
    root.caseStale = false
    root.channelBusy = false
    root.stateMac = ""
    root.daemonRunning = true
    root.settings = ({})
    root.behavior = ({})
    root.software = ({})
    root.hardware = ({})
    root.history = []
    root.wellness = ({})
    root.leftInEar = false
    root.rightInEar = false
    root.leftInCase = false
    root.rightInCase = false
    root.caseInCase = false
  }

  function poll() {
    if (!stateProc.running) stateProc.running = true
  }

  function close() { root.popupOpen = false }

  function setSetting(name, value) {
    var next = {}
    for (var key in root.settings) next[key] = root.settings[key]
    next[name] = value
    root.settings = next

    root.commandQueue.push({ setting: name, value: value })
    root.runNextCommand()
  }

  function runNextCommand() {
    if (commandProc.running || root.commandQueue.length === 0) return
    var command = root.commandQueue.shift()
    commandProc.pending = JSON.stringify(command)
    commandProc.running = true
  }

  function refreshSettings() {
    var names = [
      "anc", "eq", "balance", "mono", "multipoint", "ohd",
      "speech_detection", "volume_eq", "volume_exposure", "gestures",
      "gesture_control"
    ]
    for (var i = 0; i < names.length; i++) root.commandQueue.push({ setting: names[i] })
    root.runNextCommand()
  }

  onPopupOpenChanged: if (root.popupOpen) root.refreshSettings()

  Timer {
    interval: 5000
    repeat: true
    running: true
    onTriggered: root.poll()
  }

  Process {
    id: stateProc
    command: ["/usr/bin/python3", root.helperPath]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyState(text)
    }
    onExited: function(code) { if (code !== 0) root.clearState() }
  }

  Process {
    id: commandProc
    property string pending: "{}"
    command: ["/usr/bin/python3", root.pluginDir + "/pbctl.py", pending]
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(code) {
      root.runNextCommand()
      commandPoll.restart()
    }
  }

  Timer {
    id: commandPoll
    interval: 500
    onTriggered: root.poll()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: root.hasData
    tooltipText: root.tipText
    active: root.isAlerting
    dimmed: root.hasData && !root.online
    fixedWidth: root.vertical ? -1
      : (barNumbersText.visible
        ? Math.max(Style.bar.iconSlot, Math.ceil(barContent.implicitWidth + button.scaledHorizontalMargin * 2))
        : Style.bar.iconSlot)
    fixedHeight: root.vertical ? Style.bar.iconSlot : -1
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.popupOpen = !root.popupOpen
      else if (mouseButton === Qt.MiddleButton) root.poll()
    }

    Row {
      id: barContent
      anchors.centerIn: parent
      spacing: Style.space(5)
      scale: button.pressScale

      property real activeBlend: button.active && button.useActiveColor ? 1 : 0
      readonly property color inkColor: Util.mix(button.foreground, button.activeColor, activeBlend)

      Behavior on activeBlend {
        enabled: !root.bar || root.bar.foregroundAnimationEnabled
        NumberAnimation { duration: Style.duration(160) }
      }

      PixelBudsIcon {
        id: barCaseIcon
        anchors.verticalCenter: parent.verticalCenter
        kind: "case"
        compact: true
        width: Style.bar.iconCanvas
        height: Style.bar.iconCanvas
        color: barContent.inkColor
        accentColor: Commons.Color.accent
        charging: root.online && root.caseCharging && !root.caseStale
      }

      Text {
        id: barNumbersText
        visible: root.online && !root.vertical && root.barNumbers !== ""
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: (barMetrics.descent - barMetrics.ascent + barMetrics.tightBoundingRect("0").height) / 2
        textFormat: Text.PlainText
        text: root.barNumbers
        color: barContent.inkColor
        font.family: button.fontFamily
        font.pixelSize: Style.font.body
        renderType: Text.NativeRendering
      }

      FontMetrics {
        id: barMetrics
        font: barNumbersText.font
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(popupContent.implicitHeight)

    PopupContent {
      id: popupContent
      width: parent.width
      strings: strings
      deviceName: root.deviceName
      online: root.online
      caseLevel: root.caseLevel
      leftLevel: root.leftLevel
      rightLevel: root.rightLevel
      caseCharging: root.caseCharging
      caseStale: root.caseStale
      leftCharging: root.leftCharging
      rightCharging: root.rightCharging
      leftInCase: root.leftInCase
      rightInCase: root.rightInCase
      leftInEar: root.leftInEar
      rightInEar: root.rightInEar
      settings: root.settings
      channelBusy: root.channelBusy
      daemonRunning: root.daemonRunning
      behavior: root.behavior
      software: root.software
      hardware: root.hardware
      history: root.history
      wellness: root.wellness
      onSetSetting: function(name, value) { root.setSetting(name, value) }
    }
  }
}
