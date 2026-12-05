#!/usr/bin/env bash
set -uo pipefail
umask 077
export KUBECONFIG=/home/admin/.kube/config
base=/home/admin/certificate-rollout
pqc=$base/pqc
ca=$pqc/private/ca.crt
issued_dir=$(ls -dt "$pqc"/private/issuance.* 2>/dev/null | head -1)
leaf=${issued_dir:-$pqc/private}/server.crt
dest=$base/pqc-verified-$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$dest"

cp "$ca" "$leaf" "$dest"/
openssl x509 -in "$leaf" -text -noout > "$dest/server-cert-details.txt" 2>&1
openssl x509 -in "$ca" -text -noout > "$dest/ca-cert-details.txt" 2>&1
openssl x509 -in "$leaf" -noout -fingerprint -sha256 > "$dest/server-fingerprint.txt"
openssl x509 -in "$ca" -noout -fingerprint -sha256 > "$dest/ca-fingerprint.txt"

oc -n pqc-poc get deployment,svc,route,pods -o wide > "$dest/workload.txt" 2>&1
oc -n pqc-poc get route pqc-poc -o yaml > "$dest/route.yaml" 2>&1
oc -n pqc-poc get imagestream pqc-tls -o yaml > "$dest/imagestream.yaml" 2>&1
oc -n pqc-poc get pods -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.containerStatuses[0].imageID}{"\n"}{end}' > "$dest/image-digests.txt" 2>&1

# RHEL's default crypto policy does not offer ML-DSA, so name it explicitly.
openssl s_client -connect pqc-poc.apps.demo.redhat.consulting:443 \
  -servername pqc-poc.apps.demo.redhat.consulting \
  -verify_hostname pqc-poc.apps.demo.redhat.consulting \
  -CAfile "$ca" -verify_return_error -tls1_3 \
  -groups X25519MLKEM768 -sigalgs mldsa65 \
  < /dev/null > "$dest/live-tls-mldsa.txt" 2>&1
printf 'mldsa-verify-exit=%s\n' "$?" > "$dest/live-tls-mldsa-exit.txt"

# Negative control: default client signature algorithms lack ML-DSA here.
openssl s_client -connect pqc-poc.apps.demo.redhat.consulting:443 \
  -servername pqc-poc.apps.demo.redhat.consulting -tls1_3 \
  -groups X25519MLKEM768 \
  < /dev/null > "$dest/live-tls-default-client.txt" 2>&1
printf 'default-client-exit=%s\n' "$?" > "$dest/live-tls-default-client-exit.txt"

date -u +%FT%TZ > "$dest/completed-utc.txt"
(cd "$dest"; find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
printf 'Evidence: %s\n' "$dest"
