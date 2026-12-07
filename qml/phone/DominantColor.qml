import QtQuick
import "ColorCache.js" as ColorCache

// The most common color of a picture, near-black left out: drawn at 24x24, its pixels counted in 4096
// color buckets.
// Used for the now-playing and album page backgrounds.
Canvas {
    id: canvas

    property url source
    property color color: "black" // black while there is no picture
    // For a background under white text: darker, never lighter than 30 % and, unless the picture is all
    // black, never darker than 14 % (a dark cover's glow vanished into the black).
    readonly property color dimmed: Qt.colorEqual(color, "black") ? color
        : Qt.hsla(color.hslHue, color.hslSaturation, Math.max(0.14, Math.min(color.hslLightness * 0.6, 0.3)), 1)

    width: 24
    height: 24
    opacity: 0 // must stay visible: a hidden Canvas never paints
    onSourceChanged: {
        if (source.toString() === "")
            color = "black"
        else if (ColorCache.colors[source.toString()] !== undefined)
            color = ColorCache.colors[source.toString()] // worked out before: no repaint
        else if (isImageLoaded(source))
            requestPaint()
        else
            loadImage(source)
    }
    onImageLoaded: requestPaint()
    onPaint: {
        if (source.toString() === "" || !isImageLoaded(source))
            return
        const ctx = getContext("2d")
        ctx.reset()
        ctx.drawImage(source, 0, 0, width, height)
        const pixels = ctx.getImageData(0, 0, width, height).data
        const counts = new Map()
        let best = 0
        let bestKey = 0
        for (let i = 0; i < pixels.length; i += 4) {
            // near-black pixels (borders, shadows) would win on many covers and leave no color at all
            if (Math.max(pixels[i], pixels[i + 1], pixels[i + 2]) < 48)
                continue
            const key = (pixels[i] >> 4) << 8 | (pixels[i + 1] >> 4) << 4 | pixels[i + 2] >> 4
            const n = (counts.get(key) || 0) + 1
            counts.set(key, n)
            if (n > best) {
                best = n
                bestKey = key
            }
        }
        if (best === 0) { // an all-black picture
            color = "black"
            ColorCache.colors[source.toString()] = "black"
            return
        }
        // the bucket's middle
        color = Qt.rgba(((bestKey >> 8) * 16 + 8) / 255, ((bestKey >> 4 & 15) * 16 + 8) / 255,
                        ((bestKey & 15) * 16 + 8) / 255, 1)
        // as text: `color` itself is a reference to this item's property, black once the page is gone
        ColorCache.colors[source.toString()] = color.toString()
    }
}
