import QtQuick
import QtQuick.Shapes

// A cover's most common color (DominantColor, dimmed) glowing from `center` out into black.
// The album page and now playing backgrounds.
Shape {
    id: glow

    property url source
    property point center: Qt.point(width / 2, height / 3)
    property real strength: 1 // lightness factor on the dimmed color (now playing glows a little brighter)
    // false until the color is worked out (black meanwhile, also for an all-black cover)
    readonly property bool hasColor: !Qt.colorEqual(coverColor.color, "black")

    preferredRendererType: Shape.CurveRenderer

    DominantColor { id: coverColor; source: glow.source }
    ShapePath {
        strokeWidth: -1
        fillGradient: RadialGradient {
            centerX: glow.center.x
            centerY: glow.center.y
            centerRadius: glow.width * 0.85
            focalX: centerX
            focalY: centerY
            GradientStop { position: 0; color: Qt.hsla(coverColor.dimmed.hslHue, coverColor.dimmed.hslSaturation, Math.min(0.5, coverColor.dimmed.hslLightness * glow.strength), 1); Behavior on color { ColorAnimation { duration: 300 } } }
            GradientStop { position: 1; color: "black" }
        }
        PathLine { x: glow.width; y: 0 }
        PathLine { x: glow.width; y: glow.height }
        PathLine { x: 0; y: glow.height }
        PathLine { x: 0; y: 0 }
    }
}
