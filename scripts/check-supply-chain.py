#!/usr/bin/env python3
"""Check that container and CI inputs stay pinned to immutable references."""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCKERFILE = ROOT / "certificates/pqc/container/Dockerfile"
WORKLOAD = ROOT / "certificates/pqc/workload.yaml"
WORKFLOW = ROOT / ".github/workflows/ci.yml"
REQUIREMENTS = ROOT / ".github/requirements-ci.txt"
HISTORY_SCAN = ROOT / "scripts/check-git-history.sh"

EXPECTED_PACKAGES = {"openssl", "libssl3t64", "ca-certificates"}


def join_continuations(text: str) -> str:
    return re.sub(r"\\\r?\n", " ", text)


def fail(message: str) -> None:
    print(message, file=sys.stderr)


def main() -> int:
    failures = 0

    dockerfile = DOCKERFILE.read_text(encoding="utf-8")
    logical = join_continuations(dockerfile)

    from_lines = [
        line for line in dockerfile.splitlines() if line.strip().upper().startswith("FROM ")
    ]
    if not from_lines:
        fail("Dockerfile has no FROM line")
        failures += 1
    for line in from_lines:
        if "@sha256:" not in line:
            fail(f"Dockerfile base is not digest-pinned: {line}")
            failures += 1

    # Join Dockerfile continuations first. The package pins are on continuation
    # lines, so searching only lines containing "apt-get install" would find no
    # packages and pass without checking anything.
    install_blocks = re.findall(r"apt-get\s+install\b[^&|;]*", logical)
    specifications: list[tuple[str, str]] = []
    for block in install_blocks:
        specifications.extend(re.findall(r'"([a-z0-9+.-]+)=([^"]+)"', block))

    if not specifications:
        fail("Dockerfile has no quoted package=version specifications")
        failures += 1

    arguments = {
        match.group(1): match.group(2)
        for match in re.finditer(r"^ARG\s+([A-Z0-9_]+)=(\S+)\s*$", dockerfile, re.MULTILINE)
    }
    resolved: dict[str, str] = {}
    for name, raw in specifications:
        value = raw
        reference = re.fullmatch(r"\$\{([A-Z0-9_]+)\}|\$([A-Z0-9_]+)", value)
        if reference:
            key = reference.group(1) or reference.group(2)
            value = arguments.get(key, "")
            if not value:
                fail(f"{name} references undefined or empty ARG {key}")
                failures += 1
                continue
        if "${" in value:
            fail(f"{name} version is not resolved: {value}")
            failures += 1
            continue
        resolved[name] = value

    missing = EXPECTED_PACKAGES - resolved.keys()
    if missing:
        fail("Dockerfile is missing pinned package(s): " + ", ".join(sorted(missing)))
        failures += 1
    for name in sorted(EXPECTED_PACKAGES & resolved.keys()):
        if not re.search(r"\d", resolved[name]):
            fail(f"{name} version does not look like a version: {resolved[name]}")
            failures += 1

    if "package-inventory.txt" not in dockerfile:
        fail("Dockerfile does not write the package inventory")
        failures += 1

    workload = WORKLOAD.read_text(encoding="utf-8")
    image_lines = [
        line for line in workload.splitlines() if line.strip().startswith("image:")
    ]
    if not image_lines:
        fail("workload.yaml has no image line")
        failures += 1
    for line in image_lines:
        if "@sha256:" not in line:
            fail(f"workload image is not digest-pinned: {line.strip()}")
            failures += 1

    if not WORKFLOW.is_file():
        fail("CI workflow is missing")
        failures += 1
    else:
        workflow = WORKFLOW.read_text(encoding="utf-8")
        uses = re.findall(r"uses:\s*([^\s#]+)", workflow)
        if not uses:
            fail("CI workflow has no pinned actions")
            failures += 1
        for reference in uses:
            if reference.startswith("./") or reference.startswith("docker://"):
                continue
            if not re.fullmatch(r"[^@\s]+@[0-9a-f]{40}", reference):
                fail(f"CI action is not pinned to a commit SHA: {reference}")
                failures += 1
        if re.search(r"runs-on:\s*ubuntu-latest\b", workflow):
            fail("CI runner is the moving ubuntu-latest label")
            failures += 1

    if not REQUIREMENTS.is_file():
        fail(".github/requirements-ci.txt is missing")
        failures += 1
    else:
        requirements = join_continuations(REQUIREMENTS.read_text(encoding="utf-8"))
        entries = [
            line.strip()
            for line in requirements.splitlines()
            if line.strip() and not line.strip().startswith("#")
        ]
        if not entries:
            fail("CI requirements file has no entries")
            failures += 1
        for entry in entries:
            if "==" not in entry:
                fail(f"CI requirement is not version-pinned: {entry}")
                failures += 1
            if "--hash=sha256:" not in entry:
                fail(f"CI requirement has no SHA-256 hash: {entry}")
                failures += 1

    if not HISTORY_SCAN.is_file():
        fail("Git history scan script is missing")
        failures += 1
    else:
        scan = HISTORY_SCAN.read_text(encoding="utf-8")
        if not re.search(r"GITLEAKS_VERSION:-\d+\.\d+\.\d+", scan):
            fail("Git history scan does not pin a Gitleaks version")
            failures += 1
        if not re.search(r"GITLEAKS_SHA256:-[0-9a-f]{64}", scan):
            fail("Git history scan does not pin a Gitleaks SHA-256")
            failures += 1

    if failures:
        return 1
    details = ", ".join(f"{name}={resolved[name]}" for name in sorted(resolved))
    print(f"ok container base, packages ({details}), workflow actions, and CI inputs are pinned")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
