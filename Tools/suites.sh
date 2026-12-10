#!/bin/bash
# suites.sh <out dir> [core|apple|snapshot|all]: v4's suites on LC Next (macOS), the one runner for this Mac and CI.
# 10 Dec, root cause of a false "652/652": a failed test build was logged as exit 0 ($? read after $(date) in the same
# line) and `swift test --skip-build` then ran the previous tree's binary. So here: a failed build stops the run (exit 1,
# no test runs, so --skip-build can only run what this build produced), and exit codes are captured on their own line.
set -u
here=$(cd "$(dirname "$0")/.." && pwd); O=$1; what=${2:-all}; mkdir -p "$O"; S="$O/summary.txt"; : > "$S"; fail=0
say() { echo "$*" | tee -a "$S"; }
build() {  # <package> <label>: build tests; a failure stops the run
  local t0 rc; t0=$(date +%s)
  (cd "$here/$1" && swift build --build-tests) > "$O/$2_build.log" 2>&1; rc=$?
  if [ $rc -ne 0 ]; then say "$2 TEST BUILD FAILED (exit $rc, $(( $(date +%s)-t0 ))s): no test of it runs; see $2_build.log"; exit 1; fi
  say "$2 test build ok $(( $(date +%s)-t0 ))s"
}
run() {  # <package> <label> <zone> <filter> [skip]
  local t0 rc; t0=$(date +%s); (cd "$here/$1" && TZ=$3 swift test --skip-build --filter "$4" ${5:+--skip "$5"}) > "$O/$2.log" 2>&1; rc=$?
  say "$2 exit $rc $(( $(date +%s)-t0 ))s: $(sed 's/\x1b\[[0-9;]*m//g' "$O/$2.log" | grep -E 'Test run with' | tail -1)"
  [ $rc -eq 0 ] || fail=1
  grep -qE 'Test run with [1-9]' "$O/$2.log" || { say "$2 RAN NO TEST: a filter that matches nothing is a failure"; fail=1; }
}
if [ "$what" = all ] || [ "$what" = core ]; then
  build Packages/LCCore core
  for z in Europe/London Asia/Tokyo America/Los_Angeles; do run Packages/LCCore "Domain_${z##*/}" "$z" '^DomainTests\.'; done
fi
if [ "$what" = all ] || [ "$what" = apple ] || [ "$what" = snapshot ]; then
  build Packages/LCApple apple
  if [ "$what" != snapshot ]; then
    run Packages/LCApple DataTests Europe/London '^DataTests\.'
    run Packages/LCApple DeviceTests Europe/London '^DeviceTests\.'
    run Packages/LCApple AppLayerTests Europe/London '^AppLayerTests\.'
    run Packages/LCApple ReplayTests Europe/London '^ReplayTests\.' fullCorpusReport
  fi
  run Packages/LCApple SnapshotTests Europe/London '^SnapshotTests\.'
fi
[ $fail -eq 0 ] && say "SUITES PASS" || say "SUITES FAIL"; exit $fail
