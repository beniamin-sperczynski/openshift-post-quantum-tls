#!/usr/bin/env bash
# Exercise cert-manager renewal for the disposable staging Certificate.
# This does not test the API or ingress hot-reload path.
set -euo pipefail
umask 077

namespace=${NAMESPACE:-cert-manager}
certificate=${CERTIFICATE:-letsencrypt-dns-check}
timeout_seconds=${TIMEOUT_SECONDS:-600}
api_host=${API_HOST:-api.demo.redhat.consulting}
cafile=${CAFILE:-}

if ! command -v oc >/dev/null 2>&1; then
  echo 'oc is required.' >&2
  exit 1
fi
if ! command -v openssl >/dev/null 2>&1; then
  echo 'openssl is required.' >&2
  exit 1
fi

issuer=$(oc -n "$namespace" get certificate "$certificate" \
  -o jsonpath='{.spec.issuerRef.name}')
case "$issuer" in
  *staging*) ;;
  *)
    echo "Refusing to renew $namespace/$certificate: issuer '$issuer' is not a staging issuer." >&2
    exit 1
    ;;
esac

secret=$(oc -n "$namespace" get certificate "$certificate" -o jsonpath='{.spec.secretName}')
if [[ -z $secret ]]; then
  echo "Certificate $namespace/$certificate has no secretName." >&2
  exit 1
fi

tmp=$(mktemp -d)
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

extract_cert() {
  oc -n "$namespace" get secret "$secret" -o jsonpath='{.data.tls\.crt}' | base64 -d
}

serial_before=$(extract_cert | openssl x509 -noout -serial)
fingerprint_before=$(extract_cert | openssl x509 -noout -fingerprint -sha256)
printf 'Before: %s %s\n' "$serial_before" "$fingerprint_before"

# Deleting the disposable Secret is a portable renewal trigger.
oc -n "$namespace" delete secret "$secret" --ignore-not-found=true --wait=true
oc -n "$namespace" wait --for=condition=Ready "certificate/$certificate" \
  --timeout="${timeout_seconds}s"

deadline=$((SECONDS + timeout_seconds))
while :; do
  if oc -n "$namespace" get secret "$secret" >/dev/null 2>&1; then
    serial_after=$(extract_cert | openssl x509 -noout -serial)
    if [[ $serial_after != "$serial_before" ]]; then
      break
    fi
  fi
  if (( SECONDS >= deadline )); then
    echo 'Timed out waiting for a renewed certificate serial.' >&2
    exit 1
  fi
  sleep 5
done

extract_cert > "$tmp/tls.crt"
fingerprint_after=$(openssl x509 -in "$tmp/tls.crt" -noout -fingerprint -sha256)
printf 'After:  %s %s\n' "$serial_after" "$fingerprint_after"
openssl x509 -in "$tmp/tls.crt" -noout -checkhost "$api_host" -subject -issuer -dates

if [[ -n $cafile ]]; then
  openssl verify -CAfile "$cafile" -untrusted "$tmp/tls.crt" \
    -purpose sslserver -verify_hostname "$api_host" "$tmp/tls.crt"
else
  echo 'Chain verification skipped. Set CAFILE to the staging root bundle to verify it.'
fi

printf 'Staging renewal issuance completed for %s/%s.\n' "$namespace" "$certificate"
printf 'This test does not prove API or ingress hot reload.\n'
