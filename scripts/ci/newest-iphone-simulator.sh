#!/usr/bin/env bash
# Prints the UDID of an available iPhone simulator on the newest installed iOS
# runtime. Runner images change their preinstalled models, so CI picks one
# instead of hardcoding a name; newest-first so tests run on the current OS.
# Pass a name prefix (e.g. "iPhone Duo") to prefer that model when present.
set -euo pipefail

prefer="${1:-}"

xcrun simctl list devices available -j | jq -r --arg prefer "$prefer" '
  .devices
  | to_entries
  | map(select(.key | test("SimRuntime\\.iOS-")))
  | map(.version = (.key | capture("iOS-(?<v>[0-9-]+)$").v | split("-") | map(tonumber)))
  | sort_by(.version) | reverse
  | map(.value[] | select(.name | startswith("iPhone")))
  | (map(select($prefer != "" and (.name | startswith($prefer)))) + .)
  | first // empty
  | "\(.udid)\t\(.name)"
' | {
  IFS=$'\t' read -r udid name || true
  if [ -z "${udid:-}" ]; then
    echo "no iPhone simulator available" >&2
    xcrun simctl list devices available >&2
    exit 1
  fi
  echo "using $name ($udid)" >&2
  echo "$udid"
}
