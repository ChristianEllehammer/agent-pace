#!/usr/bin/env python3
"""Resolve T3 Code-style release versions for AgentPace.

Stable releases use X.Y.Z. Beta releases use X.Y.Z-beta.YYYYMMDD.RUN and are
always published as prereleases that never become the repository's latest
release. Local developer builds use X.Y.Z-alpha.<short-sha> (with +dirty when
the working tree has uncommitted changes) and are never published. The base
version comes from MARKETING_VERSION in the Xcode project, from the highest
beta tag when it is newer, or from the next patch after the highest stable tag.
"""

from __future__ import annotations

import argparse
import datetime as dt
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Optional, Tuple

VersionTuple = Tuple[int, int, int]

STABLE_PATTERN = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)$")
BETA_PATTERN = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)-beta\.(\d{8})\.(\d+)$")
BASE_VERSION_PATTERN = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")
MARKETING_VERSION_PATTERN = re.compile(r"MARKETING_VERSION\s*=\s*(\d+\.\d+\.\d+)\s*;")
SHA_PATTERN = re.compile(r"^[0-9a-fA-F]{7,64}$")
OUTPUT_KEY_PATTERN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def repo_root() -> Path:
    return Path(__file__).resolve().parent.parent


def read_project_base_version(root: Path) -> VersionTuple:
    project = root / "AgentPace.xcodeproj" / "project.pbxproj"
    text = project.read_text(encoding="utf-8")
    found = MARKETING_VERSION_PATTERN.search(text)
    if not found:
        raise SystemExit(f"Could not find MARKETING_VERSION in {project}")
    return parse_base(found.group(1))


def git_tags(root: Path) -> list[str]:
    try:
        output = subprocess.check_output(
            ["git", "tag", "--list", "v*"],
            cwd=root,
            stderr=subprocess.DEVNULL,
            text=True,
        )
    except (OSError, subprocess.CalledProcessError):
        return []
    return [line.strip() for line in output.splitlines() if line.strip()]


def parse_base(value: str) -> VersionTuple:
    value = value.strip()
    if value.startswith("v"):
        value = value[1:]
    match = BASE_VERSION_PATTERN.match(value)
    if not match:
        raise SystemExit(f"Invalid base version '{value}'; expected X.Y.Z")
    return tuple(int(part) for part in match.groups())  # type: ignore[return-value]


def bump_patch(version: VersionTuple) -> VersionTuple:
    major, minor, patch = version
    return (major, minor, patch + 1)


def format_base(version: VersionTuple) -> str:
    return f"{version[0]}.{version[1]}.{version[2]}"


def collect_tag_versions(tags: list[str]) -> tuple[Optional[VersionTuple], Optional[VersionTuple]]:
    max_stable: Optional[VersionTuple] = None
    max_beta: Optional[VersionTuple] = None
    for tag in tags:
        stable = STABLE_PATTERN.match(tag)
        if stable:
            version = tuple(int(part) for part in stable.groups())
            if max_stable is None or version > max_stable:
                max_stable = version
            continue
        beta = BETA_PATTERN.match(tag)
        if beta:
            version = tuple(int(part) for part in beta.groups()[:3])
            if max_beta is None or version > max_beta:
                max_beta = version
    return max_stable, max_beta


def normalize_date(value: str) -> str:
    value = value.strip()
    if re.fullmatch(r"\d{8}", value):
        return value
    try:
        parsed = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as exc:
        raise SystemExit(f"Invalid release date '{value}'; expected YYYYMMDD or ISO-8601") from exc
    return parsed.strftime("%Y%m%d")


