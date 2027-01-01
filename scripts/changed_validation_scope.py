#!/usr/bin/env python3
"""Classify changed paths into the smallest safe CI validation scope."""

from __future__ import annotations

import argparse
import json
import subprocess
from collections.abc import Iterable
from pathlib import Path

PACKAGE_ORDER = (
    "LangoTraceCore",
    "LangoTraceData",
    "LangoTraceAI",
    "LangoTraceSpeech",
    "LangoTraceSync",
    "LangoTraceLearnerModel",
    "LangoTraceUI",
)

PACKAGE_DEPENDENT_CLOSURE = {
    "LangoTraceCore": PACKAGE_ORDER,
    "LangoTraceData": (
        "LangoTraceData",
        "LangoTraceLearnerModel",
        "LangoTraceUI",
    ),
    "LangoTraceAI": ("LangoTraceAI",),
    "LangoTraceSpeech": ("LangoTraceSpeech",),
    "LangoTraceSync": ("LangoTraceSync",),
    "LangoTraceLearnerModel": (
        "LangoTraceLearnerModel",
        "LangoTraceUI",
    ),
    "LangoTraceUI": ("LangoTraceUI",),
}

IOS_BUILD_PACKAGES = {
    "LangoTraceCore",
    "LangoTraceData",
    "LangoTraceLearnerModel",
    "LangoTraceUI",
}

DOC_ONLY_SUFFIXES = {".md", ".mdx"}
DOC_ONLY_PREFIXES = ("docs/",)
FULL_VALIDATION_PREFIXES = (
    ".github/workflows/",
    "LangoTraceApp/",
    "scripts/",
    "Tests/Tooling/",
    "project.yml",
    "LangoTrace.xcodeproj/",
)


def _is_docs_only(path: str) -> bool:
    normalized = path.strip().replace("\\", "/")
    if not normalized:
        return True
    return normalized.startswith(DOC_ONLY_PREFIXES) or Path(normalized).suffix in DOC_ONLY_SUFFIXES


def _package_for_path(path: str) -> str | None:
    parts = path.replace("\\", "/").split("/")
    if len(parts) >= 2 and parts[0] == "Packages":
        candidate = parts[1]
        if candidate in PACKAGE_ORDER:
            return candidate
    return None


def classify_paths(paths: Iterable[str], event: str = "pull_request") -> dict[str, object]:
    """Return the CI scope for a set of changed paths.

    Unknown paths deliberately choose full validation. A manual workflow dispatch
    also chooses full validation because it has no trustworthy diff boundary.
    """

    normalized_paths = [path.strip().replace("\\", "/") for path in paths if path.strip()]
    if event == "workflow_dispatch" or not normalized_paths:
        return {
            "full_validation": True,
            "packages": [],
            "needs_app_build": True,
            "needs_ios_builds": True,
        }

    affected: set[str] = set()
    needs_app_build = False
    needs_ios_builds = False

    for path in normalized_paths:
        if _is_docs_only(path):
            continue
        if any(path == prefix.rstrip("/") or path.startswith(prefix) for prefix in FULL_VALIDATION_PREFIXES):
            return {
                "full_validation": True,
                "packages": [],
                "needs_app_build": True,
                "needs_ios_builds": True,
            }

        package = _package_for_path(path)
        if package is None:
            return {
                "full_validation": True,
                "packages": [],
                "needs_app_build": True,
                "needs_ios_builds": True,
            }

        affected.update(PACKAGE_DEPENDENT_CLOSURE[package])
        needs_app_build = True
        needs_ios_builds = needs_ios_builds or package in IOS_BUILD_PACKAGES

    ordered_packages = [package for package in PACKAGE_ORDER if package in affected]
    if not ordered_packages:
        return {
            "full_validation": False,
            "packages": [],
            "needs_app_build": False,
            "needs_ios_builds": False,
        }
    return {
        "full_validation": False,
        "packages": ordered_packages,
        "needs_app_build": needs_app_build,
        "needs_ios_builds": needs_ios_builds,
    }


def _git_changed_paths(base: str, head: str) -> list[str]:
    result = subprocess.run(
        ["git", "diff", "--name-only", base, head],
        check=True,
        capture_output=True,
        text=True,
    )
    return result.stdout.splitlines()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--event", default="pull_request")
    parser.add_argument("--base")
    parser.add_argument("--head")
    parser.add_argument("--paths-file", type=Path)
    parser.add_argument("--paths", nargs="*", default=[])
    args = parser.parse_args()

    if args.paths_file:
        paths = args.paths_file.read_text(encoding="utf-8").splitlines()
    elif args.base and args.head:
        paths = _git_changed_paths(args.base, args.head)
    else:
        paths = args.paths

    print(json.dumps(classify_paths(paths, event=args.event), sort_keys=True))


if __name__ == "__main__":
    main()
