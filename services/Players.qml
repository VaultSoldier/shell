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
    // one that started last. Players are keyed by dbus service name plus `uniqueId` (the object's
    // track-change counter): the service name alone is ambiguous, because a player can be
    // re-registered or replaced behind the same name (e.g. by a proxy like playerctld), and a
    // remembered object or name-only key would then point at a stale player.
    readonly property MprisPlayer picked: findByName(props.manualActiveName, manualActiveUid)
    readonly property MprisPlayer lastActive: lastActiveName ? findByName(lastActiveName, lastActiveUid) : list.find(p => p.isPlaying) ?? null
    property string lastActiveName: ""
    property int lastActiveUid: -1
    property int manualActiveUid: -1
    readonly property list<string> playingKeys: list.filter(p => p.isPlaying).map(p => `${p.dbusName}@${p.uniqueId}`)
    property var wasPlayingKeys: []

    // Dedup key for progressive metadata (e.g. mpv-mpris/yt-dlp player fills title then artist later).
    property string lastNowPlayingKey: ""

    // Resolves the remembered player; when its `uniqueId` no longer matches, the name belongs to
    // a replacement object and the freshest one carrying the name is returned.
    function findByName(name: string, uid: int): MprisPlayer {
        if (!name)
            return null;

        if (uid >= 0) {
            const exact = list.find(p => p.dbusName === name && p.uniqueId === uid);
            if (exact)
                return exact;
        }

        let fallback = null;
        let fallbackUid = -1;
        for (const p of list) {
            if (p.dbusName === name && p.uniqueId >= fallbackUid) {
                fallback = p;
                fallbackUid = p.uniqueId;
            }
        }
        return fallback;
    }

    function syncLastActive(): void {
        const keys = root.playingKeys;
        const started = keys.filter(k => !root.wasPlayingKeys.includes(k));
        const replaced = root.lastActiveUid >= 0 && root.lastActiveName && !list.some(p => p.dbusName === root.lastActiveName && p.uniqueId === root.lastActiveUid);
        root.wasPlayingKeys = keys;

        if (started.length)
            root.markActive(started[0]);
        else if (replaced)
            // The remembered player was replaced while paused, so re-target its name.
            root.markActiveByName(root.lastActiveName);
    }

    function markActive(key: string): void {
        if (!key)
            return;

        const at = key.lastIndexOf("@");
        const dbusName = at >= 0 ? key.slice(0, at) : key;
        const uid = at >= 0 ? Number(key.slice(at + 1)) : -1;

        root.lastActiveName = dbusName;
        root.lastActiveUid = uid;

        // Starting playback elsewhere takes the keys over from a picked player.
        const pinned = picked;
        if (pinned && pinned.dbusName !== dbusName && !pinned.isPlaying)
            props.manualActiveName = "";
    }

    // Re-points the target at the freshest object behind a service name.
    function markActiveByName(dbusName: string): void {
        if (!dbusName)
            return;

        let best = null;
        for (const p of list) {
            if (p.dbusName === dbusName && (!best || p.uniqueId >= best.uniqueId))
                best = p;
        }
        if (best)
            root.markActive(`${best.dbusName}@${best.uniqueId}`);
    }

    // Picking a player in the dashboard targets it right away, even if it is paused.
    function pick(player: MprisPlayer): void {
        const name = player?.dbusName ?? "";
        props.manualActiveName = name;
        root.manualActiveUid = player?.uniqueId ?? -1;

        if (name) {
            root.lastActiveName = name;
            root.lastActiveUid = player?.uniqueId ?? -1;
        }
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
        // Players that went away cannot be targeted any more.
        if (root.lastActiveName && !list.some(p => p.dbusName === root.lastActiveName)) {
            root.lastActiveName = "";
            root.lastActiveUid = -1;
        }

        if (props.manualActiveName && !list.some(p => p.dbusName === props.manualActiveName)) {
            props.manualActiveName = "";
            root.manualActiveUid = -1;
        }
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
            return `active=${a ? `${root.getIdentity(a)}@${a.dbusName}#${a.uniqueId}` : "none"} lastActive=${root.getIdentity(la) || "none"} pinned=${root.getIdentity(root.picked) || "none"} laName=${root.lastActiveName || "none"} laUid=${root.lastActiveUid} pinName=${props.manualActiveName || "none"} playing=[${playing.join(", ")}] seen=[${ids.join(", ")}] keys=${root.playingKeys.join(", ")} was=[${root.wasPlayingKeys.join(", ")}]`;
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
