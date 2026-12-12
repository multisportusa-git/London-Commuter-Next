#!/bin/bash
# ci.sh <xcodegen|project|layers|suites|snapshot|store|probes> [out dir]: the one script behind each workflow in .github/workflows; the
# same command runs on this Mac. The workflows only check out and call it.
#   xcodegen  fetch the pinned XcodeGen into <out dir> unless it is already the one on PATH (checked by sha256)
#   project   generate LCNext.xcodeproj from project.yml; red if the committed project was not equal (then commit the new one)
#   layers    project, the two builds of record from clean (each holds the Watch app and its
#             complication; the simulator one signed to run locally and checked to carry its entitlements), the words
#             table, LayerRules, CORE / UI / DEVICE (checks.sh)
#   suites    the per-PR suites (core in three zones, apple, and app on a simulator made for the run); no snapshot
#   snapshot  the snapshot suite (nightly)
#   store     the purchase tests on Apple's StoreKit, inside the app on a simulator made for the run and deleted after it
#   probes    the checker's probes. With CI_BASE set (a PR), only when the PR touches what they judge: the job itself always
#             runs, because a required check whose workflow is skipped by a path filter stays pending and blocks the PR
set -u -o pipefail
XCODE="Xcode 27.2"; XCODEGEN=2.45.4   # pinned: the versions the committed project and the reviewed lists were made with
XCODEGEN_SHA=090ec29491aad50aec10631bf6e62253fed733c50f3aab0f5ffc86bc170bdbef   # of the release asset xcodegen.zip
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
what=${1:-}; O=${2:-$(mktemp -d)}; mkdir -p "$O"; O=$(cd "$O" && pwd); t0=$(date +%s)
die() { echo "CI $what RED: $*"; exit 1; }
[ "$(xcodebuild -version | head -1)" = "$XCODE" ] || die "needs $XCODE, found $(xcodebuild -version 2>&1 | head -1)"

