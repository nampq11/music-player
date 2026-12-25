"""Regression tests for CI scope rules and real Git diff behavior."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from ci_scope import changed_paths, classify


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
            ("Packages/PlayerCore/Tests/PlayerCoreTests/PlaybackQueueTests.swift",): (True, False),
            ("docs/DESIGN.md", ".swift-format"): (True, False),
            # Only iOS packaging.
            ("Info.plist",): (False, True),
            ("xtool.yml",): (False, True),
            ("Resources/AppIcon.png", "Resources/PrivacyInfo.xcprivacy"): (False, True),
            ("README.md", "Resources/AppIcon.png"): (False, True),
            # The union of affected jobs; full verification for unknown paths.
            ("Info.plist", ".swiftlint.yml"): (True, True),
            ("Sources/MusicPlayer/Features/Player/NowPlayingView.swift",): (True, True),
            ("Packages/PlayerCore/Sources/PlayerCore/Track.swift",): (True, True),
            ("Package.swift",): (True, True),
            ("Packages/PlayerCore/Package.swift",): (True, True),
            ("Package.resolved",): (True, True),
            (".github/workflows/ci.yml",): (True, True),
            ("scripts/ci_scope.py",): (True, True),
            ("scripts/check_native_import.swift",): (True, True),
            ("scripts/check_source.py",): (True, True),
            ("README.md", "Sources/MusicPlayer/Core/PlaybackService.swift"): (True, True),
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

                for event, before, head in [
                    ("workflow_dispatch", base, docs), ("push", "0" * 40, docs),
                    ("push", "f" * 40, docs), ("pull_request", "", docs),
                    ("push", docs, docs),
                ]:
                    with self.subTest(event=event, before=before, head=head):
                        self.assertEqual(classify(changed_paths(event, before, head)), (True, True))
            finally:
                os.chdir(original)


if __name__ == "__main__":
    unittest.main()
