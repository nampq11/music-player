# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versioned releases follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- Play Next and Play Last for songs, albums, and playlists, preserving the current playback position and allowing repeated queue entries. ([#6](https://github.com/nampq11/music-player/issues/6))
- Play All and Shuffle All for library collections, favorites, and playlists, with reversible shuffle order. ([#7](https://github.com/nampq11/music-player/issues/7))
- Local cover artwork in system Now Playing, Lock Screen, and Control Center where supported by iOS. ([#8](https://github.com/nampq11/music-player/issues/8))

### Changed

- Order albums by disc and track for supported ID3 and iTunes tags, group compilations by album artist when available, and use a consistent fallback for missing tags. Older libraries can refresh uninspected album details without reimporting or rewriting audio. ([#5](https://github.com/nampq11/music-player/issues/5))

### Fixed

- Keep an empty queue unshuffled after restoring a checkpoint whose previously saved tracks are no longer available. ([#6](https://github.com/nampq11/music-player/issues/6))

### Security

- Bound and validate local artwork and album artist metadata without fetching remote covers or modifying imported audio. ([#5](https://github.com/nampq11/music-player/issues/5), [#8](https://github.com/nampq11/music-player/issues/8))

Physical-device acceptance remains open in [#9](https://github.com/nampq11/music-player/issues/9).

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
