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
    readonly property MprisPlayer active: (picked?.isPlaying ? picked : null) ?? lastActive ?? picked ?? list.find(p => getIdentity(p) === GlobalConfig.services.defaultPlayer) ?? list[0] ?? null
    property alias manualActive: props.manualActiveName

    // Mpris has no "player activated" signal, so the set of playing players is diffed to find the
    // one that started last. Players are remembered by their dbus service name instead of by the
    // MprisPlayer object: browsers re-register their MPRIS service per media session, quickshell
    // then hands back a new object for the same name, and a remembered object points at a dead
    // player - stale metadata in the UI and media keys going nowhere. `uniqueId` is per track, not
    // per player, so it is no use as an identifier either.
    readonly property MprisPlayer picked: findByName(props.manualActiveName)
    readonly property MprisPlayer lastActive: lastActiveName ? findByName(lastActiveName) : list.find(p => p.isPlaying) ?? null
    property string lastActiveName: ""
    readonly property string playingKeys: list.filter(p => p.isPlaying).map(p => p.dbusName).join(",")
    property var wasPlayingKeys: []

    // Dedup key for progressive metadata (e.g. mpv-mpris/yt-dlp player fills title then artist later).
    property string lastNowPlayingKey: ""

    function findByName(name: string): MprisPlayer {
        return name ? list.find(p => p.dbusName === name) ?? null : null;
    }

    function syncLastActive(): void {
        const keys = playingKeys ? playingKeys.split(",") : [];
        const started = keys.filter(k => !root.wasPlayingKeys.includes(k));
        root.wasPlayingKeys = keys;

        if (started.length)
            root.markActive(started[0]);
    }

    function markActive(dbusName: string): void {
        if (!dbusName)
            return;

        root.lastActiveName = dbusName;

        // Starting playback elsewhere takes the keys over from a picked player.
        const pinned = picked;
        if (pinned && pinned.dbusName !== dbusName && !pinned.isPlaying)
            props.manualActiveName = "";
    }

    // Picking a player in the dashboard targets it right away, even if it is paused.
    function pick(player: MprisPlayer): void {
        const name = player?.dbusName ?? "";
        props.manualActiveName = name;

        if (name)
            root.lastActiveName = name;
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
    onPlayingKeysChanged: root.syncLastActive()
    onListChanged: {
        // Players that went away cannot be targeted any more. A player that re-registers under the
        // same name resolves to the fresh object through findByName, so it needs no handling.
        if (root.lastActiveName && !list.some(p => p.dbusName === root.lastActiveName))
            root.lastActiveName = "";

        if (props.manualActiveName && !list.some(p => p.dbusName === props.manualActiveName))
            props.manualActiveName = "";
    }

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

        property string manualActiveName: ""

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
            const playing = root.list.filter(p => p.isPlaying).map(p => root.getIdentity(p));
            const ids = root.list.map(p => `${root.getIdentity(p)}#${p.uniqueId}@${p.dbusName}`);
            return `active=${a ? `${root.getIdentity(a)}@${a.dbusName}` : "none"} lastActive=${root.getIdentity(la) || "none"} pinned=${root.getIdentity(root.picked) || "none"} laName=${root.lastActiveName || "none"} pinName=${props.manualActiveName || "none"} playing=[${playing.join(", ")}] seen=[${ids.join(", ")}] keys=${root.playingKeys}`;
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
