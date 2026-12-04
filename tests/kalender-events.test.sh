#!/bin/bash

# Tests for lib/kalender-events, the helper both plugins call.
#
# khal itself is replaced by stub commands, so these tests pin down the two
# things that are easy to get wrong on a real machine:
#   * `khal list START END` prints one JSON array per day, and nothing at all
#     for a day without events;
#   * it dates those START/END arguments in the configured format, so the
#     helper has to find the format the installed khal accepts.
#
# Run: bash tests/kalender-events.test.sh

set -uo pipefail

HELPER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/kalender-events"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

failures=0

check() {
  local name="$1" expected="$2" actual="$3"
  if [[ $expected == "$actual" ]]; then
    printf 'ok   %s\n' "$name"
  else
    failures=$((failures + 1))
    printf 'FAIL %s\n     expected: %s\n     actual:   %s\n' "$name" "$expected" "$actual"
  fi
}

# A stub khal: prints the arrays in ARRAYS (one per line of that file) when the
# two date arguments match the strftime pattern in ACCEPTS, and answers the way
# the real khal answers a format it does not know otherwise. With PAD=0 the
# arrays are printed verbatim, which is how a broken bucket count is faked.
# "today"/"eod" are what the day mode passes; the real khal understands them
# without any configured format, so the stub must too.
make_stub() {
  local path="$1" accepts="$2" arrays="$3" pad="${4:-1}"
  cat >"$path" <<EOS
#!/usr/bin/env python3
import sys, datetime
args = sys.argv[1:]
start, end = args[-2], args[-1]
today = datetime.date.today()
if start == "today":
    start = today.strftime("$accepts")
if end == "eod":
    end = today.strftime("$accepts")
try:
    begin = datetime.datetime.strptime(start, "$accepts")
    finish = datetime.datetime.strptime(end, "$accepts")
except ValueError:
    sys.stderr.write('critical: Could not parse "%s".\n' % start)
    sys.exit(1)
days = (finish.date() - begin.date()).days + 1
lines = [line for line in open("$arrays").read().splitlines() if line.strip()]
if "$pad" == "1":
    # One bucket per day: the buckets given, then empty ones up to the range.
    lines = lines[:days] + ["[]"] * max(0, days - len(lines[:days]))
sys.stdout.write("\n".join(lines) + "\n")
EOS
  chmod +x "$path"
}

events_file="$WORK/arrays.txt"

# --------------------------------------------------------------------- day
printf '%s\n' '[{"start-time": "14:00", "end-time": "15:00", "title": "Android-Test", "all-day": "False"}, {"start-time": "16:00", "end-time": "16:30", "title": "Mac-Test", "all-day": "False"}]' >"$events_file"
make_stub "$WORK/khal-day" "%Y-%m-%d" "$events_file"

check "day: today's two events" \
  '{"date": "TODAY", "events": [{"start": "14:00", "end": "15:00", "title": "Android-Test", "allDay": false, "startMinutes": 840, "endMinutes": 900}, {"start": "16:00", "end": "16:30", "title": "Mac-Test", "allDay": false, "startMinutes": 960, "endMinutes": 990}]}' \
  "$(python3 "$HELPER" day "$WORK/khal-day" | python3 -c 'import json,sys; d=json.load(sys.stdin); d["date"]="TODAY"; print(json.dumps(d))')"

check "day: a free day is an empty list, not an error" \
  '{"date": "TODAY", "events": []}' \
  "$(printf '[]\n' >"$events_file"; python3 "$HELPER" day "$WORK/khal-day" | python3 -c 'import json,sys; d=json.load(sys.stdin); d["date"]="TODAY"; print(json.dumps(d))')"

# A khal that answers today in more than one bucket: both must survive.
make_stub "$WORK/khal-raw" "%Y-%m-%d" "$events_file" 0
printf '%s\n' '[]' '[{"start-time": "09:00", "title": "Erste Hälfte"}, {"start-time": "10:00", "title": "Zweite Hälfte"}]' >"$events_file"
check "day: several day buckets are merged into one list" \
  '2' \
  "$(python3 "$HELPER" day "$WORK/khal-raw" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["events"]))')"

