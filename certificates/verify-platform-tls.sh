#!/usr/bin/env bash
set -euo pipefail
result=0
for endpoint in api.demo.redhat.consulting:6443 console-openshift-console.apps.demo.redhat.consulting:443 oauth-openshift.apps.demo.redhat.consulting:443; do
  host=${endpoint%:*}
  printf '\nEndpoint: %s\n' "$endpoint"
  timeout 15 openssl s_client -connect "$endpoint" -servername "$host" \
    -verify_hostname "$host" -verify_return_error -CAfile /etc/pki/tls/certs/ca-bundle.crt \
    -tls1_3 -groups X25519MLKEM768 -brief </dev/null || result=1
done
for ip in 203.0.113.11 203.0.113.12 203.0.113.13; do
  printf '\nAPI backend: %s\n' "$ip"
  timeout 15 openssl s_client -connect "$ip:6443" -servername api.demo.redhat.consulting \
    -verify_hostname api.demo.redhat.consulting -verify_return_error \
    -CAfile /etc/pki/tls/certs/ca-bundle.crt -tls1_3 -groups X25519MLKEM768 -brief </dev/null || result=1
done
exit "$result"
