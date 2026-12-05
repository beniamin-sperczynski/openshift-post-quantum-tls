#!/usr/bin/env bash
# Issue a new ML-DSA leaf, update the TLS Secret, and restart the diagnostic server.
set -euo pipefail
umask 077

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
namespace=${NAMESPACE:-pqc-poc}
secret_name=${SECRET_NAME:-pqc-poc-tls}
deployment_name=${DEPLOYMENT_NAME:-pqc-poc}
timeout_seconds=${ROLLOUT_TIMEOUT_SECONDS:-300}

if ! command -v oc >/dev/null 2>&1; then
  echo 'oc is required.' >&2
  exit 1
fi

output=$(bash "$script_dir/issue-certificate.sh")
printf '%s\n' "$output"
issued_dir=$(printf '%s\n' "$output" |
  sed -n 's/^Certificate directory: //p' | tail -n 1)

if [[ -z $issued_dir || ! -s $issued_dir/server.crt || ! -s $issued_dir/server.key ]]; then
  echo 'Could not find the issued certificate and key.' >&2
  exit 1
fi

oc -n "$namespace" create secret generic "$secret_name" --type=kubernetes.io/tls \
  --from-file=tls.crt="$issued_dir/server.crt" \
  --from-file=tls.key="$issued_dir/server.key" \
  --dry-run=client -o yaml | oc apply -f -
oc -n "$namespace" rollout restart "deployment/$deployment_name"
oc -n "$namespace" rollout status "deployment/$deployment_name" --timeout="${timeout_seconds}s"
printf 'Renewed %s/%s from %s\n' "$namespace" "$secret_name" "$issued_dir"
