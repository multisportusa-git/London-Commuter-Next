#!/bin/bash
# checks.sh <DerivedData>...: the layer checks of record (R-INT, 10 Dec). Tier 1 (seconds): the copy table is current and
# LayerRules is green. Tier 2 (per checked build, minutes): CORE / UI / DEVICE closed world on each build's objects.
# After a move or removal of code: layer_check/closed_world.py --regen <Intermediates of all the builds of record>.
# Builds of record: iOS simulator Debug and iOS device Release, each holding the Watch app and its complication (ci.sh layers).
set -u -o pipefail
here=$(cd "$(dirname "$0")" && pwd); rc=0
judge() {  # <prefix> <closed_world.py arguments>: its verdict; when red, first what it refused
  local out rows; out=$(python3 "$here/layer_check/closed_world.py" "${@:2}" 2>&1) && { tail -1 <<< "$out" | sed "s|^|$1|"; return; }
  rc=1; rows=$(grep -E "^(NOT ALLOWED|CHECK_ERROR|STALE|Traceback)" <<< "$out" | sort -u); head -40 <<< "$rows" | sed "s|^|$1|"
  echo "$1$(tail -1 <<< "$out") ($(grep -c . <<< "$rows") refused names, at most 40 shown)"
}
python3 "$here/gen_copy_table.py" --check || rc=1
(cd "$here/LayerRules" && swift test 2>&1 | grep -E "Executed .* tests?,|^[^ ]+\.swift (imports|uses) " | sort -u | tail -40) || rc=1
"$here/broker_contract.sh" check || rc=1
# Gate 2: the checker counts only after the whole probe set ran on it, and every probe's verdict holds on today's lists
python3 "$here/layer_check/probes.py" --check || rc=1
for dd in "$@"; do
  for c in placement core ui device; do
    judge "$(basename "$dd") " "$dd/Build/Intermediates.noindex" $c
  done
done
[ $# -gt 0 ] && judge "" --stale "${@/%//Build/Intermediates.noindex}"
exit $rc
