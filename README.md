# Music Player

An offline iPhone player for audio files you own or have permission to use. Built with SwiftUI, Swift Package Manager and xtool. No account, streaming catalog, runtime third-party dependencies, Xcode project or Xcode IDE.

## Listen

1. Open **Library → Import music**, choose audio files or a folder in Files (where the provider permits it) and allow the provider to finish preparing its local copies. The import report shows discovery and counts as the batch progresses; use **Cancel import** to stop while retaining completed imports. Reopen the report from the progress icon beside the mini player. After import, that provider and network are not required for playback.
2. Browse Songs, Albums or Artists, or use the dedicated Search tab to find tracks, albums and artists. Tap a song to play its collection. Open a song’s actions to favorite it, queue it, add it to a playlist, or remove the app’s copy. Removing the app’s copy never removes the original in Files.
   Choose **Play Next** or **Play Last** in the song, album or playlist actions menu to queue one or more songs in the displayed collection order. Queueing does not start or interrupt playback. An empty queue selects its first song paused.
3. Tap the mini player for Now Playing, output routing, shuffle/repeat, sleep timer and the queue sheet. Open the Now Playing options menu for Audio Information. The Library options menu opens Settings, which also provides the timer, queue, audio information and history clearing. The queue reopens paused at the saved position, never playing unexpectedly.

Imports preserve original bytes. MP3, FLAC, WAV, AAC, M4A and ALAC (usually in M4A) depend on the **actual container and decoder**, not the extension. AIFF and CAF are also admitted when readable. Unplayable and protected assets are rejected. Identical file bytes are treated as duplicates; different encodings of the same song are not. Only extracted cover thumbnails are resized. Folder discovery skips hidden items and packages, refuses symbolic links, and inspects at most 25,000 entries per batch; select smaller folders if that limit is reached. Unknown items after an interrupted scan are not counted. Cancellation waits for an in-flight Files provider request or system copy to finish when it cannot be interrupted safely.

Use **Play All** for the displayed order or **Shuffle All** to start a shuffled collection. The controls also work inside an album, artist, playlist or Favorites. Under **Your playlists**, they play your playlists in order and keep a song each time a playlist contains it. Neither control edits a playlist.

Use an item's actions menu to **Pin to Library**: songs, albums, artists, playlists, Favorites and Recently Played can be pinned. The expandable Pins strip opens collections without playing; the explicit play button starts the pinned song alone. Use **Library → Manage Pins** or **Edit Pins** to reorder or unpin shortcuts. Pins are separate from Favorites and do not change playlist membership or the current queue.

Open **Library → Customize Library** to choose library artwork, track duration, compact rows and the default browse view for a new app session. These device-local presentation preferences do not change music, playlists or the playing queue.

For music imported by earlier versions, open **Library → Settings → Refresh Album Details** to pick up supported album artist, disc and track tags. This reads only the app’s existing copies; no reimport is needed.

For offline lyrics, open **Now Playing → More playback options → Lyrics**. The app shows supported embedded lyric text from the app-owned audio file. Open **Lyrics options → Import Lyrics File…** to associate a local .lrc file you are authorized to use; the app copies the selected bytes, leaving the original unchanged. Valid timestamps highlight the corresponding lines; tap a timed line to seek without starting or pausing playback. Follow Playback remains optional. Untimed text is readable without inferred timing. Supported file encodings are UTF-8 (optional BOM) and UTF-16 with BOM; oversized, unsupported and empty files show a readable error. Remove the imported lyric file to return to embedded lyrics. No lyrics are fetched online.

**Library → Settings → Audio processing** defaults to Direct Playback, which bypasses optional processing. Select Enhanced Playback to enable the ReplayGain controls; Off is the default gain selection. Switching to Direct bypasses gain immediately without forgetting a saved Track/Album choice. Earlier installations with explicitly enabled ReplayGain retain that choice in Enhanced Playback. Track or Album reduces level using supported local ReplayGain tags (ordinary ID3 TXXX and FLAC Vorbis comments); the other gain is used if the selected one is missing. Missing gains use unity. Quieter tracks cannot be boosted, and other tagging formats such as M4A freeform tags are not supported. Use **Refresh ReplayGain Tags** for earlier imports. No audio bytes or system volume settings are changed.

