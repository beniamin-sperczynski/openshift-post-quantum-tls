#!/usr/bin/env python3
"""Fail on YAML that does not parse, and on missing Kubernetes essentials."""

from __future__ import annotations

import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent

# Files that must contain at least one Kubernetes object.
MANIFESTS = {
    "certificates/operator.yaml",
    "certificates/issuers.yaml",
    "certificates/platform-certificates.yaml",
    "certificates/staging-check.yaml",
    "certificates/pqc/workload.yaml",
}

# Minimal schema expectations for the object kinds that this repository ships.
REQUIRED_FIELDS = {
    "Certificate": (("spec", "secretName"), ("spec", "issuerRef"), ("spec", "dnsNames")),
    "ClusterIssuer": (("spec", "acme"),),
    "Deployment": (("spec", "selector"), ("spec", "template")),
    "Route": (("spec", "to"), ("spec", "tls")),
    "Service": (("spec", "ports"),),
    "Subscription": (("spec", "name"), ("spec", "source"), ("spec", "channel")),
}


def dig(document: dict, path: tuple[str, ...]) -> bool:
    current = document
    for key in path:
        if not isinstance(current, dict) or key not in current:
            return False
        current = current[key]
    return True


def yaml_files() -> list[Path]:
    files = []
    for path in ROOT.rglob("*"):
        if ".git" in path.parts:
            continue
        if path.suffix.lower() in {".yaml", ".yml"} and path.is_file():
            files.append(path)
    return sorted(files)


def main() -> int:
    failures = 0
    for path in yaml_files():
        relative = path.relative_to(ROOT).as_posix()
        try:
            documents = [doc for doc in yaml.safe_load_all(path.read_text(encoding="utf-8"))]
        except yaml.YAMLError as error:
            print(f"{relative}: YAML error: {error}", file=sys.stderr)
            failures += 1
            continue

        if relative in MANIFESTS:
            objects = [doc for doc in documents if doc]
            if not objects:
                print(f"{relative}: no documents", file=sys.stderr)
                failures += 1
                continue
            for index, document in enumerate(objects, start=1):
                if not isinstance(document, dict):
                    print(f"{relative}: document {index} is not a mapping", file=sys.stderr)
                    failures += 1
                    continue
                for field in ("apiVersion", "kind", "metadata"):
                    if field not in document:
                        print(
                            f"{relative}: document {index} lacks {field}",
                            file=sys.stderr,
                        )
                        failures += 1
                metadata = document.get("metadata") or {}
                if isinstance(metadata, dict) and "name" not in metadata:
                    print(f"{relative}: document {index} lacks metadata.name", file=sys.stderr)
                    failures += 1
                for path in REQUIRED_FIELDS.get(document.get("kind"), ()):
                    if not dig(document, path):
                        print(
                            f"{relative}: {document.get('kind')} document {index} lacks "
                            + ".".join(path),
                            file=sys.stderr,
                        )
                        failures += 1
        print(f"ok {relative}")

    if failures:
        print(f"{failures} YAML problem(s)", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