def resolve(args: argparse.Namespace) -> dict[str, str]:
    root = repo_root()
    project_base = read_project_base_version(root)
    stable_tags, beta_tags = collect_tag_versions(git_tags(root))
    max_stable = max([project_base] + ([stable_tags] if stable_tags else []))
    sha = (args.sha or "").strip()
    if sha and not SHA_PATTERN.fullmatch(sha):
        raise SystemExit(f"Invalid commit SHA '{sha}'; expected 7-64 hexadecimal characters")
    short_sha = sha[:12]

    if args.channel == "stable":
        if args.tag:
            match = STABLE_PATTERN.match(args.tag.strip())
            if not match:
                raise SystemExit(f"Stable tag must be vX.Y.Z, got '{args.tag}'")
            version = tuple(int(part) for part in match.groups())
        elif args.version:
            version = parse_base(args.version)
        elif beta_tags is not None and beta_tags > max_stable:
            version = beta_tags
        else:
            raise SystemExit(
                "Stable releases need --version X.Y.Z, a vX.Y.Z tag, or an existing beta release to promote."
            )
        version_string = format_base(version)
        prerelease = "false"
        channel_suffix = ""
    elif args.channel == "beta":
        if args.version:
            base = parse_base(args.version)
        elif beta_tags is not None and beta_tags > max_stable:
            base = beta_tags
        else:
            base = bump_patch(max_stable)
        if not args.date:
            raise SystemExit("Beta releases need --date YYYYMMDD or ISO-8601")
        release_date = normalize_date(args.date)
        if args.run < 1:
            raise SystemExit("Run number must be >= 1")
        version_string = f"{format_base(base)}-beta.{release_date}.{args.run}"
        prerelease = "true"
        channel_suffix = " Beta"
    elif args.channel == "dev":
        if args.version:
            base = parse_base(args.version)
        elif beta_tags is not None and beta_tags > max_stable:
            base = beta_tags
        else:
            base = bump_patch(max_stable)
        if not sha:
            raise SystemExit("Developer builds need --sha <commit>")
        dirty_suffix = "+dirty" if args.dirty else ""
        version_string = f"{format_base(base)}-alpha.{sha[:7]}{dirty_suffix}"
        prerelease = "true"
        channel_suffix = " Developer"
    else:
        raise SystemExit(f"Unsupported channel '{args.channel}'")

    name = f"AgentPace{channel_suffix} {version_string}"
    if short_sha and args.channel != "dev":
        name = f"{name} ({short_sha})"
    return {
        "channel": args.channel,
        "version": version_string,
        "tag": f"v{version_string}",
        "name": name,
        "is_prerelease": prerelease,
    }


def write_output(values: dict[str, str], github_output: bool) -> None:
    for key, value in values.items():
        if not OUTPUT_KEY_PATTERN.fullmatch(key):
            raise SystemExit(f"Invalid output key '{key}'")
        if "\n" in value or "\r" in value:
            raise SystemExit(f"Invalid output value for '{key}'")
    if github_output:
        output_path = os.environ.get("GITHUB_OUTPUT")
        if not output_path:
            raise SystemExit("GITHUB_OUTPUT is not set")
        with open(output_path, "a", encoding="utf-8") as handle:
            for key, value in values.items():
                handle.write(f"{key}={value}\n")
    else:
        for key, value in values.items():
            print(f"{key}={value}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    resolve_parser = subparsers.add_parser("resolve", help="Resolve release version metadata.")
    resolve_parser.add_argument("--channel", choices=["stable", "beta", "dev"], required=True)
    resolve_parser.add_argument("--date", help="Release date (YYYYMMDD or ISO-8601); required for beta.")
    resolve_parser.add_argument("--run", type=int, default=0, help="Monotonic build/run number; required for beta.")
    resolve_parser.add_argument("--version", help="Optional explicit base version X.Y.Z.")
    resolve_parser.add_argument("--tag", help="Existing vX.Y.Z tag for stable tag releases.")
    resolve_parser.add_argument("--sha", default="", help="Commit SHA for the release title or developer version.")
    resolve_parser.add_argument("--dirty", action="store_true", help="Mark a developer build as having local changes.")
    resolve_parser.add_argument("--github-output", action="store_true")
    args = parser.parse_args()

    if args.command == "resolve":
        write_output(resolve(args), args.github_output)
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
