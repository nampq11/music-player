# Music Player

An offline iPhone player for audio files you own or have permission to use. Built with SwiftUI, Swift Package Manager and xtool. No account, streaming catalog, runtime third-party dependencies, Xcode project or Xcode IDE.

## Listen

1. Open **Library → Import music**, choose audio files or a folder in Files (where the provider permits it) and allow the provider to finish preparing its local copies. The import report shows discovery and counts as the batch progresses; use **Cancel import** to stop while retaining completed imports. Reopen the report from the progress icon beside the mini player. After import, that provider and network are not required for playback.
2. Browse Songs, Albums or Artists, or use the dedicated Search tab to find tracks, albums and artists. Tap a song to play its collection. Open a song’s actions to favorite it, queue it, add it to a playlist, or remove the app’s copy. Removing the app’s copy never removes the original in Files.
   Choose **Play Next** or **Play Last** in the song, album or playlist actions menu to queue one or more songs in the displayed collection order. Queueing does not start or interrupt playback. An empty queue selects its first song paused.
3. Tap the mini player for Now Playing, output routing, shuffle/repeat, sleep timer and the queue sheet. Open **Now Playing → More playback options → Audio Information** for the file’s codec, resolution and estimated audio bitrate when reported. The current song also shows player processing and, during an active session, the actual route, session rate and output channels. These are not a measurement of the final signal. The Library options menu opens Settings, which also provides the timer, queue, audio information and history clearing. The queue reopens paused at the saved position, never playing unexpectedly.

Imports preserve original bytes. MP3, FLAC, WAV, AAC, M4A and ALAC (usually in M4A) depend on the **actual container and decoder**, not the extension. AIFF and CAF are also admitted when readable. Unplayable and protected assets are rejected. Identical file bytes are treated as duplicates; different encodings of the same song are not. Only extracted cover thumbnails are resized. Folder discovery skips hidden items and packages, refuses symbolic links, and inspects at most 25,000 entries per batch; select smaller folders if that limit is reached. Unknown items after an interrupted scan are not counted. Cancellation waits for an in-flight Files provider request or system copy to finish when it cannot be interrupted safely.

Use the **Search** tab for the full library, or **Find in this collection** in an album, artist, playlist, Favorites or Recently Played. Choose **Search options** to combine exact tag names, favorites, duration bounds or import date and change the displayed sort. Search text is literal (not a command or filter language); omitted accents and one typo in a word are supported. **Play Results** uses only the visible songs in order; **Play Full Collection** drops the filters but keeps the chosen ordering. Neither typing nor changing a filter starts playback. To reorder a manual playlist, clear its search and filters, then choose Best match or Collection order. Sorts persist; filters and text are temporary.

In Library, open the **…** menu and choose **Play All** for the displayed order or **Shuffle All** to start a shuffled collection. The controls remain directly available inside an album, artist, playlist or Favorites. Under **Your playlists**, they play your playlists in order and keep a song each time a playlist contains it. Neither control edits a playlist.

Choose **Library → Settings → Shuffle style → Fresh** to favor songs you haven't heard in the last 20 recorded playback starts. **Standard** is the uniform default. Both build a complete order, including intentional repeats of the same song; Repeat All loops that order after its last occurrence. Changing the style or clearing history affects the next shuffle, not the queue you are listening to.

Use an item's actions menu to **Pin to Library**: songs, albums, artists, playlists, Favorites and Recently Played can be pinned. The expandable Pins strip opens collections without playing; the explicit play button starts the pinned song alone. The strip remembers its expanded or collapsed state across visits and launches. Use **Library → … → Manage Pins** or the pencil button labeled **Edit Pins** to reorder or unpin shortcuts. Pins are separate from Favorites and do not change playlist membership or the current queue.

In **Playlists**, use **+ → New Folder** at the top level or inside another folder. Use the actions menu beside a folder to rename, move, reorder or remove it. **Remove Folder and Keep Contents** moves its playlists and subfolders up one level. Use a playlist’s **Move to Folder** action to change its location; its songs, pins and playback are unchanged.

