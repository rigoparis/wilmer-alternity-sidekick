#!/usr/bin/env python3
"""Generate clean Markdown release notes for a git tag.

Preference order:
  1. Curated notes file at docs/releases/<tag>.md (if present).
  2. Auto-generated notes from git commits between the previous tag and <tag>,
     excluding `chore(release): bump to ...` version-bump commits, grouped into
     What's New / Bug Fixes / Other Changes, plus a Full Changelog compare link.
"""

from __future__ import annotations

import argparse
import pathlib
import re
import subprocess
import sys

BUMP_RE = re.compile(r"^chore\(release\):\s*bump\b", re.IGNORECASE)
CONVENTIONAL_RE = re.compile(r"^(?P<kind>[a-zA-Z]+)(?:\([^)]*\))?!?:\s*(?P<desc>.+)$")


def run_git(*args: str) -> tuple[int, str]:
    proc = subprocess.run(
        ["git", *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    return proc.returncode, proc.stdout.strip()


def find_previous_tag(tag: str) -> str:
    code, out = run_git("describe", "--tags", "--abbrev=0", f"{tag}^")
    return out if code == 0 and out else ""


def collect_commits(tag: str, prev_tag: str) -> list[tuple[str, str, str]]:
    rev_range = f"{prev_tag}..{tag}" if prev_tag else tag
    fmt = "%h%x1f%s%x1f%b%x1e"
    code, out = run_git("log", rev_range, f"--format={fmt}")
    if code != 0 or not out:
        return []
    commits: list[tuple[str, str, str]] = []
    for record in out.split("\x1e"):
        record = record.strip()
        if not record:
            continue
        parts = record.split("\x1f", 2)
        if len(parts) < 2:
            continue
        sha = parts[0].strip()
        subject = parts[1].strip()
        body = parts[2].strip() if len(parts) > 2 else ""
        if not subject or BUMP_RE.match(subject):
            continue
        commits.append((sha, subject, body))
    return commits


def format_commit(sha: str, subject: str, body: str) -> str:
    match = CONVENTIONAL_RE.match(subject)
    clean_subject = match.group("desc").strip() if match else subject
    if clean_subject:
        clean_subject = clean_subject[0].upper() + clean_subject[1:]
    lines = [f"- **{clean_subject}** (`{sha}`)"]
    if body:
        for raw_line in body.splitlines():
            stripped = raw_line.strip()
            if not stripped:
                continue
            if stripped.startswith(("- ", "* ")):
                lines.append(f"  - {stripped[2:].strip()}")
            else:
                lines.append(f"  {stripped}")
    return "\n".join(lines)


def build_notes(tag: str, repo: str, root: pathlib.Path) -> str:
    curated = root / "docs" / "releases" / f"{tag}.md"
    if curated.is_file():
        text = curated.read_text(encoding="utf-8").strip()
        if text:
            return text + "\n"

    prev_tag = find_previous_tag(tag)
    commits = collect_commits(tag, prev_tag)

    features: list[str] = []
    fixes: list[str] = []
    others: list[str] = []

    for sha, subject, body in commits:
        match = CONVENTIONAL_RE.match(subject)
        kind = match.group("kind").lower() if match else ""
        formatted = format_commit(sha, subject, body)
        if kind == "feat":
            features.append(formatted)
        elif kind == "fix":
            fixes.append(formatted)
        else:
            others.append(formatted)

    sections: list[str] = [f"# Release {tag}"]
    if features:
        sections.append("## What's New\n\n" + "\n".join(features))
    if fixes:
        sections.append("## Bug Fixes\n\n" + "\n".join(fixes))
    if others:
        sections.append("## Other Changes\n\n" + "\n".join(others))
    if not (features or fixes or others):
        sections.append("Maintenance release.")

    if repo and prev_tag:
        sections.append(
            f"**Full Changelog**: https://github.com/{repo}/compare/{prev_tag}...{tag}"
        )

    return "\n\n".join(sections) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate release notes for a tag.")
    parser.add_argument("tag", help="Release tag (e.g. v0.1.12)")
    parser.add_argument("--repo", default="", help="GitHub repository (owner/name)")
    parser.add_argument("--output", default="-", help="Output file path or '-' for stdout")
    args = parser.parse_args()

    root = pathlib.Path(__file__).resolve().parent.parent
    notes = build_notes(args.tag, args.repo, root)

    if args.output == "-":
        sys.stdout.write(notes)
    else:
        pathlib.Path(args.output).write_text(notes, encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
