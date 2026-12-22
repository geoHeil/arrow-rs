#!/usr/bin/env bash
# Fork-only helper. Run from arrow-ipc/fuzz.
#   report.sh <target> report   replay artifacts, group by cause
#   report.sh <target> tmin     same, then minimise one artifact per cause
set -uo pipefail
target=$1
mode=$2
max_replay=${MAX_REPLAY:-3000}
bin=target/x86_64-unknown-linux-gnu/release/$target
strip() { sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g'; }
shopt -s nullglob
files=(artifacts/"$target"/*)
echo "== $target: ${#files[@]} artifact file(s), replaying at most $max_replay (smallest first), through the binary directly"
[ "${#files[@]}" -eq 0 ] && exit 0
mapfile -t files < <(ls -S -r "${files[@]}" | head -n "$max_replay")

declare -A seen count
: > distinct.txt
for f in "${files[@]}"; do
  size=$(stat -c%s "$f")
  out=$(timeout 60 "$bin" "$f" 2>&1 | strip)
  if grep -q "panicked at " <<<"$out"; then
    key="panic $(grep -m1 -oE 'panicked at [^ ]*' <<<"$out" | sed -E 's#.*/arrow-rs/arrow-rs/##')"
  elif grep -q "allocation cap exceeded" <<<"$out"; then
    where=$(grep -m1 -oE '/arrow-ipc/src/[^ ]+' <<<"$out" | head -1)
    key="cap exceeded; first arrow-ipc frame: ${where:-none}"
  elif grep -q "ERROR: AddressSanitizer" <<<"$out"; then
    key="asan $(grep -m1 'ERROR: AddressSanitizer' <<<"$out" | sed -E 's/.*AddressSanitizer: ([a-z-]+).*/\1/')"
  elif grep -qE "out-of-memory|libFuzzer: timeout" <<<"$out"; then
    key=$(grep -m1 -oE "out-of-memory|libFuzzer: timeout" <<<"$out")
  else
    key="NO-FAILURE-ON-REPLAY"
  fi
  count[$key]=$(( ${count[$key]:-0} + 1 ))
  if [ -z "${seen[$key]:-}" ]; then
    seen[$key]="$f"
    echo "$f" >> distinct.txt
    echo
    echo "---- NEW CAUSE: $key"
    echo "---- file: $f ($size bytes)"
    grep -v "^INFO\|Finished\|Running" <<<"$out" | head -n 60
  fi
done
echo
echo "== $target: ${#seen[@]} distinct cause(s) among the replayed files"
for k in "${!seen[@]}"; do echo "  [${count[$k]} files] $k  <- ${seen[$k]} ($(stat -c%s "${seen[$k]}") bytes)"; done

echo
echo "== representatives, replayed with: cargo fuzz run $target <file>"
while read -r f; do
  echo "---- $f ($(stat -c%s "$f") bytes)"
  cargo +nightly fuzz run "$target" "$f" 2>&1 | strip | grep -E "panicked at|allocation cap|SUMMARY|ERROR" | head -n 4
done < distinct.txt

if [ "$mode" = tmin ]; then
  while read -r f; do
    echo
    echo "---- tmin $f ($(stat -c%s "$f") bytes)"
    cargo +nightly fuzz tmin "$target" "$f" -r 4000 2>&1 | strip | grep -v "^INFO\|NEW_FUNC" | tail -n 25
  done < distinct.txt
fi
