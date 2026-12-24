import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Widgets

Rectangle {
  id: mediaCard
  width: 156
  height: hasPlayer ? 92 : 0
  visible: hasPlayer
  radius: 12
  color: hover.hovered ? cardHoverFill : cardFill
  border.width: 1
  border.color: cardOutline
  antialiasing: true

  property color cardFill: Qt.rgba(0, 0, 0, 0.12)
  property color cardHoverFill: Qt.tint(cardFill, Qt.rgba(1, 1, 1, 0.04))
  property color cardOutline: Qt.rgba(1, 1, 1, 0.10)
  property color foreground: "#F8F9F9"

  readonly property Region blurRegion: Region {
    item: mediaCard
    radius: mediaCard.radius
  }
  onHeightChanged: blurRegion.changed()
  onYChanged: blurRegion.changed()

  readonly property var players: Mpris.players.values
  readonly property var shairportPlayers: players.filter(player =>
      player.desktopEntry === "shairport-sync" || player.identity === "Shairport Sync")
  readonly property var player: shairportPlayers.find(player => player.isPlaying)
      || shairportPlayers[0] || null
  readonly property string title: clean(player?.trackTitle)
  readonly property string identity: player ? clean(player.identity) : ""
  readonly property string subtitle: player ? [clean(player.trackAlbum),
      clean(player.trackArtist)].filter(text => text !== "").join(" • ") : ""
  readonly property string artUrl: player?.trackArtUrl ?? ""

  // Shairport Sync can clear metadata for a couple of seconds while resuming.
  // Keep the last snapshot only during an active playback transition.
  property var cachedPlayer: null
  property string cachedTitle: ""
  property string cachedSubtitle: ""
  property string cachedArtUrl: ""
  readonly property bool retainMetadata: actualPlaying
      || requestedPlayback != -1 || inFlightPlayback != -1
  readonly property bool cachedMetadataAvailable: cachedPlayer === player
      && (cachedTitle !== "" || cachedSubtitle !== "" || cachedArtUrl !== "")
  readonly property string displayTitle: title !== "" ? title
      : retainMetadata && cachedMetadataAvailable ? cachedTitle
      : identity !== "" ? identity : "Unknown track"
  readonly property string displaySubtitle: subtitle !== "" ? subtitle
      : retainMetadata && cachedMetadataAvailable ? cachedSubtitle : ""
  readonly property string displayArtUrl: artUrl !== "" ? artUrl
      : retainMetadata && cachedMetadataAvailable ? cachedArtUrl : ""

  // AirPlay 2 can keep buffered audio playing after the source pauses. Keep the
  // requested state in the UI, but wait for MPRIS to catch up before reversing.
  // Quickshell ignores play()/pause() when the requested state already matches
  // its cached MPRIS state, so sending Play during the drain would be a no-op.
  property int requestedPlayback: -1 // -1 follows MPRIS, 0 pauses, 1 plays
  property int inFlightPlayback: -1
  property bool playSentWhilePaused: false
  readonly property bool actualPlaying: player ? player.isPlaying : false
  readonly property bool playbackPaused: player
      && player.playbackState == MprisPlaybackState.Paused
  readonly property bool playbackStopped: player
      && player.playbackState == MprisPlaybackState.Stopped
  readonly property bool isPlaying: requestedPlayback == 0 ? false
      : requestedPlayback == 1 ? true : actualPlaying
  readonly property bool hasPlayer: player !== null
      && (title !== "" || subtitle !== "" || artUrl !== ""
          || (retainMetadata && cachedMetadataAvailable))
  readonly property bool canPlayPause: player
      ? (isPlaying ? player.canPause : player.canPlay) : false
  readonly property bool canNext: player?.canGoNext ?? false
  readonly property bool canPrevious: player?.canGoPrevious ?? false
  readonly property bool showControls: hover.hovered || controlsHover.hovered
  readonly property bool canAdjustVolume: player !== null && player.volumeSupported
  readonly property real audioVolume: canAdjustVolume
      ? Math.max(0, Math.min(1, player.volume)) : 0
  readonly property bool showVolumeSlider: canAdjustVolume
      && (hover.hovered || volumeSlider.hovered || volumeSlider.pressed)
  readonly property url playPauseIconSource: Qt.resolvedUrl(
      isPlaying ? "assets/media/pause.svg" : "assets/media/play.svg")
  readonly property url playPauseHoverIconSource: Qt.resolvedUrl(
      isPlaying ? "assets/media/pause.svg" : "assets/media/play-hover.svg")

  function clean(value) {
    return String(value || "").replace(/[\r\n]+/g, " ").trim();
  }

  function setAudioVolume(value) {
    if (!canAdjustVolume)
      return;
    player.volume = Math.max(0, Math.min(1, value));
  }

  function cacheMetadata() {
    if (!player || (title === "" && subtitle === "" && artUrl === ""))
      return;
    if (title !== "") cachedTitle = title;
    if (subtitle !== "") cachedSubtitle = subtitle;
    if (artUrl !== "") cachedArtUrl = artUrl;
    cachedPlayer = player;
  }

  onPlayerChanged: cacheMetadata()
  onTitleChanged: cacheMetadata()
  onSubtitleChanged: cacheMetadata()
  onArtUrlChanged: cacheMetadata()
  Component.onCompleted: cacheMetadata()

  function syncPlayback() {
    if (!player) {
      requestedPlayback = -1;
      inFlightPlayback = -1;
      playSentWhilePaused = false;
      return;
    }
    if (requestedPlayback == -1) {
      inFlightPlayback = -1;
      playSentWhilePaused = false;
      return;
    }

    // Wait for the command already sent to reach its resulting state. If the
    // user reverses the request during the drain, send the new command only
    // after that transition; otherwise Quickshell can silently ignore it.
    if (inFlightPlayback != -1) {
      if (actualPlaying == (inFlightPlayback == 1)) {
        inFlightPlayback = -1;
        playSentWhilePaused = false;
      } else if (inFlightPlayback == 1 && requestedPlayback == 1
          && playSentWhilePaused && playbackStopped) {
        // Some sources tear down a paused session instead of honoring Play.
        // Retry once from Stopped rather than waiting forever for Playing.
        inFlightPlayback = -1;
        playSentWhilePaused = false;
      } else {
        return;
      }
    }

    const wantsPlaying = requestedPlayback == 1;
    if (actualPlaying == wantsPlaying) {
      requestedPlayback = -1;
      playSentWhilePaused = false;
      return;
    }

    if (wantsPlaying) {
      if (!player.canPlay) {
        requestedPlayback = -1;
        return;
      }
      playSentWhilePaused = playbackPaused;
      inFlightPlayback = 1;
      player.play();
    } else {
      if (!player.canPause) {
        requestedPlayback = -1;
        return;
      }
      playSentWhilePaused = false;
      inFlightPlayback = 0;
      player.pause();
    }
  }

  function playPause() {
    if (!player) return;
    requestedPlayback = isPlaying ? 0 : 1;
    syncPlayback();
  }

  Connections {
    target: mediaCard.player
    function onIsPlayingChanged() {
      mediaCard.syncPlayback();
    }
    function onPlaybackStateChanged() {
      mediaCard.syncPlayback();
    }
  }

  Timer {
    id: playbackSyncTimer
    interval: 100
    repeat: true
    running: mediaCard.requestedPlayback != -1 || mediaCard.inFlightPlayback != -1
    onTriggered: mediaCard.syncPlayback()
  }

  Timer {
    id: playbackTimeoutTimer
    interval: 15000
    repeat: false
    onTriggered: {
      mediaCard.requestedPlayback = -1;
      mediaCard.inFlightPlayback = -1;
      mediaCard.playSentWhilePaused = false;
    }
  }

  onRequestedPlaybackChanged: {
    if (requestedPlayback == -1)
      playbackTimeoutTimer.stop();
    else
      playbackTimeoutTimer.restart();
  }

  function next() {
    if (canNext) player.next();
  }

  function previous() {
    if (canPrevious) player.previous();
  }

  HoverHandler { id: hover }

  ClippingRectangle {
    anchors.fill: parent
    radius: mediaCard.radius
    color: "transparent"
    visible: mediaCard.hasPlayer

    AlbumCover {
      x: 12
      y: 12
      artSize: 40
    }

    Item {
      id: metadataArea
      x: 60
      y: 12
      width: 84
      height: 38
      clip: true

      HoverHandler { id: controlsHover }

      Column {
        width: 84
        visible: !mediaCard.showControls

        MarqueeText {
          width: parent.width
          height: 19
          text: mediaCard.displayTitle
          textColor: mediaCard.foreground
          fontWeight: Font.Medium
          playing: mediaCard.isPlaying
        }
        MarqueeText {
          width: parent.width
          height: 19
          text: mediaCard.displaySubtitle
          textColor: Qt.rgba(0.973, 0.976, 0.976, 0.5)
          fontWeight: Font.Normal
          playing: mediaCard.isPlaying
        }
      }

      Row {
        anchors.centerIn: parent
        spacing: 4
        visible: mediaCard.showControls

        ControlButton {
          iconSource: Qt.resolvedUrl("assets/media/previous.svg")
          hoverIconSource: Qt.resolvedUrl("assets/media/previous-hover.svg")
          available: mediaCard.canPrevious
          onClicked: mediaCard.previous()
        }
        ControlButton {
          iconSource: mediaCard.playPauseIconSource
          hoverIconSource: mediaCard.playPauseHoverIconSource
          restingOpacity: mediaCard.isPlaying ? 0.5 : 1.0
          available: mediaCard.canPlayPause
          onClicked: mediaCard.playPause()
        }
        ControlButton {
          iconSource: Qt.resolvedUrl("assets/media/next.svg")
          hoverIconSource: Qt.resolvedUrl("assets/media/next-hover.svg")
          available: mediaCard.canNext
          onClicked: mediaCard.next()
        }
      }
    }

    Equalizer {
      x: 12
      y: 56
      width: 132
      height: 28
      visible: !mediaCard.showVolumeSlider
    }

    VolumeSlider {
      id: volumeSlider
      x: 12
      y: 56
      width: 132
      height: 28
      visible: mediaCard.showVolumeSlider
      interactive: mediaCard.canAdjustVolume
      value: mediaCard.audioVolume
      foreground: mediaCard.foreground
      onVolumeChanged: function(value) {
        mediaCard.setAudioVolume(value);
      }
    }
  }

  component Equalizer: Item {
    id: equalizer
    property bool active: mediaCard.isPlaying
    property color barColor: mediaCard.foreground
    property bool analyzerDisabled: false
    readonly property string configPath: Quickshell.env("HOME")
        + "/.config/quickshell/pond-clock/assets/cava.conf"

    ListModel { id: levels }

    Component.onCompleted: {
      for (var i = 0; i < 20; i++)
        levels.append({ level: 0.08 });
    }

    function receiveFrame(line) {
      const parts = String(line || "").trim().split(";");
      if (parts.length < 20 || levels.count !== 20)
        return;

      // Mirror the spectrum: bass at the outer edges, highs in the center.
      // Average adjacent cava bins so both sides of each pair match.
      for (var i = 0; i < 20; i++) {
        const pair = Math.min(i, 19 - i);
        const first = parseInt(parts[pair * 2], 10);
        const second = parseInt(parts[pair * 2 + 1], 10);
        const value = ((isNaN(first) ? 0 : first)
            + (isNaN(second) ? 0 : second)) / 2;
        const level = Math.max(0.08, Math.min(1.0, Math.pow(value / 100.0, 0.85)));
        levels.setProperty(i, "level", level);
      }
    }

    Process {
      id: analyzer
      running: equalizer.active && mediaCard.hasPlayer && !equalizer.analyzerDisabled
      command: [ "cava", "-p", equalizer.configPath ]
      stdout: SplitParser {
        onRead: line => equalizer.receiveFrame(line)
      }
      onExited: function(exitCode) {
        if (equalizer.active && mediaCard.hasPlayer) {
          equalizer.analyzerDisabled = true;
          analyzerRetry.restart();
        }
      }
    }

    Timer {
      id: analyzerRetry
      interval: 2000
      repeat: false
      onTriggered: equalizer.analyzerDisabled = false
    }

    Row {
      anchors.centerIn: parent
      spacing: 3

      Repeater {
        model: levels

        Item {
          required property real level
          width: 3
          height: equalizer.height

          Rectangle {
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width
            height: Math.max(3, parent.height * parent.level)
            radius: width / 2
            color: equalizer.barColor
            opacity: 0.35 + parent.level * 0.65

          }
        }
      }
    }
  }

  component ControlButton: Item {
    id: button
    property url iconSource
    property url hoverIconSource: iconSource
    property real restingOpacity: 1.0
    property bool available: true
    signal clicked

    readonly property bool hovered: pointer.containsMouse
    implicitWidth: 20
    implicitHeight: 20
    width: 20
    height: 20

    Image {
      anchors.fill: parent
      source: button.hovered ? button.hoverIconSource : button.iconSource
      sourceSize: Qt.size(40, 40)
      fillMode: Image.PreserveAspectFit
      smooth: true
      antialiasing: true
      opacity: button.available
          ? (button.hovered ? 1.0 : button.restingOpacity) : 0.35
    }

    MouseArea {
      id: pointer
      anchors.fill: parent
      anchors.margins: -4
      enabled: button.available
      hoverEnabled: true
      acceptedButtons: Qt.LeftButton
      cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: button.clicked()
    }
  }

  component AlbumCover: ClippingRectangle {
    property real artSize: 40
    width: artSize
    height: artSize
    radius: 4
    color: "#303030"

    Image {
      anchors.fill: parent
      source: mediaCard.displayArtUrl
      sourceSize: Qt.size(80, 80)
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      smooth: true
    }
  }
}
