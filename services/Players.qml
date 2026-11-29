pragma Singleton

import QtQml
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.components.misc

Singleton {
    id: root

    readonly property list<MprisPlayer> list: Mpris.players.values
    // Plasma-style targeting: whichever player played most recently owns the media keys, so
    // pausing an app and hitting play/pause again resumes that same app. A picked player only
    // wins while it is the one playing, otherwise it falls back behind the last played one.
    readonly property MprisPlayer active: (props.manualActive?.isPlaying ? props.manualActive : null) ?? lastActive ?? props.manualActive ?? list.find(p => getIdentity(p) === GlobalConfig.services.defaultPlayer) ?? list[0] ?? null
    property alias manualActive: props.manualActive

    // Mpris has no "player activated" signal, so diff the set of playing players and keep the
    // id of the one that started last. Falls back to anything currently playing.
    readonly property MprisPlayer lastActive: list.find(p => p.uniqueId === lastActiveUid) ?? list.find(p => p.isPlaying) ?? null
    readonly property string playingIds: list.filter(p => p.isPlaying).map(p => p.uniqueId).join(",")
    property var wasPlayingIds: []
    // Mpris assigns unique ids per session, so this is deliberately not persisted across reloads.
    property int lastActiveUid: -1

    // Dedup key for progressive metadata (e.g. mpv-mpris/yt-dlp player fills title then artist later).
    property string lastNowPlayingKey: ""

    function syncLastActive(): void {
        const ids = playingIds ? playingIds.split(",") : [];
        const started = ids.filter(id => !root.wasPlayingIds.includes(id));
        root.wasPlayingIds = ids;

        if (started.length)
            root.markActive(Number(started[0]));
    }

    function markActive(uid: int): void {
        root.lastActiveUid = uid;

        // Starting playback elsewhere takes the keys over from a picked player, and picks that
        // point at a player which is gone are dropped instead of lingering.
        const pinned = props.manualActive;
        if (!pinned)
            return;

        if (!list.some(p => p === pinned) || (pinned.uniqueId !== uid && !pinned.isPlaying))
            props.manualActive = null;
    }

    // Picking a player in the dashboard targets it right away, even if it is paused.
    function pick(player: MprisPlayer): void {
        props.manualActive = player;

        if (player)
            root.lastActiveUid = player.uniqueId;
    }

    function getIdentity(player: MprisPlayer): string {
        if (!player)
            return "";
        const alias = GlobalConfig.services.playerAliases.values.find(a => a.from === player.identity);
        return alias?.to ?? player.identity;
    }

    function getArtUrl(player: MprisPlayer): string {
        if (!player)
            return "";
        if (player.trackArtUrl)
            return player.trackArtUrl;

        const url = player.metadata["xesam:url"] ?? "";
        if (url.startsWith("https://www.youtube.com/watch")) {
            // Fallback for youtube
            const id = url.match(/[?&]v=([\w-]{11})/)?.[1];
            return id ? `https://img.youtube.com/vi/${id}/hqdefault.jpg` : "";
        }
        return "";
    }

    // Quickshell only emits postTrackChanged when trackid/url/title change, so late
    // artist updates (common with mpv-mpris + yt-dlp player) never retrigger it. Watch
    // title/artist too and toast once both are usable.
    function maybeToastNowPlaying(): void {
        if (!GlobalConfig.utilities.toasts.nowPlaying)
            return;

        const player = root.active;
        if (!player)
            return;

        const title = player.trackTitle ?? "";
        const artist = player.trackArtist ?? "";
        if (!title || !artist)
            return;

        const key = `${getIdentity(player)}\0${player.uniqueId}\0${title}\0${artist}`;
        if (key === lastNowPlayingKey)
            return;

        lastNowPlayingKey = key;
        Toaster.toast(Tr.tr("Now playing"), Tr.trCtx("%1 - %2", "track artist and title").arg(artist).arg(title), "music_note");
    }

    onActiveChanged: lastNowPlayingKey = ""
    onPlayingIdsChanged: root.syncLastActive()

    Component.onCompleted: root.syncLastActive()

    Connections {
        function onPostTrackChanged(): void {
            root.maybeToastNowPlaying();
        }

        function onTrackTitleChanged(): void {
            root.maybeToastNowPlaying();
        }

        function onTrackArtistChanged(): void {
            root.maybeToastNowPlaying();
        }

        target: root.active
    }

    PersistentProperties {
        id: props

        property MprisPlayer manualActive

        reloadableId: "players"
    }

    // qmllint disable unresolved-type
    CustomShortcut {
        // qmllint enable unresolved-type
        name: "mediaToggle"
        description: "Toggle media playback"
        onPressed: {
            const active = root.active;
            if (active && active.canTogglePlaying)
                active.togglePlaying();
        }
    }

    // qmllint disable unresolved-type
    CustomShortcut {
        // qmllint enable unresolved-type
        name: "mediaPrev"
        description: "Previous track"
        onPressed: {
            const active = root.active;
            if (active && active.canGoPrevious)
                active.previous();
        }
    }

    // qmllint disable unresolved-type
    CustomShortcut {
        // qmllint enable unresolved-type
        name: "mediaNext"
        description: "Next track"
        onPressed: {
            const active = root.active;
            if (active && active.canGoNext)
                active.next();
        }
    }

    // qmllint disable unresolved-type
    CustomShortcut {
        // qmllint enable unresolved-type
        name: "mediaStop"
        description: "Stop media playback"
        onPressed: root.active?.stop()
    }

    IpcHandler {
        function debug(): string {
            const a = root.active;
            const la = root.lastActive;
            const pinned = props.manualActive;
            const playing = root.list.filter(p => p.isPlaying).map(p => root.getIdentity(p));
            return `active=${a ? `${root.getIdentity(a)}#${a.uniqueId}` : "none"} lastActive=${root.getIdentity(la) || "none"} pinned=${root.getIdentity(pinned) || "none"} playing=[${playing.join(", ")}]`;
        }

        function getActive(prop: string): string {
            const active = root.active;
            return active ? active[prop] ?? "Invalid property" : "No active player";
        }

        function list(): string {
            return root.list.map(p => root.getIdentity(p)).join("\n");
        }

        function play(): void {
            const active = root.active;
            if (active?.canPlay)
                active.play();
        }

        function pause(): void {
            const active = root.active;
            if (active?.canPause)
                active.pause();
        }

        function playPause(): void {
            const active = root.active;
            if (active?.canTogglePlaying)
                active.togglePlaying();
        }

        function previous(): void {
            const active = root.active;
            if (active?.canGoPrevious)
                active.previous();
        }

        function next(): void {
            const active = root.active;
            if (active?.canGoNext)
                active.next();
        }

        function stop(): void {
            root.active?.stop();
        }

        target: "mpris"
    }
}
