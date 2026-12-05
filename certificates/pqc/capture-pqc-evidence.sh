#!/usr/bin/env bash
# Capture positive and negative ML-DSA evidence for the passthrough Route.
# Defaults match the recorded demonstration; override with environment variables.
set -euo pipefail
umask 077

namespace=${NAMESPACE:-pqc-poc}
route_name=${ROUTE_NAME:-pqc-poc}
host=${PQC_HOST:-pqc-poc.apps.demo.redhat.consulting}
script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
base=${EVIDENCE_ROOT:-$(cd -- "$script_dir/../.." && pwd)}
pqc_dir=${PQC_DIR:-$script_dir}
ca=${CA_FILE:-$pqc_dir/private/ca.crt}
leaf=${LEAF_FILE:-}
dest=${DEST:-$base/pqc-verified-$(date -u +%Y%m%dT%H%M%SZ)}
timeout_seconds=${TIMEOUT_SECONDS:-20}

if ! command -v oc >/dev/null 2>&1; then
  echo 'oc is required.' >&2
  exit 1
fi
if ! command -v openssl >/dev/null 2>&1; then
  echo 'openssl is required.' >&2
  exit 1
fi

if [[ -z $leaf ]]; then
  issued_dir=$(ls -dt "$pqc_dir"/private/issuance.* 2>/dev/null | head -1 || true)
  leaf=${issued_dir:+$issued_dir/server.crt}
fi

if [[ ! -s $ca ]]; then
  echo "CA file not found: $ca" >&2
  exit 1
fi
if [[ -z $leaf || ! -s $leaf ]]; then
  echo 'Leaf not found. Run issue-certificate.sh or set LEAF_FILE.' >&2
  exit 1
fi

timeout_cmd=()
if command -v timeout >/dev/null 2>&1; then
  timeout_cmd=(timeout "$timeout_seconds")
fi

mkdir -p "$dest"

cp "$ca" "$leaf" "$dest"/
openssl x509 -in "$leaf" -text -noout > "$dest/server-cert-details.txt" 2>&1
openssl x509 -in "$ca" -text -noout > "$dest/ca-cert-details.txt" 2>&1
openssl x509 -in "$leaf" -noout -fingerprint -sha256 > "$dest/server-fingerprint.txt"
openssl x509 -in "$ca" -noout -fingerprint -sha256 > "$dest/ca-fingerprint.txt"

{
  printf 'UTC: %s\n' "$(date -u +%FT%TZ)"
  if [[ -r /etc/os-release ]]; then
    printf '\n/etc/os-release:\n'
    cat /etc/os-release
  fi
  if [[ -r /etc/redhat-release ]]; then
    printf '\n/etc/redhat-release:\n'
    cat /etc/redhat-release
  fi
  printf '\nopenssl version -a:\n'
  openssl version -a
  if command -v update-crypto-policies >/dev/null 2>&1; then
    printf '\nupdate-crypto-policies --show:\n'
    update-crypto-policies --show
  else
    printf '\nupdate-crypto-policies: not installed\n'
  fi
  printf '\nopenssl list -providers:\n'
  openssl list -providers
  printf '\nopenssl list -signature-algorithms:\n'
  openssl list -signature-algorithms
  printf '\nopenssl list -tls-groups -tls1_3:\n'
  openssl list -tls-groups -tls1_3
} > "$dest/client-environment.txt" 2>&1

oc -n "$namespace" get deployment,svc,route,pods -o wide > "$dest/workload.txt" 2>&1
oc -n "$namespace" get route "$route_name" -o yaml > "$dest/route.yaml" 2>&1
oc -n "$namespace" get imagestream pqc-tls -o yaml > "$dest/imagestream.yaml" 2>&1
oc -n "$namespace" get pods \
  -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.containerStatuses[0].imageID}{"\n"}{end}' \
  > "$dest/image-digests.txt" 2>&1

# The recorded client did not offer ML-DSA in its default TLS signature set.
# Name the signature algorithm explicitly for the positive test.
if "${timeout_cmd[@]}" openssl s_client -connect "$host:443" \
  -servername "$host" -verify_hostname "$host" \
  -CAfile "$ca" -verify_return_error -tls1_3 \
  -groups X25519MLKEM768 -sigalgs mldsa65 \
  < /dev/null > "$dest/live-tls-mldsa.txt" 2>&1; then
  printf 'mldsa-verify-exit=0\n' > "$dest/live-tls-mldsa-exit.txt"
else
  rc=$?
  printf 'mldsa-verify-exit=%s\n' "$rc" > "$dest/live-tls-mldsa-exit.txt"
  echo "ML-DSA verification failed with exit $rc; see $dest/live-tls-mldsa.txt" >&2
  exit "$rc"
fi

# Negative control: capture the default TLS signature-algorithm offer. This is
# environment-specific. A success means the client now offers ML-DSA by default.
set +e
"${timeout_cmd[@]}" openssl s_client -connect "$host:443" \
  -servername "$host" -verify_hostname "$host" \
  -CAfile "$ca" -verify_return_error -tls1_3 \
  -groups X25519MLKEM768 \
  < /dev/null > "$dest/live-tls-default-client.txt" 2>&1
rc=$?
set -e
printf 'default-client-exit=%s\n' "$rc" > "$dest/live-tls-default-client-exit.txt"
negative_ok=1
if (( rc == 0 )); then
  echo 'error: the default client completed the handshake; the negative control was not reproduced.' >&2
  echo 'Record the client environment and update the expected result before publishing.' >&2
  negative_ok=0
fi

date -u +%FT%TZ > "$dest/completed-utc.txt"
(cd "$dest"; find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
printf 'Evidence: %s\n' "$dest"
if (( ! negative_ok )); then
  exit 1
fi
