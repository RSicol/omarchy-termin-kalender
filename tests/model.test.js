#!/usr/bin/env node
// Unit tests for Model.js — the part of the widget that can be wrong without
// anyone noticing: khal's output shape and the label the bar ends up showing.
//
// Run: node tests/model.test.js

const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

// Model.js is a QML JavaScript import: plain script, no module syntax, no
// `require`. Evaluating it in a sandbox keeps the file exactly what the shell
// loads while the test still gets its functions.
const modelPath = path.join(__dirname, "..", "plugins", "sreazy.kalender", "Model.js")
const context = vm.createContext({})
vm.runInContext(fs.readFileSync(modelPath, "utf8"), context, { filename: modelPath })
const Model = context

// Arrays and objects built inside the sandbox belong to another realm, so
// assert.deepEqual would compare prototypes rather than values. Copy results
// back into this realm before comparing them.
function plain(value) {
  return JSON.parse(JSON.stringify(value))
}

function parse(raw) {
  return plain(Model.parseEvents(raw))
}

const OPTIONS = {
  maxEvents: 3,
  maxTitleChars: 22,
  separator: " · ",
  emptyText: "keine Termine",
  allDayText: "ganztägig"
}

let failures = 0
function test(name, body) {
  try {
    body()
    process.stdout.write(`ok   ${name}\n`)
  } catch (error) {
    failures += 1
    process.stdout.write(`FAIL ${name}\n     ${String(error.message).split("\n").join("\n     ")}\n`)
  }
}

// The real answer of bin/kalender-events day on the notebook (2026-12-04).
const REAL_TODAY = JSON.stringify({
  date: "2026-12-04",
  events: [
    { start: "14:00", end: "15:00", title: "Android-Test", allDay: false, startMinutes: 840, endMinutes: 900 },
    { start: "16:00", end: "16:30", title: "Mac-Test", allDay: false, startMinutes: 960, endMinutes: 990 }
  ]
})

// 14:53 — the Android-Test is still running, so both are ahead.
const NOW_BEFORE_END = 14 * 60 + 53
// 15:23 — the Android-Test is over, as in the captain's example.
const NOW_AFTER_END = 15 * 60 + 23

// The same day as plain khal prints it, which the widget still accepts.
const RAW_KHAL_TODAY = JSON.stringify([
  { "start-time": "14:00", "end-time": "15:00", "title": "Android-Test", "all-day": "False" },
  { "start-time": "16:00", "end-time": "16:30", "title": "Mac-Test", "all-day": "False" }
])

test("parses the two events the notebook had today", () => {
  const events = parse(REAL_TODAY)
  assert.equal(events.length, 2)
  assert.deepEqual(events[0], {
    start: "14:00", end: "15:00", title: "Android-Test", allDay: false,
    startMinutes: 840, endMinutes: 900
  })
  assert.deepEqual(events[1], {
    start: "16:00", end: "16:30", title: "Mac-Test", allDay: false,
    startMinutes: 960, endMinutes: 990
  })
  assert.equal(Model.barLabel(events, OPTIONS), "14:00 Android-Test · 16:00 Mac-Test")
})

test("a bare khal array still works", () => {
  const raw = parse(RAW_KHAL_TODAY)
  assert.equal(raw.length, 2)
  assert.equal(Model.barLabel(raw, OPTIONS), "14:00 Android-Test · 16:00 Mac-Test")
  // No minutes to compare against, so nothing expires.
  assert.equal(raw[0].endMinutes, null)
})

test("the helper's document is read as one answer", () => {
  const document = Model.parseDocument(REAL_TODAY)
  assert.equal(document.date, "2026-12-04")
  assert.equal(document.error, "")
  assert.equal(Model.barStatus(document, { ...OPTIONS, nowMinutes: NOW_BEFORE_END }), "14:00 Android-Test · 16:00 Mac-Test")
  assert.equal(Model.tooltipStatus(document, { ...OPTIONS, nowMinutes: NOW_BEFORE_END }), "14:00–15:00 Android-Test  ·  16:00–16:30 Mac-Test")
})

test("the bar shows what is ahead: a running event stays, a passed one goes", () => {
  const events = Model.parseDocument(REAL_TODAY).events
  assert.equal(Model.upcomingEvents(events, NOW_BEFORE_END).length, 2)
  const later = Model.upcomingEvents(events, NOW_AFTER_END)
  assert.equal(later.length, 1)
  assert.equal(later[0].title, "Mac-Test")
})

test("an event leaves the bar at the minute it ends", () => {
  const events = Model.parseDocument(REAL_TODAY).events
  assert.equal(Model.upcomingEvents(events, 899).length, 2)
  assert.equal(Model.upcomingEvents(events, 900).length, 1)
  assert.equal(Model.upcomingEvents(events, 990).length, 0)
})

