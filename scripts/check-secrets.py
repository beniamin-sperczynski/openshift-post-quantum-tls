#!/usr/bin/env python3
"""Scan tracked text files for high-confidence credential patterns."""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

PATTERNS = {
    "private key block": re.compile(r"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----"),
    "AWS access key": re.compile(r"\bAKIA[0-9A-Z]{16}\b"),
    "GitHub token": re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})\b"),
    "Slack token": re.compile(r"\bxox[abprs]-[A-Za-z0-9-]{10,}\b"),
    "embedded kubeconfig key": re.compile(r"client-key-data:\s*[A-Za-z0-9+/=]{40,}"),
    "bearer token assignment": re.compile(
        r"(?i)\b(?:api[_-]?token|access[_-]?token|secret[_-]?key)\s*[:=]\s*[\"']?[A-Za-z0-9_./+=-]{24,}"
    ),
}

TEXT_SUFFIXES = {
    ".md", ".txt", ".sh", ".py", ".yaml", ".yml", ".json", ".pem", ".crt",
    ".conf", ".cfg", ".ini", ".toml", ".env", "",
}


def tracked_files() -> list[Path]:
    output = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=ROOT,
    )
    return [ROOT / name for name in output.decode("utf-8", "replace").split("\0") if name]


def main() -> int:
    failures = 0
    for path in tracked_files():
        if not path.is_file():
            continue
        if path.suffix.lower() not in TEXT_SUFFIXES:
            continue
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError as error:
            print(f"{path}: {error}", file=sys.stderr)
            failures += 1
            continue
        for label, pattern in PATTERNS.items():
            for match in pattern.finditer(text):
                line = text.count("\n", 0, match.start()) + 1
                print(
                    f"{path.relative_to(ROOT)}:{line}: possible {label}",
                    file=sys.stderr,
                )
                failures += 1
    if failures:
        print(f"{failures} possible secret(s)", file=sys.stderr)
        return 1
    print("ok no high-confidence secret patterns found")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
