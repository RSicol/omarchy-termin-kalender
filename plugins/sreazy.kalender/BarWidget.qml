import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Today's events from khal, in the bar: "14:00 Android-Test · 16:00 Mac-Test".
//
// The data is the local khal database that vdirsyncer keeps in sync
// (~/.calendars), read through bin/kalender-events (lib/kalender-events), so
// this widget never talks to a server and never writes anything. Left click
// opens khal's own day view, right click re-reads khal.
BarWidget {
  id: root
  moduleName: "sreazy.kalender"

  // ---- Settings. Every one of them falls back to a working default, so a
  //      shell.json entry that only carries an `id` still shows today.
  readonly property int refreshSeconds: Math.max(15, Number(setting("refreshSeconds", 60)) || 60)
  readonly property int maxEvents: Math.max(1, Number(setting("maxEvents", 3)) || 3)
  readonly property int maxTitleChars: Math.max(4, Number(setting("maxTitleChars", 22)) || 22)
  readonly property string separator: String(setting("separator", " · "))
  readonly property string emptyText: String(setting("emptyText", "keine Termine"))
  readonly property string allDayText: String(setting("allDayText", "ganztägig"))
  // A calendar that cannot be read must not look like a free day.
  readonly property string errorText: String(setting("errorText", "khal?"))
  readonly property string khalCommand: String(setting("khalCommand", "khal"))
  readonly property string dayViewCommand: String(setting("dayViewCommand", "omarchy-launch-or-focus-tui khal interactive"))
  readonly property string helperPath: String(Qt.resolvedUrl("bin/kalender-events")).replace(/^file:\/\//, "")

  // The helper's answer: { date, events: [{ start, end, title, allDay }], error }
  property var answer: ({ events: [], error: "" })
  readonly property var events: Array.isArray(answer.events) ? answer.events : []

  function options() {
    return {
      maxEvents: root.maxEvents,
      maxTitleChars: root.maxTitleChars,
      separator: root.separator,
      emptyText: root.emptyText,
      allDayText: root.allDayText,
      errorText: root.errorText
    }
  }

  readonly property string label: Model.barStatus(answer, options())
  readonly property string tooltipText: Model.tooltipStatus(answer, options())

  function applyRaw(raw) {
    answer = Model.parseDocument(raw)
  }

  function refresh() {
    if (query.running) return
    query.running = true
  }

  // The day view is khal's own TUI, launched in the terminal the rest of
  // Omarchy uses, so a click lands on the calendar the bar just showed.
  function openDayView() {
    if (!bar || !root.dayViewCommand) return
    bar.run(root.dayViewCommand)
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: query
    command: ["python3", root.helperPath, "day", root.khalCommand]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyRaw(text)
    }
  }

  // A calendar moves on its own: an event lands, an event passes. Reading the
  // local database costs one khal run (~0.4s) a minute, which is cheaper than
  // a bar that shows yesterday.
  Timer {
    interval: root.refreshSeconds * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  ShellIpc {
    target: "sreazy.kalender"

    function refresh(): void { root.broadcast("refresh") }
    // The bar label as the shell computes it, so a check can read what the
    // bar shows without a screenshot.
    function status(): string { return root.label }
    function open(): void { root.openDayView() }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.vertical ? Model.verticalLabel(root.events) : root.label
    // A day without events stays readable but recedes, so an empty calendar
    // does not compete with the date and the icons beside it.
    dimmed: root.events.length === 0
    tooltipText: root.tooltipText
    horizontalMargin: 8.75
    verticalPadding: 8.75

    onPressed: function(b) {
      if (b === Qt.LeftButton) root.openDayView()
      else root.refresh()
    }
  }
}