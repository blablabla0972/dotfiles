pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Services.Pipewire

QtObject {
    id: root

    readonly property bool monitoringAvailable: Pipewire.ready
    readonly property var sources: Pipewire.nodes.values.filter(node =>
        node.type === PwNodeType.AudioSource || node.type === PwNodeType.VideoSource)
    readonly property var captureLinks: Pipewire.linkGroups.values.filter(link =>
        link.source && sources.includes(link.source))
    readonly property var active: monitoringAvailable ? activeKinds(captureLinks) : []

    property PwObjectTracker captureTracker: PwObjectTracker {
        objects: root.sources.concat(root.captureLinks)
    }

    function activeKinds(links: var): var {
        const kinds = [];
        for (const link of links) {
            if (!link.source || link.state !== PwLinkState.Active)
                continue;
            const source = link.source;
            const kind = captureKind(source.name, source.properties);
            if (kind && !kinds.includes(kind))
                kinds.push(kind);
        }
        return kinds;
    }

    function captureKind(name: string, properties: var): string {
        const api = properties["device.api"] || "";
        switch (properties["media.class"]) {
        case "Audio/Source":
            return api === "alsa" || api.startsWith("bluez") ? "microphone" : "";
        case "Video/Source":
            if (name === "xdg-desktop-portal-hyprland" || name.startsWith("xdph-streaming-"))
                return "screen";
            return properties["media.role"] === "Camera" || api === "v4l2" || api === "libcamera"
                ? "camera" : "";
        default:
            return "";
        }
    }
}
