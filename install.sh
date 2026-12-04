#!/bin/bash

# omarchy-kalender: installs both plugins of this repository on the machine it
# runs on, and puts them in the bar.
#
#   sreazy.kalender  the bar widget showing today's events next to the clock
#   sreazy.clock     a clone of the built-in clock whose calendar popup lists
#                    the events of the selected day and dots the days that
#                    have something on
#
# Both read the local khal database through bin/kalender-events, which is
# assembled from lib/kalender-events into each plugin folder — a plugin folder
# is copied, never linked, so each one carries the helper it runs.
#
#   ./install.sh              install/update, place on the bar, read khal
#   ./install.sh --dry-run    print what would happen, change nothing
#   ./install.sh --uninstall  take both off the bar and remove them
#
# The shell refuses symlinks inside a plugin folder, which is why this copies.

set -euo pipefail

KALENDER_ID="sreazy.kalender"
CLOCK_ID="sreazy.clock"
SOURCE_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PLUGIN_ROOT="${OMARCHY_PLUGINS_DIR:-${HOME}/.config/omarchy/plugins}"
HELPER="${SOURCE_DIR}/lib/kalender-events"
# Left of the clock, growing into the free half of the bar: the section right
# beside the clock is shared with the city clocks and the status icons, and a
# schedule line there collides with them on a narrow screen.
KALENDER_PLACEMENT='{"section":"centerBegin"}'

dry_run=0
uninstall=0
for argument in "$@"; do
  case "$argument" in
    --dry-run) dry_run=1 ;;
    --uninstall) uninstall=1 ;;
    -h|--help) sed -n '3,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "omarchy-kalender: unknown argument: $argument" >&2; exit 2 ;;
  esac
done

run() {
  if (( dry_run )); then
    printf '  would run: %s\n' "$*"
  else
    "$@"
  fi
}

# omarchy-shell only answers when OMARCHY_PATH is set, which the shell's own
# sessions get from the environment bootstrap in ~/.bashrc. It finds the
# running shell by a socket named after OMARCHY_PATH and WAYLAND_DISPLAY, and
# an SSH session has no WAYLAND_DISPLAY: borrow the session's wayland socket.
shell_alive() {
  [[ $(omarchy-shell shell ping 2>/dev/null) == "ok" ]]
}

use_session_wayland() {
  shell_alive && return 0
  : "${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
  export XDG_RUNTIME_DIR
  local socket
  for socket in "$XDG_RUNTIME_DIR"/wayland-[0-9]*; do
    [[ -S $socket ]] || continue
    export WAYLAND_DISPLAY="$(basename "$socket")"
    shell_alive && return 0
  done
  return 1
}

shell_ipc() {
  if (( dry_run )); then
    printf '  would call: omarchy-shell %s\n' "$*"
  else
    omarchy-shell "$@"
  fi
}

# Copying the plugin files makes the running shell hot-reload them, and an IPC
# call that lands in the middle of that reload times out. Retry rather than
# fail an install that is only one moment too early.
shell_ipc_retry() {
  local attempt output=""
  for attempt in $(seq 1 20); do
    if output=$(omarchy-shell "$@" 2>&1); then
      printf '%s' "$output"
      return 0
    fi
    sleep 0.5
  done
  printf '%s\n' "$output" >&2
  return 1
}

# Install one plugin folder plus the helper it runs, then let the shell check
# the manifest the same way it checks it at startup.
install_plugin() {
  local id="$1" source="$2" target="${PLUGIN_ROOT}/$1"
  shift 2
  local payload=("$@")

  echo "Installing ${id} into ${target}"
  if (( ! dry_run )); then
    mkdir -p -- "$target/bin"
  fi
  local file
  for file in "${payload[@]}"; do
    [[ -f "${source}/${file}" ]] || { echo "missing payload file: ${source}/${file}" >&2; exit 1; }
    run cp -- "${source}/${file}" "${target}/${file}"
  done
  run cp -- "$HELPER" "${target}/bin/kalender-events"
  run chmod 755 "${target}/bin/kalender-events"
  if (( ! dry_run )); then
    omarchy plugin validate "$target"
  fi
}

