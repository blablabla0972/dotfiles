pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Services.Mpris

QtObject {
    id: root
    property var desktopBackend: null
    property int seekGeneration: 0
    property var pendingSeek: null

    // A pin belongs to a particular live registration, never its list index.
    readonly property var players: Mpris.players.values ?? []
    property var pinnedPlayer: null
    property var excluded: []
    onPlayersChanged: {
        if (!players.includes(pinnedPlayer)) pinnedPlayer = null;
        excluded = excluded.filter(player => players.includes(player));
    }
    function choose(player): void {
        pinnedPlayer = players.includes(player) && !excluded.includes(player) ? player : null;
    }
    function setExcluded(player, hidden: bool): void {
        if (!players.includes(player)) return;
        if (hidden && pinnedPlayer === player) pinnedPlayer = null;
        excluded = excluded.filter(p => p !== player).concat(hidden ? [player] : []);
    }
    readonly property MprisPlayer activePlayer: {
        const eligible = players.filter(player => player && !excluded.includes(player));
        if (pinnedPlayer && eligible.includes(pinnedPlayer)) return pinnedPlayer;
        return eligible.find(player => player.isPlaying)
            ?? eligible.find(player => hasUsableTrack(player))
            ?? eligible.find(player => player.length > 0) ?? null;
    }

    property bool queueEnabled: false
    readonly property string queueBusName: queueEnabled ? activePlayer?.dbusName ?? "" : ""
    onQueueEnabledChanged: if (!queueEnabled) queueSelection = null
    property var queueSelection: null
    onActivePlayerChanged: { queueSelection = null; pendingSeek = null; }

    function queueCommand(operation: string, busName: string, owner: string): list<string> {
        const native = Quickshell.env("RICE_HELPERS_BINARY") || "";
        if (native)
            return operation === "watch" ? [native, "media-queue", operation, busName, owner]
                                         : [native, "media-queue", operation, busName];
        const script = decodeURIComponent(Qt.resolvedUrl("media_queue.py").toString().slice("file://".length));
        return operation === "watch" ? ["python3", script, operation, busName, owner]
                                     : ["python3", script, operation, busName];
    }

    function parseQueueReply(line: string, busName: string): var {
        try {
            const reply = JSON.parse(line);
            if (reply.busName === busName && Array.isArray(reply.tracks))
                return reply;
        } catch (_) {}
        return null;
    }

    function hasUsableTrack(player): bool {
        if (!player) return false;
        const title = String(player.trackTitle || "").trim();
        const artist = String(player.trackArtist || "").trim();
        const album = String(player.trackAlbum || "").trim();
        return title.length > 0 || artist.length > 0 || album.length > 0 || String(player.trackArtUrl || "").length > 0;
    }

    readonly property bool hasPlayer: activePlayer !== null
    readonly property bool isPlaying: activePlayer ? activePlayer.isPlaying : false
    readonly property string trackTitle: activePlayer ? (activePlayer.trackTitle || activePlayer.identity || activePlayer.desktopEntry || qsTr("Media player")) : ""
    readonly property string trackArtist: activePlayer ? (activePlayer.trackArtist || "") : ""
    readonly property string trackAlbum: activePlayer ? (activePlayer.trackAlbum || "") : ""
    readonly property string trackArtUrl: activePlayer ? (activePlayer.trackArtUrl || "") : ""

    readonly property bool canToggle: !!(activePlayer && (activePlayer.canTogglePlaying
        || (activePlayer.isPlaying ? activePlayer.canPause : activePlayer.canPlay)))
    readonly property bool canNext: !!(activePlayer && activePlayer.canGoNext)
    readonly property bool canPrev: !!(activePlayer && activePlayer.canGoPrevious)
    readonly property real position: activePlayer && isFinite(activePlayer.position)
        ? Math.max(0, activePlayer.position) : 0
    readonly property real length: activePlayer && isFinite(activePlayer.length)
        ? Math.max(0, activePlayer.length) : 0
    readonly property real progress: length > 0 && isFinite(position / length)
        ? Math.max(0.0, Math.min(1.0, position / length)) : 0.0

    function formatTime(seconds: real): string {
        if (!seconds || !isFinite(seconds) || seconds <= 0) return "0:00";
        const wholeSeconds = Math.floor(seconds);
        const hours = Math.floor(wholeSeconds / 3600);
        const minutes = Math.floor(wholeSeconds / 60) % 60;
        const remainder = wholeSeconds % 60;
        const prefix = hours ? hours + ":" + (minutes < 10 ? "0" : "") : "";
        return prefix + minutes + ":" + (remainder < 10 ? "0" : "") + remainder;
    }

    function nativeAction(action: string, extra: var): bool {
        const player = root.activePlayer;
        return !!player?.dbusName && !!root.desktopBackend?.call(
            "media", [action, player.dbusName].concat(extra || []));
    }

    function setPosition(targetSeconds: real): void {
        const player = root.activePlayer;
        if (player && player.canSeek && root.length > 0
            && isFinite(targetSeconds)) {
            const position = Math.max(0, Math.min(root.length, targetSeconds));
            const token = ++root.seekGeneration;
            root.pendingSeek = { token, player, track: player.uniqueId, position };
            const backend = root.desktopBackend;
            const trackId = String(player.metadata?.["mpris:trackid"] ?? "");
            if (backend?.mediaAction && player.dbusName && trackId.startsWith("/")
                    && backend.mediaAction("seek", [player.dbusName, trackId,
                        String(Math.round(position * 1000000))], token))
                return;
            root.pendingSeek = null;
            if (player === root.activePlayer) player.position = position;
        }
    }

    property Connections seekResult: Connections {
        target: root.desktopBackend
        ignoreUnknownSignals: true
        function onMediaResult(token, ok, error): void {
            const request = root.pendingSeek;
            if (!request || request.token !== token) return;
            root.pendingSeek = null;
            if (!ok && request.player === root.activePlayer && request.player.uniqueId === request.track)
                request.player.position = request.position;
        }
    }

    function togglePlaying(): void {
        if (root.activePlayer) {
            if (root.activePlayer.canTogglePlaying) {
                if (!nativeAction("toggle")) root.activePlayer.togglePlaying();
            } else if (root.activePlayer.isPlaying && root.activePlayer.canPause) {
                if (!nativeAction("pause")) root.activePlayer.pause();
            } else if (!root.activePlayer.isPlaying && root.activePlayer.canPlay) {
                if (!nativeAction("play")) root.activePlayer.play();
            }
        }
    }

    function next(): void {
        if (root.activePlayer && root.activePlayer.canGoNext) {
            if (!nativeAction("next")) root.activePlayer.next();
        }
    }

    function previous(): void {
        if (root.activePlayer && root.activePlayer.canGoPrevious) {
            if (!nativeAction("previous")) root.activePlayer.previous();
        }
    }

    readonly property int loopNone: 0
    readonly property int loopTrack: 1
    readonly property int loopPlaylist: 2

    function cycleLoop(): void {
        if (!root.activePlayer || !root.activePlayer.loopSupported) return;
        var state = root.activePlayer.loopState;
        const next = state === root.loopNone ? root.loopTrack
            : (state === root.loopTrack ? root.loopPlaylist : root.loopNone);
        if (!nativeAction("loop", [["None", "Track", "Playlist"][next]])) root.activePlayer.loopState = next;
    }
}

