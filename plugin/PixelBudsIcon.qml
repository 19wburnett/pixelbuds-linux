import QtQuick
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons

// Vector icons for Google Pixel Buds (charging case, left bud, right bud)
// drawn on a 24x24 grid with CurveRenderer so they stay crisp from ~14px in
// the top bar up to large popup tiles.
Item {
  id: root

  // "case", "left", or "right"
  property string kind: "case"
  property color color: Commons.Color.foreground
  property color accentColor: Commons.Color.accent
  property bool charging: false
  property bool compact: false

  implicitWidth: 24
  implicitHeight: 24

  readonly property real strokeW: compact ? 1.95 : 1.5
  readonly property color softFill: compact ? "transparent" : Util.alpha(root.color, 0.09)
  readonly property color ledColor: root.charging ? root.accentColor : root.color

  // Charging case: Google Pixel Buds plump pebble with lid seam + status LED
  Item {
    id: caseBox
    visible: root.kind === "case"
    anchors.fill: parent

    Shape {
      width: 24
      height: 24
      transform: Scale {
        xScale: root.width / 24
        yScale: root.height / 24
      }
      preferredRendererType: Shape.CurveRenderer

      // Outer pebble body (smooth symmetric oval/egg, generously rounded bottom)
      ShapePath {
        strokeWidth: root.strokeW
        strokeColor: root.color
        fillColor: root.softFill
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        PathSvg {
          path: "M 12 2.0 C 17.5 2.0 20.1 5.4 20.1 11.4 C 20.1 17.4 17.4 22.0 12 22.0 C 6.6 22.0 3.9 17.4 3.9 11.4 C 3.9 5.4 6.5 2.0 12 2.0 Z"
        }
      }

      // Clean horizontal lid seam across the upper third
      ShapePath {
        strokeWidth: root.compact ? 1.6 : 1.3
        strokeColor: root.color
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathSvg {
          path: "M 4.4 8.6 L 19.6 8.6"
        }
      }
    }

    // Centered circular status LED dot
    Rectangle {
      readonly property real dotSize: Math.max(2, Math.round(root.width * (root.compact ? 2.5 : 2.2) / 24))
      width: dotSize
      height: dotSize
      radius: dotSize / 2
      x: Math.round((root.width - width) / 2)
      y: Math.round(root.height * 13.6 / 24 - height / 2)
      color: root.ledColor
    }
  }

  // Pixel Bud (left geometry, mirrored horizontally for right)
  Item {
    id: budBox
    visible: root.kind === "left" || root.kind === "right"
    anchors.fill: parent
    transform: Scale {
      origin.x: root.width / 2
      xScale: root.kind === "right" ? -1 : 1
    }

    Shape {
      width: 24
      height: 24
      transform: Scale {
        xScale: root.width / 24
        yScale: root.height / 24
      }
      preferredRendererType: Shape.CurveRenderer

      // Signature Pixel Buds Pro 2 twist-to-adjust stabilizer wing
      ShapePath {
        strokeWidth: root.strokeW
        strokeColor: root.color
        fillColor: root.softFill
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        PathSvg {
          path: "M 6.3 7.7 C 6.8 5.4 8.5 4.6 10.3 5.0 C 11.5 5.3 12.3 6.2 12.7 7.4"
        }
      }

      // Angled acoustic stem + silicone ear-tip dome pointing inward
      ShapePath {
        strokeWidth: root.strokeW
        strokeColor: root.color
        fillColor: root.compact ? "transparent" : Util.alpha(root.color, 0.16)
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        PathSvg {
          path: "M 14.2 10.8 C 15.1 11.0 15.8 11.2 16.5 11.3 C 18.9 11.0 21.0 12.6 21.0 14.7 C 21.0 16.8 18.8 18.2 16.3 17.5 C 15.5 17.3 14.6 17.0 13.6 16.7"
        }
      }

      // Subtle ear-tip collar line
      ShapePath {
        strokeWidth: root.compact ? 1.25 : 1.1
        strokeColor: Util.alpha(root.color, 0.7)
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathSvg {
          path: "M 16.6 11.5 C 15.8 13.3 15.7 15.3 16.4 17.3"
        }
      }

      // Main smooth rounded pebble housing
      ShapePath {
        strokeWidth: root.strokeW
        strokeColor: root.color
        fillColor: root.softFill
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        PathSvg {
          path: "M 9.1 7.0 C 12.4 7.0 14.8 9.5 14.8 12.7 C 14.8 15.9 12.4 18.4 9.1 18.4 C 5.8 18.4 3.4 15.9 3.4 12.7 C 3.4 9.5 5.8 7.0 9.1 7.0 Z"
        }
      }

      // Iconic circular outer touch-pad disc
      ShapePath {
        strokeWidth: root.compact ? 1.25 : 1.1
        strokeColor: Util.alpha(root.color, 0.6)
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathSvg {
          path: "M 8.8 9.6 C 10.51 9.6 11.9 10.99 11.9 12.7 C 11.9 14.41 10.51 15.8 8.8 15.8 C 7.09 15.8 5.7 14.41 5.7 12.7 C 5.7 10.99 7.09 9.6 8.8 9.6 Z"
        }
      }
    }
  }
}
