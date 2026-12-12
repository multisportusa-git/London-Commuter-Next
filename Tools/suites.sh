#!/bin/bash
# suites.sh <out dir> [core] [apple] [app] [snapshot] (or all, the default): the suites of LC Next, the one runner for
# this Mac and CI. Per PR: `core apple app`. `app` is the iOS-only package LCApp, on a simulator made for the run. `snapshot` (about 27 min on this Mac) is its own mode: nightly, or when views change.
# 10 Dec, root cause of a false "652/652": a failed test build was logged as exit 0 ($? read after $(date) in the same
# line) and `swift test --skip-build` then ran the previous tree's binary. So here: a failed build stops the run (exit 1,
# no test runs, so --skip-build can only run what this build produced), and exit codes are captured on their own line.
# A red suite prints each issue's own lines, and keeps the pictures that differ in <out dir>/golden-failures: what GitHub's log and its
# saved folder show (12 Dec: the first hosted snapshot run ended in 60 lines of passed tests and no word of what failed).
set -u
here=$(cd "$(dirname "$0")/.." && pwd); O=$1; shift; what=" ${*:-all} "; mkdir -p "$O"; S="$O/summary.txt"; : > "$S"; fail=0
for w in $what; do case $w in core|apple|app|snapshot|all) ;; *) echo "suites.sh: unknown suite $w"; exit 2;; esac; done
wants() { case "$what" in *" $1 "*|*" all "*) return 0;; *) return 1;; esac; }
say() { echo "$*" | tee -a "$S"; }
issues() { sed 's/\x1b\[[0-9;]*m//g' "$1" | grep -A1 'recorded an issue' | grep -v '^--$' | cut -c1-400 | tee -a "$S"; }
build() {  # <package> <label>: build tests; a failure stops the run
  local t0 rc; t0=$(date +%s)
  (cd "$here/$1" && swift build --build-tests) > "$O/$2_build.log" 2>&1; rc=$?
  if [ $rc -ne 0 ]; then say "$2 TEST BUILD FAILED (exit $rc, $(( $(date +%s)-t0 ))s): no test of it runs; see $2_build.log"; exit 1; fi
  say "$2 test build ok $(( $(date +%s)-t0 ))s"
}
run() {  # <package> <label> <zone> <filter> [swift test option]...
  local t0 rc; t0=$(date +%s); (cd "$here/$1" && TZ=$3 swift test --skip-build --filter "$4" "${@:5}") > "$O/$2.log" 2>&1; rc=$?
  say "$2 exit $rc $(( $(date +%s)-t0 ))s: $(sed 's/\x1b\[[0-9;]*m//g' "$O/$2.log" | grep -E 'Test run with' | tail -1)"
  [ $rc -eq 0 ] || { fail=1; issues "$O/$2.log"; }
  grep -qE 'Test run with [1-9]' "$O/$2.log" || { say "$2 RAN NO TEST: a filter that matches nothing is a failure"; fail=1; }
}
if wants core; then
  build Packages/LCCore core
  for z in Europe/London Asia/Tokyo America/Los_Angeles; do run Packages/LCCore "Domain_${z##*/}" "$z" '^DomainTests\.'; done
fi
if wants apple || wants snapshot; then build Packages/LCApple apple; fi
if wants apple; then
  run Packages/LCApple DataTests Europe/London '^DataTests\.'
  run Packages/LCApple DeviceTests Europe/London '^DeviceTests\.'
  # One test at a time: these tests share the main actor, so side by side they only queue for it, and a test that comes back
  # to it a few times waits a whole queue each time. A 1 or 2 min limit then measured the other 1882 tests (10 Dec: 5 to 7
  # red on a busy Mac; the same suites by themselves on the same busy Mac: 1.2 s).
  run Packages/LCApple AppLayerTests Europe/London '^AppLayerTests\.' --no-parallel
  run Packages/LCApple ReplayTests Europe/London '^ReplayTests\.' --skip fullCorpusReport
fi
if wants app; then   # iOS only (UIKit, WeatherKit): xcodebuild on a simulator made for the run and deleted after it; one process per layer's tests
  sim=$(xcrun simctl create "LCNext app $$" "iPhone 16 Pro") || { say "app: no simulator made"; exit 1; }
  trap 'xcrun simctl shutdown "$sim" 2>/dev/null; xcrun simctl delete "$sim"' EXIT
  xc() { (cd "$here/Packages/LCApp" && TZ=Europe/London xcodebuild "$@" -scheme LCApp -destination "id=$sim" -derivedDataPath "$O/app_dd" ARCHS=arm64); }
  t0=$(date +%s); xc build-for-testing > "$O/app_build.log" 2>&1; rc=$?
  if [ $rc -ne 0 ]; then say "app TEST BUILD FAILED (exit $rc, $(( $(date +%s)-t0 ))s): no test of it runs; see app_build.log"; exit 1; fi
  say "app test build ok $(( $(date +%s)-t0 ))s"
  xcrun simctl boot "$sim" && xcrun simctl bootstatus "$sim" > /dev/null; rc=$?
  [ $rc -eq 0 ] || { say "app: the simulator did not boot (exit $rc)"; exit 1; }
  for t in AppDeviceTests AppFeatureTests AppSceneTests; do
    t0=$(date +%s); xc test-without-building -only-testing:$t > "$O/$t.log" 2>&1; rc=$?
    say "$t exit $rc $(( $(date +%s)-t0 ))s: $(grep -E 'Test run with' "$O/$t.log" | tail -1)"
    [ $rc -eq 0 ] || { fail=1; issues "$O/$t.log"; }
    grep -qE 'Test run with [1-9]' "$O/$t.log" || { say "$t RAN NO TEST: a filter that matches nothing is a failure"; fail=1; }
  done
fi
if wants snapshot; then
  pictures="$here/Packages/LCApple/.build/golden-failures"; rm -rf "$pictures"
  run Packages/LCApple SnapshotTests Europe/London '^SnapshotTests\.'; [ ! -d "$pictures" ] || cp -R "$pictures" "$O/"
fi
[ $fail -eq 0 ] && say "SUITES PASS" || say "SUITES FAIL"; exit $fail