Use a song’s **…** menu, long press, or swipe then tap to queue it, change its favorite state or **Skip in Shuffle & Autoplay**. Skipping does not remove a song, silence it, or change a queue you built. Play it directly at any time; use its actions or **Settings → Skipped Songs** to allow it in automatic play again. In Now Playing, **… → Go to Album / Go to Artist** opens the collection and its song count and total duration.

Use **Library → … → Select Songs…**, or a collection’s **… → Select Songs…**, to select across searches. **Add to Playlist…** lets you find or create a destination; only missing songs are added, in the source order. Canceling before choosing a destination changes nothing. In Queue, **… → Clear Queue…** asks before removing all earlier and upcoming occurrences. Your current song keeps its position, play/pause state and repeat setting. Autoplay remains suspended for that queue even after relaunch, until a new collection or an explicit autoplay reset. The footer shows time left in the displayed pass, not future repeat loops.

Open **Library → Customize Library** to choose library artwork, track duration, compact rows and the default browse view for a new app session. These device-local presentation preferences do not change music, playlists or the playing queue.

For music imported by earlier versions, open **Library → Settings → Refresh Album Details** to pick up supported album artist, disc, track, genre and release-date tags. This reads only the app’s existing copies; no reimport is needed.

For offline lyrics, open **Now Playing → More playback options → Lyrics**. The app shows supported embedded lyric text from the app-owned audio file. Open **Lyrics options → Import Lyrics File…** to associate a local .lrc file you are authorized to use; the app copies the selected bytes, leaving the original unchanged. Valid timestamps highlight the corresponding lines; tap a timed line to seek without starting or pausing playback. Follow Playback remains optional. Untimed text is readable without inferred timing. Supported file encodings are UTF-8 (optional BOM) and UTF-16 with BOM; oversized, unsupported and empty files show a readable error. Remove the imported lyric file to return to embedded lyrics. No lyrics are fetched online.

**Library → Settings → Audio processing** defaults to Direct Playback, which bypasses optional processing. Select Enhanced Playback to enable the ReplayGain controls; Off is the default gain selection. Switching to Direct bypasses gain immediately without forgetting a saved Track/Album choice. Earlier installations with explicitly enabled ReplayGain retain that choice in Enhanced Playback. Track or Album reduces level using supported local ReplayGain tags (ordinary ID3 TXXX and FLAC Vorbis comments); the other gain is used if the selected one is missing. Missing gains use unity. Quieter tracks cannot be boosted, and other tagging formats such as M4A freeform tags are not supported. Use **Refresh ReplayGain Tags** for earlier imports. No audio bytes or system volume settings are changed.

Open **Library → Settings → Library Storage** to see the logical sizes of recognized library files. Use **Edit** to select multiple songs, then confirm **Remove Selected**. Only the app’s selected copies and saved references are removed; Files originals are unaffected. Unindexed UUID-named files are listed separately and never automatically cleaned.

**Playlists → Smart Playlists** has six built-in collections and a rule editor. Choose **New Smart Playlist**, name it and select **All rules (AND)** or **Any rule (OR)**. Rules use reported tags and recorded local listening. Open a collection to see why songs match, play or queue results, pin it or edit a custom definition. Editing rules never changes song files, manual playlists or the current queue. Custom rules are stored on this installation, not in the Files backup.

**Library → Settings → Local Autoplay** is Off by default. With Repeat Off, an exhausted queue can continue with a local suggestion. Generated songs are labeled **Autoplay** in Queue. Play Next and Play Last take priority. A single-song library or a selection without an eligible readable file simply stops.

### Listening history and Recap

Open **Library → Settings → Listening Overview & Recap**. Choose the current UTC week (Monday start), month, calendar year or all time. Turn on **Previous completed period** for a Fermata Recap. Top Tracks opens a local collection with ordinary play and queue controls. Totals measure advancing audio, not track lengths. Older retained starts count even when their duration is unknown; Fermata never fills in missing listening.

