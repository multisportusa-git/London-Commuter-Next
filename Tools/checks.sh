#!/bin/bash
# checks.sh <DerivedData>...: the layer checks of record (R-INT, 10 Dec). Tier 1 (seconds): the copy table is current and
# LayerRules is green. Tier 2 (per checked build, minutes): CORE / UI / DEVICE closed world on each build's objects.
# Builds of record: iOS simulator Debug, iOS device Release (generic/platform=iOS, CODE_SIGNING_ALLOWED=NO), watchOS sim Debug.
set -u -o pipefail
here=$(cd "$(dirname "$0")" && pwd); rc=0
python3 "$here/gen_copy_table.py" --check || rc=1
(cd "$here/LayerRules" && swift test 2>&1 | grep -E "Executed .* tests" | tail -1) || rc=1
# Gate 2: the checker and its lists count only after the probe set ran on them (tools_hash.py, PROBES_PASS)
want=$(cat "$here/layer_check/PROBES_PASS" 2>/dev/null); have=$(python3 "$here/layer_check/tools_hash.py")
[ "$want" = "$have" ] && echo "PROBES STAMP OK" || { echo "CHECK_ERROR: checker or lists changed since the last PROBES PASS (run the probes)"; rc=1; }
for dd in "$@"; do
  for c in placement core ui device; do
    python3 "$here/layer_check/closed_world.py" "$dd/Build/Intermediates.noindex" $c | tail -1 | sed "s|^|$(basename "$dd") |" || rc=1
  done
done
[ $# -gt 0 ] && { python3 "$here/layer_check/closed_world.py" --stale $(for dd in "$@"; do echo "$dd/Build/Intermediates.noindex"; done) | tail -1 || rc=1; }
exit $rc
