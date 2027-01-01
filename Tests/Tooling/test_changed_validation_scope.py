import json
import subprocess
import sys
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "changed_validation_scope.py"


def classify(*paths, event="pull_request"):
    command = [sys.executable, str(SCRIPT), "--event", event, "--paths", *paths]
    output = subprocess.check_output(command, cwd=ROOT, text=True)
    return json.loads(output)


class ChangedValidationScopeTests(unittest.TestCase):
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
