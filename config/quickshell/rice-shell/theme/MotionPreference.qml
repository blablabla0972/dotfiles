import QtQuick
import Quickshell
import Quickshell.Io

// Standalone overlays read the same preference file as the Settings host.
FileView {
    id: preference
    readonly property bool reduceMotion: readMotion()

    path: (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config"))
        + "/rice-settings/preferences.json"
    blockLoading: true
    printErrors: false
    watchChanges: true

    function readMotion(): bool {
        try {
            const saved = JSON.parse(text() || "{}");
            return saved?.version === 1 && saved.ui?.reduceMotion === true;
        } catch (error) {
            return false;
        }
    }

    onFileChanged: reload()
}