Open **Library → Settings → Library Storage** to see the logical sizes of recognized library files. Use **Edit** to select multiple songs, then confirm **Remove Selected**. Only the app’s selected copies and saved references are removed; Files originals are unaffected. Unindexed UUID-named files are listed separately and never automatically cleaned.

## Back up and recover a library

1. In **Library → Settings → Library Backup**, choose **Export Backup** and save the JSON file in Files. Choose **On My iPhone** for a device-local copy, or a location you control that will survive removing the app or losing the phone. Keep a separate copy of your authorized original audio.
2. On a fresh installation, import the **exact original files** first. Filenames may change; the encoded bytes must match. Then choose **Choose Backup to Restore**. The preview lists missing originals. If an unreadable song is still indexed, export your current organization before removing that broken app entry and reimporting the original. Removing it also removes its local history and references. Older libraries may contain distinct song IDs with byte-identical copies. Backups preserve those IDs, but restoring after reinstall may be ambiguous because duplicate imports are now rejected. Restore against the original IDs when possible; otherwise resolve duplicate entries on the original library and export a new backup. Nothing changes during the preview.
3. Check the preview, then choose **Replace Library Organization** to replace all current playlists, favorites and the song sort. This is replacement, not merge: export the current organization first if you may want it back. Any intervening library change requires a fresh preview.

The backup contains song IDs, byte counts, SHA-256 fingerprints, titles, artists and albums, plus ordered playlists and membership, favorites, and the library sort. Song labels help identify missing originals; the reimported files supply their own tags. It contains **no audio, artwork, lyrics, pins, history, playback queue/position, timer, or audio-output preferences**. It is not encrypted. Files providers may sync a destination you choose; the app itself does not upload the backup.

## Ubuntu 24.04: build and deploy

The app targets iOS 18 or later, with iPhone 15 on iOS 27 as the acceptance device. Use Swift 6.4, xtool 1.26.0 and the matching iOS SDK. The SDK is a build input; the IDE and xcodebuild are not used.

