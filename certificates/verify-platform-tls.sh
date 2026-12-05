#!/usr/bin/env bash
# Verify the public API, console, OAuth, and API backend TLS endpoints.
# Defaults match the recorded demonstration; override with environment variables.
set -euo pipefail

api_host=${API_HOST:-api.demo.redhat.consulting}
apps_domain=${APPS_DOMAIN:-apps.demo.redhat.consulting}
console_host=${CONSOLE_HOST:-console-openshift-console.$apps_domain}
oauth_host=${OAUTH_HOST:-oauth-openshift.$apps_domain}
cafile=${CAFILE:-/etc/pki/tls/certs/ca-bundle.crt}
timeout_seconds=${TIMEOUT_SECONDS:-15}

if ! command -v openssl >/dev/null 2>&1; then
  echo 'openssl is required.' >&2
  exit 1
fi
if [[ ! -r $cafile ]]; then
  echo "CA file is not readable: $cafile" >&2
  exit 1
fi

timeout_cmd=()
if command -v timeout >/dev/null 2>&1; then
  timeout_cmd=(timeout "$timeout_seconds")
fi

probe() {
  local label=$1
  local connect=$2
  local servername=$3
  local hostname=$4

  printf '\n%s: %s\n' "$label" "$connect"
  "${timeout_cmd[@]}" openssl s_client -connect "$connect" -servername "$servername" \
    -verify_hostname "$hostname" -verify_return_error -CAfile "$cafile" \
    -tls1_3 -groups X25519MLKEM768 -brief </dev/null
}

result=0
for endpoint in "$api_host:6443" "$console_host:443" "$oauth_host:443"; do
  host=${endpoint%:*}
  probe 'Endpoint' "$endpoint" "$host" "$host" || result=1
done

backends=()
if [[ -n ${BACKENDS:-} ]]; then
  read -r -a backends <<< "$BACKENDS"
elif command -v oc >/dev/null 2>&1; then
  mapfile -t backends < <(
    oc get endpoints kubernetes -n default \
      -o jsonpath='{range .subsets[*].addresses[*]}{.ip}{"\n"}{end}' |
      sort -u
  )
fi

if (( ${#backends[@]} == 0 )); then
  echo 'No API backends found. Set BACKENDS to a space-separated IP list.' >&2
  result=1
else
  for ip in "${backends[@]}"; do
    probe 'API backend' "$ip:6443" "$api_host" "$api_host" || result=1
  done
fi

exit "$result"
