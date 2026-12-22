#!/usr/bin/env bash
# Fork-only helper. Run from arrow-ipc/fuzz.
#   report.sh <target> report   re-run every artifact, print a summary and group by cause
#   report.sh <target> tmin     minimise one artifact per cause
set -uo pipefail
target=$1
mode=$2
strip() { sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g'; }
shopt -s nullglob
files=(artifacts/"$target"/*)
echo "== $target: ${#files[@]} artifact file(s)"
[ "${#files[@]}" -eq 0 ] && exit 0

declare -A seen
: > distinct.txt
for f in "${files[@]}"; do
  size=$(stat -c%s "$f")
  out=$(cargo +nightly fuzz run "$target" "$f" 2>&1 | strip)
  # First line that names the failure; a panic names file:line.
  key=$(grep -m1 -E "panicked at |ERROR: AddressSanitizer|allocation cap exceeded|out-of-memory|SUMMARY:|libFuzzer: (timeout|deadly signal)" <<<"$out")
  [ -z "$key" ] && key="NO-FAILURE-ON-REPLAY"
  key=$(sed -E 's/[0-9a-fx]{12,}/ADDR/g' <<<"$key")
  if [ -z "${seen[$key]:-}" ]; then
    seen[$key]="$f"
    echo "$f" >> distinct.txt
    echo
    echo "---- NEW CAUSE: $key"
    echo "---- file: $f ($size bytes)"
    head -n 60 <<<"$out"
  else
    echo "same cause as ${seen[$key]}: $f ($size bytes)"
  fi
done
echo
echo "== $target: ${#seen[@]} distinct cause(s)"
for k in "${!seen[@]}"; do echo "  $k  <- ${seen[$k]}"; done

if [ "$mode" = tmin ]; then
  while read -r f; do
    echo
    echo "---- tmin $f ($(stat -c%s "$f") bytes)"
    cargo +nightly fuzz tmin "$target" "$f" 2>&1 | strip | tail -n 25
  done < distinct.txt
fi
