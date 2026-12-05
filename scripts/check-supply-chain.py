#!/usr/bin/env python3
"""Check that the container inputs stay pinned to immutable references."""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCKERFILE = ROOT / "certificates/pqc/container/Dockerfile"
WORKLOAD = ROOT / "certificates/pqc/workload.yaml"


def main() -> int:
    failures = 0

    dockerfile = DOCKERFILE.read_text(encoding="utf-8")
    from_lines = [
        line for line in dockerfile.splitlines() if line.strip().upper().startswith("FROM ")
    ]
    if not from_lines:
        print("Dockerfile has no FROM line", file=sys.stderr)
        failures += 1
    for line in from_lines:
        if "@sha256:" not in line:
            print(f"Dockerfile base is not digest-pinned: {line}", file=sys.stderr)
            failures += 1

    install = " ".join(
        line for line in dockerfile.splitlines() if "apt-get install" in line
    )
    for package in re.findall(r'"([a-z0-9+.-]+)=([^"]+)"', install):
        if not package[1]:
            print(f"package is not version-pinned: {package[0]}", file=sys.stderr)
            failures += 1
    if "package-inventory.txt" not in dockerfile:
        print("Dockerfile does not write the package inventory", file=sys.stderr)
        failures += 1

    workload = WORKLOAD.read_text(encoding="utf-8")
    image_lines = [
        line for line in workload.splitlines() if line.strip().startswith("image:")
    ]
    if not image_lines:
        print("workload.yaml has no image line", file=sys.stderr)
        failures += 1
    for line in image_lines:
        if "@sha256:" not in line:
            print(f"workload image is not digest-pinned: {line.strip()}", file=sys.stderr)
            failures += 1

    if failures:
        return 1
    print("ok container base, packages, and workload image are pinned")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
