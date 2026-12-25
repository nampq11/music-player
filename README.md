# Music Player

An offline iPhone player for audio files you own or have permission to use. Built with SwiftUI, Swift Package Manager and xtool. No account, streaming catalog, runtime third-party dependencies, Xcode project or Xcode IDE.

## Listen

1. Open **Library → Import music**, choose one or more files in Files and allow any file provider to finish downloading its local copy. After import, that provider and network are not required for playback.
2. Browse Songs, Albums or Artists, or use the dedicated Search tab to find tracks, albums and artists. Tap a song to play its collection. Open a song’s actions to favorite it, queue it, add it to a playlist, or remove the app’s copy. Removing the app’s copy never removes the original in Files.
   Choose **Play Next** or **Play Last** in the song, album or playlist actions menu to queue one or more songs in the displayed collection order. Queueing does not start or interrupt playback. An empty queue selects its first song paused.
3. Tap the mini player for Now Playing, output routing, shuffle/repeat, sleep timer and the queue sheet. Open the Now Playing options menu for Audio Information. The Library options menu opens Settings, which also provides the timer, queue, audio information and history clearing. The queue reopens paused at the saved position, never playing unexpectedly.

Imports preserve original bytes. MP3, FLAC, WAV, AAC, M4A and ALAC (usually in M4A) depend on the **actual container and decoder**, not the extension. AIFF and CAF are also admitted when readable. Unplayable and protected assets are rejected. Identical file bytes are treated as duplicates; different encodings of the same song are not. Only extracted cover thumbnails are resized.

Use **Play All** for the displayed order or **Shuffle All** to start a shuffled collection. The controls also work inside an album, artist, playlist or Favorites. Under **Your playlists**, they play your playlists in order and keep a song each time a playlist contains it. Neither control edits a playlist.

For music imported by earlier versions, open **Library → Settings → Refresh Album Details** to pick up supported album artist, disc and track tags. This reads only the app’s existing copies; no reimport is needed.

For offline lyrics, open **Now Playing → More playback options → Lyrics**. The app shows supported embedded lyric text from the app-owned audio file. Open **Lyrics options → Import Lyrics File…** to associate a local .lrc file you are authorized to use; the app copies the selected bytes, leaving the original unchanged. Valid timestamps highlight the corresponding lines, while untimed text is readable without inferred timing. Supported file encodings are UTF-8 (optional BOM) and UTF-16 with BOM; oversized, unsupported and empty files show a readable error. Remove the imported lyric file to return to embedded lyrics. No lyrics are fetched online.

**Settings → ReplayGain (attenuation only)** is Off by default. Track or Album reduces level using supported local ReplayGain tags (ordinary ID3 TXXX and FLAC Vorbis comments); the other gain is used if the selected one is missing. Missing gains use unity. Quieter tracks cannot be boosted, and other tagging formats such as M4A freeform tags are not supported. Use **Refresh ReplayGain Tags** for earlier imports. No audio bytes or system volume settings are changed.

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

CI selects jobs from the actual Git diff on pull requests and pushes to `main`. The lightweight `scope` job always runs static project checks and scope regression tests without installing Swift or using an Apple runner.

| Changed paths | Portable Swift checks | iOS build and simulator |
| --- | --- | --- |
| Documentation, documentation images, repository templates and metadata, icon SVG design source | Skip | Skip |
| PlayerCore unit tests, Swift formatter or lint configuration | Run | Skip |
| `Info.plist`, `xtool.yml`, packaged app icon PNG or privacy manifest | Skip | Run |
| Production Swift, package manifests or locks, CI and verification scripts, unknown paths | Run | Run |

Mixed changes run the union of affected jobs; an unavailable or empty diff and manual workflow dispatch run both. Only stale PR revisions are canceled; a later documentation merge cannot cancel an earlier main build. When configuring required status checks, require `scope`, `portable` and `ios`. A selected job must pass; intentional skips based on a passing `scope` are not failures. Physical-device verification remains required before a release.

Portable tests cover catalog migration, original-byte copying, validation, playlist operations, bounded history, queue changes and paused restoration. CI additionally builds an unsigned iPhone bundle with xtool on a supported Apple SDK runner; the native importer smoke uses disposable **silent** WAV, ID3-tagged MP3 and iTunes-tagged M4A fixtures without playback. CI requires a compatible installed iOS 27 simulator, installs and launches the app on a fresh profile, then captures empty and populated library screenshots in light and dark appearance using synthetic metadata and a paused silent-file checkpoint. The screenshots are available as the short-lived `simulator-ui-previews` artifact; a required local Tesseract OCR check (CI-only, installed from Homebrew if absent) requires the two collection actions in the Library header and the selected track’s title in the bottom quarter of both populated images. This detects missing controls, not general pixel differences or playback behavior. It prefers iPhone 15 and reports the actual model and runtime if a different iPhone profile is required. No test plays music. These checks cannot establish physical-device behavior. See the pull request checks for the exact revision’s outcome.

Before shipping on the target phone:

- [ ] Install, launch, import authorized examples of each codec/container, including a malformed file, renamed duplicate and artwork. Cancel a Files selection; verify previous music is still available.
- [ ] Disable network; play, pause, resume, seek and advance. Compare source and stored file digests for an authorized test import. Read source properties and active session rate separately.
- [ ] With VoiceOver on, check the collection-specific Play All and Shuffle All labels, focus order, light/dark appearance and largest text size. Start a tagged multi-disc compilation and a playlist; verify the first song, shuffle/unshuffle, return from background, and paused restoration. Empty collections have no playback controls.
- [ ] Create/edit a playlist, favorite a song, review history, reorder a repeated song in the queue, exercise all repeat/shuffle states and timer expiry. Remove the current track and reopen the app; verify paused restoration and intact originals.
- [ ] On both Lock Screen and Control Center, switch between two authorized tracks with different covers, then one without a cover. The artwork should follow immediately or clear while loading; verify pause/resume, seek, next and previous still work.
- [ ] Open Lyrics on tracks with authorized embedded text, timed and untimed .lrc files, and no lyrics. Verify association persists offline, malformed input leaves the prior association intact, seeking/repeating/changing songs highlights only supplied times, VoiceOver reads the current-line state, and removal does not affect the original audio or selected lyric file.
- [ ] Lock the display. Test an interruption with and without an end notification, manual recovery, wired disconnect without speaker leakage, Bluetooth and AirPlay changes, and sleep timer expiry while locked.
- [ ] Check VoiceOver, large Dynamic Type, Reduce Motion, light/dark appearance, native tab minimization, persistent mini player, search and queue presentation, responsiveness, storage failure, peak memory on a large embedded cover and sustained energy on a representative library.
- [ ] With authorized tagged and untagged files, test ReplayGain Off, Track and Album, including positive requested gain, missing/malformed tags, mode persistence, transitions, system volume, remote commands and speaker, wired, Bluetooth and AirPlay routes. Confirm available attenuation, not full normalization; record actual device measurements/limitations and check original bytes.

ReplayGain attenuation requires physical output verification. There is no verified gapless, full loudness normalization, EQ or bit-perfect mode. This is not a signed or device-qualified release until the checklist passes.

[Product](docs/PRODUCT.md) · [Architecture and engine decision](docs/DESIGN.md) · [Security](docs/SECURITY.md) · [Development instructions](AGENTS.md)