printf '%s\n' '[{"start-time": "09:00", "title": "Klammer [ im Titel"}, {"title": "Zweiter", "all-day": "True"}]' >"$events_file"
check "day: brackets inside a title do not split the JSON" \
  '2' \
  "$(python3 "$HELPER" day "$WORK/khal-raw" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["events"]))')"

printf '%s\n' '[{"start-time": "09:00", "title": "Bruch"}' >"$events_file"
check "day: truncated JSON is reported, not guessed" \
  'khal answered something that is not JSON' \
  "$(python3 "$HELPER" day "$WORK/khal-raw" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("error", ""))')"

printf '%s\n' '[{"start-time": "14:00", "end-time": "15:00", "title": "Android-Test"}, {"start-time": "16:00", "end-time": "16:30", "title": "Mac-Test"}]' >"$events_file"

# 12-hour times must compare with the clock just like 24-hour ones.
printf '%s\n' '[{"start-time": "2:00 PM", "end-time": "3:30 PM", "title": "Call"}, {"start-time": "9:05 AM", "end-time": "9:35 AM", "title": "Frueh"}]' >"$events_file"
check "day: 12-hour times come back as minutes as well" '840,930,545,575' \
  "$(python3 "$HELPER" day "$WORK/khal-raw" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(",".join(str(e[k]) for e in d["events"] for k in ("startMinutes","endMinutes")))')"

printf '%s\n' '[{"start-time": "", "end-time": "", "title": "Urlaub", "all-day": "True"}]' >"$events_file"
check "day: an all-day event has no minutes" 'None,None' \
  "$(python3 "$HELPER" day "$WORK/khal-raw" | python3 -c 'import json,sys; e=json.load(sys.stdin)["events"][0]; print("%s,%s" % (e["startMinutes"], e["endMinutes"]))')"

# -------------------------------------------------------------------- month
# December 2026 has 31 days and two events on the 4th.
month_arrays="$WORK/december.txt"
{
  printf '[]\n[]\n[]\n'
  printf '%s\n' '[{"start-time": "14:00", "title": "Android-Test"}, {"start-time": "16:00", "title": "Mac-Test"}]'
  for _ in $(seq 5 31); do printf '[]\n'; done
} >"$month_arrays"

make_stub "$WORK/khal-de" "%d.%m.%Y" "$month_arrays"
month=$(python3 "$HELPER" month 2026-12 "$WORK/khal-de")
check "month: one bucket per day of December" '31' "$(echo "$month" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["days"]))')"
check "month: the 4th carries both events" '2' "$(echo "$month" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["days"][3]))')"
check "month: the 5th is free" '0' "$(echo "$month" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["days"][4]))')"

# A khal that only speaks ISO must still be usable: the helper walks its list.
make_stub "$WORK/khal-iso" "%Y-%m-%d" "$month_arrays"
check "month: an ISO-only khal is found by trying the next format" '31' \
  "$(python3 "$HELPER" month 2026-12 "$WORK/khal-iso" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["days"]))')"

# A khal that answers with the wrong number of buckets is rejected rather than
# trusted: wrong buckets mean the marks would land on the wrong days.
make_stub "$WORK/khal-short" "%d.%m.%Y" "$WORK/short.txt" 0
printf '[]\n[]\n' >"$WORK/short.txt"
check "month: a bucket count that does not match the month is an error" 'yes' \
  "$(python3 "$HELPER" month 2026-12 "$WORK/khal-short" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("yes" if d.get("error") and d["days"] == [] else "no")')"

check "month: a missing khal is reported inside the document" 'yes' \
  "$(python3 "$HELPER" month 2026-12 "$WORK/not-khal" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("yes" if "not found" in d.get("error", "") and d["days"] == [] else "no")')"

check "month: February 2028 has 29 days" '29' \
  "$(make_stub "$WORK/khal-feb" "%d.%m.%Y" "$month_arrays"; python3 "$HELPER" month 2028-02 "$WORK/khal-feb" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["days"]))')"

