#!/usr/bin/env bash
# Build the diagnostic image and deploy it by immutable digest.
# Requires oc and a configured internal image registry (or IMAGE_REFERENCE).
set -euo pipefail
umask 077

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
namespace=${NAMESPACE:-pqc-poc}
image_tag=${IMAGE_TAG:-latest}
image_reference=${IMAGE_REFERENCE:-}
timeout_seconds=${ROLLOUT_TIMEOUT_SECONDS:-300}

if ! command -v oc >/dev/null 2>&1; then
  echo 'oc is required.' >&2
  exit 1
fi

if [[ -z $image_reference ]]; then
  if ! oc get namespace "$namespace" >/dev/null 2>&1; then
    oc create namespace "$namespace"
  fi

  if ! oc -n "$namespace" get buildconfig pqc-tls >/dev/null 2>&1; then
    oc -n "$namespace" new-build --name=pqc-tls --binary --strategy=docker \
      --to="pqc-tls:${image_tag}"
  fi

  oc -n "$namespace" start-build pqc-tls \
    --from-dir="$script_dir/container" --follow --wait

  image_reference=$(oc -n "$namespace" get imagestreamtag "pqc-tls:${image_tag}" \
    -o jsonpath='{.image.dockerImageReference}')
fi

case "$image_reference" in
  *@sha256:*) ;;
  *)
    echo "Image reference is not digest-pinned: $image_reference" >&2
    exit 1
    ;;
esac

# Apply the manifest with the resolved digest without editing the checked-in file.
sed "s|^\( *image: \).*|\1${image_reference}|" "$script_dir/workload.yaml" |
  oc apply -f -
oc -n "$namespace" rollout status deployment/pqc-poc --timeout="${timeout_seconds}s"
printf 'Deployed image: %s\n' "$image_reference"