if (( uninstall )); then
  echo "Removing ${KALENDER_ID} and ${CLOCK_ID}"
  if (( dry_run )); then
    echo "  would run: omarchy plugin disable ${KALENDER_ID}"
    echo "  would run: omarchy plugin disable ${CLOCK_ID}   (hands the clock back to omarchy.clock)"
    echo "  would run: omarchy plugin remove ${KALENDER_ID} --yes"
    echo "  would run: omarchy plugin remove ${CLOCK_ID} --yes"
    exit 0
  fi
  # Disabling the clone puts the built-in clock back where it stood; disabling
  # the widget takes its entry out of shell.json's bar layout. Neither touches
  # the calendar data.
  omarchy plugin disable "$KALENDER_ID" 2>/dev/null || true
  omarchy plugin disable "$CLOCK_ID" 2>/dev/null || true
  omarchy plugin remove "$KALENDER_ID" --yes || true
  omarchy plugin remove "$CLOCK_ID" --yes || true
  omarchy-shell -q shell rescanPlugins || true
  exit 0
fi

if (( ! dry_run )); then
  use_session_wayland || {
    echo "omarchy-kalender: omarchy-shell is not reachable." >&2
    echo "Run this from the graphical session, or export WAYLAND_DISPLAY and" >&2
    echo "XDG_RUNTIME_DIR of that session first." >&2
    exit 1
  }
fi

install_plugin "$KALENDER_ID" "${SOURCE_DIR}/plugins/sreazy.kalender" \
  manifest.json BarWidget.qml Model.js
install_plugin "$CLOCK_ID" "${SOURCE_DIR}/plugins/sreazy.clock" \
  manifest.json BarWidget.qml Panel.qml Model.js WallClock.qml Termine.qml Events.js

# A new plugin folder is only visible to the running shell after a rescan, and
# the rescan is asynchronous: the calls below answer "not ready" until the scan
# has reached the new ids, so ask again rather than give up on the first answer.
if (( ! dry_run )); then
  shell_ipc_retry shell rescanPlugins >/dev/null
else
  shell_ipc shell rescanPlugins
fi

# Wait until both plugins are known to the shell. putBarWidget/enablePlugin
# answer "not ready"/"unknown" while the scan is still running.
wait_for_plugins() {
  local attempt answer
  for attempt in $(seq 1 40); do
    answer=$(omarchy-shell shell listPlugins 2>/dev/null || echo "[]")
    if [[ $(jq -r --arg a "$KALENDER_ID" --arg b "$CLOCK_ID" \
              '[.[] | select(.id == $a or .id == $b)] | length' <<<"$answer" 2>/dev/null) == "2" ]]; then
      return 0
    fi
    sleep 0.25
  done
  printf 'the shell did not discover both plugins; try: omarchy-shell shell rescanPlugins\n' >&2
  return 1
}

place() {
  local answer attempt
  for attempt in $(seq 1 40); do
    answer=$(omarchy-shell shell putBarWidget "$KALENDER_ID" "$KALENDER_PLACEMENT" 2>/dev/null || true)
    case "$answer" in
      ok|"") return 0 ;;
      "not ready"|unknown) sleep 0.25 ;;
      *) printf 'putBarWidget: %s\n' "$answer" >&2; return 1 ;;
    esac
  done
  printf 'putBarWidget: gave up waiting for the plugin scan\n' >&2
  return 1
}

if (( dry_run )); then
  printf '  would call: omarchy-shell shell putBarWidget %s %s\n' "$KALENDER_ID" "$KALENDER_PLACEMENT"
  printf '  would call: omarchy-shell shell enablePlugin %s {}\n' "$CLOCK_ID"
  echo
  echo "Dry run: nothing was installed."
  exit 0
fi

# The clone takes the built-in clock's place in the layout, carrying its
# format settings over; already placed, it is left where it is.
wait_for_plugins
shell_ipc_retry shell enablePlugin "$CLOCK_ID" '{}' >/dev/null
place
shell_ipc -q "$KALENDER_ID" refresh || true
shell_ipc -q "$CLOCK_ID" refresh || true

echo
echo "Installed. Today's label as the bar computes it:"
omarchy-shell "$KALENDER_ID" status || echo "  (not loaded yet; check: omarchy plugin list)"
echo
echo "vdirsyncer keeps ~/.calendars in sync on its own; the widgets re-read"
echo "khal every minute, and the calendar popup reads the whole month when it"
echo "opens. Left click on the bar widget opens khal's day view; clicking a day"
echo "in the calendar popup lists that day's events."
echo
echo "Move the label if it crowds the clock: omarchy bar move ${KALENDER_ID} left"