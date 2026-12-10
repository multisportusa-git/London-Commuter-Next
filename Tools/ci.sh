#!/bin/bash
# ci.sh <project|layers|suites|snapshot|probes> [out dir]: the one script behind each workflow in .github/workflows; the
# same command runs on this Mac. The workflows only check out and call it.
#   project   generate LCNext.xcodeproj from project.yml; red if the committed project was not equal (then commit the new one)
#   layers    project, the three builds of record from clean, the words table, LayerRules, CORE / UI / DEVICE (checks.sh)
#   suites    the per-PR suites (core in three zones, apple); no snapshot
#   snapshot  the snapshot suite (nightly)
#   probes    the checker's probes. With CI_BASE set (a PR), only when the PR touches what they judge: the job itself always
#             runs, because a required check whose workflow is skipped by a path filter stays pending and blocks the PR
set -u -o pipefail
XCODE="Xcode 27.2"; XCODEGEN=2.45.4      # pinned: the versions the committed project and the reviewed lists were made with
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 1
what=${1:-}; O=${2:-$(mktemp -d)}; mkdir -p "$O"; O=$(cd "$O" && pwd); t0=$(date +%s)
die() { echo "CI $what RED: $*"; exit 1; }
[ "$(xcodebuild -version | head -1)" = "$XCODE" ] || die "needs $XCODE, found $(xcodebuild -version 2>&1 | head -1)"

project() {
  [ "$(xcodegen --version)" = "Version: $XCODEGEN" ] || die "needs xcodegen $XCODEGEN, found $(xcodegen --version 2>&1)"
  rm -rf "$O/committed.xcodeproj"; cp -R LCNext.xcodeproj "$O/committed.xcodeproj" || die "no committed project"
  xcodegen generate > "$O/xcodegen.log" 2>&1 || die "xcodegen failed, see $O/xcodegen.log"
  diff -r -x xcuserdata "$O/committed.xcodeproj" LCNext.xcodeproj > "$O/project.diff" \
    || { head -20 "$O/project.diff"; die "the committed project differs from project.yml; it is now regenerated: commit it"; }
  echo "PROJECT OK (committed = generated)"
}
build() {  # <name> <scheme> <configuration> <destination> [setting]...: from clean, unsigned
  local n=$1 rc t; t=$(date +%s); rm -rf "$O/$n"
  xcodebuild build -project LCNext.xcodeproj -scheme "$2" -configuration "$3" -destination "$4" -derivedDataPath "$O/$n" \
    CODE_SIGNING_ALLOWED=NO "${@:5}" > "$O/$n.log" 2>&1; rc=$?
  echo "BUILD $n exit $rc $(( $(date +%s)-t ))s"
  [ $rc -eq 0 ] || { grep -E 'error:' "$O/$n.log" | sort -u | head -20; die "build $n failed, see $O/$n.log"; }
}
case $what in
  project) project ;;
  layers)
    project
    build ios_debug LCNext Debug 'generic/platform=iOS Simulator' ARCHS=arm64   # the reviewed lists are from arm64
    build ios_release LCNext Release 'generic/platform=iOS'
    build watch_debug LCNextWatch Debug 'generic/platform=watchOS Simulator'
    bash Tools/checks.sh "$O/ios_debug" "$O/ios_release" "$O/watch_debug" || die "a layer check is red" ;;
  suites) bash Tools/suites.sh "$O" core apple || die "a suite is red" ;;
  snapshot) bash Tools/suites.sh "$O" snapshot || die "the snapshot suite is red" ;;
  probes)
    if [ -n "${CI_BASE:-}" ]; then
      judged=$(git diff --name-only "$CI_BASE...HEAD" -- Tools project.yml LCNext.xcodeproj 'Packages/*/Package.swift' Config .github) \
        || die "cannot compare with $CI_BASE"
      [ -n "$judged" ] || { echo "PROBES NOT NEEDED: nothing they judge changed since $CI_BASE"; exit 0; }
    fi
    python3 -I Tools/layer_check/probes.py "$O" || die "a probe is red" ;;
  *) echo "usage: ci.sh project|layers|suites|snapshot|probes [out dir]"; exit 2 ;;
esac
echo "CI $what GREEN $(( $(date +%s)-t0 ))s, logs in $O"
