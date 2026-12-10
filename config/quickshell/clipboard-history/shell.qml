import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "overlays"
import "theme"

ClipboardHistory {
    id: clipboard
    standalone: true
    reducedMotion: motionPreference.reduceMotion
    MotionPreference { id: motionPreference }
    screen: Quickshell.screens.find(screen => screen.name === Hyprland.focusedMonitor?.name) || Quickshell.screens[0]
    IpcHandler { target: "clipboard"; function close(): void { clipboard.dismiss(); } }
}
