#!/usr/bin/env bash
# Add the DNS-01 public resolver arguments without replacing unrelated overrideArgs.
set -euo pipefail
umask 077

name=${CERTMANAGER_NAME:-cluster}
dry_run=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    -h|--help)
      printf 'Usage: %s [--dry-run]\n' "$0"
      printf 'Environment: CERTMANAGER_NAME (default: cluster)\n'
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

if ! command -v oc >/dev/null 2>&1; then
  echo 'oc is required.' >&2
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo 'python3 is required.' >&2
  exit 1
fi

tmp=$(mktemp -d)
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

oc get certmanager "$name" -o json > "$tmp/current.json"
python3 - "$tmp/current.json" > "$tmp/patch.json" <<'PY'
import json
import sys

obj = json.load(open(sys.argv[1], encoding="utf-8"))
controller = obj.setdefault("spec", {}).setdefault("controllerConfig", {})
args = list(controller.get("overrideArgs") or [])
for value in (
    "--dns01-recursive-nameservers=1.1.1.1:53,8.8.8.8:53",
    "--dns01-recursive-nameservers-only",
):
    if value not in args:
        args.append(value)
controller["overrideArgs"] = args
print(json.dumps({"spec": {"controllerConfig": {"overrideArgs": args}}}))
PY

if (( dry_run )); then
  cat "$tmp/patch.json"
else
  oc patch certmanager "$name" --type=merge --patch-file="$tmp/patch.json"
fi
