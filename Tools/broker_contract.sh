#!/bin/bash
# The broker's recorded answers (its repo's contract/<level>/), copied here at one commit and held by sha256.
#   broker_contract.sh copy <broker clone> <commit>   take the fixtures of that commit and write the pin
#   broker_contract.sh check                          the files here are exactly the pinned ones (ci.sh, seconds)
# broker/*.json: the previous contract (level 1), and the answers only the current one has. broker/2/: the current one.
set -euo pipefail
cd "$(dirname "$0")/../Packages/LCCore/Tests/DomainTests/Fixtures/broker"
case "${1:-}" in
  copy)
    commit=$(git -C "$2" rev-parse --verify "$3^{commit}"); t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
    git -C "$2" archive "$commit" contract | tar -x -C "$t"
    rm -rf ./*.json 2; cp "$t"/contract/2/*.json .; cp "$t"/contract/1/*.json .; cp -R "$t/contract/2" 2
    { echo "# broker commit $commit"; find . -name '*.json' | LC_ALL=C sort | xargs shasum -a 256; } > PIN ;;
  check)
    shasum -a 256 -c PIN --quiet
    [ "$(find . -name '*.json' | wc -l)" -eq "$(grep -vc '^#' PIN)" ] || { echo "broker fixtures: a file is not in the pin"; exit 1; }
    echo "broker fixtures: $(head -1 PIN)" ;;
  *) sed -n '2,5p' "$0"; exit 2 ;;
esac
