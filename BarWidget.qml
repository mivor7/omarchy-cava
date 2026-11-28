import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Unified Now Playing bar item + live 4-band monochrome audio visualizer (io.github.mivor7.cava).
// - Appears on the top bar ONLY while audio/media is actively playing (or while its
//   pop-up is open), and disappears completely (0px, visible: false) when idle/paused.
// - Matches neighboring BarIconButton status icons: bare on the glassy bar (no pill
//   box or border), sculpted soft-rounded white Play glyph + crisp physical-pixel
//   4-bar micro-waveform in pure barForeground monochrome.
// - Interactions: Left-click toggles pop-up · Right-click Play/Pause ·
//   Middle-click Next · Scroll wheel Previous/Next.
Panel {
  id: root
  moduleName: "io.github.mivor7.cava"
  ipcTarget: "io.github.mivor7.cava"

  readonly property bool vertical: !!bar && bar.vertical
  readonly property int barCount: 6
  // Musical 6-band contour with distinct peaks and valleys (never a flat block).
  readonly property var bandWeights: [0.78, 0.96, 1.00, 0.88, 0.94, 0.74]
  readonly property var restProfile: [0.20, 0.66, 0.96, 0.36, 0.82, 0.34]
  readonly property var pausedPhysBars: [4, 8, 12, 6, 10, 4]

  property var levels: [0, 0, 0, 0, 0, 0]
  property bool cavaActive: false
  property string preferredDbusName: ""
  property real livePosition: 0
  property bool scrubbing: false
  property real scrubRatio: 0
  property real wheelAccumulator: 0

  readonly property var rawPlayers: Mpris.players ? Mpris.players.values : []
  readonly property var mediaPlayers: filterMediaPlayers()
  readonly property var activePlayer: selectActivePlayer()
  readonly property bool hasMedia: activePlayer !== null
  readonly property bool isPlaying: !!(activePlayer && activePlayer.isPlaying)
  // Appear ONLY when something is actively playing (or while the pop-up is open).
  readonly property bool shownInBar: root.isPlaying || root.cavaActive || root.opened

  readonly property string trackTitle: activePlayer ? String(activePlayer.trackTitle || "") : ""
  readonly property string trackArtist: activePlayer ? String(activePlayer.trackArtist || "") : ""
  readonly property string trackAlbum: (activePlayer && activePlayer.trackAlbum) ? String(activePlayer.trackAlbum || "") : ""
  readonly property string playerIdentity: {
    if (!activePlayer) return ""
    var raw = String(activePlayer.identity || activePlayer.desktopEntry || "")
    if (!raw) return ""
    return raw.charAt(0).toUpperCase() + raw.slice(1)
  }
  readonly property string trackArtUrl: (root.hasMedia && activePlayer.trackArtUrl) ? String(activePlayer.trackArtUrl) : ""
  readonly property real trackLength: (activePlayer && typeof activePlayer.length === "number" && activePlayer.length > 0) ? activePlayer.length : 0
  readonly property bool hasProgress: root.hasMedia && root.trackLength > 0 && activePlayer.positionSupported === true
  readonly property bool canSeekTrack: root.hasProgress && activePlayer.canSeek === true
  readonly property bool canShuffle: !!(activePlayer && activePlayer.shuffleSupported && activePlayer.canControl)
  readonly property bool isShuffled: !!(activePlayer && activePlayer.shuffle)
  readonly property bool canLoop: !!(activePlayer && activePlayer.loopSupported && activePlayer.canControl)
  readonly property int loopState: (activePlayer && typeof activePlayer.loopState === "number") ? activePlayer.loopState : 0

  readonly property string barTooltip: {
    if (!root.hasMedia) return root.cavaActive ? "Audio playing" : ""
    var head = root.trackTitle || root.playerIdentity || "Media"
    if (root.trackArtist) head += " — " + root.trackArtist
    if (!root.isPlaying) head += " (Paused)"
    return head
  }

  readonly property real realDpr: {
    var monitor = Hyprland.focusedMonitor
    var scale = monitor && monitor.lastIpcObject ? Number(monitor.lastIpcObject.scale) : 0
    return scale > 0 ? scale : 1.25
  }

  function snap(v) {
    return Math.round(v * root.realDpr) / root.realDpr
  }

  readonly property int barExtent: root.bar ? root.bar.barSize : Style.bar.sizeHorizontal
  readonly property color fgColor: root.bar ? root.bar.barForeground : Commons.Color.foreground
  readonly property color accentColor: Commons.Color.accent

  // Bare physical-pixel geometry matching neighboring right-bar BarIconButton glyphs
  // (16 physical-px optical height, zero pill box/border, exact inter-icon rhythm).
  readonly property real d: root.realDpr
  readonly property int canvasPhysH: 2 * Math.max(8, Math.round(Style.bar.iconSize * 0.66 * d / 2)) // 16 physical px (even)
  readonly property int badgePhys: canvasPhysH                                                      // 16x16 crisp solid circle
  readonly property int innerGapPhys: 6                                                             // 6 physical px between circle & wave
  readonly property int barWidthPhys: 2                                                             // 2 physical px crisp bar width
  readonly property int barGapPhys: 3                                                               // 3 physical px pure air between bars
  readonly property int maxBarPhys: canvasPhysH - 2                                                 // 14 physical px max bar height (even)
  readonly property int minBarPhys: 2                                                               // 2 physical px floor during live audio
  readonly property int wavePhysW: root.barCount * barWidthPhys + (root.barCount - 1) * barGapPhys  // 27 physical px
  readonly property int groupPhysW: badgePhys + innerGapPhys + wavePhysW                            // 49 physical px
  readonly property int outerMarginPhys: Math.max(8, Math.round((Style.bar.iconSlot - Style.bar.iconSize) * 0.5 * d))

  // Keep logical aliases used by the pop-up's mini waveform & vertical fallback.
  readonly property real iconBoxSize: badgePhys / d
  readonly property real barThickness: barWidthPhys / d
  readonly property real barGap: barGapPhys / d
  readonly property real maxBarSpan: maxBarPhys / d
  readonly property real minBarSpan: minBarPhys / d
  readonly property real waveLength: wavePhysW / d
  readonly property real contentExtent: groupPhysW / d
  readonly property real fullWidth: (groupPhysW + outerMarginPhys * 2) / d
  readonly property real fullHeight: (groupPhysW + outerMarginPhys * 2) / d
  readonly property real openPanelIndicatorWidth: root.vertical ? Style.space(10) : Math.max(Style.space(14), Math.round(contentExtent * 0.88))

  // Snap fractional X/Y placement on the bar to the physical pixel grid (same as m.workspaces).
  property real phaseX: 0
  property real phaseY: 0
  function syncPhase() {
    if (!barCanvas) return
    var p = barCanvas.mapToItem(null, 0, 0)
    var px = (p.x - phaseShift.x) * d, py = (p.y - phaseShift.y) * d
    phaseX = px - Math.floor(px + 0.0005)
    phaseY = py - Math.floor(py + 0.0005)
  }
  Timer { id: phaseTimer; interval: 90; onTriggered: root.syncPhase() }
  onXChanged: phaseTimer.restart()
  onYChanged: phaseTimer.restart()
  onWidthChanged: phaseTimer.restart()
  onShownInBarChanged: if (shownInBar) phaseTimer.restart()

  readonly property string configPath: {
    var url = String(Qt.resolvedUrl("cava.conf"))
    return url.indexOf("file://") === 0 ? url.slice(7) : url
  }

  function hex(c) {
    var parts = [c.r, c.g, c.b].map(function(v) {
      return ("0" + Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16)).slice(-2)
    })
    return "#" + parts.join("")
  }

  // Precision 4x-supersampled SF-Symbols-inspired rounded transport icons.
  function transportSvg(kind, col) {
    var fg = root.hex(col)
    var body = ""
    if (kind === "pause") {
      body = '<rect x="5.8" y="3.8" width="4.4" height="16.4" rx="2.1" fill="' + fg + '"/>'
           + '<rect x="13.8" y="3.8" width="4.4" height="16.4" rx="2.1" fill="' + fg + '"/>'
    } else if (kind === "prev") {
      body = '<rect x="4.6" y="4.8" width="2.8" height="14.4" rx="1.4" fill="' + fg + '"/>'
           + '<path d="M19.4 5.8A1.8 1.8 0 0 0 16.7 4.25L8.9 10.45A1.95 1.95 0 0 0 8.9 13.55L16.7 19.75A1.8 1.8 0 0 0 19.4 18.2Z" fill="' + fg + '"/>'
    } else if (kind === "next") {
      body = '<path d="M4.6 5.8A1.8 1.8 0 0 1 7.3 4.25L15.1 10.45A1.95 1.95 0 0 1 15.1 13.55L7.3 19.75A1.8 1.8 0 0 1 4.6 18.2Z" fill="' + fg + '"/>'
           + '<rect x="16.6" y="4.8" width="2.8" height="14.4" rx="1.4" fill="' + fg + '"/>'
    } else if (kind === "shuffle") {
      body = '<path d="M16.5 4.5L20 7.5L16.5 10.5M16.5 13.5L20 16.5L16.5 19.5M4 7.5H7.2C9.5 7.5 10.8 9.2 12.2 12C13.6 14.8 14.9 16.5 17.2 16.5H19.5M4 16.5H7.2C8.6 16.5 9.6 15.8 10.5 14.5M13.6 9.5C14.5 8.2 15.5 7.5 17.2 7.5H19.5" stroke="' + fg + '" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round"/>'
    } else if (kind === "repeat" || kind === "repeatOne") {
      body = '<path d="M17 3.8L20 6.8L17 9.8M7 20.2L4 17.2L7 14.2M19.5 6.8H8.2A4.2 4.2 0 0 0 4 11V12M4.5 17.2H15.8A4.2 4.2 0 0 0 20 13V12" stroke="' + fg + '" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round"/>'
      if (kind === "repeatOne") {
        body += '<path d="M11.1 10.3L12.5 9.3V14.7" stroke="' + fg + '" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"/>'
      }
    } else {
      // Sculpted equilateral Play wedge with continuous-tangent rounded vertices.
      body = '<path d="M5.8 5.3A2.2 2.2 0 0 1 9.1 3.4L20.4 10.1A2.2 2.2 0 0 1 20.4 13.9L9.1 20.6A2.2 2.2 0 0 1 5.8 18.7Z" fill="' + fg + '"/>'
    }
    return "data:image/svg+xml;utf8," + encodeURIComponent(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none">' + body + '</svg>'
    )
  }

  // Solid monochrome circular Play/Pause badge with crisp dark cut-out mark
  // (matches the solid white icon weight of Speaker/Wi-Fi/Battery & [I] badge).
  function barCircleSvg(kind, fgCol, cutCol) {
    var fg = root.hex(fgCol)
    var cut = root.hex(cutCol)
    var mark = ""
    if (kind === "pause") {
      mark = '<rect x="7.8" y="7.2" width="3.0" height="9.6" rx="1.2" fill="' + cut + '"/>'
           + '<rect x="13.2" y="7.2" width="3.0" height="9.6" rx="1.2" fill="' + cut + '"/>'
    } else {
      // Exact Minkowski-rounded equilateral triangle optically centered at (12, 12).
      mark = '<path d="M10.4 8.0L16.6 12.0L10.4 16.0Z" fill="' + cut + '" stroke="' + cut + '" stroke-width="2.4" stroke-linejoin="round"/>'
    }
    return "data:image/svg+xml;utf8," + encodeURIComponent(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none">'
      + '<circle cx="12" cy="12" r="12" fill="' + fg + '" fill-opacity="0.94"/>'
      + mark + '</svg>'
    )
  }

  // Sculpted vinyl-disc SVG fallback for the pop-up hero card when cover art is absent.
  function discIconSvg(primaryCol, accentCol) {
    var fg = root.hex(primaryCol)
    var ac = root.hex(accentCol)
    return "data:image/svg+xml;utf8," + encodeURIComponent(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none">'
      + '<circle cx="12" cy="12" r="10.2" fill="' + fg + '" fill-opacity="0.12" stroke="' + fg + '" stroke-opacity="0.82" stroke-width="1.5"/>'
      + '<path d="M6.8 9.2A6 6 0 0 1 14.8 6.7" stroke="' + fg + '" stroke-opacity="0.42" stroke-width="1.15" stroke-linecap="round"/>'
      + '<path d="M17.2 14.8A6 6 0 0 1 9.2 17.3" stroke="' + fg + '" stroke-opacity="0.42" stroke-width="1.15" stroke-linecap="round"/>'
      + '<circle cx="12" cy="12" r="3.4" fill="' + ac + '" fill-opacity="0.92"/>'
      + '<circle cx="12" cy="12" r="1.25" fill="#0d0e12"/>'
      + '</svg>')
  }

  function playerId(p) {
    if (!p) return ""
    return String(p.dbusName || p.identity || p.desktopEntry || "")
  }

  function isRealMediaPlayer(p) {
    if (!p) return false
    return !!p.isPlaying || Boolean(String(p.trackTitle || "").trim()) || Boolean(String(p.trackArtist || "").trim())
  }

  function filterMediaPlayers() {
    var list = root.rawPlayers
    var out = []
    if (!list) return out
    for (var i = 0; i < list.length; i++) {
      if (root.isRealMediaPlayer(list[i])) out.push(list[i])
    }
    return out
  }

  function selectActivePlayer() {
    var list = root.mediaPlayers
    if (!list || list.length === 0) return null
    var preferred = null
    for (var i = 0; i < list.length; i++) {
      var p = list[i]
      if (root.preferredDbusName && root.playerId(p) === root.preferredDbusName) {
        preferred = p
        if (p.isPlaying) return p
      }
    }
    for (var j = 0; j < list.length; j++) {
      if (list[j].isPlaying) return list[j]
    }
    return preferred || list[0]
  }

  function togglePlayPause() {
    var p = root.activePlayer
    if (!p) return
    if (p.isPlaying && p.canPause) p.pause()
    else if (!p.isPlaying && p.canPlay) p.play()
    else if (p.canTogglePlaying) p.togglePlaying()
  }

  function goPrevious() {
    var p = root.activePlayer
    if (p && p.canGoPrevious) p.previous()
  }

  function goNext() {
    var p = root.activePlayer
    if (p && p.canGoNext) p.next()
  }

  function toggleShuffle() {
    var p = root.activePlayer
    if (p && root.canShuffle) p.shuffle = !p.shuffle
  }

  function cycleLoop() {
    var p = root.activePlayer
    if (!p || !root.canLoop) return
    // MprisLoopState: 0 = None, 1 = Track, 2 = Playlist
    p.loopState = (root.loopState + 1) % 3
  }

  function seekToRatio(ratio) {
    var p = root.activePlayer
    if (!p || !root.canSeekTrack || root.trackLength <= 0) return
    var clamped = Math.max(0, Math.min(1, ratio))
    var target = clamped * root.trackLength
    p.position = target
    root.livePosition = target
  }

  function seekBySeconds(deltaSec) {
    if (!root.canSeekTrack || root.trackLength <= 0) return
    root.seekToRatio((root.livePosition + deltaSec) / root.trackLength)
  }

  function stepSource(delta) {
    var list = root.mediaPlayers
    if (!list || list.length <= 1) return
    var cur = 0
    for (var i = 0; i < list.length; i++) {
      if (root.activePlayer && root.playerId(list[i]) === root.playerId(root.activePlayer)) {
        cur = i
        break
      }
    }
    var next = (cur + delta + list.length) % list.length
    root.preferredDbusName = root.playerId(list[next])
    root.syncPosition()
  }

  function scrollTrack(delta) {
    var wheel = Util.wheelSteps(root.wheelAccumulator, delta)
    root.wheelAccumulator = wheel.remainder
    if (wheel.steps === 0) return
    if (wheel.steps > 0) root.goPrevious()
    else root.goNext()
  }

  function formatTime(sec) {
    if (!isFinite(sec) || sec < 0) return "0:00"
    var total = Math.floor(sec)
    var h = Math.floor(total / 3600)
    var m = Math.floor((total % 3600) / 60)
    var s = total % 60
    var ss = s < 10 ? ("0" + s) : String(s)
    if (h > 0) return h + ":" + (m < 10 ? ("0" + m) : String(m)) + ":" + ss
    return m + ":" + ss
  }

  function syncPosition() {
    if (root.scrubbing) return
    var p = root.activePlayer
    if (p && typeof p.position === "number" && isFinite(p.position)) {
      root.livePosition = Math.max(0, p.position)
    } else {
      root.livePosition = 0
    }
  }

  function applyFrame(line) {
    var trimmed = String(line || "").trim()
    if (!trimmed) return
    var parts = trimmed.split(";")
    if (parts.length < root.barCount) return

    var next = []
    var peak = 0
    for (var i = 0; i < root.barCount; i++) {
      var v = parseInt(parts[i], 10)
      if (isNaN(v)) v = 0
      if (v < 0) v = 0
      if (v > 100) v = 100
      var norm = (v / 100.0) * root.bandWeights[i]
      if (norm > 1.0) norm = 1.0
      if (norm > peak) peak = norm
      next.push(norm)
    }

    if (peak > 0.018) {
      root.levels = next
      root.cavaActive = true
      silenceTimer.restart()
    } else if (root.cavaActive) {
      root.levels = [0, 0, 0, 0, 0, 0]
      if (!silenceTimer.running) silenceTimer.start()
    }
  }

  onIsPlayingChanged: {
    if (!root.isPlaying) {
      silenceTimer.interval = 220
      if (root.cavaActive) silenceTimer.restart()
    } else {
      silenceTimer.interval = 600
    }
  }

  onOpenedChanged: {
    if (opened) root.syncPosition()
    else root.scrubbing = false
  }
  onActivePlayerChanged: root.syncPosition()

  visible: root.shownInBar
  implicitWidth: root.shownInBar ? (root.vertical ? root.barExtent : root.fullWidth) : 0
  implicitHeight: root.shownInBar ? (root.vertical ? root.fullHeight : root.barExtent) : 0
  opacity: root.shownInBar ? 1.0 : 0.0

  Behavior on opacity {
    NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic }
  }

  // Progress timer runs ONLY while the popup is open and playing.
  Timer {
    interval: 500
    repeat: true
    running: root.opened && root.hasProgress && root.isPlaying && !root.scrubbing
    onTriggered: root.syncPosition()
  }

  Timer {
    id: silenceTimer
    interval: 600
    repeat: false
    onTriggered: {
      root.cavaActive = false
      root.levels = [0, 0, 0, 0, 0, 0]
    }
  }

  Timer {
    id: restartTimer
    interval: 2500
    repeat: false
    onTriggered: {
      if (!cavaProc.running) cavaProc.running = true
    }
  }

  Process {
    id: cavaProc
    command: ["cava", "-p", root.configPath]
    running: true
    stdout: SplitParser {
      onRead: function(data) { root.applyFrame(data) }
    }
    onExited: {
      root.cavaActive = false
      root.levels = [0, 0, 0, 0, 0, 0]
      restartTimer.restart()
    }
  }

  Component.onDestruction: {
    restartTimer.stop()
    silenceTimer.stop()
    cavaProc.running = false
  }

  // ---- Bare Monochrome Top-Bar Item (matches BarIconButton design language) ----

  WidgetButton {
    id: barButton
    anchors.fill: parent
    bar: root.bar
    interactive: root.shownInBar
    labelVisible: false
    hasVisualContent: root.shownInBar
    fixedWidth: root.vertical ? root.barExtent : root.fullWidth
    fixedHeight: root.vertical ? root.fullHeight : root.barExtent
    tooltipText: root.barTooltip

    onPressed: function(btn) {
      if (btn === Qt.RightButton) root.togglePlayPause()
      else if (btn === Qt.MiddleButton) root.goNext()
      else root.toggle()
    }
    onWheelMoved: function(delta) { root.scrollTrack(delta) }

    // Bare physical-pixel-locked Now Playing group (16px solid Play circle + 6 crisp equalizer bars).
    Item {
      id: barCanvas
      anchors.fill: parent
      scale: barButton.pressScale
      transform: Translate { id: phaseShift; x: -root.phaseX / root.d; y: -root.phaseY / root.d }

      // Horizontal bar layout: drawn in exact physical-pixel coordinates, then scaled 1/d.
      Item {
        visible: !root.vertical
        readonly property int barPhysH: Math.round(parent.height * root.d)
        readonly property int barPhysW: Math.round(parent.width * root.d)
        x: Math.floor((barPhysW - root.groupPhysW) / 2) / root.d
        y: Math.floor((barPhysH - root.canvasPhysH) / 2) / root.d
        width: root.groupPhysW
        height: root.canvasPhysH
        scale: 1 / root.d
        transformOrigin: Item.TopLeft

        // Crisp 16x16 solid monochrome Play/Pause circle (optical match to Speaker/Wi-Fi/Battery).
        Image {
          x: 0
          y: 0
          width: root.badgePhys
          height: root.badgePhys
          sourceSize: Qt.size(root.badgePhys * 4, root.badgePhys * 4)
          source: root.barCircleSvg(
            (root.hasMedia && !root.isPlaying && !root.cavaActive) ? "pause" : "play",
            root.fgColor,
            Commons.Color.background
          )
          opacity: (root.cavaActive || root.isPlaying || barButton.tooltipHovered || root.opened) ? 1.0 : 0.82
          smooth: true
          mipmap: true
          Behavior on opacity { NumberAnimation { duration: Style.duration(120) } }
        }

        // 6 razor-crisp integer-pixel visualizer bars with 3 pure pixels of air between each bar.
        Repeater {
          model: root.barCount

          Rectangle {
            required property int index
            readonly property real liveVal: (root.levels && index < root.levels.length) ? root.levels[index] : 0
            readonly property real curved: Math.pow(Math.max(0, root.cavaActive ? liveVal : root.restProfile[index]), 0.78)
            // Even physical pixel height (2..14) so (canvasPhysH - h) / 2 is always an exact integer!
            readonly property int activePhysH: Math.max(
              root.minBarPhys,
              2 * Math.round((root.minBarPhys + curved * (root.maxBarPhys - root.minBarPhys)) / 2)
            )
            readonly property int targetPhysH: (root.cavaActive || root.isPlaying)
              ? activePhysH
              : root.pausedPhysBars[index]

            property real animH: targetPhysH
            Behavior on animH {
              NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutCubic }
            }

            readonly property int drawnPhysH: Math.max(root.minBarPhys, 2 * Math.round(animH / 2))
            x: root.badgePhys + root.innerGapPhys + index * (root.barWidthPhys + root.barGapPhys)
            y: (root.canvasPhysH - drawnPhysH) / 2
            width: root.barWidthPhys
            height: drawnPhysH
            radius: root.barWidthPhys / 2
            antialiasing: true
            color: root.fgColor
            opacity: root.cavaActive
              ? (0.86 + curved * 0.14)
              : (root.isPlaying ? 0.86 : (barButton.tooltipHovered || root.opened ? 0.68 : 0.54))
            Behavior on opacity {
              NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
            }
          }
        }
      }

      // Vertical bar layout fallback.
      Column {
        visible: root.vertical
        anchors.centerIn: parent
        spacing: Style.space(5)

        Image {
          width: root.iconBoxSize
          height: root.iconBoxSize
          anchors.horizontalCenter: parent.horizontalCenter
          sourceSize: Qt.size(Math.max(20, Math.round(width * root.realDpr * 4)), Math.max(20, Math.round(height * root.realDpr * 4)))
          source: root.barCircleSvg(
            (root.hasMedia && !root.isPlaying && !root.cavaActive) ? "pause" : "play",
            root.fgColor,
            Commons.Color.background
          )
          smooth: true
          mipmap: true
        }

        Item {
          width: root.maxBarSpan
          height: root.waveLength
          anchors.horizontalCenter: parent.horizontalCenter

          Repeater {
            model: root.barCount

            Item {
              required property int index
              readonly property real liveVal: (root.levels && index < root.levels.length) ? root.levels[index] : 0
              readonly property real idleVal: (root.isPlaying && !root.cavaActive) ? root.restProfile[index] * 0.55 : 0.18
              readonly property real effLevel: root.cavaActive ? liveVal : idleVal
              readonly property real curved: Math.pow(Math.max(0, effLevel), 0.78)
              readonly property real rawW: root.minBarSpan + curved * (root.maxBarSpan - root.minBarSpan)
              readonly property real snappedW: Math.max(root.minBarSpan, Math.round(rawW * root.realDpr) / root.realDpr)

              x: 0
              y: Math.round(index * (root.barThickness + root.barGap) * root.realDpr) / root.realDpr
              width: parent.width
              height: root.barThickness

              Rectangle {
                anchors.centerIn: parent
                width: parent.snappedW
                height: parent.height
                radius: height / 2
                antialiasing: true
                color: root.fgColor
                opacity: (root.cavaActive || root.isPlaying) ? (0.80 + parent.curved * 0.20) : 0.48

                Behavior on width {
                  NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutCubic }
                }
              }
            }
          }
        }
      }
    }
  }

  // ---- Refined Now Playing Pop-up (macOS Tahoe / Dynamic Island Inspired) ----

  KeyboardPanel {
    id: panel
    anchorItem: barButton
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(306))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(390))

    content: PanelKeyCatcher {
      id: keyCatcher
      implicitHeight: popupCol.implicitHeight
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onActivateRequested: root.togglePlayPause()
      onMoveRequested: function(dx, dy) {
        if (dx < 0) root.goPrevious()
        else if (dx > 0) root.goNext()
        else if (dy < 0) root.stepSource(-1)
        else if (dy > 0) root.stepSource(1)
      }
      onTextKey: function(t) {
        if (t === " ") root.togglePlayPause()
        else if (t === "s" || t === "S") root.toggleShuffle()
        else if (t === "r" || t === "R") root.cycleLoop()
      }

      Column {
        id: popupCol
        width: parent.width
        spacing: Style.space(12)

        // Hero Now Playing card with subtle blurred album-art ambient glow
        Item {
          id: heroCard
          width: parent.width
          height: Math.max(Style.space(76), heroRow.implicitHeight + Style.space(18))

          // Clipped ambient artwork wash + subtle tinted glass backing
          Rectangle {
            id: heroBg
            anchors.fill: parent
            radius: Math.max(6, Style.cornerRadius)
            color: Util.alpha(Commons.Color.popups.text, 0.045)
            clip: true
            // clip only cuts a rectangle; mask to the rounded shape so the
            // blurred artwork never bleeds into the corners.
            layer.enabled: true
            layer.smooth: true
            layer.effect: MultiEffect {
              maskEnabled: true
              maskSource: heroMask
              maskThresholdMin: 0.5
              maskSpreadAtMin: 1.0
            }

            Image {
              id: ambientSrc
              anchors.fill: parent
              source: root.trackArtUrl
              sourceSize: Qt.size(96, 96)
              fillMode: Image.PreserveAspectCrop
              asynchronous: true
              visible: false
              layer.enabled: true
            }

            MultiEffect {
              anchors.fill: parent
              anchors.margins: -Style.space(12)
              visible: ambientSrc.status === Image.Ready && root.trackArtUrl !== ""
              source: ambientSrc
              blurEnabled: true
              blur: 1.0
              blurMax: 48
              saturation: 0.30
              opacity: 0.22
            }
          }

          Rectangle {
            id: heroMask
            anchors.fill: heroBg
            radius: heroBg.radius
            visible: false
            layer.enabled: true
            layer.smooth: true
          }

          // 1 physical-px inner hairline on the hero card
          Rectangle {
            readonly property real d: root.realDpr
            width: Math.round(parent.width * d)
            height: Math.round(parent.height * d)
            scale: 1 / d
            transformOrigin: Item.TopLeft
            radius: Math.max(6, Style.cornerRadius) * d
            color: "transparent"
            border.width: 1
            border.color: Util.alpha(Commons.Color.popups.text, 0.11)
            antialiasing: true
          }

          Row {
            id: heroRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Style.space(9)
            anchors.rightMargin: Style.space(10)
            spacing: Style.space(11)

            // 60x60 Rounded Album Cover Jewel (with soft shadow + specular rim)
            Item {
              id: artFrame
              readonly property bool hasReadyArt: artImg.status === Image.Ready && root.trackArtUrl !== ""
              readonly property real artRadius: Math.max(5, Style.cornerRadius - 1)
              width: Style.space(60)
              height: Style.space(60)
              anchors.verticalCenter: parent.verticalCenter

              // Soft shadow beneath album cover
              Rectangle {
                id: artShadowSrc
                anchors.fill: parent
                radius: artFrame.artRadius
                color: "black"
                visible: false
                layer.enabled: true
              }
              MultiEffect {
                source: artShadowSrc
                x: 0; y: 2
                width: artFrame.width; height: artFrame.height
                autoPaddingEnabled: true
                blurEnabled: true
                blur: 0.65
                blurMax: 16
                opacity: artFrame.hasReadyArt ? 0.34 : 0.16
              }

              Rectangle {
                anchors.fill: parent
                radius: artFrame.artRadius
                color: Util.alpha(Commons.Color.popups.text, 0.06)
              }

              Item {
                anchors.fill: parent
                visible: artFrame.hasReadyArt

                Image {
                  id: artImg
                  anchors.fill: parent
                  source: root.trackArtUrl
                  sourceSize: Qt.size(Math.ceil(width * root.realDpr * 2), Math.ceil(height * root.realDpr * 2))
                  fillMode: Image.PreserveAspectCrop
                  smooth: true
                  mipmap: true
                  asynchronous: true
                  visible: false
                  layer.enabled: true
                  layer.smooth: true
                }

                Rectangle {
                  id: artMask
                  anchors.fill: parent
                  radius: artFrame.artRadius
                  visible: false
                  layer.enabled: true
                  layer.smooth: true
                }

                MultiEffect {
                  anchors.fill: parent
                  source: artImg
                  maskEnabled: true
                  maskSource: artMask
                  maskThresholdMin: 0.5
                  maskSpreadAtMin: 1.0
                }
              }

              // Fallback sculpted disc centerpiece when no cover art is supplied
              Image {
                anchors.centerIn: parent
                visible: !artFrame.hasReadyArt
                width: Style.space(34)
                height: Style.space(34)
                sourceSize: Qt.size(Math.round(width * root.realDpr * 4), Math.round(height * root.realDpr * 4))
                source: root.discIconSvg(Commons.Color.popups.text, Commons.Color.accent)
                opacity: root.hasMedia ? 0.90 : 0.45
                smooth: true
                mipmap: true
              }

              // 1 physical-px specular rim over album art
              Rectangle {
                readonly property real d: root.realDpr
                width: Math.round(parent.width * d)
                height: Math.round(parent.height * d)
                scale: 1 / d
                transformOrigin: Item.TopLeft
                radius: artFrame.artRadius * d
                color: "transparent"
                border.width: 1
                border.color: Util.alpha(Commons.Color.popups.text, artFrame.hasReadyArt ? 0.20 : 0.12)
                antialiasing: true
              }
            }

            // Metadata stack + mini live equalizer badge
            Column {
              width: parent.width - artFrame.width - parent.spacing
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(3)

              // Eyebrow row: [Player Name · State] + [Live 6-bar mini equalizer]
              Item {
                width: parent.width
                height: Math.max(eyebrowRow.implicitHeight, Style.space(12))

                Row {
                  id: eyebrowRow
                  anchors.left: parent.left
                  anchors.right: popupWave.left
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(5)

                  Rectangle {
                    width: Style.space(5.5)
                    height: Style.space(5.5)
                    radius: width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: (root.isPlaying || root.cavaActive) ? Commons.Color.accent : Commons.Color.popups.text
                    opacity: (root.isPlaying || root.cavaActive) ? 0.95 : 0.35
                    Behavior on color { ColorAnimation { duration: Style.duration(150) } }
                  }

                  Text {
                    width: Math.max(0, parent.width - Style.space(11))
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: {
                      if (!root.hasMedia) return root.cavaActive ? "LIVE AUDIO" : "IDLE"
                      var src = root.playerIdentity || "Media"
                      return (root.isPlaying ? src : (src + " · Paused")).toUpperCase()
                    }
                    color: (root.isPlaying || root.cavaActive) ? Commons.Color.accent : Commons.Color.popups.text
                    opacity: (root.isPlaying || root.cavaActive) ? 0.92 : 0.50
                    font.family: Style.font.family
                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.6
                    elide: Text.ElideRight
                  }
                }

                // Airy 6-bar live spectrum visualizer inside the pop-up hero card.
                Row {
                  id: popupWave
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: root.barGap

                  Repeater {
                    model: root.barCount

                    Item {
                      required property int index
                      readonly property real liveVal: (root.levels && index < root.levels.length) ? root.levels[index] : 0
                      readonly property real idleVal: (root.isPlaying && !root.cavaActive) ? root.restProfile[index] * 0.45 : 0.0
                      readonly property real curved: Math.pow(Math.max(0, root.cavaActive ? liveVal : idleVal), 0.74)
                      readonly property real maxH: Style.space(12)
                      readonly property real minH: root.minBarSpan
                      readonly property real barH: Math.max(minH, Math.round((minH + curved * (maxH - minH)) * root.realDpr) / root.realDpr)

                      width: root.barThickness
                      height: maxH

                      Rectangle {
                        anchors.centerIn: parent
                        width: parent.width
                        height: parent.barH
                        radius: width / 2
                        antialiasing: true
                        color: Commons.Color.accent
                        opacity: (root.isPlaying || root.cavaActive) ? (0.68 + parent.curved * 0.32) : 0.28
                        Behavior on height { NumberAnimation { duration: Style.duration(65); easing.type: Easing.OutCubic } }
                      }
                    }
                  }
                }
              }

              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: root.hasMedia
                  ? (root.trackTitle || root.playerIdentity || "Playing")
                  : (root.cavaActive ? "System Audio" : "Nothing playing")
                color: Commons.Color.popups.text
                opacity: root.hasMedia || root.cavaActive ? 1.0 : 0.78
                font.family: Style.font.family
                font.pixelSize: Style.font.title
                font.weight: Font.DemiBold
                elide: Text.ElideRight
              }

              Text {
                width: parent.width
                visible: text !== ""
                textFormat: Text.PlainText
                text: {
                  if (!root.hasMedia) return root.cavaActive ? "Active output stream" : "Play media to control it here"
                  if (root.trackArtist && root.trackAlbum) return root.trackArtist + " — " + root.trackAlbum
                  if (root.trackArtist) return root.trackArtist
                  if (root.trackAlbum) return root.trackAlbum
                  return root.isPlaying ? "Now playing" : "Paused"
                }
                color: Commons.Color.popups.text
                opacity: 0.62
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
                elide: Text.ElideRight
              }
            }
          }
        }

        // Tactile Scrubber / Progress Bar (supports click & drag seeking)
        Column {
          visible: root.hasProgress
          width: parent.width
          spacing: Style.space(4)

          Item {
            id: seekWrap
            readonly property real ratio: {
              if (root.scrubbing) return root.scrubRatio
              return root.trackLength > 0 ? Math.max(0, Math.min(1, root.livePosition / root.trackLength)) : 0
            }
            readonly property bool activeHover: seekMouse.containsMouse || root.scrubbing
            width: parent.width
            height: Style.space(16)

            Rectangle {
              id: seekTrack
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              height: seekWrap.activeHover && root.canSeekTrack ? Style.space(5) : Style.space(3.5)
              radius: height / 2
              color: Util.alpha(Commons.Color.popups.text, 0.14)
              Behavior on height { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

              Rectangle {
                width: Math.max(height, Math.round(parent.width * seekWrap.ratio))
                visible: seekWrap.ratio > 0.002
                height: parent.height
                radius: parent.radius
                color: Commons.Color.accent
                Behavior on width {
                  enabled: !root.scrubbing
                  NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
                }
              }
            }

            // Scrubber thumb reveals smoothly on hover/drag
            Rectangle {
              readonly property real thumbSize: Style.space(11)
              visible: root.canSeekTrack
              width: thumbSize
              height: thumbSize
              radius: width / 2
              x: Math.max(0, Math.min(parent.width - width, parent.width * seekWrap.ratio - width / 2))
              anchors.verticalCenter: parent.verticalCenter
              color: Commons.Color.popups.text
              border.width: 1
              border.color: Util.alpha(Commons.Color.background, 0.35)
              scale: seekWrap.activeHover ? 1.0 : 0.0
              opacity: seekWrap.activeHover ? 1.0 : 0.0
              antialiasing: true
              Behavior on scale { NumberAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }
              Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
            }

            MouseArea {
              id: seekMouse
              anchors.fill: parent
              enabled: root.canSeekTrack
              hoverEnabled: true
              cursorShape: root.canSeekTrack ? Qt.PointingHandCursor : Qt.ArrowCursor
              onPressed: function(mouse) {
                if (width <= 0) return
                root.scrubbing = true
                root.scrubRatio = Math.max(0, Math.min(1, mouse.x / width))
              }
              onPositionChanged: function(mouse) {
                if (root.scrubbing && width > 0) {
                  root.scrubRatio = Math.max(0, Math.min(1, mouse.x / width))
                }
              }
              onReleased: function(mouse) {
                if (!root.scrubbing) return
                var r = width > 0 ? Math.max(0, Math.min(1, mouse.x / width)) : root.scrubRatio
                root.scrubbing = false
                root.seekToRatio(r)
              }
              onCanceled: root.scrubbing = false
            }
          }

          Item {
            width: parent.width
            height: elapsedLbl.implicitHeight

            Text {
              id: elapsedLbl
              anchors.left: parent.left
              textFormat: Text.PlainText
              text: root.formatTime(root.scrubbing ? (root.scrubRatio * root.trackLength) : root.livePosition)
              color: root.scrubbing ? Commons.Color.accent : Commons.Color.popups.text
              opacity: root.scrubbing ? 0.95 : 0.52
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.features: { "tnum": 1 }
            }

            Text {
              anchors.right: parent.right
              textFormat: Text.PlainText
              text: "-" + root.formatTime(Math.max(0, root.trackLength - (root.scrubbing ? (root.scrubRatio * root.trackLength) : root.livePosition)))
              color: Commons.Color.popups.text
              opacity: 0.52
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.features: { "tnum": 1 }
            }
          }
        }

        // Sculpted Transport Controls: [Shuffle] · Previous · [Hero Play/Pause] · Next · [Repeat]
        Item {
          width: parent.width
          height: Style.space(40)

          Row {
            anchors.centerIn: parent
            spacing: Style.space(10)
            LayoutMirroring.enabled: false
            LayoutMirroring.childrenInherit: true

            IconCircleBtn {
              visible: root.canShuffle
              iconKind: "shuffle"
              size: Style.space(30)
              iconDim: Style.space(14)
              toggled: root.isShuffled
              anchors.verticalCenter: parent.verticalCenter
              onTriggered: root.toggleShuffle()
            }

            IconCircleBtn {
              iconKind: "prev"
              size: Style.space(34)
              iconDim: Style.space(15)
              enabled: !!(root.activePlayer && root.activePlayer.canGoPrevious)
              anchors.verticalCenter: parent.verticalCenter
              onTriggered: root.goPrevious()
            }

            // Focal Circular Play/Pause Button (high-contrast tactile circle + dark sculpted mark)
            Item {
              id: playHero
              readonly property bool canAct: !!(root.activePlayer && (root.activePlayer.canTogglePlaying || root.activePlayer.canPlay || root.activePlayer.canPause))
              width: Style.space(40)
              height: Style.space(40)
              anchors.verticalCenter: parent.verticalCenter
              opacity: canAct ? 1.0 : 0.38
              scale: playHeroMouse.pressed && canAct ? 0.92 : 1.0
              Behavior on scale {
                NumberAnimation { duration: Style.duration(130); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
              }

              Rectangle {
                id: playHeroShadow
                anchors.fill: parent
                radius: width / 2
                color: "black"
                visible: false
                layer.enabled: true
              }
              MultiEffect {
                source: playHeroShadow
                x: 0; y: 2
                width: playHero.width; height: playHero.height
                autoPaddingEnabled: true
                blurEnabled: true
                blur: 0.65
                blurMax: 14
                opacity: 0.28
              }

              Rectangle {
                readonly property real d: root.realDpr
                width: Math.round(parent.width * d)
                height: Math.round(parent.height * d)
                scale: 1 / d
                transformOrigin: Item.TopLeft
                radius: width / 2
                antialiasing: true
                color: Util.alpha(Commons.Color.popups.text, playHeroMouse.containsMouse && playHero.canAct ? 0.98 : 0.88)
                Behavior on color { ColorAnimation { duration: Style.duration(120) } }
              }

              Image {
                anchors.centerIn: parent
                anchors.horizontalCenterOffset: root.isPlaying ? 0 : root.snap(0.8)
                width: Style.space(16)
                height: Style.space(16)
                sourceSize: Qt.size(Math.max(24, Math.round(width * root.realDpr * 4)), Math.max(24, Math.round(height * root.realDpr * 4)))
                source: root.transportSvg(root.isPlaying ? "pause" : "play", Commons.Color.background)
                smooth: true
                mipmap: true
              }

              MouseArea {
                id: playHeroMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: playHero.canAct
                cursorShape: playHero.canAct ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.togglePlayPause()
              }
            }

            IconCircleBtn {
              iconKind: "next"
              size: Style.space(34)
              iconDim: Style.space(15)
              enabled: !!(root.activePlayer && root.activePlayer.canGoNext)
              anchors.verticalCenter: parent.verticalCenter
              onTriggered: root.goNext()
            }

            IconCircleBtn {
              visible: root.canLoop
              iconKind: root.loopState === 1 ? "repeatOne" : "repeat"
              size: Style.space(30)
              iconDim: Style.space(14)
              toggled: root.loopState > 0
              anchors.verticalCenter: parent.verticalCenter
              onTriggered: root.cycleLoop()
            }
          }
        }

        // Sleek Source Switcher (shown only when 2+ active media players exist)
        Column {
          visible: root.mediaPlayers.length > 1
          width: parent.width
          spacing: Style.space(5)

          PanelSeparator {
            width: parent.width
            foreground: Commons.Color.popups.text
          }

          Repeater {
            model: root.mediaPlayers

            Item {
              id: srcRow
              required property var modelData
              readonly property bool selected: !!(root.activePlayer && root.playerId(root.activePlayer) === root.playerId(modelData))
              readonly property string srcTitle: modelData
                ? String(modelData.trackTitle || modelData.identity || modelData.desktopEntry || "Player")
                : "Player"
              readonly property string srcSub: {
                if (!modelData) return ""
                var who = String(modelData.identity || modelData.desktopEntry || "")
                var art = String(modelData.trackArtist || "")
                if (art && who) return art + " · " + who
                return art || who
              }

              width: parent ? parent.width : 0
              height: Style.space(32)

              Rectangle {
                readonly property real d: root.realDpr
                width: Math.round(parent.width * d)
                height: Math.round(parent.height * d)
                scale: 1 / d
                transformOrigin: Item.TopLeft
                radius: Math.max(5, Style.cornerRadius - 1) * d
                antialiasing: true
                color: srcRow.selected
                  ? Util.alpha(Commons.Color.accent, 0.16)
                  : (srcMouse.containsMouse ? Util.alpha(Commons.Color.popups.text, 0.08) : "transparent")
                border.width: srcRow.selected ? 1 : 0
                border.color: Util.alpha(Commons.Color.accent, 0.42)
                Behavior on color { ColorAnimation { duration: Style.duration(110) } }
              }

              Row {
                anchors.fill: parent
                anchors.leftMargin: Style.space(9)
                anchors.rightMargin: Style.space(9)
                spacing: Style.space(8)

                Image {
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(11)
                  height: Style.space(11)
                  sourceSize: Qt.size(Math.max(16, Math.round(width * root.realDpr * 4)), Math.max(16, Math.round(height * root.realDpr * 4)))
                  source: root.transportSvg(
                    (srcRow.modelData && srcRow.modelData.isPlaying) ? "pause" : "play",
                    srcRow.selected ? Commons.Color.accent : Commons.Color.popups.text
                  )
                  opacity: srcRow.selected ? 0.96 : 0.58
                  smooth: true
                  mipmap: true
                }

                Column {
                  width: parent.width - Style.space(30)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: 0

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: srcRow.srcTitle
                    color: Commons.Color.popups.text
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.weight: srcRow.selected ? Font.Medium : Font.Normal
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    visible: text !== ""
                    textFormat: Text.PlainText
                    text: srcRow.srcSub
                    color: Commons.Color.popups.text
                    opacity: 0.50
                    font.family: Style.font.family
                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                    elide: Text.ElideRight
                  }
                }

                Rectangle {
                  visible: srcRow.selected
                  width: Style.space(5)
                  height: Style.space(5)
                  radius: width / 2
                  anchors.verticalCenter: parent.verticalCenter
                  color: Commons.Color.accent
                }
              }

              MouseArea {
                id: srcMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.preferredDbusName = root.playerId(srcRow.modelData)
                  root.syncPosition()
                }
              }
            }
          }
        }
      }
    }
  }

  // Borderless circular secondary transport button with sculpted 4x vector glyph.
  component IconCircleBtn: Item {
    id: ibtn
    property string iconKind: "play"
    property real size: Style.space(34)
    property real iconDim: Style.space(15)
    property bool toggled: false
    signal triggered()

    width: size
    height: size
    opacity: enabled ? 1.0 : 0.36
    scale: iMouse.pressed && enabled ? 0.91 : 1.0
    Behavior on scale {
      NumberAnimation { duration: Style.duration(130); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    Rectangle {
      anchors.fill: parent
      radius: width / 2
      color: ibtn.toggled
        ? Util.alpha(Commons.Color.accent, iMouse.containsMouse ? 0.22 : 0.14)
        : (iMouse.containsMouse && ibtn.enabled ? Util.alpha(Commons.Color.popups.text, 0.11) : "transparent")
      Behavior on color { ColorAnimation { duration: Style.duration(110) } }
    }

    Image {
      anchors.centerIn: parent
      width: ibtn.iconDim
      height: ibtn.iconDim
      sourceSize: Qt.size(Math.max(20, Math.round(width * root.realDpr * 4)), Math.max(20, Math.round(height * root.realDpr * 4)))
      source: root.transportSvg(ibtn.iconKind, ibtn.toggled ? Commons.Color.accent : Commons.Color.popups.text)
      opacity: ibtn.toggled || iMouse.containsMouse ? 1.0 : 0.84
      smooth: true
      mipmap: true
    }

    MouseArea {
      id: iMouse
      anchors.fill: parent
      hoverEnabled: true
      enabled: ibtn.enabled
      cursorShape: ibtn.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: if (ibtn.enabled) ibtn.triggered()
    }
  }
}