1. Install [Swift for Linux](https://swift.org/install/linux/) and [xtool 1.26.0](https://github.com/xtool-org/xtool/releases/tag/1.26.0) for your CPU. Put the executable on PATH and verify `swift --version` and `xtool --version`.
2. Follow the [xtool Linux setup](https://xtool.sh/documentation/xtool/installation-linux/) to obtain the licensed Xcode 27.1 archive from [Apple Developer Downloads](https://developer.apple.com/download/all/?q=Xcode). Keep it outside the repository.
3. Install the SDK and run the verification gates from the repository root:

   ```sh
   xtool sdk install /absolute/path/to/Xcode_27.1.xip
   xtool sdk status
   python3 scripts/check_source.py
   swift test --package-path Packages/PlayerCore
   xtool dev build
   python3 scripts/check_source.py --app xtool/MusicPlayer.app --sdk 27.1
   ```

   The SDK check reads the executable, not the advertised toolchain version: both device and simulator builds previously recorded iOS 18.0 as the SDK even with iOS 27.1 installed. The manifest uses xtool's installed iPhoneOS SDK in the standard Linux SwiftPM artifact bundle, or an explicit `MUSIC_PLAYER_SDK_ROOT` for alternate SDK locations. It passes that real path to Clang to correct this [upstream linker issue](https://github.com/xtool-org/xtool/issues/351). Pass the installed SDK version to the check; do not alter executable metadata or raise the deployment target to work around it. On an Apple SDK host, set `MUSIC_PLAYER_SDK_ROOT=$(xcrun --sdk iphoneos --show-sdk-path)` for device builds or use the `iphonesimulator` SDK for simulator builds.

   Use `xtool dev build --configuration release` to build the optimized configuration. The unsigned build produces `xtool/MusicPlayer.app`, not an installable App Store release.
4. For USB installation, install the device tools:

   ```sh
   sudo apt update
   sudo apt install usbmuxd libimobiledevice-utils
   ```

5. Unlock the phone, trust the host and enable Developer Mode. Keep the same bundle ID when updating an existing installation; changing the ID creates another sandbox. For a first install, replace the template ID in `xtool.yml` with your own if needed. xtool may prefix development bundle IDs.

   ```sh
   xtool devices --usb --no-wait
   xtool auth login
   xtool dev
   ```

   Authenticate with Apple locally. Do not paste account credentials into chat, commit signing files or redistribute the SDK. Build/signing and device support are independent; only a signed installation on hardware can verify playback.

## Swift code quality

Use the Swift 6.4.4 toolchain's formatter and [SwiftLint 0.65.1](https://github.com/realm/SwiftLint/releases/tag/0.65.1). On Linux, use the release archive for your CPU and place its `swiftlint-static` executable on PATH as `swiftlint`. The static variant checks Swift syntax without SourceKit or an Apple SDK. CI pins the amd64 archive checksum.

From the repository root:

```sh
git ls-files -z '*.swift' | xargs -0 -r swift format -i
git ls-files -z '*.swift' | xargs -0 -r swift format lint --strict
swiftlint lint --strict --no-cache
```

Stage new Swift files before running the formatter so they are included. The formatter owns layout (four spaces, 120-column target); SwiftLint's selected rules cover unsafe casts/unwraps, duplicate logic and other correctness issues, not formatting. Do not enable every rule or automatically rewrite behavior to satisfy a style warning. The checks are development-only and add no app dependencies.

## Verification and release gate

CI selects checks from the actual Git diff on pull requests and pushes to `main`. The lightweight `scope` job always runs static project checks, scope/gate regression tests and records the checked-out commit and tree. The fast review stage also runs the selected portable Swift checks on Ubuntu; reviewers do not need to wait for an Apple runner.

| Changed paths | Portable Swift checks | Native iOS checks required for merge |
| --- | --- | --- |
| Documentation, documentation images, repository templates and metadata, icon SVG design source | Skip | Skip |
| PlayerCore unit tests, Swift formatter or lint configuration | Run | Skip |
| `Info.plist`, `xtool.yml`, packaged app icon PNG or privacy manifest | Skip | Run |
| Production Swift, package manifests or locks, CI and verification scripts, unknown paths | Run | Run |

Mixed changes run the union of affected checks. An unavailable or empty diff and manual workflow dispatch require both.

**Fast review:** Open implementation PRs as drafts while developing, reviewing and simplifying them. Drafts run the selected Ubuntu checks without acquiring an Apple runner. Once the reviewed revision is ready, mark the PR Ready for review. The workflow automatically reruns; only after its selected fast checks pass does it queue `ios-native`, the single Apple job containing the unchanged debug/release build, native importer and simulator/OCR checks. Updates to a ready PR repeat the required checks; convert it back to draft during further development. For dependent work, use a reviewed integration PR containing the exact commits to be merged rather than requesting Apple runners for every intermediate draft. The integrated tree must pass all its selected checks before merging.

**Merge gate:** The existing required check name `ios` is now a lightweight Ubuntu job that inspects the outcomes of `scope`, `portable` and `ios-native` in the same run. A selected skipped, missing, failed or canceled job cannot pass the gate, including when Apple verification is deferred on a draft. Only a successful scope decision that does not require a check permits a skip. When configuring branch protection, require `scope`, `portable` and `ios` (the existing check names); do not require the runner job separately or treat its skipped status as proof of verification. Require the current candidate's checked-out tree, and, if a PR is retargeted or the base changes, update the branch or move it back to draft and then ready to verify the resulting tree before merging. Do not reuse checks from a different source tree. A main code push or manual dispatch still runs all selected checks; only stale PR revisions are canceled, and a later docs-only merge cannot cancel an earlier main build.

The Apple job retains its 15-minute execution timeout; waiting for runner allocation is separate. Its simulator logs report build, boot and install separately so bottlenecks can be measured without reducing coverage or changing runner capacity. When Tesseract is absent, CI optionally restores only public Homebrew downloads, keyed by OS version, architecture and month. Homebrew still installs and verifies packages; a missing or unavailable cache does not bypass any check. The small pinned xtool and SwiftLint downloads keep their explicit checksums. Never cache app binaries, compiler build outputs, Apple SDK archives, simulator state, credentials or library files. Physical-device verification remains required before a release.

Portable tests cover catalog migration, original-byte copying, validation, playlist operations, bounded history, queue changes and paused restoration. CI additionally builds an unsigned iPhone bundle with xtool on a supported Apple SDK runner; the native importer smoke uses disposable **silent** WAV, ID3-tagged MP3 and iTunes-tagged M4A fixtures without playback. CI requires a compatible installed iOS 27 simulator, installs and launches the app on a fresh profile, then captures empty and populated library screenshots in light and dark appearance using synthetic metadata and a paused silent-file checkpoint. The screenshots are available as the short-lived `simulator-ui-previews` artifact; a required local Tesseract OCR check (CI-only, installed from Homebrew if absent) requires the synthetic pinned album and two collection actions in the Library header and the selected track’s title in the bottom quarter of both populated images. This detects missing controls, not general pixel differences or playback behavior. It prefers iPhone 15 and reports the actual model and runtime if a different iPhone profile is required. No test plays music. These checks cannot establish physical-device behavior. See the pull request checks for the exact revision’s outcome.

Before shipping on the target phone:

- [ ] Install, launch, import authorized examples of each codec/container, including a malformed file, renamed duplicate and artwork. Cancel a Files selection; verify previous music is still available.
- [ ] Select a local folder and, where supported, a Files-provider folder with nested audio files, renamed duplicates, unsupported files and an unavailable item. Confirm progress and final counts, cancel during discovery and during import, and check committed tracks and source bytes remain intact. Retry after a provider or storage failure; verify playback remains responsive throughout.
- [ ] With authorized originals held separately, export to Files and cancel one restore. Test upgrade and reinstall: reimport originals with new filenames, check the missing-file preview, explicitly confirm replacement, and verify playlist order, favorites, sort and unchanged audio bytes. Keep the backup outside the app’s container.
- [ ] Disable network; play, pause, resume, seek and advance. Compare source and stored file digests for an authorized test import. Read source properties and active session rate separately.
- [ ] With VoiceOver on, check the collection-specific Play All and Shuffle All labels, focus order, light/dark appearance and largest text size. Start a tagged multi-disc compilation and a playlist; verify the first song, shuffle/unshuffle, return from background, and paused restoration. Empty collections have no playback controls.
- [ ] Create/edit a playlist, favorite a song, review history, reorder a repeated song in the queue, exercise all repeat/shuffle states and timer expiry. Remove the current track and reopen the app; verify paused restoration and intact originals.
- [ ] On both Lock Screen and Control Center, switch between two authorized tracks with different covers, then one without a cover. The artwork should follow immediately or clear while loading; verify pause/resume, seek, next and previous still work.
- [ ] Open Lyrics on tracks with authorized embedded text, timed and untimed .lrc files, and no lyrics. Verify association persists offline, malformed input leaves the prior association intact, seeking/repeating/changing songs highlights only supplied times, timed-line taps and VoiceOver button actions seek without changing play/pause intent (negative times clamp to the start and times beyond duration to the end), VoiceOver reads the current-line state, Follow Playback stays optional, and removal does not affect the original audio or selected lyric file.
- [ ] Lock the display. Test an interruption with and without an end notification, manual recovery, wired disconnect without speaker leakage, Bluetooth and AirPlay changes, and sleep timer expiry while locked.
- [ ] Pin and unpin songs, albums, artists, playlists and the built-in collections. Reorder, reopen the app, refresh album tags, remove an anchor with another group member remaining, and delete a pinned playlist. Verify opening a pinned collection never starts playback; VoiceOver and larger text can manage, reorder and unpin all shortcuts. Verify a large pinned library remains responsive.
- [ ] Check VoiceOver, large Dynamic Type, Reduce Motion, light/dark appearance, native tab minimization, persistent mini player, search and queue presentation, responsiveness, storage failure, peak memory on a large embedded cover and sustained energy on a representative library.
- [ ] With authorized tagged and untagged files, test Direct Playback and Enhanced Playback with ReplayGain Off, Track and Album, including upgrading a previously enabled setting, switching to Direct while playing and back to Enhanced, positive requested gain, missing/malformed tags, mode persistence, transitions, system volume, remote commands and speaker, wired, Bluetooth and AirPlay routes. Confirm Direct bypass, retained gain selection and available attenuation, not full normalization; record actual device measurements/limitations and check original bytes.

- [ ] In Library Storage, compare audio sizes for an authorized import, select multiple songs including the current song, confirm removal and reopen the app. Verify playlists, history, favorites, queue restoration and original files; check responsiveness on a representative large library and a failed/partial storage removal.

ReplayGain attenuation requires physical output verification. There is no verified gapless, full loudness normalization, EQ or bit-perfect mode. This is not a signed or device-qualified release until the checklist passes.

[Product](docs/PRODUCT.md) · [Architecture and engine decision](docs/DESIGN.md) · [Security](docs/SECURITY.md) · [Development instructions](AGENTS.md)
