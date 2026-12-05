#!/usr/bin/env bash
# Read-only cluster and TLS evidence collection. Run on the connected bastion.
set -euo pipefail
umask 077
root=${1:-"baseline-$(date -u +%Y%m%dT%H%M%SZ)"}
api_host=${API_HOST:-api.demo.redhat.consulting}
apps_domain=${APPS_DOMAIN:-apps.demo.redhat.consulting}
console_host=${CONSOLE_HOST:-console-openshift-console.$apps_domain}
pqc_host=${PQC_HOST:-pqc-poc.$apps_domain}
mkdir -- "$root" # Refuse to overwrite an existing capture.
root=$(cd -- "$root" && pwd)
report="$root/SUMMARY.txt"
printf 'OpenShift TLS baseline\nUTC: %s\n\n' "$(date -u +%FT%TZ)" > "$report"
printf 'Starting claim: self-signed/private certificates, not PQC ready.\nThe captures below show what the endpoints actually do.\n\n' >> "$report"
command -v timeout >/dev/null || { echo 'GNU timeout is required.' >&2; exit 1; }
capture() {
  local name=$1 rc=0
  shift
  { printf 'UTC: %s\nCommand:' "$(date -u +%FT%TZ)"; printf ' %q' "$@"; printf '\n\n'; } > "$root/$name.txt"
  timeout 25 "$@" >> "$root/$name.txt" 2>&1 < /dev/null || rc=$?
  printf '\nExit status: %s\n' "$rc" >> "$root/$name.txt"
  printf '%s: exit=%s\n' "$name" "$rc" >> "$report"
}
if command -v oc >/dev/null; then
  capture client-version oc version --client
  capture cluster-endpoint oc whoami --show-server
  capture cluster-version oc --request-timeout=20s get clusterversion version -o yaml
  capture operators oc --request-timeout=20s get clusteroperators -o yaml
  capture nodes oc --request-timeout=20s get nodes -o wide
  capture apiserver oc --request-timeout=20s get apiserver cluster -o yaml
  capture ingresscontroller oc --request-timeout=20s -n openshift-ingress-operator get ingresscontroller default -o yaml
  capture ingress-config oc --request-timeout=20s get ingress.config.openshift.io cluster -o yaml
  capture feature-gates oc --request-timeout=20s get featuregate cluster -o yaml
  capture cert-manager oc --request-timeout=20s -n cert-manager get deployments -o wide
  capture certificates oc --request-timeout=20s get certificates.cert-manager.io -A -o wide
  # Never capture inline Route TLS keys or arbitrary annotations.
  capture pqc-route oc --request-timeout=20s -n pqc-poc get route pqc-poc -o 'custom-columns=NAME:.metadata.name,HOST:.spec.host,SERVICE:.spec.to.name,TERMINATION:.spec.tls.termination'
else
  printf 'Cluster configuration: NOT CAPTURED (oc unavailable).\n' >> "$report"
fi
if command -v openssl >/dev/null; then
  capture os-release cat /etc/os-release
  if [[ -r /etc/redhat-release ]]; then
    capture redhat-release cat /etc/redhat-release
  fi
  capture openssl-version openssl version -a
  if command -v update-crypto-policies >/dev/null; then
    capture client-policy update-crypto-policies --show
  fi
  capture client-groups openssl list -tls-groups -tls1_3
  capture client-signatures openssl list -signature-algorithms
  for endpoint in "$api_host:6443" "$console_host:443" "$pqc_host:443"; do
    host=${endpoint%:*}
    label=$host
    if command -v getent >/dev/null; then
      capture "$label-dns" getent ahosts "$host"
    elif command -v nslookup >/dev/null; then
      capture "$label-dns" nslookup "$host"
    fi
    # Continue through trust errors to observe the certificate and negotiated TLS.
    capture "$label-presented" openssl s_client -connect "$endpoint" -servername "$host" -showcerts
    if ! grep -q 'BEGIN CERTIFICATE' "$root/$label-presented.txt"; then
      printf '%s: no peer certificate captured; TLS/PQC state UNKNOWN.\n' "$host" >> "$report"
      continue
    fi
    awk -v prefix="$root/$label-cert" '/-----BEGIN CERTIFICATE-----/{n++;active=1} active{print > (prefix "-" n ".pem")} /-----END CERTIFICATE-----/{close(prefix "-" n ".pem");active=0}' "$root/$label-presented.txt"
    for cert in "$root/$label-cert-"*.pem; do
      capture "$(basename "$cert" .pem)-details" openssl x509 -in "$cert" -noout -subject -issuer -dates -fingerprint -sha256 -text
    done
    # Trust is assessed separately against this host's OpenSSL trust store.
    capture "$label-trust" openssl s_client -connect "$endpoint" -servername "$host" -verify_hostname "$host" -verify_return_error
    capture "$label-tls13" openssl s_client -connect "$endpoint" -servername "$host" -tls1_3 -brief
    # Explicitly test the hybrid group. Local unsupported-group errors are not
    # evidence of server rejection. Trust errors alone do not negate negotiation.
    capture "$label-hybrid" openssl s_client -connect "$endpoint" -servername "$host" -tls1_3 -groups X25519MLKEM768 -brief
    printf '\n%s: negotiated TLS evidence (see full transcripts):\n' "$host" >> "$report"
    grep -Eh 'Protocol|Cipher|Signature|signature|Peer signing|Server Temp Key|Negotiated TLS1.3 group|Verification|verify error|error:|CONNECTION ESTABLISHED' \
      "$root/$label-tls13.txt" "$root/$label-hybrid.txt" >> "$report" || true
  done
else
  printf 'TLS evidence: NOT CAPTURED (openssl unavailable).\n' >> "$report"
fi
cat >> "$report" <<'EOF'

Interpretation:
- A certificate type does not limit the key-exchange group. An RSA certificate
  can still use ML-KEM.
- A subject that equals its issuer is not proof of a self-signature. Check the
  chain.
- A privately issued leaf is not necessarily self-signed.
- A trust error applies to this client trust store, not every client.
- A failed check can come from DNS, routing, authentication, timeout, or missing
  client support. Read the transcript and exit code.
- These probes show the TLS terminator reached from this host. A load balancer
  can be different.
- The console hostname uses the default ingress certificate. A Route certificate
  can override it. Check the IngressController configuration.
- The pqc-poc namespace is absent before deployment. That is expected.
- No Secrets, tokens, private keys, or kubeconfig data are collected.
EOF
printf '\nCompleted UTC: %s\n' "$(date -u +%FT%TZ)" >> "$report"
if command -v sha256sum >/dev/null; then
  (cd "$root"; find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
fi
printf 'Capture saved to %s\n' "$root"
