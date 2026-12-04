#!/bin/bash

# All tests of this repository. No Quickshell and no khal needed: the widgets'
# pure functions run under node, and the khal helper runs against stub commands.

set -uo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
failed=0

step() {
  printf '\n== %s\n' "$1"
}

step "Bar-Widget: Model.js"
node "$ROOT/tests/model.test.js" || failed=1

step "Kalender-Popup: Events.js"
node "$ROOT/tests/events.test.js" || failed=1

step "khal-Helfer: lib/kalender-events"
bash "$ROOT/tests/kalender-events.test.sh" || failed=1

printf '\n'
if (( failed )); then
  printf 'tests failed\n'
  exit 1
fi
printf 'all tests passed\n'