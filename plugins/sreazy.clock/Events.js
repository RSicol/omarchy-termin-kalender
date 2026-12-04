// Pure helpers for the calendar popup's event section.
//
// The data comes from bin/kalender-events (see lib/kalender-events), which has
// already turned khal's one-array-per-day output into a stable document:
//
//   { "month": "2026-12", "days": [[event, ...], ...] }   one bucket per day
//   { "date": "2026-12-04", "events": [event, ...] }      today
//   { "error": "..." }                                     khal could not answer
//
// Keys are plain "YYYY-MM-DD" strings so nothing here has to parse a date in
// the user's khal format. No Qt in this file: tests/events.test.js runs it
// under node.

function asText(value) {
  return value === undefined || value === null ? "" : String(value)
}

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value)
}

function pad2(value) {
  var number = Math.floor(Number(value))
  return (number < 10 ? "0" : "") + number
}

// Months are 0-based here, like JavaScript's Date and like the rest of the
// clock panel. Only the "YYYY-MM" key a document carries is 1-based, and that
// conversion happens in monthKey alone.
function dateKey(year, month, day) {
  return asText(year) + "-" + pad2(Number(month) + 1) + "-" + pad2(day)
}

function monthKey(year, month) {
  return asText(year) + "-" + pad2(Number(month) + 1)
}

// Days in the month, so a test can tell a complete answer from a truncated one.
function monthLength(year, month) {
  var y = Math.floor(Number(year))
  var m = Math.floor(Number(month))
  if (!isFinite(y) || !isFinite(m) || m < 0 || m > 11) return 0
  return new Date(y, m + 1, 0).getDate()
}

// 0-based position of `key` inside the month, or -1 when it is elsewhere.
// Comparing the string prefix keeps this a string operation: no timezone can
// move a day across a boundary the way a Date round-trip could.
function dayIndex(key, year, month) {
  var prefix = monthKey(year, month) + "-"
  var text = asText(key)
  if (text.slice(0, prefix.length) !== prefix) return -1
  var day = Number(text.slice(prefix.length))
  if (!isFinite(day) || day < 1 || day > 31) return -1
  return day - 1
}

function normalizeEvent(item) {
  if (!isPlainObject(item)) return null
  var title = asText(item.title).trim()
  var start = asText(item.start).trim()
  var end = asText(item.end).trim()
  var allDay = item.allDay === true || asText(item.allDay).toLowerCase() === "true"
  if (title === "" && start === "" && !allDay) return null
  return { start: start, end: end, title: title, allDay: allDay }
}

function normalizeEvents(list) {
  if (!Array.isArray(list)) return []
  var events = []
  for (var i = 0; i < list.length; i++) {
    var event = normalizeEvent(list[i])
    if (event) events.push(event)
  }
  return events
}

// A month answer -> { month, days, error }. `days` is always an array, and a
// bucket that is not a list becomes an empty day rather than throwing the
// whole month away.
function parseMonth(raw) {
  var text = asText(raw).trim()
  if (text === "") return { month: "", days: [], error: "" }
  var data = null
  try {
    data = JSON.parse(text)
  } catch (error) {
    return { month: "", days: [], error: "khal antwortet nicht in JSON" }
  }
  if (!isPlainObject(data)) return { month: "", days: [], error: "khal antwortet nicht in JSON" }
  var buckets = Array.isArray(data.days) ? data.days : []
  var days = buckets.map(function(bucket) { return normalizeEvents(bucket) })
  return { month: asText(data.month), days: days, error: asText(data.error) }
}

// A day answer -> { date, events, error }.
function parseDay(raw) {
  var text = asText(raw).trim()
  if (text === "") return { date: "", events: [], error: "" }
  var data = null
  try {
    data = JSON.parse(text)
  } catch (error) {
    return { date: "", events: [], error: "khal antwortet nicht in JSON" }
  }
  if (!isPlainObject(data)) return { date: "", events: [], error: "khal antwortet nicht in JSON" }
  return { date: asText(data.date), events: normalizeEvents(data.events), error: asText(data.error) }
}

// The events of one day out of a month answer.
function eventsForDay(days, year, month, key) {
  var index = dayIndex(key, year, month)
  if (index < 0 || !Array.isArray(days) || index >= days.length) return []
  var bucket = days[index]
  return Array.isArray(bucket) ? bucket : []
}

// Which days of the month carry anything, for the dots under the day numbers:
// { "2026-12-04": 2, ... }. Days without events are left out, so a lookup with
// a missing key is simply falsey.
function countsForMonth(days, year, month) {
  var counts = {}
  if (!Array.isArray(days)) return counts
  for (var index = 0; index < days.length; index++) {
    var bucket = days[index]
    if (!Array.isArray(bucket) || bucket.length === 0) continue
    counts[dateKey(year, month, index + 1)] = bucket.length
  }
  return counts
}

// "14:00" for a timed event, "ganztägig" for a day event without a time.
function timeLabel(event, allDayText) {
  var item = event || {}
  if (item.allDay || asText(item.start) === "") return asText(allDayText)
  return asText(item.start)
}

// "14:00–15:00" for the row's right side; "" when there is no range to show.
function rangeLabel(event) {
  var item = event || {}
  var start = asText(item.start)
  var end = asText(item.end)
  if (start === "") return ""
  if (end === "" || end === start) return start
  return start + "–" + end
}

// One event as one line: what a reader needs when the tooltip or a
// notification lists the day.
function summaryLine(event, allDayText) {
  var item = event || {}
  var title = asText(item.title)
  var when = rangeLabel(item)
  if (item.allDay) {
    if (title === "") return asText(allDayText)
    return when === "" ? title + " (" + asText(allDayText) + ")" : title + " (" + when + ")"
  }
  if (title === "") return when
  return when === "" ? title : when + " " + title
}

// The answer of a save (`kalender-events add`) -> { ok, error, title, start,
// end }. Anything unreadable is a failed save: a form that silently closed
// would lose what was typed.
function parseSave(raw) {
  var text = asText(raw).trim()
  if (text === "") return { ok: false, error: "keine Antwort von khal" }
  var data = null
  try {
    data = JSON.parse(text)
  } catch (error) {
    return { ok: false, error: "khal antwortet nicht in JSON" }
  }
  if (!isPlainObject(data)) return { ok: false, error: "khal antwortet nicht in JSON" }
  return {
    ok: data.ok === true,
    error: asText(data.error),
    title: asText(data.title),
    start: asText(data.start),
    end: asText(data.end),
    day: asText(data.day)
  }
}

// The whole day in one line, for the section's header.
function summaryOf(events, emptyText, allDayText) {
  var list = Array.isArray(events) ? events : []
  if (list.length === 0) return asText(emptyText)
  return list.map(function(event) { return summaryLine(event, allDayText) }).join("  ·  ")
}