# Agent Instructions

## Project context

- Read [PRODUCT.md](docs/PRODUCT.md) for product principles and scope.
- Read [DESIGN.md](docs/DESIGN.md) for technical decisions and verification.
- Read [SECURITY.md](docs/SECURITY.md) for trust boundaries and accepted risks.
- Keep these documents authoritative and concise. Do not duplicate their content here.

## Development

- Use Swift, SwiftUI, SwiftPM, and xtool. Do not introduce an Xcode project.
- Prefer native frameworks and small, testable components.
- Preserve imported audio bytes; never re-encode audio during import.
- Do not add network services, Spotify integrations, or dependencies without a documented reason.
- Use English for source code, comments, UI labels, tests, and documentation.
- Keep Apple-specific code in the app; keep the portable core independent of Apple frameworks.

## Placement

- Follow the [source layout](docs/DESIGN.md#source-layout). Keep app navigation in `App`, native services in `Core` and screens in their owning `Features` folder. Use `Shared` for code already used by multiple features.
- Match portable tests to the owning PlayerCore domain. When moving native importer inputs, update [the smoke build](scripts/build_native_import.py) and check CI scope coverage.

## Verification

- Follow the path-based CI policy in [README.md](README.md#verification-and-release-gate). Use draft PRs for implementation/review and mark them ready only after portable review. Before merging, require the exact checked-out candidate's `scope`, selected `portable` and `ios-native` checks, and the stable `ios` merge gate to pass; only scope-authorized skips are acceptable. Never merge a draft whose required Apple checks are deferred.
- Run the static checks for every change; apply Swift formatting, lint, unit tests, iOS builds and device checks below only where relevant to the selected scope or release. Documentation and repository metadata do not require Swift builds. Manual CI dispatch runs both jobs.
- Keep the path allowlist in `scripts/ci_scope.py` and its regression tests aligned with package targets, resource references and CI dependencies. Unknown paths and CI/build logic changes require full verification.
- Stage new Swift files, then format before committing: `git ls-files -z '*.swift' | xargs -0 -r swift format -i`.
- Require clean formatting: `git ls-files -z '*.swift' | xargs -0 -r swift format lint --strict`.
- Run `swiftlint lint --strict --no-cache` with SwiftLint 0.65.1; see [tool setup](README.md#swift-code-quality). Do not introduce broad rule suppressions or behavior-changing automatic fixes.
- Run `python3 scripts/check_source.py` for static project checks.
- Run `swift test --package-path Packages/PlayerCore` for portable unit tests.
- Run `xtool dev build` for the iOS build, then `python3 scripts/check_source.py --app xtool/MusicPlayer.app --sdk 27.1` (use the actual installed iOS SDK version). The Mach-O SDK must match the selected SDK without raising the iOS 18 deployment target.
- Verify background playback, interruptions, remote controls, and route changes on the physical iPhone.
- Report commands and their actual results. Never claim unexecuted device tests passed.
- Keep private files, credentials, and signing artifacts out of version control.

## Documentation

Update the affected principle document in the same change when behavior, decisions or threats change.
Keep temporary implementation plans and task tracking outside the principle documents.

## Changelog

- Keep [CHANGELOG.md](CHANGELOG.md) focused on notable user-visible changes, not plans or implementation logs.
- Record only integrated changes under Unreleased, grouped by Added, Changed, Fixed, Deprecated, Removed, or Security as applicable. Reference relevant GitHub issues or pull requests when useful.
- For parallel work, the orchestrator or release owner consolidates entries after integration to avoid competing changelog edits.
- Move Unreleased entries into a dated version section only for an approved release. Do not imply an unpublished version or unverified feature has been released.
