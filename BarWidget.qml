import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// What Changed: after an Omarchy update the bar icon carries a small dot.
// Clicking it opens a card with the new version, what the update changed (the
// migrations it ran), which of your configs it replaced or backed up, and the
// other Omarchy packages that moved with it. Opening the card clears the dot.
//
// Everything comes from collect.sh, which only reads Omarchy's own files and
// makes no network requests. The release-notes button merely opens the
// GitHub release page in the browser.
//
// Settings (shell.json, all optional):
//   showWhenSeen (true)  keep the icon on the bar after the update was seen
//   firstNotes (6)       changes listed before "Show more"
BarWidget {
  id: root
  moduleName: "io.github.youssofashraf.what-changed"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property string pluginId: "io.github.youssofashraf.what-changed"
  readonly property string statePath: Quickshell.env("HOME") + "/.local/state/omarchy/what-changed.json"
  readonly property string collector: Qt.resolvedUrl("collect.sh").toString().replace(/^file:\/\//, "")

  property var report: null
  property bool loading: false
  property bool refreshPending: false
  // null until the state file loads, or when it has never been written.
  property var seenKey: null
  property bool seenLoaded: false
  property bool popupOpen: false
  property bool notesExpanded: false

  readonly property bool hasUpdate: Model.updateKey(report) !== ""
  readonly property bool unseen: seenLoaded && Model.isUnseen(report, seenKey, Date.now())
  readonly property bool showWhenSeen: setting("showWhenSeen", true) !== false
  readonly property int firstNotes: Math.max(1, Number(setting("firstNotes", 6)) || 6)

  visible: unseen || showWhenSeen || popupOpen
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function close() { popupOpen = false; notesExpanded = false }

  function refresh() {
    if (collect.running) refreshPending = true
    else collect.running = true
  }

  function markSeen() {
    var key = Model.updateKey(report)
    if (!key || key === seenKey) return
    seenKey = key
    stateFile.setText(JSON.stringify({ seen: key }) + "\n")
  }

  function toggle() {
    popupOpen = !popupOpen
    if (popupOpen) { markSeen(); refresh() }
    else notesExpanded = false
  }

  function formatTime(epoch) {
    if (!epoch) return ""
    return new Date(epoch * 1000).toLocaleString(Qt.locale(Commons.I18n.formatLocale), "ddd d MMM, HH:mm")
  }

  // ---------- Data ----------

  Process {
    id: collect
    command: ["bash", root.collector]
    stdout: StdioCollector {
      id: out
      onStreamFinished: {
        var parsed = Model.parse(out.text)
        if (parsed) root.report = parsed
        root.loading = false
      }
    }
    onRunningChanged: if (running) root.loading = root.report === null
    onExited: {
      if (root.refreshPending) { root.refreshPending = false; Qt.callLater(root.refresh) }
    }
  }

  FileView {
    id: stateFile
    path: root.statePath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onLoaded: {
      var key = null
      try {
        var s = JSON.parse(text())
        if (s && typeof s.seen === "string") key = s.seen.slice(0, 80)
      } catch (e) {}
      root.seenKey = key
      root.seenLoaded = true
    }
    onLoadFailed: { root.seenKey = null; root.seenLoaded = true }
    onFileChanged: reload()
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

  // omarchy-shell io.github.youssofashraf.what-changed refresh   (re-read, e.g. from a post-update hook)
  // omarchy-shell io.github.youssofashraf.what-changed toggle     (open or close the card, for a keybinding)
  ShellIpc {
    target: root.pluginId
    function refresh(): void { root.broadcast("refresh") }
    function toggle(): void { root.toggle() }
  }

  // ---------- Bar ----------

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F0674}"
    slotSize: Style.bar.statusSlot
    tooltipText: root.unseen && root.report
      ? strings.t("tooltip.new").arg(root.report.to)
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

  // ---------- Card ----------

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    wrapMode: Text.Wrap
    width: parent ? parent.width : implicitWidth
  }

  component Dim: Label {
    color: Qt.darker(Commons.Color.popups.text, 1.45)
    font.pixelSize: Style.font.bodySmall
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(400))
    readonly property real gap: Style.space(10)
    contentHeight: popup.fittedContentHeight(head.implicitHeight + column.implicitHeight + actions.implicitHeight + gap * 2, Style.space(600))

    // Header (stays put while the body scrolls)
    Column {
      id: head
      width: parent.width
      spacing: Style.space(2)

      Label {
        text: root.report && root.report.to
          ? strings.t("title").arg(root.report.to)
          : strings.t("title").arg("")
        font.pixelSize: Style.font.heading
        font.bold: true
      }
      Dim {
        visible: text !== ""
        text: !root.report ? (root.loading ? strings.t("loading") : "")
          : !root.hasUpdate ? strings.t("empty")
          : root.report.from
            ? strings.t("subtitle").arg(root.report.from).arg(root.formatTime(root.report.updatedAt))
            : strings.t("subtitle.noFrom").arg(root.formatTime(root.report.updatedAt))
      }
    }

    Flickable {
      id: flick
      anchors.top: head.bottom
      anchors.topMargin: popup.gap
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: actions.top
      anchors.bottomMargin: popup.gap
      contentWidth: width
      contentHeight: column.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick
      interactive: contentHeight > height
      ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

      WheelScroll { flickable: flick }

      Column {
        id: column
        width: flick.width - (flick.contentHeight > flick.height ? Style.space(10) : 0)
        spacing: Style.space(10)

        // Migrations waiting to run
        Rectangle {
          visible: root.report !== null && root.report.pending > 0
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
          visible: root.hasUpdate
          width: parent.width
          spacing: Style.space(4)

          Item {
            width: parent.width
            height: notesHeader.implicitHeight
            PanelSectionHeader {
              id: notesHeader
              foreground: Commons.Color.popups.text
              text: strings.t("section.notes")
            }
            PanelSectionHeader {
              anchors.right: parent.right
              foreground: Commons.Color.popups.text
              font.bold: false
              text: root.report ? strings.tn("notes.count", root.report.notes.length).arg(Commons.I18n.formatNumber(root.report.notes.length)) : ""
            }
          }

          Dim {
            visible: root.report !== null && root.report.notes.length === 0
            text: strings.t("notes.none")
          }

          Repeater {
            model: !root.report ? []
              : root.notesExpanded ? root.report.notes
              : root.report.notes.slice(0, root.firstNotes)
            delegate: Row {
              required property var modelData
              width: parent.width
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

          Button {
            visible: root.report !== null && root.report.notes.length > root.firstNotes
            text: root.notesExpanded ? strings.t("notes.less")
              : root.report ? strings.tn("notes.more", root.report.notes.length - root.firstNotes)
                  .arg(Commons.I18n.formatNumber(root.report.notes.length - root.firstNotes)) : ""
            foreground: Commons.Color.accent
            fontSize: Style.font.bodySmall
            onClicked: root.notesExpanded = !root.notesExpanded
          }
        }

        PanelSeparator { visible: root.hasUpdate; width: parent.width }

        // Your configs
        Column {
          visible: root.hasUpdate
          width: parent.width
          spacing: Style.space(6)

          PanelSectionHeader {
            foreground: Commons.Color.popups.text
            text: strings.t("section.configs")
          }

          Dim {
            visible: root.report !== null && root.report.configs.length === 0
            text: strings.t("configs.none")
          }

          Repeater {
            model: root.report ? root.report.configs : []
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
                  text: Model.shortPath(cfgRow.modelData.path, root.report.configDir)
                  font.bold: true
                  elide: Text.ElideMiddle
                  wrapMode: Text.NoWrap
                }
                Dim {
                  text: strings.t(cfgRow.modelData.kind === "replaced" ? "configs.replaced" : "configs.backedUp")
                }
              }
              Row {
                id: buttons
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(4)
                Button {
                  visible: cfgRow.modelData.kind === "replaced"
                  bordered: true
                  fontSize: Style.font.bodySmall
                  text: strings.t("configs.compare")
                  tooltipText: strings.t("configs.compare.tip")
                  onClicked: { root.close(); Commons.Util.execArgv(Model.compareArgv(cfgRow.modelData)) }
                }
                Button {
                  bordered: true
                  fontSize: Style.font.bodySmall
                  text: strings.t("configs.folder")
                  tooltipText: strings.t("configs.folder.tip")
                  onClicked: { root.close(); Commons.Util.execArgv(["xdg-open", Model.dirOf(cfgRow.modelData.backup)]) }
                }
              }
            }
          }
        }

        PanelSeparator { visible: root.report !== null && root.report.packages.length > 0; width: parent.width }

        // Other Omarchy packages in the same update
        Column {
          visible: root.report !== null && root.report.packages.length > 0
          width: parent.width
          spacing: Style.space(3)

          PanelSectionHeader {
            foreground: Commons.Color.popups.text
            text: strings.t("section.packages")
          }
          Repeater {
            model: root.report ? root.report.packages : []
            delegate: Item {
              required property var modelData
              width: parent.width
              height: pkgName.implicitHeight
              Dim {
                id: pkgName
                width: parent.width * 0.6
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
                text: modelData.name
              }
              Dim {
                anchors.right: parent.right
                width: parent.width * 0.4
                horizontalAlignment: Text.AlignRight
                wrapMode: Text.NoWrap
                elide: Text.ElideLeft
                text: modelData.from === modelData.to ? modelData.to : modelData.from + " → " + modelData.to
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
        visible: root.report !== null && root.report.notesUrl !== ""
        bordered: true
        iconText: "\u{F03CC}"
        text: strings.t("action.notes")
        tooltipText: strings.t("action.notes.tip")
        onClicked: { root.close(); Commons.Util.execArgv(["xdg-open", root.report.notesUrl]) }
      }
      Button {
        visible: root.report !== null && root.report.updateLog !== ""
        bordered: true
        text: strings.t("action.log")
        onClicked: { root.close(); Commons.Util.execArgv(["xdg-open", root.report.updateLog]) }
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
