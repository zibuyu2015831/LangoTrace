#!/usr/bin/env python3
"""Contract tests for scripts/verify.sh."""

from __future__ import annotations

from pathlib import Path
import unittest


SCRIPT_PATH = Path(__file__).resolve().parents[2] / "scripts" / "verify.sh"
WORKFLOW_PATH = Path(__file__).resolve().parents[2] / ".github" / "workflows" / "ci.yml"


class VerifyScriptContractTests(unittest.TestCase):
    def setUp(self) -> None:
        self.script = SCRIPT_PATH.read_text(encoding="utf-8")
        self.workflow = WORKFLOW_PATH.read_text(encoding="utf-8")

    def test_runs_document_structure_and_patch_format_checks(self) -> None:
        self.assertIn("scripts/check-docs.sh", self.script)
        self.assertIn("git diff --check", self.script)

    def test_ui_package_test_is_not_piped_to_dev_null(self) -> None:
        self.assertIn("swift test --package-path Packages/LangoTraceUI", self.script)
        self.assertNotIn("tee /dev/null", self.script)

    def test_keeps_core_full_verification_gates(self) -> None:
        required_patterns = [
            "xcodegen generate",
            "xcodebuild -list -project LangoTrace.xcodeproj",
            "swift test --package-path Packages/LangoTraceCore",
            "swift test --package-path Packages/LangoTraceData",
            "swift test --package-path Packages/LangoTraceAI",
            "swift test --package-path Packages/LangoTraceSpeech",
            "swift test --package-path Packages/LangoTraceSync",
            "swift test --package-path Packages/LangoTraceLearnerModel",
            "python3 -m unittest discover -s Tests/Tooling -p 'test_*.py'",
            "xcodebuild -scheme LangoTrace-iOS -destination 'platform=iOS Simulator,name=iPhone 17' build",
            "xcodebuild -scheme LangoTrace-iOS -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build",
            "xcodebuild -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' build",
            "xcodebuild test -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' -only-testing:LangoTraceAppTests",
            "swiftlint",
            "swiftformat --lint . --exclude .build,build,DerivedData,LangoTrace.xcodeproj",
            "git status --short",
        ]

        for pattern in required_patterns:
            with self.subTest(pattern=pattern):
                self.assertIn(pattern, self.script)

    def test_ci_covers_learner_model_package(self) -> None:
        self.assertIn("swift test --package-path Packages/LangoTraceLearnerModel", self.workflow)

    def test_swift_cache_restores_before_tests_and_only_saves_on_shared_branches(self) -> None:
        steps = self.workflow.split("  verify:", 1)[1].split("  docs:", 1)[0].split("      - name: ")
        caches = [step for step in steps if "uses: actions/cache" in step]
        self.assertEqual(len(caches), 2)
        restore, save = caches
        self.assertIn("uses: actions/cache/restore@", restore)
        self.assertIn("id: swift_cache", restore)
        self.assertIn("needs.scope.outputs.full_validation == 'true' || needs.scope.outputs.packages != ''", restore)
        self.assertLess(steps.index(restore), next(i for i, s in enumerate(steps) if s.startswith("Test affected")))
        self.assertIn("uses: actions/cache/save@", save)
        self.assertEqual(steps[-1], save)
        self.assertIn("success() && github.event_name != 'pull_request' &&", save)
        self.assertIn("(github.ref == 'refs/heads/main' || github.ref == 'refs/heads/dev') &&", save)
        self.assertIn("steps.swift_cache.outputs.cache-primary-key != '' &&", save)
        self.assertIn("steps.swift_cache.outputs.cache-hit != 'true'", save)
        self.assertIn("key: ${{ steps.swift_cache.outputs.cache-primary-key }}", save)
        for step in caches:
            self.assertIn("path: Packages/**/.build", step)

    def test_static_checks_precede_compilation(self) -> None:
        first_build = self.workflow.index("      - name: Test affected Swift packages")
        for name in ("SwiftFormat", "SwiftLint", "Python tooling tests"):
            self.assertLess(self.workflow.index(f"      - name: {name}"), first_build)

    def test_ci_runs_python_before_allocating_a_mac_runner(self) -> None:
        scope, mac = self.workflow.split("  verify:", 1)
        command = "python3 -m unittest discover -s Tests/Tooling -p 'test_*.py'"
        self.assertIn(command, scope)
        self.assertIn("runs-on: ubuntu-latest", scope)
        self.assertIn("needs: scope", mac)
        self.assertNotIn(command, mac)
        self.assertNotIn("continue-on-error", scope)

    def test_whitespace_check_uses_the_pr_diff_with_history(self) -> None:
        scope = self.workflow.split("  verify:", 1)[0]
        self.assertIn("fetch-depth: 0", scope)
        self.assertIn('git diff --check "$BASE_SHA...$HEAD_SHA" --', scope)
        self.assertNotIn("run: git diff --check\n", self.workflow)


if __name__ == "__main__":
    unittest.main()
