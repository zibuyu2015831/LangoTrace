#!/usr/bin/env python3
"""Classify changed paths into the smallest safe CI validation scope."""

from __future__ import annotations

import argparse
import json
import os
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

# Host-only diagnostics with complete offline Python coverage. These paths are
# validated by the Ubuntu tooling job and do not require SwiftPM or Xcode.
# Keep this allowlist narrow. Unknown scripts remain full validation.
TOOLING_ONLY_PATHS = {
    "scripts/probe_openai_compatible_api.py",
}

# These feature assemblies consume package APIs. Keep UI integration checks
# (some still inspect App sources), the App test host, and both iOS builds.
# New files, bootstrap and shared infrastructure stay on the full path.
APP_FEATURE_ASSEMBLIES = {
    "LangoTraceApp/AppEnvironment+Companion.swift",
    "LangoTraceApp/AppEnvironment+LearnerProfile.swift",
    "LangoTraceApp/AppEnvironment+Memory.swift",
    "LangoTraceApp/AppEnvironment+ReadingLookupCapture.swift",
    "LangoTraceApp/AppEnvironment+RequestPreviewCache.swift",
    "LangoTraceApp/PhotoWritingActionsAssembly.swift",
    "LangoTraceApp/PracticeActionsAssembly.swift",
    "LangoTraceApp/SentenceAudioPlaybackAssembly.swift",
}

IOS_BUILD_PACKAGES = {
    "LangoTraceCore",
    "LangoTraceData",
    "LangoTraceLearnerModel",
    "LangoTraceUI",
}

# Other sources in these packages normally only need the macOS host. Match
# both sides of a rename even if a platform-specific file no longer exists.
IOS_BUILD_FILES = {
    "Packages/LangoTraceAI/Sources/LangoTraceAI/KeychainAIProviderCredentialStore.swift",
    "Packages/LangoTraceSpeech/Sources/LangoTraceSpeech/TTSAudioPlaybackService.swift",
}


def _full_validation() -> dict[str, object]:
    return {
        "full_validation": True,
        "packages": [],
        "needs_app_build": True,
        "needs_ios_builds": True,
    }


def classify_paths(paths: Iterable[str], event: str = "pull_request") -> dict[str, object]:
    """Return the CI scope for a set of changed paths.

    Unknown paths deliberately choose full validation. A manual workflow dispatch
    also chooses full validation because it has no trustworthy diff boundary.
    """

    if event != "pull_request":
        return _full_validation()

    affected: set[str] = set()
    needs_app_build = False
    needs_ios_builds = False
    saw_path = False
    for path in paths:
        if not path:
            continue
        saw_path = True
        parts = path.split("/")
        # Scope runs unittest discovery before any macOS job. Only direct,
        # importable test modules are known to be covered by that command.
        if path == "Tests/README.md" or (
            len(parts) == 3
            and parts[:2] == ["Tests", "Tooling"]
            and parts[2].startswith("test_")
            and parts[2].endswith(".py")
            and parts[2][:-3].isidentifier()
        ):
            continue
        if path in TOOLING_ONLY_PATHS:
            continue
        if path in APP_FEATURE_ASSEMBLIES:
            affected.add("LangoTraceUI")
            needs_app_build = True
            needs_ios_builds = True
            continue
        if len(parts) == 2 and parts[0] == "LangoTraceAppTests" and parts[1].endswith("Tests.swift"):
            needs_app_build = True
            continue
        if parts[0] != "Packages":
            if path.startswith("docs/") or (len(parts) == 1 and Path(path).suffix in {".md", ".mdx"}):
                continue
            return _full_validation()

        if len(parts) < 3 or parts[1] not in PACKAGE_DEPENDENT_CLOSURE:
            return _full_validation()
        package = parts[1]
        if parts[2] == "Tests":
            affected.add(package)
            continue
        affected.update(PACKAGE_DEPENDENT_CLOSURE[package])
        needs_app_build = True
        if package in IOS_BUILD_PACKAGES or path in IOS_BUILD_FILES or parts[2:] == ["Package.swift"]:
            needs_ios_builds = True

    if not saw_path:
        return _full_validation()
    ordered_packages = [package for package in PACKAGE_ORDER if package in affected]
    return {
        "full_validation": False,
        "packages": ordered_packages,
        "needs_app_build": needs_app_build,
        "needs_ios_builds": needs_ios_builds,
    }


def _git_changed_paths(base: str, head: str) -> list[str]:
    result = subprocess.run(
        ["git", "diff", "--no-renames", "--name-only", "-z", f"{base}...{head}", "--"],
        check=True,
        capture_output=True,
    )
    return [os.fsdecode(path) for path in result.stdout.split(b"\0") if path]


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--event", default="pull_request")
    parser.add_argument("--base")
    parser.add_argument("--head")
    parser.add_argument("--paths-file", type=Path)
    parser.add_argument("--paths", nargs="*", default=[])
    parser.add_argument("--github-output", type=Path)
    args = parser.parse_args()

    if args.paths_file:
        paths = args.paths_file.read_text(encoding="utf-8").splitlines()
    elif args.base and args.head:
        paths = _git_changed_paths(args.base, args.head)
    else:
        paths = args.paths

    scope = classify_paths(paths, event=args.event)
    print(json.dumps(scope, sort_keys=True))
    if args.github_output:
        with args.github_output.open("a", encoding="utf-8") as output:
            for key, value in scope.items():
                encoded = ",".join(value) if isinstance(value, list) else json.dumps(value)
                print(f"{key}={encoded}", file=output)


if __name__ == "__main__":
    main()
