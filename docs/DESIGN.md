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

### Local library backup

Backup v1 is a metadata-only JSON document: a version and SHA-256 for the exact base64-encoded manifest bytes (the digest is computed before base64 encoding). There is no directory tree or audio archive to extract. A conservative byte lower bound on text, records and UUID memberships rejects oversized manifests before serialization; the exact encoded length remains the final limit. It preserves the playlist list and each playlist’s member order; Favorites is an unordered set presented in song-title order. The sort preference is optional in the existing catalog format; older libraries fall back to their previous device preference until a sort change or restore. That lets a restore commit all organization in one atomic index write, without a separate preferences transaction.

Export uses the existing content digest, streaming older undigested app-owned tracks when necessary. Preview streams candidate local originals off the UI actor and checks actual digest and byte count. Reserve verified same-UUID matches first; otherwise require a unique one-to-one digest match after reimport. Older catalogs may include distinct song IDs with identical bytes: preserve these identities in the backup and restore them on the original library when possible, never collapse repeated identities onto one local song. If several old IDs remain ambiguous after reimport, fail closed. Never match on a title or path. A missing original blocks the entire restore; any catalog change since preview requires another preview. Confirmation replaces only playlists, favorites and song sort, preserving current tracks, tags, artwork, sidecars, history, playback and audio settings. Reinstall recovery therefore requires both this document and the separately retained original files.

## Scale check

On a Linux host with Swift 6.4.4 in release mode, a synthetic 10,000-entry shuffled queue encoded to 1,340,176 bytes. The periodic position record was 115 bytes; five atomic updates left the full snapshot unchanged and restored the correct occurrence at 42 seconds. Compact encoding measured 3.99 microseconds median across 501 iterations, compared with 46.2 milliseconds for the old full-queue encode (five iterations). These are bookkeeping measurements, **not** iPhone audio measurements. Full structural commits still scale with queue size. A 10,000-track synthetic catalog encoded to about 2.34 MB in 59.8 milliseconds (median of five, before disk I/O); personal library mutations still commit this index synchronously. Profile large libraries on the target before promising smoothness or choosing incremental storage.

### Reproducing the portable baseline

The scale fixture is metadata only: ten tagged tracks per release, ten performers and a title query matching 10% of the library. The shuffled queue has one occurrence per track. CI exercises the same operations once with 100 tracks and checks their results, including that position saves leave the structural checkpoint byte-for-byte untouched. No benchmark code ships in the app and there is no wall-clock CI gate.

On Linux with Swift 6.4.4, build once, then run each size in a fresh release test process:

```sh
scratch=$(mktemp -d)
swift test --package-path Packages/PlayerCore --scratch-path "$scratch" -c release \
  -Xswiftc -enable-testing --filter metadataScaleBaseline
for round in 1 2 3; do
  for n in 1000 10000; do
    LC_ALL=C.UTF-8 TMPDIR=/tmp FERMATA_BENCHMARK_TRACKS=$n \
      "$scratch/release/PlayerCoreTests-test-runner" --testing-library swift-testing --filter metadataScaleBaseline
  done
done
```

Measured core and benchmark revision: `ca4ab09f337c9777de41fc84c827ff49ab95ac50`. Debian 13.7, Linux 6.18.64 x86_64, virtual Intel Xeon Platinum 8573C (9 logical CPUs, shared host with variable load), Swift 6.4.4 optimized with testability, warm tmpfs. Each operation discards three warmups and times 25 iterations using a monotonic clock. The table reports **median of three run medians / largest of three nearest-rank p95s**, in milliseconds; fixture generation and correctness assertions are outside each timed operation.

| Core operation | 1,000 tracks (ms) | 10,000 tracks (ms) |
| --- | ---: | ---: |
| Search predicate scan | 10.8 / 20.6 | 101.6 / 330.9 |
| Release / track ordering | 6.6 / 13.4 | 106.7 / 253.7 |
| Atomic catalog save | 29.0 / 41.0 | 300.8 / 847.4 |
| Load + validate catalog | 80.1 / 709.7 | 938.2 / 2,842.6 |
| Atomic shuffled queue save | 15.5 / 95.4 | 61.9 / 259.3 |
| Atomic position save | 0.015 / 0.088 | 0.017 / 0.612 |
| Read + restore queue | 11.0 / 27.8 | 89.2 / 148.9 |

