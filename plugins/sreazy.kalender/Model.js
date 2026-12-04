// Pure parsing and label building for the kalender bar widget.
//
// The data arrives from bin/kalender-events (see lib/kalender-events), which
// reads khal and hands back one document:
//
//   { "date": "2026-12-04", "events": [EVENT, ...] }
//   { "date": "2026-12-04", "events": [], "error": "khal not found" }
//
// A bare khal array is accepted too, so the widget still works pointed at a
// plain `khal list` command. Nothing here touches Qt, the network, or the
// clock: tests/model.test.js exercises every function under node.

var ELLIPSIS = "…"

// khal writes the all-day flag as the Python string "True"/"False", but a
// hand-written fixture or a newer khal may use real booleans.
var TRUTHY = ["true", "yes", "1"]

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value)
}

function asText(value) {
  return value === undefined || value === null ? "" : String(value)
}

function isTruthyFlag(value) {
  if (value === true) return true
  return TRUTHY.indexOf(asText(value).trim().toLowerCase()) !== -1
}

// Minutes since midnight for the bar's own clock, the same unit the helper puts
// on every event as startMinutes/endMinutes.
function minutesOf(date) {
  var when = date || new Date()
  return when.getHours() * 60 + when.getMinutes()
}

// Only what is still ahead: an event counts until its end time has passed, so
// one that is running right now stays in the bar. Events without an end time
// (all-day ones) never expire on their own.
function isUpcoming(event, nowMinutes) {
  var ends = event ? event.endMinutes : null
  // null/undefined mean "khal gave no end time" — an all-day event, or an
  // answer from a plain `khal list` without the helper's minutes. Those never
  // expire on their own, because nothing here knows when they end.
  if (ends === null || ends === undefined || ends === "") return true
  var minutes = Number(ends)
  if (!isFinite(minutes)) return true
  return minutes > nowMinutes
}

function upcomingEvents(events, nowMinutes) {
  var list = Array.isArray(events) ? events : []
  var now = isFinite(Number(nowMinutes)) ? Number(nowMinutes) : minutesOf()
  return list.filter(function(event) { return isUpcoming(event, now) })
}

// One event record -> { start, end, title, allDay }. The helper's field names
// and khal's own ("start-time", "all-day") are both understood, so the raw
// khal shape stays readable.
function normalizeEvent(item) {
  if (!isPlainObject(item)) return null
  var title = asText(item.title).trim()
  var start = asText(item.start !== undefined ? item.start : item["start-time"]).trim()
  var end = asText(item.end !== undefined ? item.end : item["end-time"]).trim()
  var allDay = item.allDay !== undefined ? isTruthyFlag(item.allDay) : isTruthyFlag(item["all-day"])
  // The minutes are only there to sort today's events against the clock; a
  // plain khal answer has no such fields, and then nothing expires.
  var startMinutes = Number(item.startMinutes)
  var endMinutes = Number(item.endMinutes)
  // A timed record with neither a title nor a start carries nothing to show.
  // An all-day record without a title still marks the day as taken, so it
  // stays and shows the configured marker.
  if (title === "" && start === "" && !allDay) return null
  return {
    start: start,
    end: end,
    title: title,
    allDay: allDay,
    startMinutes: isFinite(startMinutes) && item.startMinutes !== null ? startMinutes : null,
    endMinutes: isFinite(endMinutes) && item.endMinutes !== null ? endMinutes : null
  }
}

// The whole answer -> { date, events, error }. An unreadable answer is an
// error rather than an empty day: a calendar that stopped working has to look
// different from a day with nothing on.
function parseDocument(raw) {
  var text = asText(raw).trim()
  if (text === "") return { date: "", events: [], error: "" }

  var data = null
  try {
    data = JSON.parse(text)
  } catch (parseError) {
    return { date: "", events: [], error: "khal antwortet nicht in JSON" }
  }
  // A plain `khal list` answer is the bare array.
  if (Array.isArray(data)) data = { events: data }
  if (!isPlainObject(data)) return { date: "", events: [], error: "khal antwortet nicht in JSON" }

  var source = Array.isArray(data.events) ? data.events : []
  var events = []
  for (var i = 0; i < source.length; i++) {
    var event = normalizeEvent(source[i])
    if (event) events.push(event)
  }
  return { date: asText(data.date), events: events, error: asText(data.error) }
}

function parseEvents(raw) {
  return parseDocument(raw).events
}

