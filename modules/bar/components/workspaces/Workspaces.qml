pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Caelestia
import Caelestia.Components
import Caelestia.Config
import Caelestia.Scheme
import qs.components
import qs.services

ClipRect {
    id: root

    required property ShellScreen screen
    required property bool fullscreen

    readonly property HyprlandMonitor monitor: Hypr.monitorFor(screen)
    readonly property bool onSpecial: !!Hypr.specialWorkspaceFor(monitor)
    readonly property string activeWsAddress: monitor?.activeWorkspace?.address ?? ""
    readonly property int shown: Math.max(1, Config.bar.workspaces.shown)

    // split-monitor-workspaces pins a contiguous range of workspace ids per monitor
    // (1-9, 10-18, 19-27, ...). The stock window math derives the visible slots from the
    // raw id (groupOffset = floor((activeWsNumber - 1) / shown) * shown), so on the second
    // monitor its first workspace (id 10) renders as the last slot of a 5-wide bar and the
    // window spills over other monitors' ids -- a bar click there jumps monitors.
    // Anchor the window to this monitor's own lowest id instead.
    readonly property var monitorWsNumbers: {
        return Hypr.workspaces.values
            .filter(w => w.monitor === root.monitor && Number.isInteger(Number(w.address)))
            .map(w => Number(w.address))
            .sort((a, b) => a - b);
    };

    readonly property int wsBase: (Config.bar.workspaces.perMonitor && monitorWsNumbers.length > 0) ? monitorWsNumbers[0] : 1;
    readonly property int wsLast: (Config.bar.workspaces.perMonitor && monitorWsNumbers.length > 0) ? monitorWsNumbers[monitorWsNumbers.length - 1] : 1;

    // Declared after wsBase/wsLast: QML initializes property bindings in declaration order.
    readonly property int groupOffset: {
        if (!Config.bar.workspaces.showUnoccupied)
            return 0;
        // Page inside this monitor's range, clamped so the last page stays inside that
        // range (a slot may repeat) instead of showing another monitor's workspace.
        const activeWsNumber = Math.max(0, Number(activeWsAddress) || 0);
        const page = Math.floor(Math.max(0, activeWsNumber - wsBase) / shown) * shown;
        const maxOffset = Math.max(0, Math.max(wsLast, wsBase + shown - 1) - wsBase + 1 - shown);
        return (wsBase - 1) + Math.min(page, maxOffset);
    }

    readonly property var wsAddresses: {
        if (Config.bar.workspaces.showUnoccupied)
            return Array.from({
                length: shown
            }, (_, i) => String(i + 1));

        const allMonitors = !Config.bar.workspaces.perMonitor;
        const ignoredTags = GlobalConfig.bar.workspaces.ignoredTags;
        const workspaces = Hypr.workspaces.values.filter(w => Number.isInteger(Number(w.address)) && (allMonitors || w.monitor === root.monitor) && (w.address === activeWsAddress || w.toplevels.values.some(t => !Hypr.isToplevelIgnored(t, ignoredTags))));
        const currentIdx = workspaces.findIndex(w => w.address === activeWsAddress);
        if (currentIdx < 0)
            return [];

        const end = CUtils.clamp(currentIdx + 1, Math.min(shown, workspaces.length), workspaces.length);
        const start = Math.max(0, end - shown);

        return workspaces.slice(start, end).map(w => w.address);
    }

    // Declared after wsAddresses/groupOffset for the same reason (declaration-order init).
    readonly property int activeWsIdx: {
        if (!Config.bar.workspaces.showUnoccupied)
            return wsAddresses.indexOf(activeWsAddress);
        return CUtils.clamp((Number(activeWsAddress) || 1) - groupOffset - 1, 0, shown - 1);
    }

    readonly property var workspaces: {
        CUtils.dependency(workspaces.itemsDirty);
        return wsAddresses.map(ws => workspaces.itemAtIndex(workspaceIndex(ws)));
    }

    property real blur: onSpecial ? 1 : 0

    function workspaceIndex(ws: string): int {
        if (!Config.bar.workspaces.showUnoccupied)
            return wsAddresses.indexOf(ws);

        const number = Number(ws);
        if (!Number.isInteger(number))
            return -1;

        let index = number - 1;
        while (index < 0)
            index += shown;
        return index % shown;
    }

    implicitWidth: Tokens.sizes.bar.innerWidth
    implicitHeight: workspaces.layoutHeight + workspaces.anchors.margins * 2

    color: Colours.tPalette.surfaceContainer
    radius: Tokens.rounding.full

    Item {
        anchors.fill: parent
        scale: root.onSpecial ? 0.8 : 1
        opacity: root.onSpecial ? 0.5 : 1
        visible: !root.fullscreen

        layer.enabled: root.blur > 0
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: root.blur
            blurMax: 32
        }

        Loader {
            asynchronous: true
            opacity: Config.bar.workspaces.occupiedBg ? 1 : 0
            active: opacity > 0

            anchors.fill: parent
            anchors.margins: Tokens.padding.extraSmall

            sourceComponent: OccupiedBg {
                workspaces: root.workspaces
                wsSpacing: workspaces.spacing
            }

            Behavior on opacity {
                Anim {
                    type: Anim.DefaultEffects
                }
            }
        }

        LazyListView {
            id: workspaces

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Tokens.padding.extraSmall
            implicitHeight: contentHeight

            spacing: Tokens.spacing.extraSmall
            removeDuration: Tokens.anim.durations.expressiveDefaultEffects

            model: ScriptModel {
                values: root.wsAddresses
            }

            delegate: Workspace {
                activeWsAddress: root.activeWsAddress
                ws: String(Config.bar.workspaces.showUnoccupied ? root.groupOffset + index + 1 : modelData)
                monitor: root.monitor

                displayType: Config.bar.workspaces.displayType
                showWindows: Config.bar.workspaces.showWindows
                iconRules: GlobalConfig.bar.workspaces.workspaceIcons
                activeLabel: Config.bar.workspaces.activeLabel
                occupiedLabel: Config.bar.workspaces.occupiedLabel
                label: Config.bar.workspaces.label
            }
        }

        Loader {
            asynchronous: true
            opacity: Config.bar.workspaces.showUnoccupied ? 0 : 1
            active: opacity > 0

            anchors.fill: parent
            anchors.margins: Tokens.padding.extraSmall

            sourceComponent: GapMarkers {
                workspaces: root.workspaces
                wsSpacing: workspaces.spacing
            }

            Behavior on opacity {
                Anim {
                    type: Anim.DefaultEffects
                }
            }
        }

        Loader {
            asynchronous: true
            anchors.left: workspaces.left
            anchors.right: workspaces.right
            active: Config.bar.workspaces.activeIndicator

            sourceComponent: ActiveIndicator {
                activeWs: {
                    CUtils.dependency(workspaces.itemsDirty);
                    return workspaces.itemAtIndex(root.activeWsIdx) as Workspace;
                }
                mask: workspaces
            }
        }

        MouseArea {
            anchors.fill: workspaces
            onClicked: event => {
                const ws = (workspaces.itemAt(event.x, event.y) as Workspace)?.ws;
                if (!ws)
                    return;
                if (Hypr.focusedWorkspace?.address !== ws)
                    Hypr.focusWorkspace(ws);
                else
                    Hypr.toggleSpecial("special");
            }
        }

        Behavior on scale {
            Anim {}
        }

        Behavior on opacity {
            Anim {
                type: Anim.DefaultEffects
            }
        }
    }

    Loader {
        id: specialWs

        anchors.fill: parent

        asynchronous: true
        active: opacity > 0
        opacity: root.onSpecial ? 1 : 0

        sourceComponent: Item {
            StyledRect {
                anchors.fill: parent
                radius: Tokens.rounding.full
                color: Qt.alpha("black", Colours.mode === ColoursImpl.Light ? 0 : 0.2)
            }

            SpecialWorkspaces {
                anchors.fill: parent
                anchors.margins: Tokens.padding.extraSmall
                monitor: root.monitor

                scale: 0.5
                Component.onCompleted: scale = Qt.binding(() => root.onSpecial ? 1 : 0.5)

                Behavior on scale {
                    Anim {}
                }
            }
        }

        Behavior on opacity {
            Anim {
                type: Anim.DefaultEffects
            }
        }
    }

    Behavior on blur {
        Anim {
            type: Anim.StandardSmall
        }
    }

    Behavior on implicitHeight {
        Anim {}
    }
}