test("the bar's label filters against the clock, the popup keeps the day", () => {
  const document = Model.parseDocument(REAL_TODAY)
  assert.equal(
    Model.barStatus(document, { ...OPTIONS, nowMinutes: NOW_AFTER_END }),
    "16:00 Mac-Test"
  )
  assert.equal(Model.barLabel(document.events, OPTIONS), "14:00 Android-Test · 16:00 Mac-Test")
})

test("a day whose events are all over says so, instead of 'no events'", () => {
  const document = Model.parseDocument(REAL_TODAY)
  assert.equal(
    Model.barStatus(document, { ...OPTIONS, nowMinutes: 23 * 60 }),
    "keine weiteren Termine"
  )
  assert.equal(
    Model.tooltipStatus(document, { ...OPTIONS, nowMinutes: 23 * 60 }),
    "keine weiteren Termine"
  )
  // A genuinely free day keeps the plain empty text.
  assert.equal(Model.barStatus(Model.parseDocument('{"events":[]}'), { ...OPTIONS, nowMinutes: 600 }), "keine Termine")
})

test("an all-day event never expires on its own", () => {
  const events = Model.parseDocument('{"events":[{"title":"Urlaub","allDay":true,"startMinutes":null,"endMinutes":null}]}').events
  assert.equal(Model.upcomingEvents(events, 23 * 60).length, 1)
})

test("without minutes (a plain khal answer) nothing is filtered away", () => {
  const events = Model.parseDocument(RAW_KHAL_TODAY).events
  assert.equal(Model.upcomingEvents(events, 23 * 60).length, 2)
})

test("minutesOf turns a clock into minutes since midnight", () => {
  assert.equal(Model.minutesOf(new Date(2026, 11, 4, 0, 0)), 0)
  assert.equal(Model.minutesOf(new Date(2026, 11, 4, 14, 53)), 893)
  assert.equal(Model.minutesOf(new Date(2026, 11, 4, 23, 59)), 1439)
})

test("a broken calendar reads as a marker, not as a free day", () => {
  const document = Model.parseDocument('{"date":"2026-12-04","events":[],"error":"khal not found"}')
  assert.equal(Model.barStatus(document, OPTIONS), "khal?")
  assert.equal(Model.tooltipStatus(document, OPTIONS), "khal: khal not found")
})

test("unreadable output is an error, not an empty day", () => {
  const document = Model.parseDocument("not json at all")
  assert.equal(document.events.length, 0)
  assert.equal(document.error.length > 0, true)
  assert.equal(Model.barStatus(document, OPTIONS), "khal?")
})

test("an empty answer is a free day, not an error", () => {
  const document = Model.parseDocument('{"date":"2026-12-04","events":[]}')
  assert.equal(document.error, "")
  assert.equal(Model.barStatus(document, OPTIONS), "keine Termine")
})

test("the empty marker is configurable", () => {
  const document = Model.parseDocument('{"events":[],"error":"boom"}')
  assert.equal(Model.barStatus(document, { errorText: "Kalender?" }), "Kalender?")
})

test("empty stdout (khal exits 1 on a free day) is an empty day, not an error", () => {
  assert.deepEqual(parse(""), [])
  assert.deepEqual(parse("\n"), [])
  assert.equal(Model.barLabel(parse(""), OPTIONS), "keine Termine")
})

test("an empty JSON array is an empty day", () => {
  assert.deepEqual(parse("[]"), [])
  assert.deepEqual(parse("  [ ]  \n"), [])
})

test("garbage in place of events yields no events to draw", () => {
  assert.deepEqual(parse("khal: error: no such calendar"), [])
  assert.deepEqual(parse('{"title":"not an array"}'), [])
  assert.deepEqual(parse("null"), [])
  assert.deepEqual(parse(undefined), [])
  assert.deepEqual(parse(null), [])
})

test("non-object records inside the array are skipped", () => {
  const events = parse('[null, 7, "x", [], {"title":"Real"}]')
  assert.equal(events.length, 1)
  assert.equal(events[0].title, "Real")
})

test("a record with neither title nor start is dropped", () => {
  assert.deepEqual(parse('[{"start-time":"","title":"  "}]'), [])
})

test("all-day events keep their title and mark the flag", () => {
  const events = parse('[{"start-time":"","end-time":"","title":"Urlaub","all-day":"True"}]')
  assert.equal(events[0].allDay, true)
  assert.equal(Model.barLabel(events, OPTIONS), "Urlaub")
})