**Private Listening** in Settings, History, or Now Playing options stops recording without stopping music and stays enabled after relaunch. Turning it off records the next new play, not a private portion of the current song. Remove an individual play in **Playback History**, a complete UTC period in **Listening**, or all recorded activity in Settings. Old compacted time ranges are unavailable rather than partially erased; clear everything for a full reset. All-time rankings reflect the listening this installation actually retained.

Use **Export This Summary…** for a separate unencrypted JSON file of the selected totals and song/artist/album labels. Choose **On My iPhone** for a device-local file. No audio, raw listening events, or file paths are exported; normal organization backups do not contain listening data.

## Back up and recover a library

1. In **Library → Settings → Library Backup**, choose **Export Backup** and save the JSON file in Files. Choose **On My iPhone** for a device-local copy, or a location you control that will survive removing the app or losing the phone. Keep a separate copy of your authorized original audio.
2. On a fresh installation, import the **exact original files** first. Filenames may change; the encoded bytes must match. Then choose **Choose Backup to Restore**. The preview lists missing originals. If an unreadable song is still indexed, export your current organization before removing that broken app entry and reimporting the original. Removing it also removes its local history and references. Older libraries may contain distinct song IDs with byte-identical copies. Backups preserve those IDs, but restoring after reinstall may be ambiguous because duplicate imports are now rejected. Restore against the original IDs when possible; otherwise resolve duplicate entries on the original library and export a new backup. Nothing changes during the preview.
3. Check the preview, then choose **Replace Library Organization** to replace all current playlists, folders, favorites and the song sort. Restoring an older flat backup places its playlists at the top level. This is replacement, not merge: export the current organization first if you may want it back. Any intervening library change requires a fresh preview.

The backup contains song IDs, byte counts, SHA-256 fingerprints, titles, artists and albums, plus ordered playlists and membership, playlist folders and their hierarchy, favorites, and the library sort. Song labels help identify missing originals; the reimported files supply their own tags. It contains **no audio, artwork, lyrics, pins, smart-playlist rules, automatic-play skip preferences, listening history or aggregates, playback queue/position, timer, or audio-output preferences**. It is not encrypted. Files providers may sync a destination you choose; the app itself does not upload the backup.

## Ubuntu 24.04: build and deploy

The app targets iOS 18 or later, with iPhone 15 on iOS 27 as the acceptance device. Use Swift 6.4.4, xtool 1.26.0 and the matching iOS SDK. The SDK is a build input; the IDE and xcodebuild are not used.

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

5. Unlock the phone, trust the host and enable Developer Mode. Keep the same effective bundle ID and developer team when updating an existing installation; changing the installed ID creates another sandbox. For a first install, replace the template ID in `xtool.yml` with your own if needed. xtool may prefix development bundle IDs; verify the effective installed ID before upgrading. Do not uninstall the existing app as an installation workaround.

   ```sh
   xtool devices --usb --no-wait
   xtool auth login
   xtool dev
   ```

   Authenticate with Apple locally. Do not paste account credentials into chat, commit signing files or redistribute the SDK. For a release-configuration USB installation from the same checkout, use `xtool dev run --configuration release --usb`. Build/signing and device support are independent; only a signed installation on hardware can verify playback.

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

