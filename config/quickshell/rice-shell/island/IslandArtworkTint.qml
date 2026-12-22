pragma ComponentBehavior: Bound

import QtQuick
import "../theme"

Canvas {
    id: tint

    required property Image artwork
    required property bool reduceMotion
    objectName: "coverPalette"
    width: 8
    height: 8
    opacity: 0
    visible: enabled && artwork.status === Image.Ready
    Accessible.ignored: true
    property color sample: "transparent"
    readonly property bool colored: visible && sample.a > 0
    property color ink: colored
        ? Qt.hsla(sample.hslHue, 0.69, Tokens.dark ? 0.76 : 0.27, 1) : Tokens.accent
    Behavior on ink {
        enabled: !tint.reduceMotion && tint.enabled
        ColorAnimation { duration: Tokens.popupEnterMotion; easing.type: Easing.OutCubic }
    }

    // Sampling the Image directly can fetch its URL again. Read a small in-memory copy.
    property var grab: null
    readonly property string cover: visible && available ? artwork.source.toString() : ""
    onCoverChanged: {
        if (grab) unloadImage(grab.url);
        grab = null;
        sample = "transparent";
        const key = cover;
        if (!key) return;
        artwork.grabToImage(result => {
            if (key !== cover) return;
            grab = result;
            loadImage(result.url);
            if (isImageLoaded(result.url)) requestPaint();
        }, Qt.size(width, height));
    }
    onImageLoaded: requestPaint()

    onPaint: {
        if (!grab || !isImageLoaded(grab.url)) return;
        const ctx = getContext("2d");
        ctx.clearRect(0, 0, width, height);
        ctx.drawImage(grab.url, 0, 0, width, height);
        unloadImage(grab.url);
        grab = null;
        const pixels = ctx.getImageData(0, 0, width, height).data;
        let r = 0, g = 0, b = 0, weight = 0;
        for (let i = 0; i < pixels.length; i += 4) {
            const a = pixels[i + 3] / 255;
            r += pixels[i] * a;
            g += pixels[i + 1] * a;
            b += pixels[i + 2] * a;
            weight += a;
        }
        const scale = 255 * weight;
        sample = Math.max(r, g, b) - Math.min(r, g, b) > 16 * weight
            ? Qt.rgba(r / scale, g / scale, b / scale, 1) : "transparent";
    }
}