test("an untitled all-day event shows the marker rather than nothing", () => {
  const events = parse('[{"start-time":"","title":"","all-day":"True"}]')
  assert.equal(Model.barLabel(events, OPTIONS), "ganztägig")
})

test("all-day accepts real booleans as well as khal's strings", () => {
  assert.equal(parse('[{"title":"A","all-day":true}]')[0].allDay, true)
  assert.equal(parse('[{"title":"A","all-day":"true"}]')[0].allDay, true)
  assert.equal(parse('[{"title":"A","all-day":"False"}]')[0].allDay, false)
  assert.equal(parse('[{"title":"A"}]')[0].allDay, false)
})

test("more events than maxEvents end in +N", () => {
  const raw = JSON.stringify([
    { "start-time": "09:00", "title": "A" },
    { "start-time": "10:00", "title": "B" },
    { "start-time": "11:00", "title": "C" },
    { "start-time": "12:00", "title": "D" }
  ])
  assert.equal(Model.barLabel(parse(raw), OPTIONS), "09:00 A · 10:00 B · 11:00 C · +1")
})

test("maxEvents of 0 or nonsense shows everything", () => {
  const raw = '[{"start-time":"09:00","title":"A"},{"start-time":"10:00","title":"B"}]'
  const events = parse(raw)
  assert.equal(Model.barLabel(events, { maxEvents: 0 }), "09:00 A · 10:00 B")
  assert.equal(Model.barLabel(events, {}), "09:00 A · 10:00 B")
})

test("long titles are cut to maxTitleChars with an ellipsis", () => {
  const events = parse('[{"start-time":"09:00","title":"Sehr langer Terminname mit Zusatz"}]')
  const label = Model.barLabel(events, { maxTitleChars: 10 })
  assert.equal(label, "09:00 Sehr lang…")
  assert.equal(label.length, "09:00 ".length + 10)
})

test("a title at exactly the limit stays untouched", () => {
  assert.equal(Model.truncate("1234567890", 10), "1234567890")
  assert.equal(Model.truncate("12345678901", 10), "123456789…")
  assert.equal(Model.truncate("abc", 1), "…")
  assert.equal(Model.truncate("abc", 0), "abc")
  assert.equal(Model.truncate("", 5), "")
})

test("titles with quotes, tabs and umlauts survive", () => {
  const raw = JSON.stringify([{ "start-time": "09:00", "title": 'Café "innen"\tmit\tTab' }])
  assert.equal(parse(raw)[0].title, 'Café "innen"\tmit\tTab')
})

test("the tooltip shows every event untruncated with its time range", () => {
  assert.equal(
    Model.tooltip(parse(REAL_TODAY), OPTIONS),
    "14:00–15:00 Android-Test  ·  16:00–16:30 Mac-Test"
  )
  assert.equal(Model.tooltip([], OPTIONS), "keine Termine")
})

test("the tooltip names all-day events without inventing a time", () => {
  const events = parse('[{"title":"Urlaub","all-day":"True"},{"title":"","all-day":"True"}]')
  assert.equal(Model.tooltip(events, OPTIONS), "Urlaub  ·  ganztägig")
})

test("timeRange handles a missing or repeating end time", () => {
  assert.equal(Model.timeRange({ start: "09:00", end: "10:00" }), "09:00–10:00")
  assert.equal(Model.timeRange({ start: "09:00", end: "09:00" }), "09:00")
  assert.equal(Model.timeRange({ start: "09:00", end: "" }), "09:00")
  assert.equal(Model.timeRange({ start: "", end: "10:00" }), "")
})

test("12-hour times pass through as khal printed them", () => {
  const events = parse('[{"start-time":"2:00 PM","end-time":"3:00 PM","title":"Call"}]')
  assert.equal(Model.barLabel(events, OPTIONS), "2:00 PM Call")
  assert.equal(Model.tooltip(events, OPTIONS), "2:00 PM–3:00 PM Call")
})

test("the vertical label is the count, or the empty mark", () => {
  assert.equal(Model.verticalLabel([]), "–")
  assert.equal(Model.verticalLabel([{ start: "09:00", title: "A" }]), "1")
  assert.equal(Model.verticalLabel(parse(REAL_TODAY)), "2")
})

test("an empty separator setting falls back to the default one", () => {
  const events = parse(REAL_TODAY)
  assert.equal(Model.barLabel(events, { separator: "" }), "14:00 Android-Test · 16:00 Mac-Test")
})

test("a missing empty text leaves a blank label instead of 'undefined'", () => {
  assert.equal(Model.barLabel([], {}), "")
  assert.equal(Model.tooltip([], {}), "")
})

if (failures > 0) {
  process.stdout.write(`\n${failures} failing\n`)
  process.exit(1)
}
process.stdout.write("\nall passing\n")