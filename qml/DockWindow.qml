import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DockModel.js" as DockModel

// One screen's dock. It stays mapped and only hides its contents, so switching
// workspaces does not wait on a fresh layer surface. While hidden the
// mask is empty and clicks fall through to the windows below.
PanelWindow {
  id: window
  // Right-to-left languages read this window mirrored.
  Binding { target: window.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
  Binding { target: window.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }


  property var dock: null

  readonly property string position: dock ? dock.position : "bottom"
  readonly property bool vertical: dock ? dock.vertical : false
  readonly property var monitor: Hyprland.monitorFor(screen)
  readonly property var workspace: monitor ? monitor.activeWorkspace : null
  readonly property int workspaceId: workspace ? workspace.id : -1
  readonly property string workspaceMode: {
    var saved = DockModel.savedWorkspaceMode(workspaceModeFile.text, "mode")
    if (saved) return saved
    if (dock && dock.defaultWorkspaceMode) return dock.defaultWorkspaceMode
    var ipc = workspace ? workspace.lastIpcObject : null
    return ipc && ipc.tiledLayout ? ipc.tiledLayout : ""
  }

  WatchedFile {
    id: workspaceModeFile
    path: dock && workspaceId >= 1 ? dock.modeDirectory + "/" + workspaceId + ".lua" : ""
  }

  function rereadWorkspaceMode() {
    workspaceModeFile.reread()
  }

  onWorkspaceModeChanged: reportWorkspace.restart()

  Timer {
    id: reportWorkspace
    interval: 200
    onTriggered: {
      if (!screen) return
      console.log("OmaDock " + screen.name + ": workspace " + workspaceId + ", layout "
        + (workspaceMode || "unknown") + ", " + (shown ? "visible (" + settings.visibility + ")" : "inactive"))
    }
  }
  // The most fullscreen window on the workspace, as Hyprland counts it: 1 is
  // maximized, and 2 or 3 fullscreen.
  readonly property int fullscreenMode: {
    var mode = 0
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      var toplevel = toplevels[i]
      if (!toplevel.workspace || toplevel.workspace.id !== workspaceId) continue
      var ipc = toplevel.lastIpcObject
      mode = Math.max(mode, ipc && ipc.fullscreen ? ipc.fullscreen : 0)
    }
    return mode
  }
  // Named Hyprland workspaces report no numeric id (workspaceId is -1), but
  // they are still real workspaces: honour them so the dock can show there.
  readonly property bool namedWorkspace: !!workspace && workspaceId < 1
  readonly property bool shown: !!dock && (workspaceId >= 1 || namedWorkspace) && fullscreenMode < 2
    && settings.workspaceModes.indexOf(workspaceMode) >= 0
  readonly property var settings: dock ? dock.settings : DockModel.dockSettings({}, false)
  readonly property bool occluded: {
    if (!shown || settings.visibility !== "dynamic" || !monitor) return false
    if (fullscreenMode === 1) return true
    var at = origin()
    var bounds = {
      x: monitor.x + at.x + restingX,
      y: monitor.y + at.y + restingY,
      width: body.width,
      height: body.height
    }
    return Hyprland.toplevels.values.some(function(toplevel) {
      var ipc = toplevel.lastIpcObject
      return toplevel.monitor === monitor && (toplevel.workspace === workspace || (ipc && ipc.pinned))
        && DockModel.touchesDock(ipc, bounds)
    })
  }
  readonly property bool hideAtEdge: settings.visibility === "autohide" || occluded
  property bool revealed: false
  readonly property bool appGridOpen: !!dock && dock.appsOpen
  readonly property bool menuOpen: menuItem !== null || settingsMenu
  property Item hoverCandidate: null
  property Item hoverAnchor: null
  readonly property var hoverApp: hoverAnchor ? visibleAppsByKey[hoverAnchor.key] || null : null
  readonly property bool windowListOpen: !!hoverApp && hoverApp.windows.length > 0 && shown
    && settings.hoverWindowList && !menuOpen && !appGridOpen && !dragging && insertIndex < 0
  readonly property bool tucked: hideAtEdge && !(revealed || menuOpen || windowListOpen || dragging || insertIndex >= 0)
  readonly property bool contentShown: shown && !tucked

  readonly property int gap: Style.space(settings.edgeGap)
  readonly property int pad: Style.space(settings.padding)
  readonly property int nativeSlotSize: Style.space(settings.iconSize + settings.iconSpacing + 12)
  readonly property var visibleApps: !dock ? [] : settings.appScope === "current"
    ? DockModel.itemsInWorkspace(dock.items, workspaceId, monitor ? monitor.name : "") : dock.items
  readonly property var visibleAppsByKey: {
    var byKey = Object.create(null)
    visibleApps.forEach(function(item) { byKey[item.key] = item })
    return byKey
  }
  readonly property var visibleKeys: visibleApps.map(function(item) { return item.key })
  readonly property int slotCount: visibleAppModel.count + 1

  ListModel { id: visibleAppModel }

  onVisibleKeysChanged: syncVisibleAppModel()

  function syncVisibleAppModel() {
    for (var i = 0; i < visibleKeys.length; i++) {
      if (i < visibleAppModel.count && visibleAppModel.get(i).key === visibleKeys[i]) continue
      var found = -1
      for (var j = i + 1; j < visibleAppModel.count; j++) {
        if (visibleAppModel.get(j).key === visibleKeys[i]) { found = j; break }
      }
      if (found >= 0) visibleAppModel.move(found, i, 1)
      else visibleAppModel.insert(i, { key: visibleKeys[i] })
    }
    if (visibleAppModel.count > visibleKeys.length)
      visibleAppModel.remove(visibleKeys.length, visibleAppModel.count - visibleKeys.length)
  }
  readonly property int edgeLength: vertical ? height : width
  readonly property int slotSize: Math.min(nativeSlotSize,
    Math.max(1, Math.floor((edgeLength - 2 * (pad + gap)) / slotCount)))
  readonly property int iconSize: Math.max(1, Math.round(slotSize * Style.space(settings.iconSize) / nativeSlotSize))
  readonly property int iconInset: Math.floor((slotSize - iconSize) / 2)
  readonly property int markerInset: Math.max(1, Math.round(slotSize * 0.07))
  readonly property color surface: Commons.Color.popups.background
  readonly property color ink: Commons.Color.popups.text

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function glassColor(tint, alpha) {
    var accent = Commons.Color.accent
    return Qt.rgba(surface.r * (1 - tint) + accent.r * tint,
      surface.g * (1 - tint) + accent.g * tint,
      surface.b * (1 - tint) + accent.b * tint, alpha)
  }

  function dockColor(tint, originalOpacity) {
    return glassColor(tint, DockModel.glassOpacity(settings, surface.a, originalOpacity))
  }

  function magnification(slot) {
    if (!settings.hoverZoom || !bodyHover.hovered || !contentShown || menuOpen || hoverStale || Style.reduceMotion) return 1
    var pointer = bodyHover.point.position
    var center = slot.mapToItem(body, slot.width / 2, slot.height / 2)
    var distance = Math.abs(vertical ? pointer.y - center.y : pointer.x - center.x)
    return 1 + settings.hoverZoom / 100 * Math.max(0, 1 - distance / (slotSize * 1.55))
  }
  // An app that is starting pulses down to this.
  readonly property real pulseOpacity: 0.7
  readonly property int popupRoom: {
    var limit = Style.space(720)
    if (!screen) return limit
    var ipc = monitor ? monitor.lastIpcObject : null
    var reserved = ipc && ipc.reserved ? ipc.reserved : [0, 0, 0, 0]
    var reservedAcross = vertical ? (reserved[0] || 0) + (reserved[2] || 0)
      : (reserved[1] || 0) + (reserved[3] || 0)
    var extent = vertical ? screen.width : screen.height
    var otherLayers = Math.max(0, reservedAcross - exclusiveZone)
    var available = extent - otherLayers - gap * 2 - nativeSlotSize - pad * 2 - Style.space(18)
    return Math.max(0, Math.min(limit, available))
  }
  readonly property int dockDepth: (vertical ? body.width : body.height) + gap
  readonly property real restingX: position === "left" ? gap
    : position === "right" ? width - body.width - gap
    : Math.round((width - body.width) / 2)
  readonly property real restingY: position === "top" ? gap
    : position === "bottom" ? height - body.height - gap
    : Math.round((height - body.height) / 2)
  // Icons pop away from the screen edge.
  readonly property int popOrigin: position === "top" ? Item.Top
    : position === "left" ? Item.Left
    : position === "right" ? Item.Right
    : Item.Bottom

  // The app being dragged along the dock, how far the pointer has taken it,
  // and the slot it would land in.
  property int dragIndex: -1
  property int dropIndex: -1
  property real dragOffset: 0
  readonly property bool dragging: dragIndex >= 0
  // Off while a drop resets the slots: they snap to where the reorder puts
  // them rather than sliding back from where they stepped aside. Set before
  // the drag state changes, so the slots never see the reset animated.
  property bool animateShifts: true
  // After a drop the slots have moved under a pointer that has not, so what
  // they think is hovered is stale until it moves again.
  property bool hoverStale: false
  property point dropPoint
  // Where an app dragged in from the app grid would land, or -1.
  property int insertIndex: -1
  property var windowSamples: Object.create(null)

  // Where this window sits on its screen, which a point from the app grid's
  // fullscreen surface is given in: against its edge, clear of the space
  // other surfaces such as the bar reserve. Hyprland lists that space as
  // left, top, right, bottom.
  function origin() {
    var reserved = monitor && monitor.lastIpcObject && monitor.lastIpcObject.reserved ? monitor.lastIpcObject.reserved : [0, 0, 0, 0]
    var left = reserved[0] || 0, top = reserved[1] || 0, right = reserved[2] || 0, bottom = reserved[3] || 0
    // Hyprland reports the total reserved space. Remove this surface's
    // contribution because its own area begins outside that reservation.
    var zone = window.exclusiveZone
    var x = window.position === "right" ? screen.width - Math.max(0, right - zone) - window.width
      : window.position === "left" ? Math.max(0, left - zone) : left
    var y = window.position === "bottom" ? screen.height - Math.max(0, bottom - zone) - window.height
      : window.position === "top" ? Math.max(0, top - zone) : top
    return Qt.point(x, y)
  }

  function respectReservedStrip() {
    if (!shown || settings.visibility !== "fixed" || !monitor || !screen) return
    var start = origin()
    var ipc = monitor.lastIpcObject
    var reserved = ipc && ipc.reserved ? ipc.reserved : [0, 0, 0, 0]
    var left = monitor.x + (reserved[0] || 0)
    var top = monitor.y + (reserved[1] || 0)
    var right = monitor.x + screen.width - (reserved[2] || 0)
    var bottom = monitor.y + screen.height - (reserved[3] || 0)
    if (position === "left") left = monitor.x + start.x + restingX + body.width
    if (position === "right") right = monitor.x + start.x + restingX
    if (position === "top") top = monitor.y + start.y + restingY + body.height
    if (position === "bottom") bottom = monitor.y + start.y + restingY
    var near = Math.ceil((vertical ? left : top) + Style.space(3))
    var far = Math.floor((vertical ? right : bottom) - Style.space(3))
    var samples = Object.create(null)
    var clients = Hyprland.toplevels.values
    for (var i = 0; i < clients.length; i++) {
      var client = clients[i]
      var data = client.lastIpcObject
      if (!data || client.monitor !== monitor || ((!client.workspace || client.workspace.id !== workspaceId) && !data.pinned)) continue
      var fit = DockModel.fitFloatingWindow(data, position, near, far)
      if (!fit) continue
      var address = String(client.address).replace(/^0x/i, "")
      if (!/^[0-9a-f]+$/i.test(address)) continue

      // A second matching geometry sample avoids fighting an ordinary drag.
      // Remember a dispatched sample until the compositor reports a change.
      var key = [position, near, far, data.at[0], data.at[1], data.size[0], data.size[1]].join(":")
      var previous = windowSamples[address]
      var sample = { key: key, corrected: false }
      samples[address] = sample
      if (!previous || previous.key !== key) continue
      sample.corrected = true
      if (previous.corrected) continue

      var target = ', window = "address:0x' + address + '" })'
      if (fit.length < data.size[fit.axis]) {
        var width = fit.axis === 0 ? fit.length : data.size[0]
        var height = fit.axis === 1 ? fit.length : data.size[1]
        Hyprland.dispatch("hl.dsp.window.resize({ x = " + Math.round(width) + ", y = " + Math.round(height) + ", relative = false" + target)
      }
      if (fit.delta) {
        var dx = fit.axis === 0 ? Math.round(fit.delta) : 0
        var dy = fit.axis === 1 ? Math.round(fit.delta) : 0
        Hyprland.dispatch("hl.dsp.window.move({ x = " + dx + ", y = " + dy + ", relative = true" + target)
      }
    }
    windowSamples = samples
  }

  property var pendingAppClicks: []

  function appPress(slot, event) {
    if (!window.dock || !window.dock.modifiedClicksReady || !window.monitor || !window.screen) return null
    var point = slot.mapToItem(window.contentItem, event.x, event.y)
    var from = origin()
    var press = { at: Date.now(), x: window.monitor.x + from.x + point.x, y: window.monitor.y + from.y + point.y }
    press.modifier = window.dock.useModifiedPress(press)
    return press
  }

  function clickApplication(item, press, modifiers) {
    if (!item) return
    if (!press || !window.dock.modifiedClicksReady) {
      window.dock.clickApp(item, modifiers, window.workspaceId)
      return
    }

    var nativeModifier = press.modifier || window.dock.useModifiedPress(press)
    if (nativeModifier !== Qt.NoModifier) {
      window.dock.clickApp(item, nativeModifier, window.workspaceId)
      return
    }

    // A touchpad tap can deliver press and release together. Give the
    // compositor's independent socket event a turn to catch up.
    window.pendingAppClicks = window.pendingAppClicks.concat([{
      key: item.key, press: press, workspace: window.workspaceId
    }])
    if (!clickDispatch.running) clickDispatch.start()
  }

  Timer {
    id: clickDispatch
    interval: 45

    onTriggered: {
      var clicks = window.pendingAppClicks
      window.pendingAppClicks = []
      if (!window.shown || !window.dock) return
      for (var i = 0; i < clicks.length; i++) {
        var click = clicks[i]
        if (click.workspace !== window.workspaceId) continue
        window.dock.clickApp(window.visibleAppsByKey[click.key], window.dock.useModifiedPress(click.press), click.workspace)
      }
    }
  }

  // An app from the app grid lands where the pointer is, once it is over the
  // dock or close to it on the inward side.
  function moveExternalDrag(screenX, screenY) {
    var at = window.origin()
    var point = Qt.point(screenX - at.x - body.x, screenY - at.y - body.y)
    var reach = window.slotSize
    var along = window.vertical ? point.y : point.x
    var across = window.vertical ? point.x : point.y
    var length = window.vertical ? body.height : body.width
    var depth = window.vertical ? body.width : body.height
    var near = along >= -window.slotSize && along <= length + window.slotSize && across >= -reach && across <= depth + reach
    if (window.shown && window.hideAtEdge && near) window.revealed = true
    window.insertIndex = window.shown && near ? window.slotIndexAt(point) : -1
  }

  function dropExternalDrag(screenX, screenY, key) {
    window.moveExternalDrag(screenX, screenY)
    window.settleShifts()
    if (window.insertIndex >= 0 && key && window.dock) window.dock.pinAt(key, window.insertIndex, window.visibleKeys)
    window.endExternalDrag()
  }

  function endExternalDrag() {
    window.insertIndex = -1
    if (window.hideAtEdge) hideTimer.restart()
  }

  // The slot a point along the dock falls before, counting from the first app.
  function slotIndexAt(point) {
    var along = window.vertical ? point.y : point.x
    var first = window.pad + window.slotSize
    var count = visibleAppModel.count
    return Math.max(0, Math.min(count, Math.round((along - first) / window.slotSize)))
  }
  property var menuItem: null
  property Item menuSlot: null
  onVisibleAppsByKeyChanged: if (menuItem && !visibleAppsByKey[menuItem.key]) closeMenu()
  // The apps button's menu: where the dock sits and whether it hides.
  property bool settingsMenu: false

  onFullscreenModeChanged: if (fullscreenMode >= 2 && menuOpen) closeMenu()

  onWorkspaceIdChanged: {
    dismissWindowList()
    if (menuOpen) closeMenu()
    windowSamples = Object.create(null)
    reportWorkspace.restart()
  }
  onSettingsChanged: if (settings.visibility !== "fixed") windowSamples = Object.create(null)
  Component.onCompleted: {
    syncVisibleAppModel()
    reportWorkspace.start()
  }

  onShownChanged: {
    reportWorkspace.restart()
    if (shown) return
    if (!settingsMenu) closeMenu()
    window.revealed = false
  }

  function openMenu(item, slot) {
    dismissWindowList()
    window.settingsMenu = false
    window.menuItem = item
    window.menuSlot = slot
  }

  function showSettings() {
    if (!dock || workspaceId < 1 || fullscreenMode >= 2) return
    dismissWindowList()
    window.menuItem = null
    window.menuSlot = launcher
    window.settingsMenu = true
    Qt.callLater(function() {
      if (window.settingsMenu) settingsPanel.takeFocus()
    })
  }

  function settleShifts() {
    window.animateShifts = false
    Qt.callLater(function() { window.animateShifts = true })
  }

  function endDrag() {
    window.settleShifts()
    window.hoverStale = true
    window.dragIndex = -1
    window.dropIndex = -1
    window.dragOffset = 0
  }

  function closeMenu() {
    window.menuItem = null
    window.settingsMenu = false
    window.menuSlot = null
    if (window.hideAtEdge) hideTimer.restart()
  }

  function canPreview(slot) {
    return slot && slot.hovered && !slot.pressed && slot.running && contentShown
      && settings.hoverWindowList && !menuOpen && !appGridOpen && insertIndex < 0
  }

  function hoverSlotChanged(slot) {
    if (canPreview(slot)) {
      if (hoverAnchor === slot) {
        hoverCloseDelay.stop()
        return
      }
      hoverCandidate = slot
      hoverOpenDelay.restart()
    } else {
      if (hoverCandidate === slot) {
        hoverOpenDelay.stop()
        hoverCandidate = null
      }
      if (hoverAnchor === slot) hoverCloseDelay.restart()
    }
  }

  function dismissWindowList() {
    hoverOpenDelay.stop()
    hoverCandidate = null
    clearWindowList()
  }

  function clearWindowList() {
    hoverCloseDelay.stop()
    hoverAnchor = null
    hoverPopup.confirmation = null
    if (hideAtEdge) hideTimer.restart()
  }

  function previewHoverChanged(hovered) {
    if (!windowListOpen) return
    if (hovered) hoverCloseDelay.stop()
    else hoverCloseDelay.restart()
  }

  onWindowListOpenChanged: {
    if (windowListOpen || !hoverAnchor) return
    Qt.callLater(function() {
      if (!windowListOpen && hoverAnchor) dismissWindowList()
    })
  }

  Timer {
    id: hoverOpenDelay
    interval: 320
    onTriggered: {
      var slot = window.hoverCandidate
      window.hoverCandidate = null
      if (!window.canPreview(slot)) return
      hoverCloseDelay.stop()
      hoverPopup.confirmation = null
      window.hoverAnchor = slot
    }
  }

  Timer {
    id: hoverCloseDelay
    interval: 180
    onTriggered: {
      if (!hoverPopup.hovered && !bridgeHover.hovered && !(window.hoverAnchor && window.hoverAnchor.hovered))
        window.clearWindowList()
    }
  }

  // Places the menu inward of the dock, centered on a slot.
  function popupX(slot, popup) {
    if (!slot) return 0
    var center = slot.mapToItem(window.contentItem, slot.width / 2, 0).x
    if (window.position === "left") return window.restingX + body.width + window.gap + window.pad
    if (window.position === "right") return window.restingX - window.gap - window.pad - popup.width
    return Math.max(window.gap, Math.min(window.width - popup.width - window.gap, center - popup.width / 2))
  }

  function popupY(slot, popup) {
    if (!slot) return 0
    var center = slot.mapToItem(window.contentItem, 0, slot.height / 2).y
    if (window.position === "top") return window.restingY + body.height + window.gap + window.pad
    if (window.position === "bottom") return window.restingY - window.gap - window.pad - popup.height
    return Math.max(window.gap, Math.min(window.height - popup.height - window.gap, center - popup.height / 2))
  }

  color: "transparent"
  WlrLayershell.namespace: "omarchy-omadock"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: settingsMenu ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Normal
  // Reserve the dock strip, excluding the extra transparent space for menus.
  exclusiveZone: shown && settings.visibility === "fixed" ? dockDepth : 0
  onExclusiveZoneChanged: refreshReservations.restart()
  onPositionChanged: refreshReservations.restart()

  Timer {
    id: refreshReservations
    interval: 150
    onTriggered: Hyprland.refreshMonitors()
  }

  anchors {
    top: window.position !== "bottom"
    bottom: window.position !== "top"
    left: window.position !== "right"
    right: window.position !== "left"
  }

  implicitWidth: window.vertical ? window.gap * 2 + window.nativeSlotSize + window.pad * 2 + window.popupRoom : 0
  implicitHeight: window.vertical ? 0 : window.gap * 2 + window.nativeSlotSize + window.pad * 2 + window.popupRoom

  mask: Region {
    item: window.contentShown ? body : null

    Region { item: window.shown && window.hideAtEdge ? edgeTrigger : null }
    Region { item: hoverBridge.visible ? hoverBridge : null }
    Region { item: hoverPopup.visible ? hoverPopup : null }
    Region { item: menu.visible ? menu : null }
    Region { item: settingsPanel.visible ? settingsPanel : null }
  }

  onHideAtEdgeChanged: window.revealed = bodyHover.hovered || edgeHover.hovered

  Timer {
    id: hideTimer
    // Long enough to cross a gap between the edge and the icons, no longer.
    interval: 150
    onTriggered: {
      if (!bodyHover.hovered && !edgeHover.hovered && !window.menuOpen && !window.windowListOpen && !window.dragging) window.revealed = false
    }
  }

  // The strip along the screen edge that brings an auto-hidden dock back.
  Item {
    id: edgeTrigger

    readonly property int depth: window.gap + Math.max(2, Style.spacing.xxs)

    x: window.position === "left" ? 0 : window.position === "right" ? window.width - depth : body.x
    y: window.position === "top" ? 0 : window.position === "bottom" ? window.height - depth : body.y
    width: window.vertical ? depth : body.width
    height: window.vertical ? body.height : depth

    HoverHandler {
      id: edgeHover
      onHoveredChanged: {
        if (hovered) window.revealed = true
        else hideTimer.restart()
      }
    }
  }

  HyprlandFocusGrab {
    active: window.menuOpen
    windows: [window]
    onCleared: window.closeMenu()
  }

  Item {
    id: body

    // The strip keeps its order in every language, like the bar: drags and
    // drops reckon slots along x from the first app. Only the menu mirrors.
    LayoutMirroring.enabled: false
    LayoutMirroring.childrenInherit: true

    width: slots.implicitWidth + window.pad * 2
    height: slots.implicitHeight + window.pad * 2
    // How far the dock is tucked past its edge. Auto-hide slides it, but only
    // while the dock is on screen: arriving on a floating workspace shows it
    // where it belongs at once.
    property real tuck: window.tucked ? (window.vertical ? width : height) + window.gap : 0

    // Tucking away is quicker than coming back. A gentler curve than
    // Style.easeOut, which crosses the short slide in a frame or two.
    Behavior on tuck {
      id: tuckMotion
      enabled: window.shown
      NumberAnimation {
        duration: Style.duration(tuckMotion.targetValue > 0 ? 120 : 180)
        easing.type: Easing.OutCubic
      }
    }

    x: window.restingX + (window.position === "left" ? -tuck : window.position === "right" ? tuck : 0)
    y: window.restingY + (window.position === "top" ? -tuck : window.position === "bottom" ? tuck : 0)
    opacity: window.shown ? 1 : 0

    HoverHandler {
      id: bodyHover
      onHoveredChanged: if (!hovered && window.hideAtEdge) hideTimer.restart()
      // Only a real move clears it: the release itself reports the pointer too.
      onPointChanged: {
        if (!window.hoverStale || window.dragging) return
        var at = point.position
        if (Math.hypot(at.x - window.dropPoint.x, at.y - window.dropPoint.y) > Style.space(4)) window.hoverStale = false
      }
    }

    Rectangle {
      anchors.fill: parent
      radius: Math.min(Style.space(window.settings.radius), width / 2, height / 2)
      border.width: Style.space(window.settings.borderWidth)
      border.color: Qt.rgba(window.ink.r, window.ink.g, window.ink.b, 0.24)
      gradient: Gradient {
        GradientStop { position: 0; color: window.dockColor(0.06, 0.77) }
        GradientStop { position: 0.54; color: window.dockColor(0.03, 0.72) }
        GradientStop { position: 1; color: window.dockColor(0, 0.88) }
      }
    }

    Grid {
      id: slots
      anchors.centerIn: parent
      columns: window.vertical ? 1 : appRepeater.count + 1

      AppsSlot { id: launcher }

      Repeater {
        id: appRepeater
        model: visibleAppModel

        delegate: AppSlot {}
      }
    }
  }

  component HoverLabel: Rectangle {
    id: label

    required property Item slot
    property alias text: title.text

    visible: slot.showHoverLabel && window.contentShown && slot.hovered && !slot.pressed && !window.menuOpen && !window.appGridOpen && title.text.length > 0
    width: Math.min(title.implicitWidth + Style.space(20), Style.space(240), window.width - window.gap * 2)
    height: title.implicitHeight + Style.space(10)
    radius: Style.space(8)
    color: window.glassColor(0, 0.98)
    border.width: 1
    border.color: Qt.rgba(window.ink.r, window.ink.g, window.ink.b, 0.24)
    x: window.popupX(slot, label)
    y: window.popupY(slot, label)

    Text {
      id: title
      anchors.fill: parent
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      color: window.ink
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
      textFormat: Text.PlainText
    }
  }

  component Slot: Item {
    id: dockSlot

    // Only the dragged icon is lifted while a drag is on; none of the others
    // pop as it passes over them.
    property bool hovered: mouse.containsMouse && !window.hoverStale && !window.dragging
    property bool pressed: mouse.pressed
    property bool showHoverLabel: true
    property alias mouse: mouse
    property string title: ""

    Accessible.role: Accessible.Button
    Accessible.name: title

    HoverLabel {
      parent: window.contentItem
      z: 2
      slot: dockSlot
      text: dockSlot.title
    }

    width: window.slotSize
    height: window.slotSize

    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
    }
  }

  component AppsSlot: Slot {
    id: appsSlot
    title: strings.t("allApps")

    property real displayedShift: window.insertIndex >= 0 ? -window.slotSize / 2 : 0

    Behavior on displayedShift {
      enabled: window.animateShifts
      NumberAnimation { duration: Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    transform: Translate {
      x: window.vertical ? 0 : appsSlot.displayedShift
      y: window.vertical ? appsSlot.displayedShift : 0
    }

    mouse.onClicked: function(event) {
      if (event.button === Qt.RightButton) {
        window.showSettings()
        return
      }
      window.closeMenu()
      if (window.dock) window.dock.openApps()
    }

    // Separate the launcher from the applications.
    Rectangle {
      visible: appRepeater.count > 0 && !window.dragging && window.insertIndex < 0
      x: window.vertical ? width / 2 : parent.width - 1
      y: window.vertical ? parent.height - 1 : height / 2
      width: window.vertical ? parent.width / 2 : 1
      height: window.vertical ? 1 : parent.height / 2
      color: Qt.rgba(window.ink.r, window.ink.g, window.ink.b, 0.22)
    }

    // A grid of app squares reads as "all apps" in any icon theme. Drawn
    // rather than taken from a font, so its edges stay crisp on the
    // transparent dock and it fills its slot like the app icons beside it.
    Item {
      x: window.iconInset
      y: window.iconInset
      width: window.iconSize
      height: window.iconSize
      scale: window.dragging ? 1 : window.magnification(appsSlot)
      transformOrigin: window.popOrigin

      Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

      Grid {
        readonly property int square: Math.round(window.iconSize * 0.22)
        // A theme change fades it with the bar's palette.
        property color tint: window.ink

        Behavior on tint { ColorAnimation { duration: Style.duration(250); easing.type: Easing.OutCubic } }

        anchors.centerIn: parent
        columns: 3
        spacing: Math.round(window.iconSize * 0.1)

        Repeater {
          model: 9

          delegate: Rectangle {
            width: parent.square
            height: parent.square
            radius: Math.max(1, Math.round(parent.square * 0.2))
            color: parent.tint
          }
        }
      }
    }
  }

  component AppSlot: Slot {
    id: appSlot

    required property int index
    required property string key
    readonly property var modelData: window.visibleAppsByKey[key] || null
    title: {
      if (!window.dock) return ""
      var name = window.dock.nameFor(modelData)
      if (modelData && modelData.pinned && !running && !window.dock.canLaunch(modelData))
        return strings.t("pinnedWithoutLauncher").arg(name)
      return running ? strings.tn("appWindowCount", windowCount).arg(name)
        .arg(Commons.I18n.formatNumber(windowCount)) : name
    }
    readonly property int windowCount: modelData ? modelData.windows.length : 0
    readonly property bool running: windowCount > 0
    showHoverLabel: !running || !window.settings.hoverWindowList
    onHoveredChanged: window.hoverSlotChanged(appSlot)
    onRunningChanged: if (hovered) window.hoverSlotChanged(appSlot)
    readonly property bool launching: !!window.dock && window.dock.isLaunching(key)
    readonly property bool lifted: window.dragIndex === index
    property point pressPoint
    property var leftPress: null
    property bool dragged: false
    property real pulse: 1

    // Slots between where the dragged app was and where it would land step
    // aside to make room; the dragged one follows the pointer.
    readonly property real shift: window.insertIndex >= 0 ? (index >= window.insertIndex ? 1 : -1) * window.slotSize / 2
      : !window.dragging ? 0
      : lifted ? window.dragOffset
      : (window.dragIndex < index && index <= window.dropIndex) ? -window.slotSize
      : (window.dropIndex <= index && index < window.dragIndex) ? window.slotSize
      : 0
    property real displayedShift: shift

    // Only while dragging: once the drop reorders the slots, they are already
    // where they were shown.
    Behavior on displayedShift {
      enabled: window.animateShifts && ((window.dragging && !appSlot.lifted) || window.insertIndex >= 0)
      NumberAnimation { duration: Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    z: lifted || hovered ? 1 : 0

    // The slot, and the pointer handling in it, stays where it is; only the
    // icon moves. Reading the pointer through a slot that moves with it would
    // feed each move back into the next.
    function bodyPoint(event) {
      return appSlot.mapToItem(body, event.x, event.y)
    }

    mouse.onPressed: function(event) {
      window.dismissWindowList()
      appSlot.dragged = false
      if (event.button === Qt.LeftButton) {
        appSlot.pressPoint = appSlot.bodyPoint(event)
        appSlot.leftPress = window.appPress(appSlot, event)
      }
    }

    mouse.onPositionChanged: function(event) {
      if (!(appSlot.mouse.pressedButtons & Qt.LeftButton)) return
      var point = appSlot.bodyPoint(event)
      var delta = window.vertical ? point.y - appSlot.pressPoint.y : point.x - appSlot.pressPoint.x
      // A press that wanders is a drag in the making, not a click.
      if (Math.hypot(point.x - appSlot.pressPoint.x, point.y - appSlot.pressPoint.y) > Style.space(4)) appSlot.dragged = true
      if (!window.dragging) {
        if (Math.abs(delta) < Style.space(6)) return
        window.closeMenu()
        // The landing slot first: with the dragged slot set and no landing
        // slot yet, every slot before it would count as in between and step
        // aside for a moment.
        window.dropIndex = appSlot.index
        window.dragIndex = appSlot.index
      }
      if (!appSlot.lifted) return
      window.dragOffset = delta
      window.dropIndex = DockModel.dropIndex(appSlot.index, delta, window.slotSize, appRepeater.count)
    }

    mouse.onReleased: function(event) {
      if (appSlot.dragged && appSlot.leftPress && window.dock) window.dock.useModifiedPress(appSlot.leftPress)
      if (!appSlot.lifted) return
      window.dropPoint = appSlot.mapToItem(body, event.x, event.y)
      var from = window.dragIndex
      var to = window.dropIndex
      appSlot.dragged = true
      window.endDrag()
      window.dock.moveItem(from, to, window.visibleKeys)
    }

    mouse.onCanceled: if (appSlot.lifted) window.endDrag()

    mouse.onClicked: function(event) {
      // A drag ends in a release over the app, which is not a click on it.
      if (appSlot.dragged) {
        appSlot.dragged = false
        return
      }
      if (event.button === Qt.RightButton) {
        window.openMenu(appSlot.modelData, appSlot)
        return
      }
      window.closeMenu()
      if (event.button === Qt.MiddleButton) window.dock.launch(appSlot.modelData)
      else window.clickApplication(appSlot.modelData, appSlot.leftPress, event.modifiers)
    }

    // Apps are drawn in full, running or not, and one that is starting pulses.
    AppIcon {
      x: window.iconInset
      y: window.iconInset
      width: window.iconSize
      height: window.iconSize
      source: window.dock && appSlot.modelData ? window.dock.iconFor(appSlot.modelData) : ""
      opacity: appSlot.launching ? appSlot.pulse : 1
      transform: Translate {
        x: window.vertical ? 0 : appSlot.displayedShift
        y: window.vertical ? appSlot.displayedShift : 0
      }
      scale: appSlot.lifted ? 1.15 : window.dragging ? 1 : window.magnification(appSlot)
      transformOrigin: window.popOrigin

      Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
    }

    Item {
      id: markers

      readonly property int count: appSlot.windowCount || (appSlot.launching ? 1 : 0)
      readonly property real pitch: Math.min(Style.space(7), (window.slotSize - 2 * window.markerInset) / Math.max(1, count))
      readonly property real size: Math.min(Style.space(4), Math.max(0, pitch * 0.72))
      readonly property real strip: Math.max(0, count * pitch)

      width: window.vertical ? size : strip
      height: window.vertical ? strip : size
      x: window.position === "left" ? window.markerInset
        : window.position === "right" ? parent.width - width - window.markerInset
        : (parent.width - width) / 2
      y: window.position === "top" ? window.markerInset
        : window.position === "bottom" ? parent.height - height - window.markerInset
        : (parent.height - height) / 2
      transform: Translate {
        x: window.vertical ? 0 : appSlot.displayedShift
        y: window.vertical ? appSlot.displayedShift : 0
      }

      Repeater {
        model: markers.count

        Rectangle {
          required property int index
          readonly property var appWindow: appSlot.running ? appSlot.modelData.windows[index] : null
          readonly property bool focused: !!appWindow && window.dock.isWindowActive(appWindow)

          width: markers.size
          height: markers.size
          radius: markers.size / 2
          x: window.vertical ? 0 : index * markers.pitch + (markers.pitch - markers.size) / 2
          y: window.vertical ? index * markers.pitch + (markers.pitch - markers.size) / 2 : 0
          color: focused ? Commons.Color.accent : window.ink
          opacity: !appWindow ? appSlot.pulse : appWindow.minimized ? 0.55 : 1
        }
      }
    }

    // With animations off it holds still rather than spinning through
    // zero-length steps.
    SequentialAnimation {
      running: appSlot.launching && !Style.reduceMotion
      loops: Animation.Infinite
      onRunningChanged: if (!running) appSlot.pulse = 1

      NumberAnimation { target: appSlot; property: "pulse"; from: 1; to: window.pulseOpacity; duration: Style.duration(500); easing.type: Easing.InOutSine }
      NumberAnimation { target: appSlot; property: "pulse"; to: 1; duration: Style.duration(500); easing.type: Easing.InOutSine }
    }
  }

  // A theme switch redraws Omarchy's app icons. The icon on screen stays until
  // its successor has loaded, rather than blanking while it loads, and the new
  // one fades in over it like the bar's palette.
  component AppIcon: Item {
    id: appIcon

    property url source

    function reveal() {
      if (current.status !== Image.Loading && previous.source.toString() !== "") fadeIn.restart()
    }

    onSourceChanged: {
      fadeIn.stop()
      // Set while the current image still holds it, so it comes from the
      // cache. One still loading leaves the icon on screen where it is.
      if (current.status === Image.Ready) previous.source = current.source
      current.opacity = previous.source.toString() !== "" ? 0 : 1
      current.source = appIcon.source
      appIcon.reveal()
    }
    Component.onCompleted: current.source = appIcon.source

    Image {
      id: previous
      anchors.fill: parent
      asynchronous: true
      fillMode: Image.PreserveAspectFit
      smooth: true
      mipmap: true
      sourceSize: current.sourceSize
    }

    Image {
      id: current
      anchors.fill: parent
      asynchronous: true
      fillMode: Image.PreserveAspectFit
      smooth: true
      mipmap: true
      sourceSize: Qt.size(window.iconSize * 2, window.iconSize * 2)
      onStatusChanged: appIcon.reveal()
    }

    NumberAnimation {
      id: fadeIn
      target: current
      property: "opacity"
      to: 1
      duration: Style.duration(250)
      easing.type: Easing.OutCubic
      onFinished: previous.source = ""
    }
  }

  // The pointer can cross the gap between the surface and the dock on any edge.
  Item {
    id: hoverBridge
    visible: hoverPopup.visible
    x: !window.vertical ? Math.max(body.x, hoverPopup.x)
      : window.position === "left" ? body.x + body.width : hoverPopup.x + hoverPopup.width
    y: window.vertical ? Math.max(body.y, hoverPopup.y)
      : window.position === "top" ? body.y + body.height : hoverPopup.y + hoverPopup.height
    width: Math.max(0, window.vertical
      ? (window.position === "left" ? hoverPopup.x : body.x) - x
      : Math.min(body.x + body.width, hoverPopup.x + hoverPopup.width) - x)
    height: Math.max(0, window.vertical
      ? Math.min(body.y + body.height, hoverPopup.y + hoverPopup.height) - y
      : (window.position === "top" ? hoverPopup.y : body.y) - y)

    HoverHandler {
      id: bridgeHover
      onHoveredChanged: window.previewHoverChanged(hovered)
    }
  }

  DockHoverWindows {
    id: hoverPopup
    visible: window.windowListOpen
    dock: window.dock
    app: window.hoverApp
    allowClose: window.settings.hoverCloseButton
    allowForce: window.settings.hoverForceButton
    x: window.popupX(window.hoverAnchor, hoverPopup)
    y: window.popupY(window.hoverAnchor, hoverPopup)
    width: Math.max(1, Math.min(implicitWidth, window.vertical
      ? window.popupRoom - window.pad - Style.space(12) : window.width - window.gap * 2))
    height: Math.max(1, Math.min(implicitHeight, window.vertical
      ? window.height - window.gap * 2 : window.popupRoom - window.pad - Style.space(12)))
    onHoveredChanged: window.previewHoverChanged(hovered)
    onActivateRequested: function(target) {
      window.dock.bringForward(target, window.workspaceId)
      window.dismissWindowList()
    }
    onCloseRequested: function(target) { window.dock.closeWindow(target) }
    onForceRequested: function(target) {
      window.dock.forceCloseWindow(target)
      window.dismissWindowList()
    }
  }

  DockSettings {
    id: settingsPanel
    visible: window.settingsMenu && window.workspaceId >= 1 && window.fullscreenMode < 2
    dock: window.dock
    x: window.popupX(window.menuSlot, settingsPanel)
    y: window.popupY(window.menuSlot, settingsPanel)
    width: Math.max(1, Math.min(Style.space(390), window.vertical ? window.popupRoom - window.pad - Style.space(12) : window.width - Style.space(12)))
    height: Math.max(1, Math.min(implicitHeight, window.vertical ? window.height - Style.space(12) : window.popupRoom - window.pad - Style.space(12)))
    onCloseRequested: window.closeMenu()
  }

  BorderSurface {
    id: menu

    readonly property var item: window.menuItem ? window.visibleAppsByKey[window.menuItem.key] : null
    readonly property bool canLaunch: !!window.dock && window.dock.canLaunch(item)
    readonly property bool canPin: !!window.dock && window.dock.canPin(item)
    readonly property bool running: !!item && item.windows.length > 0

    visible: window.contentShown && !!item
    width: Math.min(Style.space(300), Math.max(Style.space(168),
      menuFont.advanceWidth(newWindow.text) + Style.space(34),
      menuFont.advanceWidth(pinAction.text) + Style.space(34),
      menuFont.advanceWidth(quitAction.text) + Style.space(34)))
    height: menuColumn.implicitHeight + padding * 2
    x: window.popupX(window.menuSlot, menu)
    y: window.popupY(window.menuSlot, menu)
    radius: Style.cornerRadius
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.normalBorderWidth)
    padding: Style.spacing.sm

    FontMetrics {
      id: menuFont
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    Column {
      id: menuColumn
      x: menu.contentLeftInset
      y: menu.contentTopInset
      width: menu.width - menu.contentLeftInset - menu.contentRightInset

      Button {
        id: newWindow
        width: parent.width
        leftAlign: true
        foreground: window.ink
        visible: menu.canLaunch && menu.running
        text: Commons.I18n.t("dock.newWindow")
        onClicked: {
          window.dock.launch(menu.item)
          window.closeMenu()
        }
      }

      Button {
        id: pinAction
        width: parent.width
        leftAlign: true
        foreground: window.ink
        visible: menu.canPin
        text: menu.item && menu.item.pinned ? Commons.I18n.t("dock.removeFromDock") : strings.t("pinToDock")
        onClicked: {
          window.dock.pinItem(menu.item, !menu.item.pinned)
          window.closeMenu()
        }
      }

      Button {
        id: quitAction
        width: parent.width
        leftAlign: true
        foreground: window.ink
        visible: menu.running
        text: Commons.I18n.t("dock.quit")
        onClicked: {
          window.dock.quit(menu.item)
          window.closeMenu()
        }
      }
    }
  }
}
