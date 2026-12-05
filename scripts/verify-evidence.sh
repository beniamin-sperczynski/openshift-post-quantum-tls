#!/usr/bin/env bash
# Verify every published evidence manifest and its recorded manifest hash.
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"

declare -A expected=(
  [baseline-20261205T104913Z]=D1E707902FAC14DE1FF6DC2342F65DD47F60CFEFB50E7A29E7AED64282C9D818
  [verified-20261205T123145Z]=3548DBDEECDE986122FAC4674ED52928CEBE6397B7808B644CAB2A5C5E9BB296
  [pqc-verified-20261205T123920Z]=FD68D0778E3DD63818C2CAAAD6D6265EFD769ED16EF386A568AE2A91BD7C4A7E
)

status=0
for directory in "${!expected[@]}"; do
  path="certificates/$directory"
  if [[ ! -f $path/SHA256SUMS ]]; then
    echo "missing manifest: $path/SHA256SUMS" >&2
    status=1
    continue
  fi
  if ! (cd "$path" && sha256sum -c SHA256SUMS >/dev/null); then
    echo "content mismatch in $path" >&2
    status=1
    continue
  fi
  actual=$(sha256sum "$path/SHA256SUMS" | awk '{print toupper($1)}')
  if [[ $actual != "${expected[$directory]}" ]]; then
    echo "manifest hash mismatch for $path" >&2
    echo "  expected ${expected[$directory]}" >&2
    echo "  found    $actual" >&2
    status=1
    continue
  fi
  echo "ok $path"
done

exit "$status"
