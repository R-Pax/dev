import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.UPower

ShellRoot {
  id: root
  readonly property color foreground: "#F8F9F9"
  readonly property color cardFill: Qt.rgba(0, 0, 0, 0.12)
  readonly property color cardHoverFill: Qt.tint(cardFill, Qt.rgba(1, 1, 1, 0.04))
  readonly property color cardOutline: Qt.rgba(1, 1, 1, 0.10)
  readonly property color chipBorder: "#303030"
  readonly property bool hour24: false

  Variants {
    model: Quickshell.screens
    delegate: Scope {
      required property var modelData
      PanelWindow {
        id: window
        screen: modelData
        readonly property int cardHeight: clock.battery ? (clock.low ? 115 : 75) : 58
        implicitWidth: 176
        anchors { right: true; top: true; bottom: true }
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "pond-sidebar-" + modelData.name
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        WlrLayershell.exclusionMode: ExclusionMode.Normal
        WlrLayershell.exclusiveZone: 176
        BackgroundEffect.blurRegion: cardBlur
        Region {
          id: cardBlur
          regions: [clock.blurRegion, mediaWidget.blurRegion]
        }

        Rectangle {
          id: clock
          x: 10
          y: 10
          width: 156
          height: window.cardHeight
          radius: 12
          color: clock.battery ? root.cardFill : (clock.cardHovered ? root.cardHoverFill : root.cardFill)
          border.width: 1
          border.color: root.cardOutline
          antialiasing: true

          readonly property UPowerDevice device: UPower.displayDevice
          readonly property bool battery: device.ready && device.isPresent
              && device.type === UPowerDeviceType.Battery
          readonly property real percentage: battery ? Math.max(0, Math.min(100, device.percentage * 100)) : 0
          readonly property int level: Math.round(percentage)
          readonly property bool charging: battery && (device.state === UPowerDeviceState.Charging || !UPower.onBattery)
          readonly property bool low: battery && !charging && level <= 10
          readonly property color lowColor: level <= 3 ? "#FD6164" : level <= 5 ? "#FF9F67" : "#FFDC67"
          readonly property color batteryColor: charging ? "#CBE25B" : low ? lowColor : root.foreground
          readonly property bool cardHovered: cardHover.hovered
          readonly property Region blurRegion: Region {
            item: clock
            radius: clock.radius
          }

          HoverHandler { id: cardHover }
          SystemClock {
            id: systemClock
            precision: SystemClock.Minutes
          }

          Item {
            id: expandedContent
            width: 156
            height: clock.height

            Rectangle {
              x: 4
              y: 4
              width: 148
              height: 50
              topLeftRadius: 8
              topRightRadius: 8
              bottomLeftRadius: 2
              bottomRightRadius: 2
              color: Qt.rgba(1, 1, 1, 0.08)
              visible: clock.battery
              opacity: timeHover.hovered ? 1 : 0
              HoverHandler { id: timeHover }
            }

            Text {
              id: timeText
              x: 12
              y: 8
              height: 42
              text: Qt.formatTime(systemClock.date, root.hour24 ? "HH:mm" : "h:mm AP").split(" ")[0]
              color: root.foreground
              font.family: "Advent Pro"
              font.weight: Font.Normal
              font.variableAxes: ({ "wdth": 100 })
              font.pixelSize: 39
              font.letterSpacing: -1.17
              verticalAlignment: Text.AlignVCenter
            }

            FontMetrics { id: periodMetrics; font: periodText.font }
            Text {
              id: periodText
              x: timeText.x + Math.ceil(timeText.implicitWidth - timeText.font.letterSpacing) + 4
              y: 35 + periodMetrics.capitalHeight - baselineOffset
              visible: !root.hour24
              text: Qt.formatTime(systemClock.date, "AP")
              color: root.foreground
              opacity: 0.7
              font.family: "Onest"
              font.weight: Font.Medium
              font.pixelSize: 11
              font.letterSpacing: 0.11
            }

            Rectangle {
              id: dateBox
              x: 104
              y: 9
              width: 40
              height: 40
              radius: 6
              color: "transparent"
              border.width: 1
              border.color: root.chipBorder
              antialiasing: true

              FontMetrics { id: dateMetrics; font: weekdayText.font }
              Text {
                id: weekdayText
                x: 1
                y: 9 + dateMetrics.capitalHeight - baselineOffset
                width: parent.width - 2
                text: Qt.formatDateTime(systemClock.date, "ddd")
                color: root.foreground
                font.family: "Onest"
                font.weight: Font.Normal
                font.pixelSize: 13
                horizontalAlignment: Text.AlignHCenter
              }
              Text {
                x: 1
                y: 22 + dateMetrics.capitalHeight - baselineOffset
                width: parent.width - 2
                text: String(systemClock.date.getDate())
                color: root.foreground
                font.family: "Onest"
                font.weight: Font.Normal
                font.pixelSize: 13
                horizontalAlignment: Text.AlignHCenter
              }
            }

            Rectangle {
              x: 4
              y: 54
              width: 148
              height: batteryArea.height
              topLeftRadius: 2
              topRightRadius: 2
              bottomLeftRadius: 8
              bottomRightRadius: 8
              color: clock.low ? Qt.alpha(clock.lowColor, 0.08) : Qt.rgba(1, 1, 1, 0.08)
              visible: batteryArea.containsMouse
            }

            Rectangle {
              x: 12
              y: 61
              width: 132
              height: 2
              radius: 1
              visible: clock.battery
              color: clock.low ? clock.lowColor : root.foreground
              opacity: 0.2
            }

            Rectangle {
              id: batteryFill
              x: 12
              y: 61
              width: 132 * clock.percentage / 100
              height: 2
              radius: 1
              visible: clock.battery
              color: clock.batteryColor
              opacity: clock.low || clock.charging || batteryArea.containsMouse ? 1 : 0.7
            }

            Rectangle {
              x: Math.max(12, Math.min(144 - width, batteryFill.x + batteryFill.width - width))
              y: 56
              width: badgeText.implicitWidth + 8
              height: 13
              radius: height / 2
              color: clock.batteryColor
              visible: batteryArea.containsMouse

              FontMetrics { id: badgeMetrics; font: badgeText.font }
              Text {
                id: badgeText
                x: 4
                y: (parent.height - badgeMetrics.capitalHeight) / 2 + badgeMetrics.capitalHeight - baselineOffset
                text: clock.level + "%"
                color: "#1D1D1D"
                font.family: "Onest"
                font.styleName: "Bold"
                font.pixelSize: 11
              }
            }

            Rectangle {
              x: 12
              y: 71
              width: 132
              height: 32
              radius: 4
              visible: clock.low
              color: Qt.alpha(clock.lowColor, 0.1)

              FontMetrics { id: bannerMetrics; font: bannerText.font }
              Text {
                id: bannerText
                anchors.horizontalCenter: parent.horizontalCenter
                y: (parent.height - bannerMetrics.capitalHeight) / 2 + bannerMetrics.capitalHeight - baselineOffset
                text: "Battery at " + clock.level + "%"
                color: clock.lowColor
                font.family: "Onest"
                font.weight: Font.Medium
                font.pixelSize: 13
              }
            }

            MouseArea {
              id: batteryArea
              x: 4
              y: 54
              width: 148
              height: clock.low ? 57 : 17
              visible: clock.battery
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
            }
          }
        }

        Item {
          id: otherWidgets
          x: 10
          y: window.cardHeight + 16
          width: 156
          height: parent.height - window.cardHeight - 26

          MediaCard {
            id: mediaWidget
            width: parent.width
            cardFill: root.cardFill
            cardHoverFill: root.cardHoverFill
            cardOutline: root.cardOutline
            foreground: root.foreground
          }
        }
      }
    }
  }
}
