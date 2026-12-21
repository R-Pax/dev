import QtQuick
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Widgets

Rectangle {
  id: mediaCard
  width: 156
  height: hasPlayer ? 64 : 0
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
  readonly property string displayTitle: title !== "" ? title
      : identity !== "" ? identity : "Unknown track"
  readonly property string subtitle: player ? [clean(player.trackAlbum),
      clean(player.trackArtist)].filter(text => text !== "").join(" • ") : ""
  readonly property string artUrl: player?.trackArtUrl ?? ""
  readonly property bool isPlaying: player ? player.isPlaying : false
  readonly property bool hasPlayer: player !== null
      && (title !== "" || clean(player.trackArtist) !== "" || artUrl !== "")

  function clean(value) {
    return String(value || "").replace(/[\r\n]+/g, " ").trim();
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
      x: 60
      y: 12
      width: 84
      height: 38
      clip: true

      Column {
        width: 84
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
          text: mediaCard.subtitle
          textColor: Qt.rgba(0.973, 0.976, 0.976, 0.5)
          fontWeight: Font.Normal
          playing: mediaCard.isPlaying
        }
      }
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
      source: mediaCard.artUrl
      sourceSize: Qt.size(80, 80)
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      smooth: true
    }
  }
}