generator() { local v; v=$(xcodegen --version 2>/dev/null); v=${v#Version: }; echo "${v:-missing}"; }
fetch_generator() {
  local now zip="$O/xcodegen.zip" sum; now=$(generator)
  [ "$now" != "$XCODEGEN" ] || { echo "xcodegen is $now"; return; }
  echo "xcodegen is $now, needs $XCODEGEN: fetching it"
  curl -fsSL -o "$zip" "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN/xcodegen.zip" || die "xcodegen $XCODEGEN not fetched"
  sum=$(shasum -a 256 "$zip" | cut -d' ' -f1); [ "$sum" = "$XCODEGEN_SHA" ] || { rm -f "$zip"; die "xcodegen.zip is $sum, needs $XCODEGEN_SHA"; }
  unzip -qo "$zip" -d "$O" || die "xcodegen.zip not unpacked"
  PATH="$O/xcodegen/bin:$PATH"; [ "$(generator)" = "$XCODEGEN" ] || die "the fetched xcodegen is $(generator), needs $XCODEGEN"
  [ -z "${GITHUB_PATH:-}" ] || echo "$O/xcodegen/bin" >> "$GITHUB_PATH"
  echo "xcodegen $XCODEGEN is in $O/xcodegen/bin"
}
project() {
  [ "$(generator)" = "$XCODEGEN" ] || die "xcodegen is $(generator), needs $XCODEGEN (Tools/ci.sh xcodegen <dir> fetches it)"
  rm -rf "$O/committed.xcodeproj"; cp -R LCNext.xcodeproj "$O/committed.xcodeproj" || die "no committed project"
  xcodegen generate > "$O/xcodegen.log" 2>&1 || die "xcodegen failed, see $O/xcodegen.log"
  diff -r -x xcuserdata "$O/committed.xcodeproj" LCNext.xcodeproj > "$O/project.diff" \
    || { head -20 "$O/project.diff"; die "the committed project differs from project.yml; it is now regenerated: commit it"; }
  echo "PROJECT OK (committed = generated)"
}
build() {  # <name> <scheme> <configuration> <destination> [setting]...: from clean; signing as the settings say
  local n=$1 rc t; t=$(date +%s); rm -rf "$O/$n"
  xcodebuild build -project LCNext.xcodeproj -scheme "$2" -configuration "$3" -destination "$4" -derivedDataPath "$O/$n" \
    "${@:5}" > "$O/$n.log" 2>&1; rc=$?
  echo "BUILD $n exit $rc $(( $(date +%s)-t ))s"
  [ $rc -eq 0 ] || { grep -E 'error:' "$O/$n.log" | sort -u | head -20; die "build $n failed, see $O/$n.log"; }
}
case $what in
  xcodegen) fetch_generator ;;
  project) project ;;
  layers)
    project
    # The simulator build is the app that runs (walks, pictures, paired runs): signed to run locally, which needs no account,
    # so its binaries carry their entitlements; a simulator reads them there (WeatherKit, the App Group). The device build is
    # checked, never installed: unsigned (a device install is signed with JB's account).
    build ios_debug LCNext Debug 'generic/platform=iOS Simulator' ARCHS=arm64 CODE_SIGN_IDENTITY=-   # the reviewed lists are from arm64
    python3 -I Tools/sim_entitlements.py "$O/ios_debug" || die "a simulator binary lacks its entitlements"
    build ios_release LCNext Release 'generic/platform=iOS' BROKER_API_KEY=ci-dummy CODE_SIGNING_ALLOWED=NO   # not a key: Release refuses none
    bash Tools/checks.sh "$O/ios_debug" "$O/ios_release" || die "a layer check is red" ;;
  suites) bash Tools/suites.sh "$O" core apple app || die "a suite is red" ;;
  snapshot) bash Tools/suites.sh "$O" snapshot || die "the snapshot suite is red" ;;
  store)
    project
    sim=$(xcrun simctl create "LCNext store $$" "iPhone 16 Pro") || die "no simulator made"
    trap 'xcrun simctl shutdown "$sim" 2>/dev/null; xcrun simctl delete "$sim"' EXIT
    xcrun simctl boot "$sim" && xcrun simctl bootstatus "$sim" >/dev/null || die "the simulator did not boot"
    # The app asks for the location at its first launch; answered here, so no system alert stands over the tests.
    xcrun simctl privacy "$sim" grant location com.coresf.londoncommuter.next || die "the location question was not answered"
    tests() {  # <name> <xcodebuild argument>...: one launch of the app with its tests
      xcodebuild "${@:2}" -project LCNext.xcodeproj -scheme LCNext -destination "id=$sim" -derivedDataPath "$O/store" ARCHS=arm64 \
        -test-timeouts-enabled YES -maximum-test-execution-time-allowance 60 > "$O/$1.log" 2>&1 \
        || { grep -E "error:|Test Case .* failed" "$O/$1.log" | sort -u | head -20; die "$1 is red, see $O/$1.log"; }
    }
    # The product list first, in a process of its own, and seen to be there: a process that starts without it stays on
    # Apple's sandbox (11 Dec: red on every new simulator). Naming it in the scheme does not reach xcodebuild's test launch.
    app=com.coresf.londoncommuter.next
    tests store_setup test -only-testing:StoreTests/StoreListSetup
    list=$(grep -rl "$app.plus" "$HOME/Library/Developer/CoreSimulator/Devices/$sim/data/Containers/Shared/AppGroup"/*/Documents/Persistence/Octane/"$app" 2>/dev/null)
    [ -n "$list" ] || die "the product list is not in place on the simulator"
    tests store test-without-building -skip-testing:StoreTests/StoreListSetup
    n=$(grep -cE "Test Case .* passed" "$O/store.log"); [ "$n" -gt 0 ] || die "no purchase test ran"
    echo "STORE OK ($n tests)" ;;
  probes)
    if [ -n "${CI_BASE:-}" ]; then
      # Not for a line of a member list or a scoped line: `layers` judges every probe's names again on those (probes.py --check)
      judged=$(git diff --name-only "$CI_BASE...HEAD" -- $(python3 -I Tools/layer_check/probes.py --judged) Tools/layer_check/PROBES_PASS Tools/ci.sh \
        .github/workflows/probes.yml project.yml LCNext.xcodeproj 'Packages/*/Package.swift' Config) \
        || die "cannot compare with $CI_BASE"
      [ -n "$judged" ] || { echo "PROBES NOT NEEDED: nothing they judge changed since $CI_BASE"; exit 0; }
    fi
    python3 -I Tools/layer_check/probes.py "$O" || die "a probe is red" ;;
  *) echo "usage: ci.sh xcodegen|project|layers|suites|snapshot|store|probes [out dir]"; exit 2 ;;
esac
echo "CI $what GREEN $(( $(date +%s)-t0 ))s, logs in $O"