Portable tests cover catalog migration, original-byte copying, validation, playlist operations, bounded history, queue changes and paused restoration. CI additionally builds an unsigned iPhone bundle with xtool on a supported Apple SDK runner; the native importer smoke uses disposable **silent** WAV, ID3-tagged MP3 and iTunes-tagged M4A fixtures without playback. CI requires a compatible installed iOS 27 simulator, installs and launches the app on a fresh profile, then captures empty and populated library screenshots in light and dark appearance using synthetic metadata and a paused silent-file checkpoint. The screenshots are available as the short-lived `simulator-ui-previews` artifact; a required local Tesseract OCR check (CI-only, installed from Homebrew if absent) requires the Library category labels and synthetic pinned album in the Library header and the selected track’s title in the bottom quarter of both populated images. The checker rejects the global search prompt and visible Play All/Shuffle All buttons in the Library header; their two accessible menu actions require interaction verification. An empty-library OCR check also requires import guidance and rejects populated playback controls. This detects missing controls, not general pixel differences or playback behavior. It prefers iPhone 15 and reports the actual model and runtime if a different iPhone profile is required. No test plays music. These checks cannot establish physical-device behavior. See the pull request checks for the exact revision’s outcome.

For a release, freeze user-facing scope and fix only release-blocking defects unless the maintainer approves an exception. Review previous milestone gates and record explicitly approved deferrals. Require full Swift and iOS evidence for the exact candidate tree. Run manual CI if the exact candidate has no complete selected verification (for example, a docs-only candidate); do not start duplicate Apple jobs for an already verified tree. A successful scope-only check or unsigned build does not establish release acceptance. The maintainer may receive a versioned candidate for later physical acceptance; it is not an accepted or published release. Include the debug/release xtool and native importer/simulator results, not just the workflow summary.

