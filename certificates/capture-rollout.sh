#!/usr/bin/env bash
set -euo pipefail
umask 077
export KUBECONFIG=/home/admin/.kube/config
dest="/home/admin/certificate-rollout/verified-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir "$dest"
oc get clusteroperators -o wide > "$dest/operators.txt"
oc get nodes -o wide > "$dest/nodes.txt"
oc get apiserver cluster -o yaml > "$dest/apiserver.yaml"
oc -n openshift-ingress-operator get ingresscontroller default -o yaml > "$dest/ingresscontroller.yaml"
oc get certificates -A -o yaml > "$dest/certificates.yaml"
oc get clusterissuer letsencrypt-cloudflare -o yaml > "$dest/issuer.yaml"
oc get certmanager cluster -o yaml > "$dest/cert-manager.yaml"
oc -n cert-manager-operator get subscription,installplan,csv -o wide > "$dest/operator-installation.txt"
oc get kubeapiserver cluster -o json > "$dest/kubeapiserver-status.json"
bash /home/admin/certificate-rollout/verify-platform-tls.sh > "$dest/live-tls.txt" 2>&1
cp /home/admin/certificate-rollout/api-letsencrypt-public-chain.pem "$dest/"
cp /home/admin/certificate-rollout/ingress-letsencrypt-public-chain.pem "$dest/"
cp /home/admin/certificate-rollout/staging-success.yaml "$dest/"
date -u +%FT%TZ > "$dest/completed-utc.txt"
(cd "$dest"; find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
printf 'Evidence: %s\n' "$dest"
