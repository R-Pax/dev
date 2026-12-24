import QtQuick

Item {
  id: root

  property real value: 0
  property color foreground: "#F8F9F9"
  property bool interactive: true
  property real dragValue: 0

  readonly property bool pressed: pointer.pressed
  readonly property bool hovered: pointer.containsMouse || pointer.pressed
  readonly property real displayedValue: clamp(pressed ? dragValue : value)
  readonly property real trackStart: 20
  readonly property real trackWidth: Math.max(0, width - trackStart - 4)

  signal volumeChanged(real value)

  function clamp(value) {
    return Math.max(0, Math.min(1, value));
  }

  function setFromTrackPosition(x) {
    if (!interactive || trackWidth <= 0)
      return;
    dragValue = clamp(x / trackWidth);
    volumeChanged(dragValue);
  }

  function adjust(delta) {
    if (!interactive)
      return;
    const current = pressed ? dragValue : value;
    dragValue = clamp(current + delta);
    volumeChanged(dragValue);
  }

  Image {
    x: 0
    y: (parent.height - height) / 2
    width: 14
    height: 14
    source: Qt.resolvedUrl("assets/media/volume.svg")
    sourceSize: Qt.size(28, 28)
    fillMode: Image.PreserveAspectFit
    opacity: root.interactive ? 0.8 : 0.35
  }

  Rectangle {
    x: root.trackStart
    y: (parent.height - height) / 2
    width: root.trackWidth
    height: 4
    radius: 2
    color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.18)
  }

  Rectangle {
    x: root.trackStart
    y: (parent.height - height) / 2
    width: root.trackWidth * root.displayedValue
    height: 4
    radius: 2
    color: root.foreground
    opacity: 0.9
  }

  Rectangle {
    readonly property real centerX: root.trackStart
        + root.trackWidth * root.displayedValue
    x: centerX - width / 2
    y: (parent.height - height) / 2
    width: root.pressed ? 10 : 8
    height: width
    radius: width / 2
    color: root.foreground
    antialiasing: true
  }

  MouseArea {
    id: pointer
    x: root.trackStart
    y: 0
    width: root.trackWidth
    height: parent.height
    enabled: root.interactive
    hoverEnabled: root.interactive
    acceptedButtons: Qt.LeftButton
    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor

    onPressed: function(mouse) {
      root.dragValue = root.value;
      root.setFromTrackPosition(mouse.x);
      mouse.accepted = true;
    }
    onPositionChanged: function(mouse) {
      if (pressed)
        root.setFromTrackPosition(mouse.x);
    }
    onWheel: function(wheel) {
      root.adjust(wheel.angleDelta.y > 0 ? 0.05 : -0.05);
      wheel.accepted = true;
    }
  }
}