# ---------------------------------------------------------------------- add
# A stub `khal new`: accepts one date format, records the arguments it was
# given, and answers like the real khal otherwise.
make_new_stub() {
  local path="$1" accepts="$2" fail="${3:-}"
  cat >"$path" <<EOS
#!/usr/bin/env python3
import sys, datetime
args = [a for a in sys.argv[1:]]
if args and args[0] == "new":
    args = args[1:]
elif args[:1] == ["-a"]:
    pass
calendar = ""
if args[:1] == ["-a"]:
    calendar = args[1]
    args = args[2:]
day, start, end, title = args[0], args[1], args[2], args[3]
try:
    datetime.datetime.strptime(day, "$accepts")
except ValueError:
    sys.stderr.write('critical: Could not parse "%s".\n' % day)
    sys.exit(1)
if "$fail":
    sys.stderr.write("critical: $fail\n")
    sys.exit(1)
open("$WORK/new-args.txt", "w").write("\n".join([calendar, day, start, end, title]))
print("Saved event: %s" % title)
EOS
  chmod +x "$path"
}

make_new_stub "$WORK/khal-new-de" "%d.%m.%Y"
add=$(python3 "$HELPER" add 2026-12-05 14:00 15:30 "Zahnarzt Kontrolle" "$WORK/khal-new-de" privat)
check "add: a new event is accepted" 'yes' "$(echo "$add" | python3 -c 'import json,sys; print("yes" if json.load(sys.stdin)["ok"] else "no")')"
check "add: the date is written in the khal's own format" '05.12.2026' "$(sed -n 2p "$WORK/new-args.txt")"
check "add: the title survives with spaces" 'Zahnarzt Kontrolle' "$(sed -n 5p "$WORK/new-args.txt")"
check "add: the calendar is passed through" 'privat' "$(sed -n 1p "$WORK/new-args.txt")"

make_new_stub "$WORK/khal-new-iso" "%Y-%m-%d"
check "add: an ISO-only khal is found by trying the next format" 'yes'   "$(python3 "$HELPER" add 2026-12-05 14:00 15:00 Test "$WORK/khal-new-iso" | python3 -c 'import json,sys; print("yes" if json.load(sys.stdin)["ok"] else "no")')"

check "add: an empty title is refused before khal runs" 'ein Termin braucht einen Titel'   "$(python3 "$HELPER" add 2026-12-05 14:00 15:00 "  " "$WORK/khal-new-de" | python3 -c 'import json,sys; print(json.load(sys.stdin)["error"])')"
check "add: a malformed time is refused" 'Zeiten müssen HH:MM sein'   "$(python3 "$HELPER" add 2026-12-05 14 15:00 Test "$WORK/khal-new-de" | python3 -c 'import json,sys; print(json.load(sys.stdin)["error"])')"
check "add: an end before the start is refused" 'das Ende muss nach dem Beginn liegen'   "$(python3 "$HELPER" add 2026-12-05 15:00 14:00 Test "$WORK/khal-new-de" | python3 -c 'import json,sys; print(json.load(sys.stdin)["error"])')"

make_new_stub "$WORK/khal-new-fail" "%d.%m.%Y" "no such calendar"
check "add: khal's own refusal is passed on" 'no such calendar'   "$(python3 "$HELPER" add 2026-12-05 14:00 15:00 Test "$WORK/khal-new-fail" missing | python3 -c 'import json,sys; print(json.load(sys.stdin)["error"])')"

check "add: a missing argument exits 2" '2' "$(python3 "$HELPER" add 2026-12-05 >/dev/null 2>&1; echo $?)"

# -------------------------------------------------------------------- usage
python3 "$HELPER" >/dev/null 2>&1
check "usage: no mode exits 2" '2' "$?"
python3 "$HELPER" month nonsense >/dev/null 2>&1
check "usage: a bad month exits 2" '2' "$?"
python3 "$HELPER" week >/dev/null 2>&1
check "usage: an unknown mode exits 2" '2' "$?"
check "usage: --help explains both modes" 'yes' \
  "$(python3 "$HELPER" --help | grep -q 'kalender-events month YYYY-MM' && echo yes || echo no)"

printf '\n'
if (( failures > 0 )); then
  printf '%d failing\n' "$failures"
  exit 1
fi
printf 'all passing\n'