#!/usr/bin/env node
// Unit tests for the clock popup's Events.js — the mapping from bin/kalender-events
// documents to the dots under the day numbers and the rows of a day.
//
// Run: node tests/events.test.js

const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

const eventsPath = path.join(__dirname, "..", "plugins", "sreazy.clock", "Events.js")
const context = vm.createContext({})
vm.runInContext(fs.readFileSync(eventsPath, "utf8"), context, { filename: eventsPath })
const Events = context

// Objects built inside the sandbox belong to another realm, so deepEqual would
// compare prototypes. Copy them back before comparing.
function plain(value) {
  return JSON.parse(JSON.stringify(value))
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

// December 2026, as bin/kalender-events month prints it: 31 buckets, two
// events on the 4th.
function december() {
  const days = []
  for (let day = 1; day <= 31; day++) days.push([])
  days[3].push({ start: "14:00", end: "15:00", title: "Android-Test", allDay: false })
  days[3].push({ start: "16:00", end: "16:30", title: "Mac-Test", allDay: false })
  return JSON.stringify({ month: "2026-12", days })
}

const DECEMBER_MONTH_INDEX = 11 // JavaScript counts from January = 0

test("months are 0-based, like the rest of the clock panel", () => {
  assert.equal(Events.dateKey(2026, DECEMBER_MONTH_INDEX, 4), "2026-12-04")
  assert.equal(Events.monthKey(2026, DECEMBER_MONTH_INDEX), "2026-12")
  assert.equal(Events.monthLength(2026, DECEMBER_MONTH_INDEX), 31)
  assert.equal(Events.monthLength(2028, 1), 29)
  assert.equal(Events.monthLength(2026, 1), 28)
})

test("a month answer is read bucket by bucket", () => {
  const answer = plain(Events.parseMonth(december()))
  assert.equal(answer.month, "2026-12")
  assert.equal(answer.error, "")
  assert.equal(answer.days.length, 31)
  assert.equal(answer.days[3].length, 2)
  assert.equal(answer.days[3][0].title, "Android-Test")
})

test("the dots land on the days that carry events", () => {
  const days = plain(Events.parseMonth(december())).days
  const counts = Events.countsForMonth(days, 2026, DECEMBER_MONTH_INDEX)
  assert.equal(counts["2026-12-04"], 2)
  assert.equal(counts["2026-12-05"], undefined)
  assert.equal(Object.keys(counts).length, 1)
})

test("a day's events come out of the month answer", () => {
  const days = plain(Events.parseMonth(december())).days
  const events = Events.eventsForDay(days, 2026, DECEMBER_MONTH_INDEX, "2026-12-04")
  assert.equal(events.length, 2)
  assert.equal(events[1].title, "Mac-Test")
  assert.deepEqual(plain(Events.eventsForDay(days, 2026, DECEMBER_MONTH_INDEX, "2026-12-05")), [])
})

test("a day outside the visible month is empty, not an accident", () => {
  const days = plain(Events.parseMonth(december())).days
  assert.deepEqual(plain(Events.eventsForDay(days, 2026, DECEMBER_MONTH_INDEX, "2026-11-30")), [])
  assert.deepEqual(plain(Events.eventsForDay(days, 2026, DECEMBER_MONTH_INDEX, "2027-01-01")), [])
  assert.deepEqual(plain(Events.eventsForDay(days, 2026, DECEMBER_MONTH_INDEX, "")), [])
  assert.deepEqual(plain(Events.eventsForDay(days, 2026, DECEMBER_MONTH_INDEX, "2026-12-32")), [])
})

test("dayIndex only accepts days of that month", () => {
  assert.equal(Events.dayIndex("2026-12-01", 2026, 11), 0)
  assert.equal(Events.dayIndex("2026-12-31", 2026, 11), 30)
  assert.equal(Events.dayIndex("2026-12-32", 2026, 11), -1)
  assert.equal(Events.dayIndex("2026-12-00", 2026, 11), -1)
  assert.equal(Events.dayIndex("2027-01-01", 2026, 11), -1)
  assert.equal(Events.dayIndex("", 2026, 11), -1)
})

test("a month answer with an error keeps its days and says why", () => {
  const answer = plain(Events.parseMonth('{"month":"2026-12","days":[],"error":"khal not found"}'))
  assert.equal(answer.error, "khal not found")
  assert.deepEqual(answer.days, [])
})

test("a broken month answer is an error, not an empty month", () => {
  assert.equal(Events.parseMonth("").error, "")
  assert.equal(Events.parseMonth("nonsense").error.length > 0, true)
  assert.equal(Events.parseMonth("[]").error.length > 0, true)
  assert.equal(Events.parseMonth("null").error.length > 0, true)
})

test("a bucket that is not a list becomes an empty day instead of throwing", () => {
  const answer = plain(Events.parseMonth('{"month":"2026-12","days":[[],null,{"x":1},[{"title":"A"}]]}'))
  assert.equal(answer.days.length, 4)
  assert.deepEqual(answer.days[1], [])
  assert.deepEqual(answer.days[2], [])
  assert.equal(answer.days[3][0].title, "A")
})

test("today's answer is read as its own document", () => {
  const answer = plain(Events.parseDay('{"date":"2026-12-04","events":[{"start":"14:00","title":"Android-Test"}]}'))
  assert.equal(answer.date, "2026-12-04")
  assert.equal(answer.events.length, 1)
  assert.equal(answer.error, "")
})

test("today's answer carries a broken khal as an error", () => {
  const answer = plain(Events.parseDay('{"date":"2026-12-04","events":[],"error":"khal not found"}'))
  assert.equal(answer.error, "khal not found")
  const broken = Events.parseDay("{oops")
  assert.equal(broken.error.length > 0, true)
  assert.deepEqual(plain(broken.events), [])
})

test("an untitled all-day event is a day event, not an empty row", () => {
  const events = plain(Events.parseDay('{"events":[{"allDay":true}]}')).events
  assert.equal(events.length, 1)
  assert.equal(Events.timeLabel(events[0], "ganztägig"), "ganztägig")
  assert.equal(Events.summaryLine(events[0], "ganztägig"), "ganztägig")
})

test("a timed event shows its start and its range", () => {
  const event = { start: "14:00", end: "15:00", title: "Android-Test", allDay: false }
  assert.equal(Events.timeLabel(event, "ganztägig"), "14:00")
  assert.equal(Events.rangeLabel(event), "14:00–15:00")
  assert.equal(Events.summaryLine(event, "ganztägig"), "14:00–15:00 Android-Test")
})

test("a day event with a title reads as a whole day", () => {
  const event = { start: "", end: "", title: "Urlaub", allDay: true }
  assert.equal(Events.timeLabel(event, "ganztägig"), "ganztägig")
  assert.equal(Events.rangeLabel(event), "")
  assert.equal(Events.summaryLine(event, "ganztägig"), "Urlaub (ganztägig)")
})

test("a 12-hour start time passes through untouched", () => {
  const event = { start: "2:00 PM", end: "3:00 PM", title: "Call", allDay: false }
  assert.equal(Events.rangeLabel(event), "2:00 PM–3:00 PM")
})

test("a saved event comes back as ok with what was written", () => {
  const answer = plain(Events.parseSave('{"ok":true,"day":"2026-12-05","start":"14:00","end":"15:30","title":"Zahnarzt","calendar":""}'))
  assert.equal(answer.ok, true)
  assert.equal(answer.title, "Zahnarzt")
  assert.equal(answer.start, "14:00")
  assert.equal(answer.error, "")
})

test("a refused save carries khal's reason", () => {
  const answer = plain(Events.parseSave('{"ok":false,"error":"kerosin"}'))
  assert.equal(answer.ok, false)
  assert.equal(answer.error, "kerosin")
})

test("a save without a readable answer is a failure, not a success", () => {
  assert.equal(Events.parseSave("").ok, false)
  assert.equal(Events.parseSave("{oops").ok, false)
  assert.equal(Events.parseSave("[]").ok, false)
  assert.equal(Events.parseSave('{"ok":"yes"}').ok, false)
})

test("summaries join the day with the same separator the bar uses", () => {
  const days = plain(Events.parseMonth(december())).days
  const events = Events.eventsForDay(days, 2026, DECEMBER_MONTH_INDEX, "2026-12-04")
  assert.equal(
    Events.summaryOf(events, "keine Termine", "ganztägig"),
    "14:00–15:00 Android-Test  ·  16:00–16:30 Mac-Test"
  )
  assert.equal(Events.summaryOf([], "keine Termine", "ganztägig"), "keine Termine")
})

if (failures > 0) {
  process.stdout.write(`\n${failures} failing\n`)
  process.exit(1)
}
process.stdout.write("\nall passing\n")