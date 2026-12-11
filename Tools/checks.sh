#!/bin/bash
# checks.sh <DerivedData>...: the layer checks of record (R-INT, 10 Dec). Tier 1 (seconds): the copy table is current and
# LayerRules is green. Tier 2 (per checked build, minutes): CORE / UI / DEVICE closed world on each build's objects.
# After a move or removal of code: layer_check/closed_world.py --regen <Intermediates of all the builds of record>.
# Builds of record: iOS simulator Debug, iOS device Release (generic/platform=iOS, CODE_SIGNING_ALLOWED=NO), watchOS sim Debug.
set -u -o pipefail
here=$(cd "$(dirname "$0")" && pwd); rc=0
python3 "$here/gen_copy_table.py" --check || rc=1
(cd "$here/LayerRules" && swift test 2>&1 | grep -E "Executed .* tests" | tail -1) || rc=1
# Gate 2: the checker counts only after the whole probe set ran on it, and every probe's verdict holds on today's lists
python3 "$here/layer_check/probes.py" --check || rc=1
for dd in "$@"; do
  for c in placement core ui device; do
    python3 "$here/layer_check/closed_world.py" "$dd/Build/Intermediates.noindex" $c | tail -1 | sed "s|^|$(basename "$dd") |" || rc=1
  done
done
[ $# -gt 0 ] && { python3 "$here/layer_check/closed_world.py" --stale $(for dd in "$@"; do echo "$dd/Build/Intermediates.noindex"; done) | tail -1 || rc=1; }
exit $rc
