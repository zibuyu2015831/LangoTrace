import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "changed_validation_scope.py"


def classify(*paths, event="pull_request"):
    command = [sys.executable, str(SCRIPT), "--event", event, "--paths", *paths]
    output = subprocess.check_output(command, cwd=ROOT, text=True)
    return json.loads(output)


class ChangedValidationScopeTests(unittest.TestCase):
    def test_package_tests_do_not_rebuild_app_or_dependents(self):
        result = classify("Packages/LangoTraceCore/Tests/CoreTests/Example.swift", "docs/index.md")
        self.assertEqual(result["packages"], ["LangoTraceCore"])
        self.assertFalse(result["needs_app_build"])
        self.assertFalse(result["needs_ios_builds"])

    def test_mixed_test_and_source_use_union_and_source_platforms(self):
        result = classify("Packages/LangoTraceCore/Tests/Test.swift", "Packages/LangoTraceAI/Sources/AI.swift")
        self.assertEqual(result["packages"], ["LangoTraceCore", "LangoTraceAI"])
        self.assertTrue(result["needs_app_build"])
        self.assertFalse(result["needs_ios_builds"])

    def test_package_markdown_resource_is_not_docs_only(self):
        result = classify("Packages/LangoTraceUI/Sources/Resources/Article.md")
        self.assertEqual(result["packages"], ["LangoTraceUI"])

    def test_explicit_push_is_full(self):
        self.assertTrue(classify("Packages/LangoTraceUI/Tests/Test.swift", event="push")["full_validation"])

    def test_pr_diff_keeps_rename_source_and_ignores_main_only_changes(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as directory:
            def git(*args):
                return subprocess.check_output(["git", *args], cwd=directory, text=True).strip()

            git("init", "-q", "-b", "base")
            git("config", "user.email", "test@example.invalid")
            git("config", "user.name", "Test")
            git("config", "commit.gpgsign", "false")
            source = Path(directory, "Packages/LangoTraceUI/Sources/练习.swift")
            source.parent.mkdir(parents=True)
            source.write_text("test")
            git("add", ".")
            git("commit", "-qm", "base")
            git("branch", "topic")
            Path(directory, "project.yml").touch()
            git("add", ".")
            git("commit", "-qm", "main only")
            git("switch", "-q", "topic")
            source.rename(Path(directory, "README.md"))
            git("add", "-A")
            git("commit", "-qm", "rename")
            output = subprocess.check_output(
                [sys.executable, str(SCRIPT), "--base", "base", "--head", "topic"],
                cwd=directory, text=True,
            )
            self.assertEqual(json.loads(output)["packages"], ["LangoTraceUI"])

    def test_workflow_outputs_are_append_only_and_preserve_package_names(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as directory:
            output = Path(directory, "outputs")
            output.write_text("prior=value\n")
            subprocess.check_output([
                sys.executable, str(SCRIPT), "--github-output", str(output),
                "--paths", "Packages/LangoTraceData/Sources/Data.swift",
            ])
            self.assertEqual(output.read_text().splitlines(), [
                "prior=value", "full_validation=false",
                "packages=LangoTraceData,LangoTraceLearnerModel,LangoTraceUI",
                "needs_app_build=true", "needs_ios_builds=true",
            ])

    def test_tooling_tests_and_project_test_index_skip_swift(self):
        for path in ("Tests/README.md", "Tests/Tooling/test_example.py"):
            with self.subTest(path=path):
                result = classify(path)
                self.assertFalse(result["full_validation"])
                self.assertEqual(result["packages"], [])
                self.assertFalse(result["needs_app_build"])
        mixed = classify("Tests/Tooling/test_example.py", "Packages/LangoTraceAI/Tests/Feature.swift")
        self.assertEqual(mixed["packages"], ["LangoTraceAI"])
        self.assertFalse(mixed["needs_app_build"])

    def test_undiscovered_files_and_ci_logic_remain_conservative(self):
        for path in (
            "Tests/Tooling/helper.py", "Tests/Tooling/sub/test_nested.py", "Tests/Tooling/test-bad.py",
            "Tests/Tooling/test_bad-name.py",
            "Tests/Tooling/test_readme.md", "Tests/Integration/README.md",
            "scripts/changed_validation_scope.py", "scripts/probe_openai_compatible_api.py",
        ):
            with self.subTest(path=path):
                self.assertTrue(classify(path)["full_validation"])

    def test_docs_only_skips_code_validation(self):
        result = classify("docs/README.md", "README.md")
        self.assertFalse(result["full_validation"])
        self.assertEqual(result["packages"], [])
        self.assertFalse(result["needs_app_build"])

    def test_ui_change_runs_ui_and_app_with_ios_builds(self):
        result = classify("Packages/LangoTraceUI/Sources/LangoTraceUI/SearchPaletteStore.swift")
        self.assertEqual(result["packages"], ["LangoTraceUI"])
        self.assertTrue(result["needs_app_build"])
        self.assertTrue(result["needs_ios_builds"])
        self.assertFalse(result["full_validation"])

    def test_data_change_includes_dependents(self):
        result = classify("Packages/LangoTraceData/Sources/LangoTraceData/AppDatabase.swift")
        self.assertEqual(result["packages"], ["LangoTraceData", "LangoTraceLearnerModel", "LangoTraceUI"])
        self.assertTrue(result["needs_app_build"])
        self.assertTrue(result["needs_ios_builds"])

    def test_core_change_includes_all_packages(self):
        result = classify("Packages/LangoTraceCore/Sources/LangoTraceCore/LanguageSpace.swift")
        self.assertEqual(
            result["packages"],
            [
                "LangoTraceCore",
                "LangoTraceData",
                "LangoTraceAI",
                "LangoTraceSpeech",
                "LangoTraceSync",
                "LangoTraceLearnerModel",
                "LangoTraceUI",
            ],
        )
        self.assertTrue(result["needs_ios_builds"])

    def test_ai_change_keeps_package_scope_and_mac_app_validation(self):
        result = classify("Packages/LangoTraceAI/Sources/LangoTraceAI/AIProvider.swift")
        self.assertEqual(result["packages"], ["LangoTraceAI"])
        self.assertTrue(result["needs_app_build"])
        self.assertFalse(result["needs_ios_builds"])
        self.assertFalse(result["full_validation"])

    def test_mac_app_test_only_runs_the_host_without_package_or_simulator_tests(self):
        result = classify("LangoTraceAppTests/AppSessionStateTests.swift", "docs/README.md")
        self.assertEqual(result, {
            "full_validation": False,
            "packages": [],
            "needs_app_build": True,
            "needs_ios_builds": False,
        })

    def test_known_feature_assembly_keeps_ui_tests_and_all_platforms(self):
        result = classify("LangoTraceApp/AppEnvironment+Companion.swift",
                          "LangoTraceAppTests/AppEnvironmentBootstrapTests.swift")
        self.assertEqual(result, {
            "full_validation": False,
            "packages": ["LangoTraceUI"],
            "needs_app_build": True,
            "needs_ios_builds": True,
        })

    def test_app_scope_composes_with_package_changes(self):
        app = "LangoTraceApp/PracticeActionsAssembly.swift"
        data = "Packages/LangoTraceData/Sources/LangoTraceData/Practice.swift"
        for paths in [(app, data), (data, app)]:
            self.assertEqual(classify(*paths), classify(data))
        result = classify("LangoTraceAppTests/AppSessionStateTests.swift", "Packages/LangoTraceSpeech/Tests/T.swift")
        self.assertTrue(result["needs_app_build"])
        self.assertFalse(result["needs_ios_builds"])
        self.assertEqual(result["packages"], ["LangoTraceSpeech"])

    def test_unregistered_app_paths_stay_full_even_with_known_assembly(self):
        known = "LangoTraceApp/AppEnvironment+Companion.swift"
        for path in (
            "LangoTraceApp/LangoTraceApp.swift", "LangoTraceApp/SharedAppDatabaseFactory.swift",
            "LangoTraceApp/AppEnvironment+Unknown.swift", "LangoTraceApp/Supporting/App.entitlements",
            "LangoTraceAppTests/Fixtures/sample.json", "LangoTraceAppTests/Nested/Fixture.swift",
            "LangoTraceAppTests/Helper.swift",
        ):
            with self.subTest(path=path):
                self.assertTrue(classify(known, path)["full_validation"])
        self.assertTrue(classify(known, event="workflow_dispatch")["full_validation"])

    def test_app_and_workflow_changes_force_full_validation(self):
        for path in ("LangoTraceApp/AppEnvironment.swift", "project.yml", ".github/workflows/ci.yml", "scripts/verify.sh"):
            with self.subTest(path=path):
                result = classify(path)
                self.assertTrue(result["full_validation"])
                self.assertEqual(result["packages"], [])

    def test_manual_dispatch_forces_full_validation(self):
        result = classify("Packages/LangoTraceUI/Sources/LangoTraceUI/SearchPaletteStore.swift", event="workflow_dispatch")
        self.assertTrue(result["full_validation"])

    def test_unknown_path_forces_full_validation(self):
        result = classify("new-root-tool.bin")
        self.assertTrue(result["full_validation"])


if __name__ == "__main__":
    unittest.main()