Before shipping on the target phone (use a disposable library or verified recovery data, never the maintainer's only copy):

- [ ] With a user-authorized local file, verify Recap for playback across a pause, seek, natural repeat, interruption, route change and background/lock. Toggle Private Listening mid-track and across relaunch. Verify granular deletion, subsequent Top Tracks and the selected Files JSON export; compare elapsed listening against the observed transport without assuming a physical route was audible.

- [ ] Install, launch, import authorized examples of each codec/container, including a malformed file, renamed duplicate and artwork. Cancel a Files selection; verify previous music is still available.
- [ ] Select a local folder and, where supported, a Files-provider folder with nested audio files, renamed duplicates, unsupported files and an unavailable item. Confirm progress and final counts, cancel during discovery and during import, and check committed tracks and source bytes remain intact. Retry after a provider or storage failure; verify playback remains responsive throughout.
- [ ] With authorized originals held separately, export to Files and cancel one restore. Upgrade a supported prior installation in place with the same effective bundle ID and verify tracks, playlists, favorites, artwork, settings and paused checkpoint. Separately, on a disposable reinstall, reimport originals with new filenames, check the missing-file preview, confirm replacement, and verify playlist order, favorites, sort and unchanged audio bytes. Keep the backup outside the app’s container. Test corrupt/unknown-version backups, missing app-owned media, storage exhaustion and interruption; operations must leave a coherent catalog and preserve original Files sources.
- [ ] In airplane mode (Wi-Fi off) and under a recorded poor connection, browse, search and play already-imported tracks. Exercise pause/resume, rapid seeks/skips and automatic advances. Compare SHA-256 digests of originals and stored copies before and after representative library operations. With Track Info open, compare an authorized lossless and lossy file on speaker and each available wired, Bluetooth and AirPlay route; check port name/type, session rate/channels and player processing separately from file properties. Pause, interrupt, disconnect and inspect a different song; do not display stale output. Record unavailable routes and values without guessing the final signal.
- [ ] With VoiceOver on, check the Library options menu exposes Play All and Shuffle All for Songs, Albums and Artists, with the expected collection labels and ordering; the controls remain visible in collection details. Verify that opening or dismissing the menu alone never changes playback. Check focus order, light/dark appearance and largest text size. Start a tagged multi-disc compilation and a playlist; verify the first song, shuffle/unshuffle, return from background, and paused restoration. Empty collections have no playback controls. Select Fresh, shuffle a playlist with recorded listening history, and change the style mid-queue: the selected occurrence and playhead must not move. Check natural progression to exhaustion, Repeat All wrapping, explicit skips and recovery after an unreadable file.
- [ ] Create/edit a playlist, favorite a song, review history, reorder a repeated song in the queue, exercise all repeat/shuffle states and timer expiry. Remove the current track and reopen the app; verify paused restoration and intact originals.
- [ ] In Playlists, use VoiceOver and the largest text size to create a nested folder and playlist, move it, reorder siblings and confirm folder removal keeps its contents. Check the same hierarchy after relaunch and a Files backup/restore.
- [ ] On both Lock Screen and Control Center, switch between two authorized tracks with different covers, then one without a cover. The artwork should follow immediately or clear while loading; verify pause/resume, seek, next and previous still work.
- [ ] Open Lyrics on tracks with authorized embedded text, timed and untimed .lrc files, and no lyrics. Verify association persists offline, malformed input leaves the prior association intact, seeking/repeating/changing songs highlights only supplied times, timed-line taps and VoiceOver button actions seek without changing play/pause intent (negative times clamp to the start and times beyond duration to the end), VoiceOver reads the current-line state, Follow Playback stays optional, and removal does not affect the original audio or selected lyric file.
- [ ] Run at least 60 minutes of locked/background playback with automatic transitions, playlists, shuffle, repeat and queue changes; measure sleep timer expiry in a separate locked run if needed. Test interruptions with and without an end notification, manual recovery, unreadable-track recovery, wired disconnect without speaker leakage, Bluetooth and AirPlay changes; record any unavailable route. Terminate/relaunch after an interruption and in each repeat mode; restoration must remain paused.
- [ ] Pin and unpin songs, albums, artists, playlists and the built-in collections. Reorder, collapse and expand the strip, reopen Library and relaunch to verify the last expanded state, refresh album tags, remove an anchor with another group member remaining, and delete a pinned playlist. Verify opening a pinned collection never starts playback; VoiceOver and larger text can manage, reorder and unpin all shortcuts. Verify a large pinned library remains responsive.
- [ ] Open each smart collection; pin and edit a custom AND/OR rule, then change favorites, clear history and confirm results update. Check empty states and larger text. With authorized local files, turn Autoplay on/off, let the last song finish with Repeat Off, One and All, enqueue a song manually, hide or skip a candidate, clear the queue, pause, interrupt, expire the sleep timer and relaunch. Verify no unwanted resume, at most one labeled automatic occurrence, and manual occurrences remain intact.
- [ ] From a scrolled search or collection, open Now Playing and visit its album and performer, then return to the same browse position. Check root, context and swipe actions with VoiceOver, large text, light/dark appearance and playlist edit mode. Skip a favorite, manually play it, restore it, and review automatic selection. Select songs across searches, cancel, then choose an existing and a new playlist; verify order, deduplication and unchanged playback. Clear a queue containing repeated songs: cancel first, then confirm mid-song, preserving occurrence, position, pause/play and repeat. Check the remaining duration with Repeat One and after changes.
- [ ] On the accepted iPhone, try global and collection search at 1,000 and 10,000 synthetic tracks, including search during playback, rapidly superseded queries and VoiceOver/larger text. Confirm Library and Playlists do not expose the global search field; the Search tab does. Submit and clear a recent query, navigate into a collection, then use its own scoped search without changing global history. Confirm result order, both explicit playback scopes and preserved playlist order. Record debounce, off-main computation and first visible usable results separately using the performance protocol in DESIGN.md; portable timings are not device UI measurements.
- [ ] Review Library, Albums/Artists, Search, Playlists, Favorites, Now Playing, Queue, Settings, import/progress, metadata and Lyrics in light/dark appearance. Verify VoiceOver labels/order/actions, large Dynamic Type, Reduce Motion, state announcements and truncation; exercise empty/loading/no-results, missing artwork, error and large-library states. Observe the steps to find music, add to queue, return from Now Playing, change collections and resume. Aim for one gesture or at most two deliberate taps for common queue actions where practical, with discoverable menu/button alternatives. Verify appropriate tab/scroll/search context retention, mini-player persistence and nonblocking feedback. Verify native tab minimization and a representative library's responsiveness.
- [ ] With authorized tagged and untagged files, test Direct Playback and Enhanced Playback with ReplayGain Off, Track and Album, including upgrading a previously enabled setting, switching to Direct while playing and back to Enhanced, positive requested gain, missing/malformed tags, mode persistence, transitions, system volume, remote commands and speaker, wired, Bluetooth and AirPlay routes. Confirm Direct bypass, retained gain selection and available attenuation, not full normalization; record actual device measurements/limitations and check original bytes.
- [ ] In Library Storage, compare audio sizes for an authorized import, select multiple songs including the current song, confirm removal and reopen the app. Verify playlists, history, favorites, queue restoration and original files; check responsiveness on a representative large library and a failed/partial storage removal.

- [ ] Repeat the [physical performance protocol](docs/DESIGN.md#physical-measurement-protocol) for launch, search/scroll, import, playback latency/seek/transitions and queue persistence at 1k/10k entries. Compare measured device baselines, including peak memory for large embedded covers, CPU, energy and catalog/checkpoint write stalls. Agree practical regression limits after measurement; an aspirational target is not a PASS.

ReplayGain attenuation requires physical output verification. There is no verified gapless, full loudness normalization, EQ or bit-perfect mode. This is not a signed or device-qualified release until the checklist passes.

### Prepare and accept a release candidate

1. Prepare a versioned candidate with maintainer approval. The v1.1 candidate sets `CFBundleShortVersionString` to `1.1.0` and `CFBundleVersion` to `111` in `Info.plist`; later candidates must increase the build number ([xtool Info.plist configuration](https://xtool.sh/documentation/xtool/control/)). Declare both values explicitly instead of relying on generated defaults. Keep the configured bundle ID unchanged; the `version: 1` field in `xtool.yml` is the configuration schema, not the app version. Record the candidate commit and verify a clean checkout.
2. From that checkout on Ubuntu, run the documented source, format, lint and core checks. Record toolchain versions, SDK status, and build and inspect the candidate:

   ```sh
   git rev-parse HEAD
   git status --short
   swift --version
   xtool --version
   xtool sdk status
   xtool dev build --configuration release
   python3 scripts/check_source.py --app xtool/MusicPlayer.app --sdk 27.1
   ```

   Compare the unsigned bundle identifier and the subsequent effective signed identifier with the intended existing installation; use the actual installed SDK version in the check. No SDK or executable version rewriting. On the trusted iPhone, run the [upgrade and device procedure above](#verification-and-release-gate) using the locally signed release build. The hosted CI unsigned app is not a distributable signed installation.
3. Record acceptance in the release issue: exact SHA, PASS/FAIL/BLOCKED by gate, commands and actual results, CI evidence links, device/iOS/routes, anonymized fixture descriptors, measured baselines, residual limitations and explicitly approved deferrals. Review dependencies, privacy and security controls, including history/logs and the [artifact boundaries](docs/SECURITY.md#residual-risks-and-distribution). Do not publish real-library screenshots, private audio or signing material. If anything changes after verification, verify the new candidate. Obtain maintainer acceptance of that exact revision.
4. Prepare concise English release notes from the integrated [changelog](CHANGELOG.md), covering installation/upgrade and supported formats/features, measured device/OS scope, limitations and links to the accepted revision and evidence. Coordinate the release version/date and changelog before final candidate acceptance so the accepted tree matches its documentation. For the v1.1 candidate the intended tag is `v1.1.0`; only after explicit publication approval create the tag on the accepted SHA and the GitHub Release from that tag. Verify the tag target, release link and version/build consistency. Source distribution remains separate from signed app distribution; upload no app artifact unless its public distribution rights and contents are explicitly reviewed and approved. Do not close the milestone until the release gates pass or are explicitly deferred.

[Product](docs/PRODUCT.md) · [Architecture and engine decision](docs/DESIGN.md) · [Security](docs/SECURITY.md) · [Development instructions](AGENTS.md)
