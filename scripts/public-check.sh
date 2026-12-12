#!/bin/bash
# Run before every push: fails when a tracked or new file holds something that must not be public.
# Built-in patterns catch keys, private addresses and local paths. Personal words (names, domains) are read from
# .public-check.local, one regular expression per line; that file is not in git.
set -euo pipefail
cd "$(dirname "$0")/.."
patterns=(
  '-----BEGIN [A-Z ]*PRIVATE KEY-----'
  'AuthKey_[A-Z0-9]{10}'
  '\b(10|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.[0-9]{1,3}\.[0-9]{1,3}\b'
  '[A-Za-z]:\\(Users|WORK)\\'
  '/Users/[a-z]'
  '[A-Za-z0-9._%+-]+@(gmail|outlook|yahoo|icloud)\.[a-z]+'
)
if [ -f .public-check.local ]; then
  while IFS= read -r line; do line=${line%$'\r'}; [ -n "$line" ] && patterns+=("$line"); done < .public-check.local
else
  echo "warning: .public-check.local is missing, personal words are not checked" >&2
fi
files=$(git -c 'safe.directory=*' ls-files --cached --others --exclude-standard | grep -v '^scripts/public-check\.sh$' || true)
bad=0
for f in $files; do
  case "$f" in *.p8|*.p12|*.mobileprovision|*.env) echo "forbidden file: $f"; bad=1; continue;; esac
  for p in "${patterns[@]}"; do
    if grep -I -n -i -E -e "$p" -- "$f" >/dev/null 2>&1; then
      grep -I -n -i -E -e "$p" -- "$f" | sed "s|^|$f:|" | cut -c1-160
      bad=1
    fi
  done
done
[ "$bad" = 0 ] && echo "public-check: clean ($(echo "$files" | wc -w) files)" || { echo "public-check: FAILED"; exit 1; }
