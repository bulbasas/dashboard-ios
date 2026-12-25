#!/bin/bash
# For GitHub Actions: pictures of the screens straight from the simulator. ci-shots.sh <simulator> <Dash.app> <folder>
set -uo pipefail
phone=$1; app=$2; out=$3
say() { echo "$(date -u +%T) $*"; }
mkdir -p "$out"
# On a busy machine a call to the simulator may never come back: it gets some seconds and another try.
sim() { # seconds command...
  local seconds=$1; shift
  for _ in 1 2 3; do
    perl -e 'alarm shift; exec @ARGV' "$seconds" xcrun simctl "$@" && return 0
    say "again: $1"
  done
  return 1
}
sim 90 install "$phone" "$app" || exit 1
say installed
missing=0
# The picture is taken when the screen has come to rest: two in a row are the same.
shot() { # name screen appearance
  local before="" now=""
  rm -f "$out/$1.png"
  # Without these the picture would be of another screen.
  if ! { sim 20 ui "$phone" appearance "$3" && sim 40 launch --terminate-running-process "$phone" app.manodiena -demo YES -demo.screen "$2" -AppleLanguages "(lt)" -AppleLocale lt_LT; }; then
    missing=1
    say "$1 MISSING"
    return
  fi
  sleep 7
  for _ in 1 2 3 4; do
    sim 30 io "$phone" screenshot "$out/$1.png" >/dev/null 2>&1
    now=$(shasum "$out/$1.png" 2>/dev/null | cut -d' ' -f1)
    [ -n "$now" ] && [ "$now" = "$before" ] && break
    before=$now
    sleep 2
  done
  [ -n "$now" ] || missing=1
  say "$1 ${now:-MISSING}"
}
shot 05-projekto-forma form light
shot 06-perkelti-ko-laukiama move light
shot 01-lenta-mano board light
shot 07-lenta-mano-tamsi board dark
shot 02-lenta-claude claude light
shot 09-lenta-claude-laukiama waiting light
shot 08-lenta-claude-tamsi claude dark
shot 03-projektai projects light
shot 04-projektas project light
sim 20 ui "$phone" appearance light
exit $missing
