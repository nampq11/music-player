#!/usr/bin/env python3
"""Select only the CI jobs affected by a change; default to full verification."""

import os
from pathlib import PurePosixPath
import re
import subprocess
import sys

LIGHTWEIGHT_FILES = {
    ".gitignore", "AGENTS.md", "README.md", "CHANGELOG.md", "CONTRIBUTING.md",
    "CODE_OF_CONDUCT.md", "SECURITY.md", "SUPPORT.md", "LICENSE", "NOTICE",
    ".github/CODEOWNERS", ".github/FUNDING.yml", ".github/PULL_REQUEST_TEMPLATE.md",
    "Resources/AppIcon.svg",  # Design source; xtool packages AppIcon.png instead.
}
DOC_EXTENSIONS = {".md", ".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".pdf"}
PORTABLE_FILES = {".swift-format", ".swiftlint.yml"}
IOS_FILES = {"Info.plist", "xtool.yml", "Resources/AppIcon.png", "Resources/PrivacyInfo.xcprivacy"}


def classify(paths: list[str]) -> tuple[bool, bool]:
    """Return (portable, ios). Unrecognized or empty changes require both."""
    if not paths:
        return True, True
    portable = ios = False
    for path in paths:
        if (
            path in LIGHTWEIGHT_FILES
            or (path.startswith("docs/") and PurePosixPath(path).suffix.lower() in DOC_EXTENSIONS)
            or (path.startswith(".github/ISSUE_TEMPLATE/") and PurePosixPath(path).suffix in {".md", ".yml", ".yaml"})
            or (path.startswith(".github/PULL_REQUEST_TEMPLATE/") and path.endswith(".md"))
        ):
            continue
        if path in PORTABLE_FILES or path.startswith("Packages/PlayerCore/Tests/PlayerCoreTests/"):
            portable = True
        elif path in IOS_FILES:
            ios = True
        else:
            return True, True
    return portable, ios


def changed_paths(event: str, before: str, head: str) -> list[str]:
    """Read the complete Git diff rather than a truncated API file list."""
    if event not in {"pull_request", "push"}:
        return []
    if not all(re.fullmatch(r"[0-9a-f]{40}", ref) and ref != "0" * 40 for ref in (before, head)):
        return []
    # PRs compare from their merge base; pushes compare both endpoint trees.
    separator = "..." if event == "pull_request" else ".."
    try:
        result = subprocess.run(
            ["git", "diff", "--no-ext-diff", "--no-renames", "--name-only", "-z",
             f"{before}{separator}{head}", "--"],
            check=True, capture_output=True, timeout=30,
        )
    except (OSError, subprocess.SubprocessError):
        return []
    # With rename detection disabled, moving code into docs also counts its deletion.
    return [os.fsdecode(path) for path in result.stdout.split(b"\0") if path]


def gate_failures(
    scope: str, portable_required: str, portable: str, ios_required: str, ios: str
) -> list[str]:
    """Gate results from the same workflow run; a selected skip is never a pass."""
    if scope != "success":
        return [f"Scope must pass (got {scope or 'missing'})."]

    failures = []
    for name, required, result in (("portable", portable_required, portable), ("ios-native", ios_required, ios)):
        if required not in {"true", "false"}:
            failures.append(f"{name}: missing or invalid scope decision.")
        elif result != "success" and not (required == "false" and result == "skipped"):
            failures.append(f"{name}: {result or 'missing'}; required={required}.")
    return failures


def run_gate() -> int:
    failures = gate_failures(
        os.getenv("SCOPE_RESULT", ""),
        os.getenv("PORTABLE_REQUIRED", ""),
        os.getenv("PORTABLE_RESULT", ""),
        os.getenv("IOS_REQUIRED", ""),
        os.getenv("IOS_RESULT", ""),
    )
    if failures:
        summary = "Not ready to merge.\n" + "\n".join(f"- {failure}" for failure in failures)
        if os.getenv("PR_DRAFT") == "true":
            summary += "\nMark the pull request ready for review to run the required Apple verification."
    else:
        summary = "All selected checks passed. Only scope-authorized skips are accepted."
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as stream:
        print(summary, file=stream)
    print(summary)
    return int(bool(failures))


def main() -> None:
    event = os.environ["GITHUB_EVENT_NAME"]
    if event == "pull_request":
        before, head = os.getenv("PR_BASE", ""), os.getenv("PR_HEAD", "")
    else:
        before, head = os.getenv("PUSH_BEFORE", ""), os.getenv("GITHUB_SHA", "")
    paths = changed_paths(event, before, head)
    portable, ios = classify(paths)
    outputs = f"portable={str(portable).lower()}\nios={str(ios).lower()}\n"
    with open(os.environ["GITHUB_OUTPUT"], "a") as stream:
        stream.write(outputs)
    ios_summary = "skip (unaffected)"
    if ios:
        ios_summary = "required for merge; deferred in draft" if os.getenv("PR_DRAFT") == "true" else "run"
    summary = (
        f"Changed paths: {len(paths)} (empty or unavailable diff: full verification).\n"
        f"- Static project checks: always\n"
        f"- Portable Swift checks: {'run' if portable else 'skip'}\n"
        f"- iOS build and simulator: {ios_summary}\n"
    )
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as stream:
        stream.write(summary)
    print(summary)


if __name__ == "__main__":
    if sys.argv[1:] == ["--gate"]:
        sys.exit(run_gate())
    if sys.argv[1:]:
        sys.exit("Usage: ci_scope.py [--gate]")
    main()
