"""Regression tests for CI scope, merge and preview gates."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from build_native_import import ROOT, build
from ci_scope import changed_paths, classify, gate_failures
from check_source import check_empty_preview, check_preview


class ScopeTests(unittest.TestCase):
    def test_changed_file_scopes(self):
        cases = {
            # Lightweight changes.
            ("CHANGELOG.md",): (False, False),
            ("README.md", "AGENTS.md", "docs/PRODUCT.md"): (False, False),
            ("docs/screenshots/library.png", "docs/guides/import.md"): (False, False),
            (".gitignore", "LICENSE", ".github/CODEOWNERS"): (False, False),
            (".github/ISSUE_TEMPLATE/bug.yml", ".github/PULL_REQUEST_TEMPLATE.md"): (False, False),
            ("Resources/AppIcon.svg",): (False, False),
            # Only verification tooling / tests.
            (".swiftlint.yml", ".swift-format"): (True, False),
            ("Packages/PlayerCore/Tests/PlayerCoreTests/Playback/PlaybackQueueTests.swift",): (True, False),
            ("docs/DESIGN.md", ".swift-format"): (True, False),
            # Only iOS packaging.
            ("Info.plist",): (False, True),
            ("xtool.yml",): (False, True),
            ("Resources/AppIcon.png", "Resources/PrivacyInfo.xcprivacy"): (False, True),
            ("README.md", "Resources/AppIcon.png"): (False, True),
            # The union of affected jobs; full verification for unknown paths.
            ("Info.plist", ".swiftlint.yml"): (True, True),
            ("Sources/MusicPlayer/Features/Player/NowPlayingView.swift",): (True, True),
            ("Packages/PlayerCore/Sources/PlayerCore/Models/Track.swift",): (True, True),
            ("Package.swift",): (True, True),
            ("Packages/PlayerCore/Package.swift",): (True, True),
            ("Package.resolved",): (True, True),
            (".github/workflows/ci.yml",): (True, True),
            ("scripts/ci_scope.py",): (True, True),
            ("scripts/build_native_import.py",): (True, True),
            ("scripts/check_native_import.swift",): (True, True),
            ("scripts/check_source.py",): (True, True),
            ("README.md", "Sources/MusicPlayer/Core/Playback/PlaybackService.swift"): (True, True),
            ("Sources/MusicPlayer/example.md",): (True, True),
            ("docs/example.swift",): (True, True),
            ("Resources/new-resource.png",): (True, True),
            (".gitattributes",): (True, True),
            ("unknown-file",): (True, True),
            (): (True, True),
        }
        for paths, expected in cases.items():
            with self.subTest(paths=paths):
                self.assertEqual(classify(list(paths)), expected)

    def test_swift_target_scopes(self):
        for target, expected in (
            ("Sources/MusicPlayer", (True, True)),
            ("Packages/PlayerCore/Sources/PlayerCore", (True, True)),
            ("Packages/PlayerCore/Tests/PlayerCoreTests", (True, False)),
        ):
            sources = list((ROOT / target).rglob("*.swift"))
            self.assertTrue(sources, target)
            for source in sources:
                path = source.relative_to(ROOT).as_posix()
                with self.subTest(path=path):
                    self.assertEqual(classify([path]), expected)

    def test_sqlite_system_module_requires_both_checks(self):
        for path in ["Packages/PlayerCore/Sources/CSQLite/module.modulemap",
                     "Packages/PlayerCore/Sources/CSQLite/shim.h"]:
            self.assertEqual(classify([path]), (True, True))

    def test_native_import_compiler_inputs(self):
        with tempfile.TemporaryDirectory() as directory, patch("build_native_import.subprocess.run") as compiler:
            build(Path(directory) / "native-import-check")

        def sources(call):
            return [Path(arg) for arg in call.args[0] if str(arg).endswith(".swift")]

        core, smoke = compiler.call_args_list
        self.assertIn("-lsqlite3", core.args[0])
        self.assertIn("-lsqlite3", smoke.args[0])
        expected = list(ROOT.glob("Packages/PlayerCore/Sources/PlayerCore/**/*.swift"))
        self.assertTrue(expected)
        self.assertCountEqual(sources(core), expected)
        self.assertCountEqual(
            [path.name for path in sources(smoke)],
            ["AudioImport.swift", "SelectedFileRead.swift", "PlaylistFiles.swift", "BackupFiles.swift", "LocalLyrics.swift", "NowPlayingArtwork.swift",
             "check_native_import.swift"],
        )

    def test_merge_gate_fails_closed(self):
        # A selected skip includes a draft or a runner that never executes.
        cases = (
            ("success", "true", "success", "true", "success", True),
            ("success", "false", "skipped", "false", "skipped", True),
            ("success", "true", "success", "false", "skipped", True),
            ("success", "false", "skipped", "true", "success", True),
            ("success", "true", "success", "true", "skipped", False),
            ("success", "true", "skipped", "true", "success", False),
            ("success", "true", "failure", "true", "skipped", False),
            ("success", "true", "success", "true", "failure", False),
            ("success", "true", "success", "true", "cancelled", False),
            ("success", "true", "success", "true", "", False),
            ("success", "false", "failure", "false", "skipped", False),
            ("success", "false", "skipped", "false", "cancelled", False),
            ("success", "", "success", "true", "success", False),
            ("success", "true", "success", "maybe", "success", False),
            ("failure", "false", "skipped", "false", "skipped", False),
            ("cancelled", "true", "success", "true", "success", False),
            ("skipped", "false", "skipped", "false", "skipped", False),
            ("", "false", "skipped", "false", "skipped", False),
        )
        for *results, expected in cases:
            with self.subTest(results=results):
                self.assertEqual(not gate_failures(*results), expected)

    def test_merge_gate_command(self):
        script = Path(__file__).with_name("ci_scope.py").resolve()
        with tempfile.TemporaryDirectory() as directory:
            summary = Path(directory) / "summary.md"
            env = {
                **os.environ,
                "GITHUB_STEP_SUMMARY": str(summary),
                "SCOPE_RESULT": "success",
                "PORTABLE_REQUIRED": "true",
                "PORTABLE_RESULT": "success",
                "IOS_REQUIRED": "true",
                "IOS_RESULT": "skipped",
                "PR_DRAFT": "true",
            }
            for result, expected in (("skipped", 1), ("cancelled", 1), ("success", 0)):
                with self.subTest(result=result):
                    env["IOS_RESULT"] = result
                    proc = subprocess.run([sys.executable, str(script), "--gate"], env=env, capture_output=True)
                    self.assertEqual(proc.returncode, expected, proc.stderr.decode())
            self.assertIn("Not ready to merge", summary.read_text())
            self.assertIn("All selected checks passed", summary.read_text())

    def test_actual_git_diffs(self):
        with tempfile.TemporaryDirectory() as directory:
            original = Path.cwd()
            os.chdir(directory)
            try:
                def git(*args):
                    return subprocess.check_output(["git", *args], text=True).strip()

                def commit(name):
                    git("add", "-A")
                    git("commit", "-qm", name)
                    return git("rev-parse", "HEAD")

                git("init", "-q", "-b", "main")
                git("config", "user.name", "CI Scope Test")
                git("config", "user.email", "test@example.invalid")
                Path("code.swift").write_text("original\n")
                Path("CHANGELOG.md").write_text("original\n")
                source = Path("Packages/PlayerCore/Sources/PlayerCore/Playback/Queue.swift")
                source.parent.mkdir(parents=True)
                source.write_text("struct Queue {}\n")
                base = commit("base")
                git("checkout", "-qb", "docs")
                Path("CHANGELOG.md").write_text("updated\n")
                docs = commit("docs")
                git("checkout", "-q", "main")
                Path("code.swift").write_text("updated\n")
                target = commit("code")

                self.assertEqual(changed_paths("pull_request", target, docs), ["CHANGELOG.md"])
                self.assertEqual(classify(changed_paths("push", base, docs)), (False, False))
                self.assertEqual(classify(changed_paths("push", base, target)), (True, True))
                git("merge", "--no-ff", "docs", "-qm", "merge docs")
                merged = git("rev-parse", "HEAD")
                self.assertEqual(classify(changed_paths("push", target, merged)), (False, False))

                Path("docs").mkdir()
                Path("code.swift").rename("docs/example.md")
                moved = commit("rename code into docs")
                self.assertEqual(set(changed_paths("push", merged, moved)), {"code.swift", "docs/example.md"})
                self.assertEqual(classify(changed_paths("push", merged, moved)), (True, True))

                # A portable-only destination must not hide a removed production source in a PR.
                nested_test = Path("Packages/PlayerCore/Tests/PlayerCoreTests/Playback/QueueTests.swift")
                nested_test.parent.mkdir(parents=True)
                source.rename(nested_test)
                test_move = commit("move production source to nested tests")
                paths = changed_paths("pull_request", moved, test_move)
                self.assertEqual(set(paths), {source.as_posix(), nested_test.as_posix()})
                self.assertEqual(classify(paths), (True, True))

                for event, before, head in [
                    ("workflow_dispatch", base, docs), ("push", "0" * 40, docs),
                    ("push", "f" * 40, docs), ("pull_request", "", docs),
                    ("push", docs, docs),
                ]:
                    with self.subTest(event=event, before=before, head=head):
                        self.assertEqual(classify(changed_paths(event, before, head)), (True, True))
            finally:
                os.chdir(original)


class PreviewGateTests(unittest.TestCase):
    def test_populated_library_requires_categories_without_duplicate_search_or_playback_actions(self):
        def word(text, left, top):
            return f"5\t{left}\t{top}\t120\t30\t{text}"

        header = "level\tleft\ttop\twidth\theight\ttext"
        geometry = "1\t0\t0\t1000\t2000\t"
        placeholder = [word("Songs,", 100, 120), word("albums,", 250, 120), word("artists", 400, 120)]
        fixture = [
            word("Pins", 40, 300), word("Quiet", 40, 350), word("Studies", 180, 350),
            word("A", 100, 1800), word("Quiet", 180, 1800), word("Orbit", 320, 1800),
        ]
        categories = [word("Songs", 40, 210), word("Albums", 240, 210), word("Artists", 440, 210)]
        for displayed, valid in (
            ([], False),
            (placeholder, False),
            (placeholder + categories, False),
            (categories + [word("Play", 40, 500), word("All", 180, 500)], False),
            (categories + [word("Shuffle", 40, 500), word("All", 180, 500)], False),
            ([word("Songs", 40, 210), word("Albums", 240, 260), word("Artists", 440, 210)], False),
            (categories, True),
        ):
            with self.subTest(valid=valid, categories=displayed):
                tsv = "\n".join([header, geometry, *fixture, *displayed])
                with patch("check_source.subprocess.check_output", return_value=tsv):
                    if valid:
                        check_preview(Path("synthetic-library.png"))
                    else:
                        with self.assertRaises(ValueError):
                            check_preview(Path("synthetic-library.png"))

    def test_empty_library_rejects_global_search_prompt(self):
        empty = "Your library is empty\nImport music from Files to listen offline."
        for output, valid in ((empty, True), ("Songs, albums, artists\n" + empty, False)):
            with patch("check_source.subprocess.check_output", return_value=output):
                if valid:
                    check_empty_preview(Path("empty-library.png"))
                else:
                    with self.assertRaisesRegex(ValueError, "Global Search field"):
                        check_empty_preview(Path("empty-library.png"))


if __name__ == "__main__":
    unittest.main()
