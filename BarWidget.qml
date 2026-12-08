import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// omaNews: the news of every Omarchy update, on the bar.
//
// After an update the newspaper icon carries a small dot. Clicking it opens a
// card with the new version, what the update changed (the migrations it ran),
// which of your configs it replaced or backed up, and the other Omarchy
// packages that moved with it. Opening the card clears the dot.
//
// History: every install and update pacman's log remembers is listed, and
// each one's news is saved to ~/.local/state/omarchy/omanews.json, so it is
// still there after the log rotates.
//
// Maximize: the card grows to fill the screen, with the history beside the
// news and the changes laid out in two columns. The choice is remembered.
//
// Everything comes from collect.sh, which only reads Omarchy's own files and
// makes no network requests. The release-notes button merely opens the GitHub
// release page in the browser.
//
// Settings (shell.json, all optional):
//   showWhenSeen (true)  keep the icon on the bar after the update was seen
//   firstNotes (6)       changes listed before "Show more" in the small card
BarWidget {
  id: root
  moduleName: "io.github.youssofashraf.omanews"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property string pluginId: "io.github.youssofashraf.omanews"
  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/omarchy"
  readonly property string statePath: stateDir + "/omanews.json"
  // Where the plugin kept its state when it was called What Changed.
  readonly property string legacyPath: stateDir + "/what-changed.json"
  readonly property string collector: Qt.resolvedUrl("collect.sh").toString().replace(/^file:\/\//, "")

  property var report: null
  property bool loading: false
  property bool refreshPending: false

  // Saved state. seenKey is null until loaded, or when never written.
  property var seenKey: null
  property var storedHistory: []
  property bool maximized: false
  property real zoom: 1.0
  // Which kind of change "What's new" lists: all, shell, ui, apps, hardware, system, security, other.
  property string filter: "all"
  property bool stateLoaded: false

  property bool popupOpen: false
  property bool notesExpanded: false
  property bool showHistory: false
  property string selectedKey: ""

  readonly property var history: Model.mergeHistory(report ? report.history : [], storedHistory)
  readonly property var latest: history.length > 0 ? history[0] : null
  readonly property var selected: {
    for (var i = 0; i < history.length; i++)
      if (Model.updateKey(history[i]) === selectedKey) return history[i]
    return latest
  }
  readonly property bool selectedIsLatest: selected !== null && selected === latest
  readonly property bool unseen: stateLoaded && Model.isUnseen(latest, seenKey, Date.now())
  readonly property bool showWhenSeen: setting("showWhenSeen", true) !== false
  readonly property int firstNotes: Math.max(1, Number(setting("firstNotes", 6)) || 6)
  // Search: each update keeps its own query for the session, so switching
  // between versions in the history doesn't lose what you typed for each.
  property var queries: ({})
  readonly property string currentKey: Model.updateKey(selected)
  readonly property string query: Model.queryFor(queries, currentKey)
  readonly property var searchedNotes: selected ? Model.searchNotes(selected.notes, query) : []
  readonly property var shownConfigs: selected ? Model.searchConfigs(selected.configs, query) : []
  readonly property var shownPackages: selected ? Model.searchPackages(selected.packages, query) : []

  readonly property var counts: Model.categoryCounts(searchedNotes)
  readonly property var shownNotes: Model.filterNotes(searchedNotes, filter)

  function setQuery(q) {
    var next = Model.withQuery(queries, currentKey, q)
    if (Model.queryFor(next, currentKey) === query) return
    queries = next
    notesExpanded = false
    flick.contentY = 0
  }

  // Put the selected update's own query in the box when the selection changes.
  onCurrentKeyChanged: if (searchField.text !== query) searchField.text = query
  readonly property var chipKeys: ["all"].concat(Model.CATEGORIES)

  function setFilter(key) {
    if (!Model.isCategory(key) || key === filter) return
    filter = key
    notesExpanded = false
    saveState()
  }

  readonly property string configDir: report ? report.configDir : Quickshell.env("HOME") + "/.config"

  visible: unseen || showWhenSeen || popupOpen
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function close() {
    popupOpen = false
    notesExpanded = false
    showHistory = false
    showingLog = false
    selectedKey = ""
  }

  // ---------- Update log ----------
  // The log sits in /tmp, where any user can put a file or a symlink, so it
  // is never handed to another program by path. read-log.py opens it without
  // following links, checks the opened file (a regular file of ours, writable
  // by no one else, one link), and returns cleaned text that the card shows as
  // plain text.
  readonly property string logReader: Qt.resolvedUrl("read-log.py").toString().replace(/^file:\/\//, "")
  property bool showingLog: false
  property var logResult: null

  function openLog() {
    showingLog = true
    showHistory = false
    logResult = null
    if (!logProc.running) logProc.running = true
  }

  function closeLog() { showingLog = false }

  Process {
    id: logProc
    // -I: isolated mode, so nothing in the environment or the working
    // directory can change what Python loads.
    command: ["python3", "-I", root.logReader]
    stdout: StdioCollector {
      id: logOut
      onStreamFinished: root.logResult = Model.parseLog(logOut.text)
    }
    onExited: function(code) { if (root.logResult === null) root.logResult = { ok: false, error: "unreadable" } }
  }

  function refresh() {
    if (collect.running) refreshPending = true
    else collect.running = true
  }

  function saveState() {
    if (!stateLoaded) return
    stateFile.setText(JSON.stringify({
      seen: seenKey,
      maximized: maximized,
      zoom: zoom,
      filter: filter,
      history: history
    }) + "\n")
  }

  function markSeen() {
    var key = Model.updateKey(latest)
    if (!key || key === seenKey) return
    seenKey = key
    saveState()
  }

  function toggle() {
    if (popupOpen) { close(); return }
    popupOpen = true
    markSeen()
    refresh()
  }

  function toggleMaximized() {
    maximized = !maximized
    showHistory = false
    saveState()
  }

  // Zoom changes apply at once; saving waits until the zooming stops, so a
  // run of wheel steps writes the state file once.
  function setZoom(z) {
    var next = Model.clampZoom(z)
    if (next === zoom) return
    zoom = next
    zoomSave.restart()
  }
  function zoomIn() { setZoom(Model.stepZoom(zoom, 1)) }
  function zoomOut() { setZoom(Model.stepZoom(zoom, -1)) }
  function zoomReset() { setZoom(1) }

  Timer {
    id: zoomSave
    interval: 600
    onTriggered: root.saveState()
  }

  function select(entry) {
    selectedKey = Model.updateKey(entry)
    notesExpanded = false
    showHistory = false
    flick.contentY = 0
  }

  function formatTime(epoch) {
    if (!epoch) return ""
    return new Date(epoch * 1000).toLocaleString(Qt.locale(Commons.I18n.formatLocale), "ddd d MMM yyyy, HH:mm")
  }

  function subtitleFor(e) {
    if (!e) return ""
    if (e.kind === "installed") return strings.t("subtitle.installed").arg(formatTime(e.updatedAt))
    if (e.from && e.kind === "downgraded") return strings.t("subtitle.downgraded").arg(e.from).arg(formatTime(e.updatedAt))
    if (e.from && e.from !== e.to) return strings.t("subtitle").arg(e.from).arg(formatTime(e.updatedAt))
    if (e.commit) return strings.t("subtitle.pulled").arg(e.commit).arg(formatTime(e.updatedAt))
    return strings.t("subtitle.reinstalled").arg(formatTime(e.updatedAt))
  }

  function countsFor(e) {
    var parts = [strings.tn("notes.count", e.notes.length).arg(Commons.I18n.formatNumber(e.notes.length))]
    if (e.configs.length > 0)
      parts.push(strings.tn("configs.count", e.configs.length).arg(Commons.I18n.formatNumber(e.configs.length)))
    return parts.join(" · ")
  }

  // ---------- Data ----------

  Process {
    id: collect
    command: ["bash", root.collector]
    stdout: StdioCollector {
      id: out
      onStreamFinished: {
        var parsed = Model.parse(out.text)
        if (parsed) {
          var before = root.history
          root.report = parsed
          if (!Model.sameHistory(before, root.history)) root.saveState()
        }
        root.loading = false
      }
    }
    onRunningChanged: if (running) root.loading = root.report === null
    onExited: {
      if (root.refreshPending) { root.refreshPending = false; Qt.callLater(root.refresh) }
    }
  }

  function adoptState(s) {
    if (!s || typeof s !== "object") return
    if (typeof s.seen === "string") seenKey = s.seen.slice(0, 80)
    if (typeof s.maximized === "boolean") maximized = s.maximized
    if (s.zoom !== undefined) zoom = Model.clampZoom(s.zoom)
    if (typeof s.filter === "string" && Model.isCategory(s.filter)) filter = s.filter
    storedHistory = Model.parseStored(s.history)
  }

  // The seen version saved while the plugin was called What Changed, taken
  // over once when omaNews has no state of its own yet.
  property var legacySeen: null
  property bool stateMissing: false

  function migrateLegacy() {
    if (!stateLoaded || !stateMissing || legacySeen === null) return
    stateMissing = false
    if (seenKey === null) seenKey = legacySeen
    saveState()
  }

  FileView {
    id: stateFile
    path: root.statePath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onLoaded: {
      try { root.adoptState(JSON.parse(text())) } catch (e) {}
      root.stateMissing = false
      root.stateLoaded = true
    }
    onLoadFailed: {
      root.stateMissing = true
      root.stateLoaded = true
      root.migrateLegacy()
    }
    onFileChanged: reload()
  }

  FileView {
    path: root.legacyPath
    printErrors: false
    onLoaded: {
      try {
        var s = JSON.parse(text())
        if (s && typeof s.seen === "string") root.legacySeen = s.seen.slice(0, 80)
      } catch (e) {}
      root.migrateLegacy()
    }
  }

  Process {
    running: true
    command: ["mkdir", "-p", root.stateDir]
  }

  // Check at start, then every half hour. An update restarts the shell when it
  // has migrations to run, which also brings a fresh check.
  Timer {
    interval: 1800000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  // omarchy-shell io.github.youssofashraf.omanews toggle    open or close the card (for a keybinding)
  // omarchy-shell io.github.youssofashraf.omanews refresh   check again (e.g. from a post-update hook)
  // omarchy-shell io.github.youssofashraf.omanews maximize  switch between the small card and full screen
  // omarchy-shell io.github.youssofashraf.omanews zoomIn | zoomOut | zoomReset
  // omarchy-shell io.github.youssofashraf.omanews filter shell   (all, shell, ui, apps, hardware, system, security, other)
  // omarchy-shell io.github.youssofashraf.omanews search "dock"  (searches the update on screen)
  // omarchy-shell io.github.youssofashraf.omanews showLog        (the last update's log, checked first)
  ShellIpc {
    target: root.pluginId
    function refresh(): void { root.broadcast("refresh") }
    function toggle(): void { root.toggle() }
    function maximize(): void { root.toggleMaximized() }
    function zoomIn(): void { root.zoomIn() }
    function zoomOut(): void { root.zoomOut() }
    function zoomReset(): void { root.zoomReset() }
    function filter(category: string): void { root.setFilter(String(category)) }
    function showLog(): void { if (!root.popupOpen) root.toggle(); root.openLog() }
    function search(text: string): void { searchField.text = String(text).slice(0, Model.MAX_QUERY) }
  }

  // ---------- Bar ----------

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F1004}"
    slotSize: Style.bar.statusSlot
    tooltipText: root.unseen && root.latest
      ? strings.t("tooltip.new").arg(root.latest.to)
      : strings.t("tooltip")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.refresh()
      else root.toggle()
    }
  }

  // The badge: a small accent dot on the icon's top corner.
  Rectangle {
    id: badge
    readonly property real size: Math.max(5, Math.round(Style.space(6)))
    width: size
    height: size
    radius: size / 2
    color: Commons.Color.accent
    border.width: Math.max(1, Math.round(Style.space(1)))
    border.color: Commons.Color.bar.background
    anchors.top: parent.top
    anchors.right: parent.right
    anchors.topMargin: Math.round((parent.height - Style.bar.iconSize) / 2) - Math.round(size / 3)
    anchors.rightMargin: Math.round((parent.width - Style.bar.iconSize) / 2) - Math.round(size / 3)
    opacity: root.unseen ? 1 : 0
    scale: root.unseen ? 1 : 0.95
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }
  }

  // ---------- Pieces ----------

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Model.zoomed(Style.font.body, root.zoom)
    wrapMode: Text.Wrap
    width: parent ? parent.width : implicitWidth
  }

  component Dim: Label {
    color: Qt.darker(Commons.Color.popups.text, 1.45)
    font.pixelSize: Model.zoomed(Style.font.bodySmall, root.zoom)
  }

  component Header: PanelSectionHeader {
    foreground: Commons.Color.popups.text
    fontSize: Model.zoomed(Style.font.caption, root.zoom)
  }

  // Ctrl + wheel zooms. Steps add up per notch (120), so a touchpad's tiny
  // deltas zoom smoothly instead of in jumps. One sits on the card and one in
  // each scrolling area, where it gets the wheel before the Flickable does.
  component ZoomWheel: WheelHandler {
    property real pending: 0
    target: null
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    acceptedModifiers: Qt.ControlModifier
    onWheel: function(event) {
      pending += event.angleDelta.y !== 0 ? event.angleDelta.y : event.pixelDelta.y * 4
      var steps = pending > 0 ? Math.floor(pending / 120) : Math.ceil(pending / 120)
      if (steps !== 0) {
        pending -= steps * 120
        root.setZoom(Model.stepZoom(root.zoom, steps))
      }
      event.accepted = true
    }
  }

  // One install or update in the history list.
  component HistoryRow: Rectangle {
    id: row
    required property var modelData
    required property int index
    readonly property bool current: root.selected === modelData
    width: parent ? parent.width : 0
    height: rowText.implicitHeight + Style.space(12)
    radius: Style.space(4)
    color: current ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.16)
      : rowMouse.containsMouse ? Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.06)
      : "transparent"
    Behavior on color { ColorAnimation { duration: Style.duration(120) } }

    Column {
      id: rowText
      x: Style.space(8)
      width: parent.width - Style.space(16)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(1)

      Item {
        width: parent.width
        height: rowTitle.implicitHeight
        Label {
          id: rowTitle
          width: parent.width - (latestTag.visible ? latestTag.implicitWidth + Style.space(6) : 0)
          wrapMode: Text.NoWrap
          elide: Text.ElideRight
          font.bold: true
          color: row.current ? Commons.Color.accent : Commons.Color.popups.text
          text: row.modelData.kind === "installed"
            ? strings.t("history.installed").arg(row.modelData.to)
            : row.modelData.from && row.modelData.from !== row.modelData.to
              ? row.modelData.from + " → " + row.modelData.to
              : row.modelData.to
        }
        Dim {
          id: latestTag
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          width: implicitWidth
          wrapMode: Text.NoWrap
          visible: row.index === 0
          color: Commons.Color.accent
          text: strings.t("history.latest")
        }
      }
      Dim {
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
        text: root.formatTime(row.modelData.updatedAt)
      }
      Dim {
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
        text: root.countsFor(row.modelData)
      }
    }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.select(row.modelData)
    }
  }

  // ---------- Card ----------

  // A KeyboardPanel rather than a PopupCard: it takes keyboard focus as it
  // opens, so you can type into the search box straight away.
  KeyboardPanel {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    focusTarget: searchField

    readonly property real gap: Style.space(10)
    // The sidebar grows with the text, but never past a third of the card.
    readonly property real sidebarWidth: Math.min(Style.space(250) * root.zoom, width / 3)
    readonly property real naturalBody: root.showingLog ? Style.space(520)
      : root.showHistory && !root.maximized ? historyColumn.implicitHeight : column.implicitHeight

    contentWidth: root.maximized
      ? popup.fittedContentWidth(100000)
      : popup.fittedContentWidth(Style.space(400) * Math.min(root.zoom, 1.6))
    // Maximized takes all the height the screen has; the small card fits its content.
    contentHeight: root.maximized
      ? popup.fittedContentHeight(100000)
      : popup.fittedContentHeight(head.implicitHeight + (searchField.visible ? searchField.height + gap : 0) + naturalBody + actions.implicitHeight + gap * 2, Style.space(600))

    Behavior on contentWidth { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }
    Behavior on contentHeight { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

    Item {
      anchors.fill: parent
      ZoomWheel {}
    }

    // Header (stays put while the body scrolls)
    Item {
      id: head
      width: parent.width
      implicitHeight: Math.max(titles.implicitHeight, tools.implicitHeight)
      height: implicitHeight

      Column {
        id: titles
        width: parent.width - tools.width - Style.space(8)
        spacing: Style.space(2)

        Dim {
          text: root.selectedIsLatest || !root.selected ? "omaNews" : strings.t("history.viewing")
          font.bold: true
          color: Commons.Color.accent
          font.pixelSize: Model.zoomed(Style.font.caption, root.zoom)
        }
        Label {
          text: root.selected ? strings.t("title").arg(root.selected.to) : "Omarchy"
          font.pixelSize: Model.zoomed(root.maximized ? Style.font.display : Style.font.heading, root.zoom)
          font.bold: true
        }
        Dim {
          visible: text !== ""
          text: !root.selected
            ? (root.loading ? strings.t("loading") : root.report ? strings.t("empty") : "")
            : root.subtitleFor(root.selected)
        }
      }

      Row {
        id: tools
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(4)

        PanelActionButton {
          visible: root.showingLog || (!root.selectedIsLatest && root.selected !== null)
          iconText: "\u{F0141}"
          foreground: Commons.Color.popups.text
          tooltipText: strings.t(root.showingLog ? "log.back" : "history.backToLatest")
          onClicked: root.showingLog ? root.closeLog() : root.select(root.latest)
        }
        PanelActionButton {
          iconText: "\u{F06EC}"
          foreground: Commons.Color.popups.text
          opacity: root.zoom > Model.ZOOM_MIN ? 1 : 0.35
          tooltipText: strings.t("zoom.out")
          onClicked: root.zoomOut()
        }
        Text {
          id: zoomLabel
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          color: Qt.darker(Commons.Color.popups.text, root.zoom === 1 ? 1.45 : 1)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          text: strings.t("zoom.percent").arg(Commons.I18n.formatNumber(Math.round(root.zoom * 100)))
          MouseArea {
            anchors.fill: parent
            anchors.margins: -Style.space(4)
            cursorShape: Qt.PointingHandCursor
            onClicked: root.zoomReset()
          }
        }
        PanelActionButton {
          iconText: "\u{F06ED}"
          foreground: Commons.Color.popups.text
          opacity: root.zoom < Model.ZOOM_MAX ? 1 : 0.35
          tooltipText: strings.t("zoom.in")
          onClicked: root.zoomIn()
        }
        PanelActionButton {
          visible: !root.maximized && root.history.length > 0
          iconText: "\u{F02DA}"
          foreground: root.showHistory ? Commons.Color.accent : Commons.Color.popups.text
          tooltipText: strings.t(root.showHistory ? "history.hide" : "history.show")
          onClicked: { root.showHistory = !root.showHistory; historyFlick.contentY = 0 }
        }
        PanelActionButton {
          iconText: root.maximized ? "\u{F0294}" : "\u{F0293}"
          foreground: Commons.Color.popups.text
          tooltipText: strings.t(root.maximized ? "action.restore" : "action.maximize")
          onClicked: root.toggleMaximized()
        }
      }
    }

    // History: a sidebar when maximized, the whole body in the small card.
    Flickable {
      id: historyFlick
      visible: root.maximized || root.showHistory
      anchors.top: head.bottom
      anchors.topMargin: popup.gap
      anchors.left: parent.left
      anchors.bottom: actions.top
      anchors.bottomMargin: popup.gap
      width: root.maximized ? popup.sidebarWidth : parent.width
      contentWidth: width
      contentHeight: historyColumn.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick
      interactive: contentHeight > height
      ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

      WheelScroll { flickable: historyFlick; acceptedModifiers: Qt.NoModifier }
      ZoomWheel {}

      Column {
        id: historyColumn
        width: historyFlick.width - (historyFlick.contentHeight > historyFlick.height ? Style.space(10) : 0)
        spacing: Style.space(2)

        Header {
          text: strings.t("history.title")
          bottomPadding: Style.space(4)
        }
        Repeater {
          model: root.history
          delegate: HistoryRow {}
        }
        Dim {
          visible: root.history.length === 0
          text: root.loading ? strings.t("loading") : strings.t("empty")
        }
      }
    }

    Rectangle {
      visible: root.maximized
      anchors.top: historyFlick.top
      anchors.bottom: historyFlick.bottom
      x: popup.sidebarWidth + Style.space(12)
      width: 1
      color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.12)
    }

    // Search the update on screen: its changes, configs and packages.
    TextField {
      id: searchField
      visible: root.selected !== null && !root.showingLog && (root.maximized || !root.showHistory)
      anchors.top: head.bottom
      anchors.topMargin: popup.gap
      anchors.right: parent.right
      width: root.maximized ? parent.width - popup.sidebarWidth - Style.space(25) : parent.width
      height: visible ? implicitHeight : 0
      foreground: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Model.zoomed(Style.font.body, root.zoom)
      maximumLength: Model.MAX_QUERY
      placeholderText: root.selected ? strings.t("search.placeholder").arg(root.selected.to) : ""
      onTextChanged: root.setQuery(text)
      // Esc clears the search first, then closes the card.
      Keys.onEscapePressed: function(event) {
        if (root.showingLog) root.closeLog()
        else if (text !== "") text = ""
        else root.close()
        event.accepted = true
      }
      Keys.onPressed: function(event) {
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F) { selectAll(); event.accepted = true }
        else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Plus || event.key === Qt.Key_Equal)) { root.zoomIn(); event.accepted = true }
        else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Minus) { root.zoomOut(); event.accepted = true }
        else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_0) { root.zoomReset(); event.accepted = true }
      }
    }

    // The update log, as checked plain text (see openLog).
    Flickable {
      id: logFlick
      visible: root.showingLog
      anchors.top: head.bottom
      anchors.topMargin: popup.gap
      anchors.right: parent.right
      anchors.bottom: actions.top
      anchors.bottomMargin: popup.gap
      width: root.maximized ? parent.width - popup.sidebarWidth - Style.space(25) : parent.width
      contentWidth: width
      contentHeight: logColumn.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick
      interactive: contentHeight > height
      ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
      // Open at the end, where the update finished.
      onContentHeightChanged: if (root.showingLog && contentHeight > height) contentY = contentHeight - height

      WheelScroll { flickable: logFlick; acceptedModifiers: Qt.NoModifier }
      ZoomWheel {}

      Column {
        id: logColumn
        width: logFlick.width - (logFlick.contentHeight > logFlick.height ? Style.space(10) : 0)
        spacing: Style.space(6)

        Header { text: strings.t("log.title") }
        Dim {
          text: root.logResult === null ? strings.t("loading")
            : root.logResult.ok ? (root.logResult.truncated ? strings.t("log.truncated") : "")
            : strings.t("log.error." + root.logResult.error)
          visible: text !== ""
          color: root.logResult !== null && !root.logResult.ok ? Commons.Color.warning : Qt.darker(Commons.Color.popups.text, 1.45)
        }
        // TextEdit for selection and copying; PlainText, read-only, so the log
        // can never be read as markup.
        TextEdit {
          visible: root.logResult !== null && root.logResult.ok
          width: parent.width
          readOnly: true
          selectByMouse: true
          textFormat: TextEdit.PlainText
          wrapMode: TextEdit.WrapAnywhere
          color: Commons.Color.popups.text
          selectionColor: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.35)
          font.family: Style.font.family
          font.pixelSize: Model.zoomed(Style.font.bodySmall, root.zoom)
          text: root.logResult !== null && root.logResult.ok ? root.logResult.text : ""
        }
      }
    }

    // The news of the selected version.
    Flickable {
      id: flick
      visible: !root.showingLog && (root.maximized || !root.showHistory)
      anchors.top: searchField.visible ? searchField.bottom : head.bottom
      anchors.topMargin: popup.gap
      anchors.right: parent.right
      anchors.bottom: actions.top
      anchors.bottomMargin: popup.gap
      width: root.maximized ? parent.width - popup.sidebarWidth - Style.space(25) : parent.width
      contentWidth: width
      contentHeight: column.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick
      interactive: contentHeight > height
      ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

      WheelScroll { flickable: flick; acceptedModifiers: Qt.NoModifier }
      ZoomWheel {}

      Column {
        id: column
        width: flick.width - (flick.contentHeight > flick.height ? Style.space(10) : 0)
        spacing: Style.space(10)

        // Migrations waiting to run
        Rectangle {
          visible: root.selectedIsLatest && root.report !== null && root.report.pending > 0
          width: parent.width
          height: visible ? pendingRow.implicitHeight + Style.space(12) : 0
          radius: Style.space(4)
          color: Qt.rgba(Commons.Color.warning.r, Commons.Color.warning.g, Commons.Color.warning.b, 0.14)
          Row {
            id: pendingRow
            anchors.verticalCenter: parent.verticalCenter
            x: Style.space(8)
            width: parent.width - Style.space(16)
            spacing: Style.space(8)
            Label {
              width: parent.width - runBtn.width - parent.spacing
              anchors.verticalCenter: parent.verticalCenter
              color: Commons.Color.warning
              text: root.report ? strings.tn("pending", root.report.pending).arg(Commons.I18n.formatNumber(root.report.pending)) : ""
            }
            Button {
              id: runBtn
              anchors.verticalCenter: parent.verticalCenter
              bordered: true
              text: strings.t("pending.run")
              onClicked: { root.close(); Commons.Util.execArgv(["omarchy-launch-floating-terminal-with-presentation", "omarchy-migrate"]) }
            }
          }
        }

        // What's new
        Column {
          visible: root.selected !== null
          width: parent.width
          spacing: Style.space(4)

          Item {
            width: parent.width
            height: notesHeader.implicitHeight
            Header { id: notesHeader; text: strings.t("section.notes") }
            Header {
              anchors.right: parent.right
              font.bold: false
              text: !root.selected ? ""
                : root.filter === "all" && root.query === ""
                  ? strings.tn("notes.count", root.selected.notes.length).arg(Commons.I18n.formatNumber(root.selected.notes.length))
                  : strings.t("notes.filtered").arg(Commons.I18n.formatNumber(root.shownNotes.length)).arg(Commons.I18n.formatNumber(root.selected.notes.length))
            }
          }

          // Filters: one chip per kind of change this version has.
          Flow {
            visible: root.selected !== null && root.searchedNotes.length > 0
            width: parent.width
            spacing: Style.space(4)
            bottomPadding: Style.space(4)

            Repeater {
              model: root.chipKeys
              delegate: Button {
                required property string modelData
                visible: modelData === "all" || modelData === root.filter || (root.counts[modelData] || 0) > 0
                bordered: true
                selected: root.filter === modelData
                horizontalPadding: Style.space(8)
                verticalPadding: Style.space(3)
                fontSize: Model.zoomed(Style.font.caption, root.zoom)
                text: strings.t("cat." + modelData) + "  " + Commons.I18n.formatNumber(root.counts[modelData] || 0)
                tooltipText: strings.t("cat." + modelData + ".tip")
                onClicked: root.setFilter(modelData)
              }
            }
          }

          Dim {
            visible: root.selected !== null && root.shownNotes.length === 0
            text: !root.selected ? ""
              : root.query !== "" && root.searchedNotes.length === 0 ? strings.t("search.none").arg(root.query)
              : root.selected.notes.length > 0 ? strings.t("notes.noneInFilter").arg(strings.t("cat." + root.filter))
              : root.selected.kind === "installed" ? strings.t("notes.install") : strings.t("notes.none")
          }

          // Two columns when there is room for them.
          Grid {
            id: notesFlow
            // One column per ~420px: 1 in the small card, 2-4 on large screens.
            columns: Math.max(1, Math.min(4, Math.floor((width + columnSpacing) / (Style.space(420) * root.zoom))))
            readonly property real itemWidth: (width - columnSpacing * (columns - 1)) / columns
            width: parent.width
            columnSpacing: Style.space(24)
            rowSpacing: Style.space(4)

            Repeater {
              model: root.maximized || root.notesExpanded ? root.shownNotes
                : root.shownNotes.slice(0, root.firstNotes)
              delegate: Row {
                required property var modelData
                width: notesFlow.itemWidth
                spacing: Style.space(6)
                Label {
                  id: bullet
                  width: implicitWidth
                  color: Commons.Color.accent
                  text: "•"
                }
                Label {
                  width: parent.width - bullet.width - parent.spacing
                  text: modelData.text
                }
              }
            }
          }

          Button {
            visible: !root.maximized && root.shownNotes.length > root.firstNotes
            text: root.notesExpanded ? strings.t("notes.less")
              : strings.tn("notes.more", root.shownNotes.length - root.firstNotes)
                  .arg(Commons.I18n.formatNumber(root.shownNotes.length - root.firstNotes))
            foreground: Commons.Color.accent
            fontSize: Model.zoomed(Style.font.bodySmall, root.zoom)
            onClicked: root.notesExpanded = !root.notesExpanded
          }
        }

        PanelSeparator { visible: configsSection.visible; width: parent.width }

        // Your configs (hidden while a search finds none of them)
        Column {
          id: configsSection
          visible: root.selected !== null && (root.query === "" || root.shownConfigs.length > 0)
          width: parent.width
          spacing: Style.space(6)

          Header { text: strings.t("section.configs") }

          Dim {
            visible: root.selected !== null && root.selected.configs.length === 0
            text: strings.t("configs.none")
          }

          Repeater {
            model: root.shownConfigs
            delegate: Row {
              id: cfgRow
              required property var modelData
              width: parent.width
              spacing: Style.space(8)

              Column {
                width: parent.width - buttons.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(1)
                Label {
                  text: Model.shortPath(cfgRow.modelData.path, root.configDir)
                  font.bold: true
                  elide: Text.ElideMiddle
                  wrapMode: Text.NoWrap
                }
                Dim {
                  text: strings.t(cfgRow.modelData.kind === "replaced" ? "configs.replaced" : "configs.backedUp")
                    + " · " + root.formatTime(cfgRow.modelData.time)
                }
              }
              Row {
                id: buttons
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(4)
                Button {
                  visible: cfgRow.modelData.kind === "replaced"
                  bordered: true
                  fontSize: Model.zoomed(Style.font.bodySmall, root.zoom)
                  text: strings.t("configs.compare")
                  tooltipText: strings.t("configs.compare.tip")
                  onClicked: { root.close(); Commons.Util.execArgv(Model.compareArgv(cfgRow.modelData)) }
                }
                Button {
                  bordered: true
                  fontSize: Model.zoomed(Style.font.bodySmall, root.zoom)
                  text: strings.t("configs.folder")
                  tooltipText: strings.t("configs.folder.tip")
                  onClicked: { root.close(); Commons.Util.execArgv(["xdg-open", Model.dirOf(cfgRow.modelData.backup)]) }
                }
              }
            }
          }
        }

        PanelSeparator { visible: root.shownPackages.length > 0; width: parent.width }

        // Other Omarchy packages in the same run
        Column {
          visible: root.shownPackages.length > 0
          width: parent.width
          spacing: Style.space(3)

          Header { text: strings.t("section.packages") }

          Grid {
            id: pkgFlow
            // One column per ~420px: 1 in the small card, 2-4 on large screens.
            columns: Math.max(1, Math.min(4, Math.floor((width + columnSpacing) / (Style.space(420) * root.zoom))))
            readonly property real itemWidth: (width - columnSpacing * (columns - 1)) / columns
            width: parent.width
            columnSpacing: Style.space(24)
            rowSpacing: 0

            Repeater {
              model: root.shownPackages
              delegate: Item {
                required property var modelData
                width: pkgFlow.itemWidth
                height: pkgName.implicitHeight + Style.space(3)
                Dim {
                  id: pkgName
                  width: parent.width * 0.58
                  wrapMode: Text.NoWrap
                  elide: Text.ElideRight
                  text: modelData.name
                }
                Dim {
                  anchors.right: parent.right
                  width: parent.width * 0.42
                  horizontalAlignment: Text.AlignRight
                  wrapMode: Text.NoWrap
                  elide: Text.ElideLeft
                  text: !modelData.from ? strings.t("packages.new").arg(modelData.to)
                    : modelData.from === modelData.to ? modelData.to
                    : modelData.from + " → " + modelData.to
                }
              }
            }
          }
        }
      }
    }

    // Actions (always in reach)
    Flow {
      id: actions
      anchors.bottom: parent.bottom
      width: parent.width
      spacing: Style.space(6)

      Button {
        visible: root.selected !== null && root.selected.notesUrl !== ""
        bordered: true
        iconText: "\u{F03CC}"
        text: strings.t("action.notes")
        tooltipText: strings.t("action.notes.tip")
        onClicked: { var url = root.selected.notesUrl; root.close(); Commons.Util.execArgv(["xdg-open", url]) }
      }
      Button {
        visible: root.selectedIsLatest && root.report !== null && root.report.hasUpdateLog
        bordered: true
        selected: root.showingLog
        text: strings.t("action.log")
        tooltipText: strings.t("action.log.tip")
        onClicked: root.showingLog ? root.closeLog() : root.openLog()
      }
      Button {
        bordered: true
        iconSpinning: collect.running
        iconText: "\u{F06B0}"
        text: strings.t("action.refresh")
        onClicked: root.refresh()
      }
    }
  }
}
