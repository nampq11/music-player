# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versioned releases follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- Check local library integrity on demand, optionally verify saved audio digests, and report missing, changed or unindexed files without modifying anything. ([#68](https://github.com/nampq11/music-player/issues/68))

- View embedded track credits, edit and reset local descriptive metadata, and restore edits through metadata backup v4; original media and playback identities stay unchanged. ([#46](https://github.com/nampq11/music-player/issues/46))

- Import local M3U/M3U8 and pathless playlist JSON with a match preview, explicit corrections and repeated entries; export playlist JSON or M3U8 beside a verified user-selected media layout without copying audio. ([#54](https://github.com/nampq11/music-player/issues/54))

- Track Info distinguishes source encoding, resolution and estimated bitrate from the active route, negotiated session rate/channels and app ReplayGain attenuation. ([#34](https://github.com/nampq11/music-player/issues/34))
- Sleep Timer adds a custom duration and End of Current Track, with remaining time and cancellation from Now Playing or Settings. ([#39](https://github.com/nampq11/music-player/issues/39))
- Undo the last supported queue edit to restore its order, selected occurrence and position while paused; unavailable files are skipped and oversized edits require confirmation. ([#50](https://github.com/nampq11/music-player/issues/50))
- Edit, copy, move, duplicate and merge playlist entries with explicit duplicate policies and reversible membership changes. Repeated occurrences have distinct identities; catalog v2 and metadata backup v3 retain them. Existing supported catalogs and backups remain readable; older app builds cannot read the new formats. ([#51](https://github.com/nampq11/music-player/issues/51))

- Pin local songs, albums, artists, playlists and smart collections in an expandable, ordered Library strip; reorder or unpin without changing favorites, membership or playback. ([#26](https://github.com/nampq11/music-player/issues/26))
- Search the whole library or a collection with accent-insensitive and bounded typo matching, typed local metadata filters, deterministic sorting and explicit playback scopes. Extract supported genre and release-year tags and retain unknown values without inference. ([#27](https://github.com/nampq11/music-player/issues/27))
- Optional Fresh Shuffle reduces recent-song probability in early queue positions while preserving every eligible occurrence and the complete saved cycle. ([#28](https://github.com/nampq11/music-player/issues/28))
- Organize manual playlists in nested folders, preserve contents when a folder is removed, and recover the folder hierarchy through a compatible local backup. ([#29](https://github.com/nampq11/music-player/issues/29))
- Built-in local smart collections and editable AND/OR rules; optional Local Autoplay continues a naturally exhausted queue with one visibly identified local suggestion. Both honor the documented local preferences and missing-data limitations. ([#30](https://github.com/nampq11/music-player/issues/30), [#31](https://github.com/nampq11/music-player/issues/31))
- On-device listening totals, Top Tracks, Fermata Recap, persistent Private Listening, confirmed history removal and explicit local summary export. No remote analytics or inferred durations. ([#32](https://github.com/nampq11/music-player/issues/32))
- Accessible quick actions, reversible automatic-play skips, album/performer navigation, ordered batch playlist additions, remaining queue duration and confirmed clearing that retains the current occurrence. ([#33](https://github.com/nampq11/music-player/issues/33))

- Play Next and Play Last for songs, albums, and playlists, preserving the current playback position and allowing repeated queue entries. ([#6](https://github.com/nampq11/music-player/issues/6))
- Play All and Shuffle All for library collections, favorites, and playlists, with reversible shuffle order. ([#7](https://github.com/nampq11/music-player/issues/7))
- Local cover artwork in system Now Playing, Lock Screen, and Control Center where supported by iOS. ([#8](https://github.com/nampq11/music-player/issues/8))

- Import individual files and folders through Files, with bounded discovery, progress, cancellation, and categorized results. Hidden items and package contents are excluded from folder discovery, and committed imports remain available after cancellation. ([#12](https://github.com/nampq11/music-player/issues/12))
- View logical library storage usage and confirm removal of multiple app-owned songs without deleting original Files sources. Unindexed files are reported, not automatically deleted. ([#13](https://github.com/nampq11/music-player/issues/13))
- Export a local metadata-only backup and preview recovery of playlists, favorites, and library sort against independently retained original audio files. No account or audio upload is required. ([#14](https://github.com/nampq11/music-player/issues/14))
- Read supported embedded lyrics and import authorized local LRC files, highlighting supplied timestamps without fetching lyrics online; tap a nonblank timed line to seek without changing playback intent. ([#15](https://github.com/nampq11/music-player/issues/15))
- Direct Playback bypasses optional processing by default. Enhanced Playback enables optional Track and Album ReplayGain attenuation for supported ID3 and FLAC tags (Off by default); switching to Direct retains the saved gain choice, and prior explicit opt-ins migrate to Enhanced. Gain does not boost quieter audio or change the system volume or imported bytes. Physical output verification remains outstanding. ([#11](https://github.com/nampq11/music-player/issues/11))

### Changed

- Replace the unreleased whole-file JSON catalog with native SQLite transactional row updates, preserving offline media, playlist occurrences, and metadata backup compatibility. Previous JSON test libraries are detected and left intact; no automatic catalog migration or same-container downgrade is supported. ([#69](https://github.com/nampq11/music-player/issues/69))

- Polish the approved music-first interface with inline root titles, Library playback actions in its options menu, remembered Pins expansion, pinned playlist rows, dedicated global Search tab with session-only recent searches, optional Pins display, a lighter progress indicator in the native mini player, focused Now Playing transport and flatter queue and track information. Preserve the existing library and playback workflows.

- Refine the native Library, Playlists, Search, Mini Player, Now Playing, Queue, and Track Info screens. Add device-local library display controls for artwork, duration, compact rows and the initial browse view; preserve saved organization, playback and queue behavior. Physical-device verification remains outstanding. ([#59](https://github.com/nampq11/music-player/pull/59))

- Order albums by disc and track for supported ID3 and iTunes tags, group compilations by album artist when available, and use a consistent fallback for missing tags. Older libraries can refresh uninspected album details without reimporting or rewriting audio. ([#5](https://github.com/nampq11/music-player/issues/5))

### Fixed

- Open the SQLite catalog beneath the canonical system Application Support directory on Apple platforms while retaining no-follow protection.

- Keep an empty queue unshuffled after restoring a checkpoint whose previously saved tracks are no longer available. ([#6](https://github.com/nampq11/music-player/issues/6))

- Correct folder import containment for verified equivalent Darwin path representations without permitting traversal or symbolic links. ([#57](https://github.com/nampq11/music-player/pull/57))

### Security

- Bound and validate local artwork and album artist metadata without fetching remote covers or modifying imported audio. ([#5](https://github.com/nampq11/music-player/issues/5), [#8](https://github.com/nampq11/music-player/issues/8))

Physical-device acceptance remains open in [#9](https://github.com/nampq11/music-player/issues/9). Gapless playback has not been verified; device transition and performance measurements remain tracked in [#10](https://github.com/nampq11/music-player/issues/10) and [#16](https://github.com/nampq11/music-player/issues/16).

## 0.1.0 — Working MVP (milestone baseline)

This section documents the completed [v0.1 milestone](https://github.com/nampq11/music-player/milestone/1) as represented on the main branch. It is a historical MVP baseline, not a published GitHub Release or a claim that all physical-device acceptance tests have passed.

### Added

- Standalone offline playback for authorized local audio files, with imports that preserve the original encoded bytes.
- Native library browsing by song, album, or artist, local search, sorting, playlists, favorites, and listening history.
- Now Playing, mini player, playback queue editing, shuffle, repeat, sleep timer, and paused playback restoration.
- Background playback, system media controls, native output routing, and interruption handling.
- Embedded cover thumbnails and factual source audio information, including the negotiated session sample rate when available.
- Native SwiftUI navigation with light and dark appearance, Dynamic Type and VoiceOver support.
- Ubuntu 24.04 build and device deployment instructions using SwiftPM and xtool.

### Changed

- Refreshed the library, search, queue, and Now Playing presentation for the native iOS 27 interface, retaining compatibility with older supported iOS versions.

### Fixed

- Corrected SDK linking so the executable reports the selected iOS SDK rather than an older SDK, restoring the intended native interface.
- Restored the persistent mini player and added a simulator preview check for its presence.

### Security

- Reject protected or unsupported media, keep original source files untouched, and avoid accounts, tracking, network services, and third-party runtime dependencies.

Full acceptance on the target iPhone remains tracked in [issue #9](https://github.com/nampq11/music-player/issues/9).
