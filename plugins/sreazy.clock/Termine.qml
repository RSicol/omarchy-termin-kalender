import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Events.js" as Events

// The event section of the calendar popup: today's schedule under the month
// grid, a dot on every day of the month that has something on, the selected
// day's schedule when a day is clicked, and a right-click away a form that
// writes a new event back to the calendar.
//
// khal itself is read and written through bin/kalender-events, which
// normalises the two awkward parts of khal's output (one JSON array per day,
// and START/END dated in the user's own format). This file only turns those
// documents into rows and the form into one `add` call.
Item {
  id: root

  // Injected by Panel.qml.
  // The panel this section reports to: it publishes which days carry events
  // and which day is selected, so the grid can read them without an id
  // reference to an item that is created after it.
  property var host: null
  property color foreground: Commons.Color.foreground
  property string fontFamily: Style.font.family
  // The popup is open: only then is it worth asking khal anything.
  property bool active: false
  property int viewYear: 0
  property int viewMonth: 0
  property string todayKey: ""
  property string helperPath: ""
  property string khalCommand: "khal"
  property string emptyText: "keine Termine"
  property string allDayText: "ganztägig"
  // Where a new event lands; empty means khal's own default calendar, which is
  // what `khal new` without -a uses.
  property string calendar: ""
  // Run after a save so the event reaches the server without waiting for the
  // next timer tick. Empty switches it off.
  property string syncCommand: "vdirsyncer sync"

  // The day whose schedule is listed. Follows today when today is on screen,
  // and the first of the month after stepping away from it, so the list never
  // points at a day the grid cannot show.
  property string selectedKey: ""

  // ---- The new-event form. It holds its own copy of the day, so clicking
  //      another day while writing does not silently retarget the event.
  property bool editing: false
  property string draftDay: ""
  property string draftStart: "09:00"
  property string draftEnd: "10:00"
  property string draftTitle: ""
  property string saveMessage: ""
  property bool saveFailed: false

  // One array of events per day of the visible month, straight from the helper.
  property var days: []
  property string monthError: ""
  // Today's own answer: the fallback for a month the helper could not read.
  property var todayEvents: []
  property string todayError: ""

  readonly property var locale: Qt.locale(Commons.I18n.formatLocale)
  readonly property var selectedEvents: eventsForSelectedDay()
  readonly property string emptyLabel: emptyLabelFor()

  // The event list is a read-out, so it never blocks: a day with nothing on
  // says so, and a khal that cannot answer says that instead. The two must not
  // be confused with each other.
  function emptyLabelFor() {
    if (root.selectedKey === root.todayKey && root.todayError !== "") return "khal: " + root.todayError
    if (root.monthError !== "") return "khal: " + root.monthError
    return root.emptyText
  }

  function eventsForSelectedDay() {
    var fromMonth = Events.eventsForDay(root.days, root.viewYear, root.viewMonth, root.selectedKey)
    if (fromMonth.length > 0) return fromMonth
    // A month the helper could not read leaves every day empty; today still
    // has its own, format-free answer.
    if (root.selectedKey === root.todayKey && Array.isArray(root.todayEvents)) return root.todayEvents
    return fromMonth
  }

  function followMonth() {
    if (!root.todayKey) return
    var prefix = Events.monthKey(root.viewYear, root.viewMonth) + "-"
    root.selectedKey = root.todayKey.indexOf(prefix) === 0
      ? root.todayKey
      : Events.dateKey(root.viewYear, root.viewMonth, 1)
  }

  function select(key) {
    var next = String(key || "")
    if (next !== "") root.selectedKey = next
  }

  // Right-clicking a day opens the form for that day. It starts on the
  // selected day, so the common case (an event today) is one right-click and
  // typing.
  function beginCreate(dayKey) {
    var key = String(dayKey || root.selectedKey || root.todayKey)
    if (key) root.select(key)
    root.draftDay = key
    root.draftTitle = ""
    root.draftStart = "09:00"
    root.draftEnd = "10:00"
    root.saveMessage = ""
    root.saveFailed = false
    root.editing = true
    if (root.host) root.host.editingEvent = true
    Qt.callLater(function() { if (titleField) titleField.forceActiveFocus() })
  }

  // The form's own day, named the way the hero names dates.
  function draftHeading() {
    var parts = String(root.draftDay || "").split("-")
    if (parts.length !== 3) return ""
    var date = new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]), 12)
    return date.toLocaleDateString(root.locale, Commons.I18n.t("clock.dayMonthFormat"))
  }

  // Escape leaves the form, Return saves it, Tab moves between the fields.
  // The panel forwards keys while `editingEvent` is set, so nothing here
  // collides with the calendar's own shortcuts.
  function formKey(event) {
    if (event.key === Qt.Key_Escape) {
      root.cancelCreate()
      event.accepted = true
    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      root.submitCreate()
      event.accepted = true
    }
  }

  // Right-clicking an existing entry starts from its time, so an event that
  // repeats can be written without typing the hours again.
  function beginCreateFrom(event) {
    root.beginCreate(root.selectedKey)
    if (!event) return
    if (!event.allDay && String(event.start) !== "") root.draftStart = String(event.start)
    if (!event.allDay && String(event.end) !== "") root.draftEnd = String(event.end)
    if (String(event.title) !== "") root.draftTitle = String(event.title)
  }

  function cancelCreate() {
    root.editing = false
    root.saveMessage = ""
    if (root.host) root.host.editingEvent = false
  }

  function submitCreate() {
    if (addQuery.running) return
    addQuery.running = true
  }

  // The helper answers one document: {"ok": true, ...} or {"ok": false,
  // "error": "..."}. A refused save keeps the form up with the reason beside
  // it, so nothing typed is lost.
  function applySave(raw) {
    var answer = Events.parseSave(raw)
    if (!answer.ok) {
      root.saveFailed = true
      root.saveMessage = answer.error || "nicht gespeichert"
      return
    }
    root.saveFailed = false
    root.saveMessage = "gespeichert: " + answer.title + " " + answer.start + "–" + answer.end
    root.editing = false
    if (root.host) root.host.editingEvent = false
    root.refresh()
    if (root.syncCommand !== "") Util.execDetached(root.syncCommand)
  }

  // Step the listed day inside the visible month. Past the edges this does
  // nothing: another month is the panel's move to make, and it moves the view
  // with it.
  function stepDay(delta) {
    var index = Events.dayIndex(root.selectedKey, root.viewYear, root.viewMonth)
    if (index < 0) return
    var next = index + Number(delta)
    if (next < 0 || next >= Events.monthLength(root.viewYear, root.viewMonth)) return
    root.selectedKey = Events.dateKey(root.viewYear, root.viewMonth, next + 1)
  }

  // Hand the grid what it needs. Plain properties, not bindings into this
  // item: the panel's content is built lazily, and the grid is created before
  // this section exists. The counts are computed here from the days that just
  // arrived rather than read back off a binding, which QML may not have
  // re-evaluated yet inside the change handler.
  function publish() {
    if (!root.host) return
    root.host.eventCounts = Events.countsForMonth(root.days, root.viewYear, root.viewMonth)
    root.host.selectedDayKey = root.selectedKey
  }

  function refresh() {
    if (root.helperPath === "") return
    if (!monthQuery.running) monthQuery.running = true
    if (!todayQuery.running) todayQuery.running = true
  }

  function dayHeading() {
    var index = Events.dayIndex(root.selectedKey, root.viewYear, root.viewMonth)
    if (index < 0) return ""
    // Noon, so a DST change at midnight cannot move the date a day either way.
    var date = new Date(root.viewYear, root.viewMonth, index + 1, 12)
    return date.toLocaleDateString(root.locale, Commons.I18n.t("clock.dayMonthFormat"))
  }

  implicitHeight: column.implicitHeight

  onActiveChanged: if (active) refresh()
  onDaysChanged: publish()
  onSelectedKeyChanged: publish()
  onViewYearChanged: {
    followMonth()
    publish()
    refresh()
  }
  onViewMonthChanged: {
    followMonth()
    publish()
    refresh()
  }
  onTodayKeyChanged: {
    followMonth()
    publish()
    refresh()
  }
  Component.onCompleted: {
    // Register with the panel first: it calls back into this section for the
    // day list, and it cannot reach into the popup's content scope itself.
    if (root.host) root.host.eventSection = root
    followMonth()
    publish()
    if (root.active) root.refresh()
  }

  // Today's events carry no date format to get wrong, so this is the answer
  // the popup can always trust.
  Process {
    id: todayQuery
    command: ["python3", root.helperPath, "day", root.khalCommand]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var answer = Events.parseDay(text)
        root.todayEvents = answer.events
        root.todayError = answer.error
      }
    }
  }

  // One khal run for the whole visible month: the dots under the day numbers
  // and every day's schedule come out of the same answer.
  Process {
    id: monthQuery
    command: ["python3", root.helperPath, "month", Events.monthKey(root.viewYear, root.viewMonth), root.khalCommand]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var answer = Events.parseMonth(text)
        root.days = answer.days
        root.monthError = answer.error
      }
    }
  }

  // Writing goes through the helper for the same reason reading does: the date
  // has to be said in the format this khal understands.
  Process {
    id: addQuery
    command: ["python3", root.helperPath, "add", root.draftDay, root.draftStart,
              root.draftEnd, root.draftTitle, root.khalCommand, root.calendar]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applySave(text)
    }
  }

  // khal is local and cheap, but a popup left open for hours on end should not
  // show yesterday's schedule.
  Timer {
    interval: 300000
    running: root.active
    repeat: true
    onTriggered: root.refresh()
  }

  Column {
    id: column
    width: root.width
    spacing: Style.space(6)

    // ---- Heading: what the section is, which day it is listing, and — on a
    //      right click — the way to add to it.
    Item {
      width: parent.width
      height: Math.max(heading.implicitHeight, dayLabel.implicitHeight) + Style.space(2)

      Text {
        id: heading
        textFormat: Text.PlainText
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        text: "TERMINE"
        color: Qt.darker(root.foreground, 1.6)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.letterSpacing: 1
        font.bold: true
      }

      Text {
        id: dayLabel
        textFormat: Text.PlainText
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        text: root.editing ? root.draftHeading() : root.dayHeading()
        color: Qt.darker(root.foreground, 1.3)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.letterSpacing: 1
      }

      MouseArea {
        id: headingMouse
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        hoverEnabled: true
        cursorShape: root.editing ? Qt.ArrowCursor : Qt.PointingHandCursor
        onClicked: if (!root.editing) root.beginCreate(root.selectedKey)

        PanelToolTip {
          visible: parent.containsMouse && !root.editing
          text: "Rechtsklick: Termin anlegen"
          fontFamily: root.fontFamily
        }
      }
    }

    Rectangle {
      width: parent.width
      height: Style.spacing.hairline
      color: root.foreground
      opacity: 0.1
    }

    // ---- The new-event form. Only one editor at a time, and it takes the
    //      keyboard until it is saved or abandoned.
    Column {
      id: form
      visible: root.editing
      width: parent.width
      spacing: Style.space(6)

      TextField {
        id: titleField
        width: parent.width
        placeholderText: "Titel"
        text: root.draftTitle
        foreground: root.foreground
        font.family: root.fontFamily
        onTextEdited: root.draftTitle = text
        onAccepted: root.submitCreate()
        Keys.onPressed: function(event) { root.formKey(event) }
      }

      Row {
        spacing: Style.space(6)

        TextField {
          id: startField
          width: Style.space(74)
          placeholderText: "von"
          text: root.draftStart
          foreground: root.foreground
          font.family: root.fontFamily
          inputMethodHints: Qt.ImhDigitsOnly
          onTextEdited: root.draftStart = text
          onAccepted: root.submitCreate()
          Keys.onPressed: function(event) { root.formKey(event) }
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: "bis"
          color: Qt.darker(root.foreground, 1.6)
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        TextField {
          id: endField
          width: Style.space(74)
          placeholderText: "bis"
          text: root.draftEnd
          foreground: root.foreground
          font.family: root.fontFamily
          inputMethodHints: Qt.ImhDigitsOnly
          onTextEdited: root.draftEnd = text
          onAccepted: root.submitCreate()
          Keys.onPressed: function(event) { root.formKey(event) }
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: root.draftHeading()
          color: Qt.darker(root.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideRight
          // A fixed width: binding it to the Row's own width would make the
          // Row's implicit size depend on itself.
          width: Style.space(150)
        }
      }

      Row {
        spacing: Style.space(14)

        Text {
          textFormat: Text.PlainText
          text: "Speichern"
          color: saveMouse.containsMouse ? Style.hoverStateColor(root.foreground, Commons.Color.accent) : root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          font.bold: true

          MouseArea {
            id: saveMouse
            anchors.fill: parent
            anchors.margins: -Style.space(4)
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.submitCreate()
          }
        }

        Text {
          textFormat: Text.PlainText
          text: "Abbrechen"
          color: Qt.darker(root.foreground, 1.5)
          font.family: root.fontFamily
          font.pixelSize: Style.font.body

          MouseArea {
            id: cancelMouse
            anchors.fill: parent
            anchors.margins: -Style.space(4)
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.cancelCreate()
          }
        }
      }

      Text {
        width: parent.width
        visible: root.saveMessage !== ""
        textFormat: Text.PlainText
        text: root.saveMessage
        color: root.saveFailed
          ? Style.selectedStateColor(root.foreground, Commons.Color.accent)
          : Qt.darker(root.foreground, 1.4)
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.WordWrap
      }
    }

    // ---- One row per event: the time in a fixed gutter, the title beside it,
    //      so titles line up down the block instead of following the time.
    Repeater {
      model: root.editing ? [] : root.selectedEvents

      Item {
        required property var modelData

        width: column.width
        height: Math.max(timeText.implicitHeight, titleText.implicitHeight) + Style.space(3)

        Text {
          id: timeText
          textFormat: Text.PlainText
          anchors.left: parent.left
          anchors.top: parent.top
          width: Style.space(82)
          text: Events.timeLabel(modelData, root.allDayText)
          color: Qt.darker(root.foreground, 1.5)
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }

        Text {
          id: titleText
          textFormat: Text.PlainText
          anchors.left: timeText.right
          anchors.right: parent.right
          anchors.top: parent.top
          text: modelData.title !== "" ? modelData.title : Events.summaryLine(modelData, root.allDayText)
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
        }

        // Right-clicking an entry offers the same form as the heading, filled
        // with that entry's time, so "same again tomorrow" is two clicks.
        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.RightButton
          onClicked: root.beginCreateFrom(modelData)
        }
      }
    }

    // ---- Nothing to list: a free day, or khal not answering. Dimmed so the
    //      grid above stays the loudest thing in the popup.
    Text {
      visible: !root.editing && root.selectedEvents.length === 0
      width: parent.width
      textFormat: Text.PlainText
      text: root.emptyLabel
      color: Qt.darker(root.foreground, 1.7)
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      wrapMode: Text.WordWrap
    }
  }
}
