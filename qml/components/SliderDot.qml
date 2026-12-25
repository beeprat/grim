import QtQuick
import QtQuick.Controls.Material

// A dot on a horizontal Slider's track at the value `at`. Declared inside the slider.
Rectangle {
    required property Slider slider
    required property real at

    z: -0.5 // over the track, under the handle
    // Where the handle's middle goes: it stops half its width short of the track's ends.
    x: slider.leftPadding + slider.handle.width / 2 + (at - slider.from) / (slider.to - slider.from)
       * (slider.availableWidth - slider.handle.width) - width / 2
    y: slider.topPadding + slider.availableHeight / 2 - height / 2
    width: 8
    height: 8
    radius: 4
    color: Material.foreground
    opacity: slider.enabled ? 0.7 : 0.25
}
