#!/usr/bin/env python3
"""Check relative Markdown links and images. External URLs are not fetched."""

from __future__ import annotations

import re
import sys
from pathlib import Path
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
LINK = re.compile(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+(?:\"[^\"]*\"|'[^']*'))?\)")
SCHEME = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*:")


def markdown_files() -> list[Path]:
    return sorted(
        path
        for path in ROOT.rglob("*.md")
        if ".git" not in path.parts and path.is_file()
    )


def strip_code(text: str) -> str:
    """Blank fenced code blocks and inline code so examples are not checked."""
    lines = []
    fenced = False
    for line in text.splitlines():
        stripped = line.lstrip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            fenced = not fenced
            lines.append("")
            continue
        if fenced:
            lines.append("")
            continue
        lines.append(re.sub(r"`[^`]*`", "", line))
    return "\n".join(lines)


def main() -> int:
    failures = 0
    for path in markdown_files():
        text = strip_code(path.read_text(encoding="utf-8"))
        for match in LINK.finditer(text):
            target = match.group(1)
            if not target or target.startswith("#"):
                continue
            if SCHEME.match(target):
                continue
            if target.startswith("/"):
                continue
            relative = unquote(target.split("#", 1)[0].split("?", 1)[0])
            if not relative:
                continue
            resolved = (path.parent / relative).resolve()
            try:
                resolved.relative_to(ROOT)
            except ValueError:
                print(
                    f"{path.relative_to(ROOT)}: link escapes the repository: {target}",
                    file=sys.stderr,
                )
                failures += 1
                continue
            if not resolved.exists():
                print(
                    f"{path.relative_to(ROOT)}: missing link target: {target}",
                    file=sys.stderr,
                )
                failures += 1
        print(f"ok {path.relative_to(ROOT)}")
    if failures:
        print(f"{failures} Markdown link problem(s)", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
