#!/bin/bash
# For GitHub Actions: pictures of the screens straight from the simulator. ci-shots.sh <simulator> <Dash.app> <folder>
set -uo pipefail
phone=$1; app=$2; out=$3
say() { echo "$(date -u +%T) $*"; }
mkdir -p "$out"
xcrun simctl install "$phone" "$app" || exit 1
say installed
# A picture is taken when the screen has come to rest: two in a row are the same.
shot() { # name screen appearance
  xcrun simctl ui "$phone" appearance "$3"
  xcrun simctl launch --terminate-running-process "$phone" app.manodiena -demo YES -demo.screen "$2" -AppleLanguages "(lt)" -AppleLocale lt_LT
  sleep 6
  local before="" now
  for _ in $(seq 1 12); do
    xcrun simctl io "$phone" screenshot "$out/$1.png" >/dev/null 2>&1
    now=$(shasum "$out/$1.png" 2>/dev/null | cut -d' ' -f1)
    [ -n "$now" ] && [ "$now" = "$before" ] && break
    before=$now
    sleep 2
  done
  say "$1"
}
shot a1-lenta-mano board light
shot a2-lenta-claude claude light
shot a3-projektai projects light
shot a4-projektas project light
shot a5-projekto-forma form light
shot a6-perkelti move light
shot b1-lenta-mano-tamsi board dark
shot b2-lenta-claude-tamsi claude dark
xcrun simctl ui "$phone" appearance light
