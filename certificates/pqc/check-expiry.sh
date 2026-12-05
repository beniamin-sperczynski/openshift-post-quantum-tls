#!/usr/bin/env bash
# Report remaining ML-DSA CA and leaf validity.
# Exit 0 is healthy, 1 is a warning, and 2 is missing or critical.
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
ca=${CA_FILE:-$script_dir/private/ca.crt}
leaf=${LEAF_FILE:-}
warn_days=${WARN_DAYS:-45}
critical_days=${CRITICAL_DAYS:-14}

if [[ -z $leaf ]]; then
  issued_dir=$(ls -dt "$script_dir"/private/issuance.* 2>/dev/null | head -1 || true)
  leaf=${issued_dir:+$issued_dir/server.crt}
fi

if [[ ! $warn_days =~ ^[0-9]+$ ]] || [[ ! $critical_days =~ ^[0-9]+$ ]]; then
  echo 'WARN_DAYS and CRITICAL_DAYS must be non-negative integers.' >&2
  exit 2
fi

status=0
check() {
  local label=$1
  local file=$2
  local end
  local end_epoch
  local now_epoch
  local days

  if [[ -z $file || ! -s $file ]]; then
    printf '%s: missing %s\n' "$label" "${file:-<unset>}" >&2
    return 2
  fi
  end=$(openssl x509 -in "$file" -noout -enddate | cut -d= -f2)
  end_epoch=$(date -d "$end" +%s)
  now_epoch=$(date +%s)
  days=$(( (end_epoch - now_epoch) / 86400 ))
  printf '%s: %s days remaining (expires %s)\n' "$label" "$days" "$end"
  if (( days < critical_days )); then
    return 2
  fi
  if (( days < warn_days )); then
    return 1
  fi
  return 0
}

run_check() {
  local rc=0
  check "$@" || rc=$?
  if (( rc > status )); then
    status=$rc
  fi
}

run_check 'CA' "$ca"
run_check 'Leaf' "$leaf"
exit "$status"
