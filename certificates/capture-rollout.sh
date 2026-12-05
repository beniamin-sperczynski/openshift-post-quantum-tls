#!/usr/bin/env bash
# Capture post-change cluster state and public endpoint verification.
# Defaults match the recorded demonstration; override with environment variables.
set -euo pipefail
umask 077

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
root=${EVIDENCE_ROOT:-$script_dir}
source_dir=${SOURCE_DIR:-$root}
dest=${DEST:-$root/verified-$(date -u +%Y%m%dT%H%M%SZ)}
verify_script=${VERIFY_SCRIPT:-$script_dir/verify-platform-tls.sh}
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/config}

if ! command -v oc >/dev/null 2>&1; then
  echo 'oc is required.' >&2
  exit 1
fi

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
bash "$verify_script" > "$dest/live-tls.txt" 2>&1

for file in api-letsencrypt-public-chain.pem ingress-letsencrypt-public-chain.pem staging-success.yaml; do
  if [[ -e "$source_dir/$file" ]]; then
    cp "$source_dir/$file" "$dest/"
  fi
done

date -u +%FT%TZ > "$dest/completed-utc.txt"
(cd "$dest"; find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
printf 'Evidence: %s\n' "$dest"