// Cut a string to `max` characters, the last one being an ellipsis. A limit of
// zero or a non-number means "leave it alone", so a settings field left empty
// cannot blank the bar.
function truncate(value, max) {
  var line = asText(value)
  var limit = Math.floor(Number(max))
  if (!(limit > 0) || line.length <= limit) return line
  if (limit === 1) return ELLIPSIS
  return line.slice(0, limit - 1) + ELLIPSIS
}

// "14:00–15:00" for the tooltip, "" when khal gave no start time (all-day).
function timeRange(event) {
  var start = asText(event && event.start)
  var end = asText(event && event.end)
  if (!start) return ""
  if (!end || end === start) return start
  return start + "–" + end
}

// One bar entry: "14:00 Android-Test". All-day events carry no clock time, so
// they show their title alone; an untitled all-day event falls back to the
// configured marker instead of an empty slot.
function eventLabel(event, options) {
  var opts = options || {}
  var title = truncate(event && event.title, opts.maxTitleChars)
  if (event && event.allDay) return title === "" ? asText(opts.allDayText) : title
  var start = asText(event && event.start)
  if (title === "") return start
  return start === "" ? title : start + " " + title
}

// Every event joined by the separator, at most `maxEvents` of them, with a
// "+N" tail standing in for the rest. With nothing today the label is the
// configured empty text, so the widget never takes width for nothing.
function barLabel(events, options) {
  var opts = options || {}
  var list = Array.isArray(events) ? events : []
  var joiner = asText(opts.separator) || " · "
  if (list.length === 0) return asText(opts.emptyText)

  var max = Math.floor(Number(opts.maxEvents))
  if (!(max > 0)) max = list.length
  var shown = list.slice(0, max)
  var parts = shown.map(function(event) { return eventLabel(event, opts) })
  var hidden = list.length - shown.length
  if (hidden > 0) parts.push("+" + hidden)
  return parts.join(joiner)
}

// The full schedule for the hover tooltip: every event, untruncated, with its
// time range. The bar label has to share its width with the rest of the bar;
// a tooltip does not.
function tooltip(events, options) {
  var opts = options || {}
  var list = Array.isArray(events) ? events : []
  var joiner = asText(opts.tooltipSeparator) || "  ·  "
  if (list.length === 0) return asText(opts.emptyText)

  var parts = list.map(function(event) {
    var range = timeRange(event)
    var title = asText(event && event.title)
    if (event && event.allDay) {
      if (title === "") return asText(opts.allDayText)
      return range === "" ? title : title + " (" + range + ")"
    }
    if (title === "") return range
    return range === "" ? title : range + " " + title
  })
  return parts.join(joiner)
}

// What the bar shows for one answer: what is still ahead today, the empty
// state, or — when khal could not answer — a marker. A broken calendar has to
// be visible as such; showing "keine Termine" for it would be a quiet lie.
//
// A day whose events have all ended is not the same as a day that never had
// any, so it gets its own wording: the bar looks forward, and saying "no
// events" at 18:00 after three of them would be wrong.
function barStatus(document, options) {
  var doc = document || {}
  var opts = options || {}
  var all = Array.isArray(doc.events) ? doc.events : []
  var now = isFinite(Number(opts.nowMinutes)) ? Number(opts.nowMinutes) : minutesOf()
  var upcoming = upcomingEvents(all, now)

  if (upcoming.length > 0) return barLabel(upcoming, opts)
  if (asText(doc.error) !== "") return asText(opts.errorText) || "khal?"
  if (all.length > 0) return asText(opts.doneText) || "keine weiteren Termine"
  return barLabel([], opts)
}

// The tooltip for one answer: the schedule still ahead, or why there is none.
// The whole day is the popup's job; the bar speaks about what is coming.
function tooltipStatus(document, options) {
  var doc = document || {}
  var opts = options || {}
  var all = Array.isArray(doc.events) ? doc.events : []
  var now = isFinite(Number(opts.nowMinutes)) ? Number(opts.nowMinutes) : minutesOf()
  var upcoming = upcomingEvents(all, now)

  if (upcoming.length > 0) return tooltip(upcoming, opts)
  if (asText(doc.error) !== "") return "khal: " + asText(doc.error)
  if (all.length > 0) return asText(opts.doneText) || "keine weiteren Termine"
  return tooltip([], opts)
}

// What a vertical bar shows: the number of events, or the empty state. A
// vertical bar is 28px wide and a full schedule would not fit.
function verticalLabel(events) {
  var list = Array.isArray(events) ? events : []
  return list.length === 0 ? "–" : String(list.length)
}