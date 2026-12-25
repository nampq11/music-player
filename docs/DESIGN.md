# Design

SwiftUI and Observation present one local library on iOS 18+. The target device is iPhone 15/iOS 27; the development path is Ubuntu 24.04, Swift 6.4, SwiftPM and xtool. There is no Xcode project or runtime third-party dependency.

## Ownership

| Layer | Responsibility |
| --- | --- |
| PlayerCore | Portable track metadata, owned paths and atomic catalog storage; playlists, favorites and history; queue occurrences, repeat/shuffle, validated playback checkpoint restoration. No Apple media frameworks. |
| LibraryStore / AudioImport | Main-actor catalog publication only after successful persistence. A cancellable worker coordinates the Files copy, verifies and reads a self-contained audio file, fingerprints the original bytes and writes a bounded cover thumbnail. |
| PlaybackService / PlaybackBindings | One AVPlayer and one source of playback intent. Item identity and seek tickets reject stale completions. The bindings own and remove system registrations; the service owns the audio session, queue, timer, checkpoints and history callback. |
| SwiftUI | Library, Playlists and Search share a mini player and reveal controls as needed. Native navigation, menus, VoiceOver actions, adaptable rows and system colors. No separate view model holds a second queue or player. |

The system Now Playing publisher uses only the selected track’s generated JPEG thumbnail. A track change clears its old artwork immediately and cancels any pending decode. One image is retained across transport and progress updates; an unreadable thumbnail leaves the text and transport controls intact.

### Import batches

The native Files picker admits audio and folders. Directory discovery reads metadata while the selected root is scoped; it skips hidden items and package contents, does not follow symbolic links, and stops after at most 25,000 encountered entries in one selection. A relocated or unreadable provider root is reported rather than expanding its scope. The plan contains only candidate URLs and counts, not contents. Reopen each authorized scope for the coordinated file copy and verify the directory chain and regular-file boundary again. No picker URL is persisted.

One batch runs at a time. Discovery, media inspection, copying and hashing run off the main actor; each successful catalog transaction remains atomic on the catalog owner. The report starts indeterminate during discovery and then shows processed/total for the known items. Cancellation stops between files or at existing worker checkpoints, discarding any staged, uncommitted item; an in-flight provider request or system copy may need to finish before stopping. Unseen files after an interrupted, inaccessible or bounded scan cannot be counted. Folder-provider behavior and sustained import responsiveness on iPhone remain to be verified.

## Presentation