Whole-run medians for 1k and 10k respectively: 4.69/50.52 s user CPU, 0.26/0.72 s system CPU, 30.38/58.62 MiB peak RSS. These are child-process resource counters (Linux `wait4`), including the test runtime, fixture construction, warmups and checks, not per-operation allocations. To collect equivalent counters on Linux with GNU time installed, prefix the test runner with `/usr/bin/time -v`. Catalog files were 294,159/2,960,859 bytes; queue files 134,176/1,340,176 bytes; both position files were 115 bytes. The main-actor LibraryStore loads this full index during initialization and saves it on mutation. Trace those spans first during device launch and bulk import; this historical baseline alone does not establish a regression.

This is local CPU and filesystem bookkeeping. Search measures the predicate scan, not sorting results, debounce, rendering or touch latency. Loading includes validation; tmpfs writes are not device flash writes or guarantees of flush durability. Use the observed p95 for each size/operation as an **investigation** threshold, not an automatic failure. Compare base and candidate back-to-back on the same host and data. If two of three candidate medians exceed the control's worst p95, profile the change; if both drift from the historical table, repeat on a quieter host. Do not turn these host-specific figures into an iPhone budget.

### Physical measurement protocol

Use the [functional device checklist](../README.md#verification-and-release-gate) on a disposable test library; never delete a personal library to establish a clean state. For an upgrade, record the existing library and playlist counts, install a locally signed build with the same bundle ID and verify they are retained. Record the exact commit, release configuration, built SDK, phone model and iOS build, route/accessory, negotiated rate, system volume, battery/thermal conditions, free space and fixture count/bytes/codec/rate/channels. Identify files by local test aliases; do not share recordings, paths or signing material. Use only owned or authorized audio; silent fixtures can exercise import, not listening or timing of audible output.

| Scenario | Measure on the target |
| --- | --- |
| App launch and playback startup | Separate terminated-process launch from foregrounding a resident app. Time the tap to first usable library row. Separately, time first Play after launch with inactive session, then warm Play after pausing the same item. Measure to first **output**, not player-ready status. |
| Seek | Seek to known audible landmarks near 10%, 50% and 90% of one file. Measure release of the scrubber to the correct output; record UI progress separately. Use a synchronized external action/output capture and state its resolution; if unavailable, mark output timing unmeasured. |
| Track boundary (#10) | Use a fixed wired route and authorized, adjacent tracks with a non-silent boundary and a continuous reference. Test matched codec/rate/channels, then mixed codec and mixed sample rate separately. Align the same landmarks on either side of the join in the captured output, uninterrupted reference and decoded file pair. Player/route discontinuity is **captured separation minus decoded-pair separation** in ms (positive gap, negative overlap); report padding in the pair versus the reference separately. State capture rate/resolution. If padding is unknown, report end-to-end discontinuity only; below resolution does not mean zero. Only after a repeatable gap, compare preparing the next local item early against today's AVPlayer on the same pairs and route. Keep the current engine unless the difference exceeds measurement uncertainty without breaking occurrence identity, repeat/shuffle, interruptions or paused restore. A different route is a new result. |
| Search and scroll | At 1k and 10k tracks, repeat the same query and swipe sequence. Time final keystroke to usable results on screen, and record dropped/late frames or longest visible stall for a fixed five-screen scroll. Identify artwork density, text size and measurement frame rate. |
| Import and queue | For a fixed batch of 100 local Files items, separately run unique and duplicate batches; time selection confirmation to final counts, record bytes and files/s, errors, peak memory and UI stalls. Restore the same disposable starting catalog between trials. At each library size, reorder/select an occurrence, seek/pause, terminate and relaunch. Compare selected occurrence, order and position after paused restoration; time the user-visible actions separately from any measured storage writes. |
| Gain and sustained playback (#11) | For a build that supports it, compare Off → Track → Album → Off on the same tagged files at fixed safe volume and route. Include absent/invalid tags and a high-peak file; log expected vs measured level change, clipping, transition/remote behavior and Off restoration. Use an output meter before making a level claim. For CPU/memory and energy, compare three 30-minute locked sessions per configuration against locked idle, matching battery/thermal state and power source. State profiler or meter and units. Keep unplugged and instrument-powered runs separate; battery percentage is a coarse observation, not watts. |

Alternate base and candidate in the same setup. Retain raw trial values, failures and measurement resolution; for frequent interactions, aim for at least 20 trials and report median/p95 and sample count. Report longer or rare scenarios individually when there are too few trials for a useful tail. Record only actual results in the issue. Physical latency, continuity, output levels, scrolling and energy are **unmeasured**, not inferred from CI or this table.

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
