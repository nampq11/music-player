# Design

## Principles

Prefer native APIs, minimal dependencies and clear ownership of state. Keep audio decoding separate from library management and UI. Be honest about measured versus inferred audio properties. Start with the smallest end-to-end implementation that can be tested on the target device.

## Environment

| Item | Decision |
| --- | --- |
| Build host | Ubuntu 24.04 LTS |
| Target device | iPhone 15, iOS 27 |
| Deployment target | iOS 18 or later (proposed; only iOS 27 is the first device target) |
| Toolchain | Swift 6.4 series and matching Darwin SDK from Xcode 27.1, per current xtool Linux setup instructions |
| Build | Stable xtool 1.x and SwiftPM |
| UI | SwiftUI and Observation |
| Audio baseline | AVFoundation, AVPlayer, AVAudioSession |
| Remote media controls | MediaPlayer |
| MVP storage | Original files plus an atomic Codable JSON index |
| Backend | None |

No Xcode project is maintained. The SDK archive is a toolchain input, not an Xcode IDE build workflow. Toolchain/signing compatibility on Ubuntu must be verified, including any xtool release changes.

## Architecture

```mermaid
flowchart LR
    Files[Files picker] --> Store[LibraryStore]
    Store --> Disk[Original audio + JSON index]
    Store --> UI[SwiftUI Library]
    UI --> Player[PlaybackService]
    Core[PlayerCore queue and track model] --> Player
    Player --> Engine[AVPlayer]
    Engine --> Session[AVAudioSession]
    Session --> Output[iOS output route]
    Remote[MediaPlayer system controls] <--> Player
```

- The app is a SwiftPM library product containing the SwiftUI application entry point. xtool packages it into an iOS app.
- The portable local Swift package contains immutable track metadata and sequential queue logic. It is testable on Ubuntu without the Darwin SDK.
- The library store imports files, persists metadata, and resolves only app-owned file paths.
- The playback service owns AVPlayer, queue navigation, system audio session, errors, playback position and remote commands.
- SwiftUI views observe state and send user actions to the services. They do not own the playback engine.

## Audio playback

Copy the original bytes into app-owned storage. Verify that the copied file exposes a playable audio track and finite duration; supported format extensions are not a guarantee that every file will decode. Leave decoding and audio routing to iOS. Request the playback audio session category and enable the audio background mode.

Read source sample rate from the available audio format description, and actual session sample rate from AVAudioSession after activation or route changes. The latter does not describe every possible hardware transport or guarantee lossless/bit-perfect output. No EQ, normalization, crossfade, resampling override, transcoding or upsampling is implemented in this starter.

Use AVPlayer for the first device-validation spike. Sequential transitions are app-managed, not guaranteed gapless. Before adding AVAudioEngine, SFBAudioEngine, or a custom decoder, measure supported formats, transitions, latency, memory, power, and output behavior on the actual device. A future engine should expose operations similar to the existing playback service. Do not add an unverified package dependency solely for theoretical audio quality.

## Data and storage

Use Application Support/MusicPlayer for durable app data:

- Music/: generated UUID file names containing unmodified imported audio.
- library.json: small metadata index written atomically.

If the index cannot be opened or is invalid, fail closed instead of overwriting it. Import uses a staged copy with best-effort removal on error. An unexpected process exit during import can leave an orphaned file; recovery and deletion UI are future work.

JSON is a deliberate first-spike choice to reduce toolchain and schema complexity. Evaluate SwiftData migration after validating macro support with xtool. No binary audio is placed inside a database. Duplicate imports are allowed; deduplication is deferred.

## UI design

Use native controls, dynamic type, light/dark adaptation, VoiceOver labels, and readable layout. Library import and search are first-class. Keep the mini player visible while browsing. Now Playing exposes transport and factual audio information; its decorative artwork is a placeholder until embedded artwork support is implemented.

## Testing and verification

- Portable Swift tests: selected track, boundaries, missing selection, path safety, model serialization.
- iOS compile/packaging: `xtool dev build`.
- Device acceptance: import authorized audio samples for each format, confirm playback and seek, next/previous, lock screen, interruptions, route changes, offline operation, persistence, and error handling.
- Compare source/imported file hashes where accessible; inspect the sample-rate display for known source formats and output routes.
- Measure power and memory before making performance or quality claims.
- Unit tests do not establish iOS build compatibility, remote command behavior or bit-perfect playback.

## References

- [xtool Linux setup](https://xtool.sh/documentation/xtool/installation-linux/)
- [xtool app structure](https://xtool.sh/documentation/xtool/control/)
- [AVPlayer](https://developer.apple.com/documentation/avfoundation/avplayer)
- [Apple playback configuration](https://developer.apple.com/documentation/avfoundation/configuring-your-app-for-media-playback)
- [SFBAudioEngine](https://github.com/sbooth/SFBAudioEngine) (candidate, not a dependency)