On iOS 26.1 and later, SwiftUI owns the floating tab bar, search-role tab and conditional mini-player bottom accessory. The first iOS 27.2 simulator preview did not render the accessory; a shared safe-area inset restored controls and was verified visually on the target iPhone and simulator. Subsequent inspection of the actual Mach-O executables found SDK 18.0 despite compilation using iOS 27.1, consistent with the [Swift linker driver's SDK-root issue](https://github.com/xtool-org/xtool/issues/351). The iOS-only manifest linker settings forward xtool's installed iPhoneOS SDK root (Linux) or the explicitly selected device/simulator SDK root (Apple host) to Clang rather than changing the deployment target or rewriting the binary. The SDK version gate must pass before accepting the restored native UI. Older OS versions retain the safe-area inset and conventional search field. Navigation and controls use the adaptive Fermata accent and native appearance.

Library keeps the saved sort preference, uses artwork-first adaptive album tiles with a list at accessibility text sizes, and keeps artist and album identities consistent with grouped search results. Search debounces input and sorts a cancellable immutable track snapshot off the UI actor; only a result matching the current query and catalog is rendered. Playlists expose favorites, recents and history without duplicating catalog state. Now Playing is a focused artwork and transport surface; queue and audio properties are presented separately. Queue edits still use stable occurrence IDs and the complete native reorder list, even when the reading view distinguishes the current item and upcoming items. Audio properties and output route controls remain factual and unchanged.

The app declares the system launch screen in its bundle configuration, as required by the iOS 27 SDK. Apple-runner verification requires both device and simulator executables to record their actual selected SDK and the iOS 18.0 deployment target; the portable read-only bundle check also works on Ubuntu.

The simulator smoke captures empty and populated library previews in light and dark appearance using only a disposable silent fixture and paused checkpoint. A required local Tesseract OCR check recognizes the selected synthetic track title in the bottom quarter of both populated previews; the selected track sorts first, outside that region. Apple Vision failed on the hosted macOS VM even in CPU-only mode, so the verification uses Tesseract without adding an app dependency. This catches a missing mini player but is not a comprehensive visual comparison or device accessibility/audio verification.

Collection actions replace the playback queue, never the catalog. Songs use the displayed sort; Albums and Artists follow browse order and the same within-release ordering as their detail screens. Favorites use the displayed list; a playlist uses its saved membership order. “Your playlists” flattens user playlists in display order, keeping repeated tracks as distinct occurrences; it does not include the separate Favorites or Recently Played shortcuts. Shuffle All permutes the entire queue, including the starting occurrence, and retains the original occurrence order for unshuffle and restoration. Regular shuffle toggling continues to preserve the already-playing occurrence and its elapsed time.

## Storage and invariants

Application Support/MusicPlayer contains Music/ for the original bytes, Artwork/ for generated JPEG thumbnails, library.json, playback.json and playback-position.json. The picker’s original URL is not persisted. Tracks are identified by UUID, not by title or position. Each app-owned audio filename matches its catalog UUID. The original array-only index is read without rewriting on open; its next mutation writes the versioned catalog. Unreadable, conflicting or unknown-version catalogs are not replaced. Existing optional format/artwork fields can remain unavailable for tracks imported by older versions.

The catalog and its relationships are written atomically. Track deletion saves removal of references before deleting the owned files: a failed write leaves the playable catalog untouched, and a crash can leave an unreferenced app copy rather than a broken live reference. Unknown files are not swept or deleted. New imports use a streaming SHA-256 of the copied data; same-size pre-digest legacy candidates are compared byte-for-byte. The original encoded file is never normalized or resampled.

Library and Search use the same release identity: album title and album artist, falling back to track artist. Within each release, order by disc (untagged means disc 1), then numbered tracks before unnumbered, then natural title and stable track ID. Editions with identical title and effective album artist are not distinguished. The importer reads iTunes album artist/track/disc and ID3 TPE2/TRCK/TPOS tags exposed by AVFoundation. Other tag formats may be unavailable. Missing or malformed tags do not block import. Album artist identities are bounded by raw UTF-8 bytes and character count; invalid names fall back to the track artist rather than being truncated into a different release identity. Release-order sorting groups tracks once before sorting releases and their tracks.

A missing album tag record distinguishes older imports from a completed scan of an untagged file. Settings offers to refresh only uninspected tracks, off the UI actor, using the readable app-owned originals. Unreadable files remain eligible for retry. The commit changes only current tracks still lacking those tags; library IDs, personal data, queue checkpoints and audio bytes are unchanged.

Each queue occurrence has its own ID, including duplicates. The checkpoint stores occurrence and track IDs, user order, shuffle order, selection, repeat mode and position; it resolves current library records at restore rather than trusting stored paths. Save a full queue for structural/selection changes, with a fresh generation and fallback position. Seek, pause, lifecycle and periodic progress saves write a separate small atomic record, applied on restore only when its generation and occurrence match and its position is valid. Restore paused. A snapshot of the current version that fails to decode or validate restores an empty queue and is replaced by the next queue change; an unknown-version or unreadable snapshot is left untouched. Explicit Play can reactivate after an interruption even if iOS never sends the matching end notification; a user pause or expired sleep timer prevents automatic resume. The sleep timer is session-only. Recents deduplicate the bounded event history; the callback fires on actual playing state, not merely on selection. Sorting by recent addition uses insertion order.

Play Next inserts each batch immediately after the selected occurrence; a later Play Next batch goes ahead of the previous one. Play Last appends in collection order. In shuffled queues the same edits apply relative to that occurrence in the saved original order, so turning shuffle off retains each request. A batch creates one structural checkpoint at the current position; only an initially empty queue needs a new player item, loaded paused.

### Library storage management

Storage usage is a cancellable off-main snapshot of regular files with recognized names in the immediate Music and Artwork directories, optional Lyrics directory, and the three catalog/checkpoint files. It reports logical file lengths rather than allocated disk blocks. UUID-named unindexed files are accounted separately; unknown paths and links are not counted or cleaned. Removal intersects the confirmed UUID selection with the current catalog and writes one atomic catalog transaction removing songs and every personal reference. Queue reconciliation observes that catalog; paused restoration also filters missing identities. Only after this commit does a worker attempt the individual owned-file removals, continuing through errors and reporting partial cleanup. A crash after commit may leave unindexed bytes but cannot restore the deleted records. No orphan cleanup is offered.

A Linux Swift 6.4.4 release-mode scan of 10,000 synthetic 4 KiB audio paths and 2,000 128-byte artwork paths measured 41,216,000 logical bytes in 1.013 seconds. A concurrent 20 ms main-actor heartbeat ran 48 times during that scan, with a longest observed interval of 28.2 ms. This verifies background scanning on that host, not SwiftUI rendering or iPhone responsiveness.

## Scale check

On a Linux host with Swift 6.4.4 in release mode, a synthetic 10,000-entry shuffled queue encoded to 1,340,176 bytes. The periodic position record was 115 bytes; five atomic updates left the full snapshot unchanged and restored the correct occurrence at 42 seconds. Compact encoding measured 3.99 microseconds median across 501 iterations, compared with 46.2 milliseconds for the old full-queue encode (five iterations). These are bookkeeping measurements, **not** iPhone audio measurements. Full structural commits still scale with queue size. A 10,000-track synthetic catalog encoded to about 2.34 MB in 59.8 milliseconds (median of five, before disk I/O); personal library mutations still commit this index synchronously. Profile large libraries on the target before promising smoothness or choosing incremental storage.

## Audio engine decision

| Candidate | Compatibility and maintenance | Target measurement |
| --- | --- | --- |
| [AVPlayer](https://developer.apple.com/documentation/avfoundation/avplayer) | Selected: native local file items, OS decoders and routes, little graph or buffer management. App-managed item transitions do not establish gaplessness. | No on-device latency, energy or gap measurement yet. |
| [AVAudioEngine / AVAudioPlayerNode](https://developer.apple.com/documentation/avfaudio/avaudioplayernode) | Can schedule buffers/segments and support a processing graph. The app would own scheduling, conversion and route reconfiguration; more code to verify for the present no-DSP product. | Not benchmarked on the target. |
| [SFBAudioEngine](https://github.com/sbooth/SFBAudioEngine) | Additional decoders and a queue; upstream conditions gapless playback on matching sample rates and channel counts. Adds native dependencies, licensing review and cross-toolchain integration. | Not benchmarked on the target. |

Use the playback category, leave rate negotiation to iOS and read the session rate only while active. The codec comes from a stream description, not an extension; unavailable values remain unknown. Matching rates alone do not prove bit-perfect output. EQ, ReplayGain and guaranteed gapless playback are deliberately not offered.

Before changing engines, compare the same authorized files and fixed routes on the target phone: codec success, time to first audible sample, seek latency, inter-track discontinuity for matched and mixed formats, route recovery, memory and sustained energy. Record device/OS, route, test files and repetitions; compare measured results, not feature claims. A Linux unit test or macOS importer check does not measure iPhone output.

## Verification

See the [build and device procedure](../README.md#ubuntu-2404-build-and-deploy). CI intentionally separates portable tests from an unsigned xtool package and an Apple-framework import smoke. There is no SDK archive, signing identity or test recording in the repository.
