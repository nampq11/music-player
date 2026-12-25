# Security

## Scope

A single-user, offline iOS app. The Files picker and the on-disk catalog/checkpoint are the input boundaries. There is no backend, HTTP client, content provider, listening socket, account, tracking, remote metadata lookup or service-cache integration. A Files provider may retrieve a user-selected file on the user's behalf. AirPlay and Bluetooth are explicit system routes, not app uploads.

## Controls

- Treat names, tags, stream properties and media bytes as untrusted. Coordinate a regular local file read and hold security-scoped access only during the copy. Generate app-owned UUID paths; do not open paths supplied by tags or playlists. Reject symbolic-link inputs and unrelated filenames.
- Verify the local container with Audio Toolbox, require a playable finite-duration audio stream, reject protected content and forbid AVURLAsset references to external media. Do not attempt to bypass DRM. Optional cover decoding passes at most 16 MiB to ImageIO, producing a 480-pixel thumbnail. AVFoundation materializes the embedded data before the byte limit can be checked; this is not a cap on parser peak memory. Missing/broken artwork does not make the song unusable.
- Hash imported bytes locally for duplicate detection, not telemetry. The library, favorites, playlists and at most 500 listening events are sandboxed. History can be cleared in Settings. Bookmarks hold local identities/position; they do not store picker URLs. Unknown-version or corrupt records fail closed. A damaged playback snapshot of the current version is not restored and is replaced by the next queue change; a playback state failure does not prevent ordinary playback from a healthy library.
- Commit catalog mutations atomically before publishing them to views. Remove references before unlinking only recognized, regular files. An ordinary failed import cleans up its owned files; a crash or cleanup failure can leave an unindexed copy. Do not delete unrelated files to reclaim space.
- Use iOS file protection. Newly imported app-owned audio uses protection until first unlock so the next song can open while the device is locked; the original file is untouched. There is no custom encryption or cloud sync. Standard device backups may include app data according to the user's device settings. The Lock Screen may show track metadata and cover art. Before decoding for system Now Playing, the app checks that its generated local JPEG is at most 2 MiB and at most 480 pixels on each axis. It never looks up a cover online.
- Only the audio background mode is requested. The bundled privacy manifest declares no tracking or data collection; app-only sort preferences and local elapsed-time/timer use are declared. Follow [Apple’s privacy manifest guidance](https://developer.apple.com/documentation/technotes/tn3183-adding-required-reason-api-entries-to-your-privacy-manifest) when changing API use.

## Residual risks and distribution

Malformed media still passes through OS parsers. Available storage, Files-provider behavior, OS media support, audio routes, interruptions and harsh process termination must be tested on the physical device. There is no quota or garbage collector for unindexed files; a large import or full disk can fail. A compromised OS is outside the boundary.

Keep private audio, Apple IDs, tokens, certificates, provisioning profiles and Apple SDK archives out of version control and shared artifacts. CI uses read-only repository access, an unsigned build, no signing secrets and no private recordings. Simulator preview artifacts contain only screenshots from a fresh test profile seeded with synthetic metadata and silent fixtures, never a real user library; CI-only Tesseract text recognition runs locally on these disposable images. Reassess purpose, privacy and licensing before adding new decoders, networking or sharing.
