# Music Player

A native, standalone iOS offline music player starter. Built with SwiftUI, Swift Package Manager and xtool from Linux; no Xcode project or cloud service.

## Status

This is an initial source-code prototype, not a verified iOS release. It implements local import, metadata, search, a sequential playback queue, a player screen, and system audio integration. Actual audio compatibility, background behavior and signing require an iPhone test.

## Target environment

- Ubuntu 24.04 LTS, x86_64 or ARM64 with a compatible xtool build.
- iPhone 15, iOS 27, with Developer Mode enabled for local development.
- Swift 6.4 series and a matching Darwin Swift SDK (the current xtool Linux guide specifies Xcode 27.1).
- Stable xtool 1.x; check the official compatibility instructions before upgrading.

The iOS SDK is still necessary, but Xcode IDE and xcodebuild are not used. The project has no `.xcodeproj`.

## Setup

1. Install Swift for Ubuntu 24.04 using the [official Swift installation guide](https://swift.org/install/linux/). Follow the xtool guide's toolchain version requirement.
2. Install USB/device support:
   ```bash
   sudo apt update
   sudo apt install usbmuxd libimobiledevice-utils
   ```
3. Install the stable xtool release for your Linux architecture from [GitHub releases](https://github.com/xtool-org/xtool/releases). Avoid 2.x prerelease updates until explicitly tested.
4. Obtain the matching Xcode archive from [Apple Developer Downloads](https://developer.apple.com/download/all/?q=Xcode). Accept Apple's SDK license and keep the archive outside the repository. Follow [xtool's Linux setup](https://xtool.sh/documentation/xtool/installation-linux/) to extract/install its Darwin SDK:
   ```bash
   xtool sdk install /path/to/Xcode_27.1.xip
   xtool sdk status
   ```
   Use the exact path to your downloaded archive and the matching SDK version for your toolchain.
5. Authenticate interactively with xtool when deploying:
   ```bash
   xtool auth
   ```
   Signing and provisioning depend on Apple's services, account and device support. Do not store Apple ID credentials or signing files in the repository.
6. Connect your iPhone via USB, unlock it, trust the computer and enable Developer Mode in Settings. Check the connection with `ideviceinfo` or `xtool devices`.
7. Set your own unique bundle ID in `xtool.yml`. The supplied `com.example.musicplayer` is a starting placeholder and may be prefixed by xtool during development signing.

## Build, deploy and test

From the repository root:

```bash
# Build without installing on the phone
xtool dev build

# Build, sign and install on the connected iPhone
xtool dev

# Linux-native tests for the portable model and queue
swift test --package-path Packages/PlayerCore

# Static configuration checks (Python 3)
python3 scripts/check_source.py
```

The first cross-build may take longer because Swift modules for the iOS SDK must be built. If the phone is not detected, consult the official xtool setup/troubleshooting guide. Apple account login or provisioning can fail independently from compilation. No simulator workflow is assumed on Ubuntu.

## Features in the starter

- Files picker import of user-authorized audio, copying original bytes without conversion.
- Durable local audio files and metadata index; title, artist, album, duration and available source sample rate.
- Local library search, sequential queue, play/pause, seek, previous/next and automatic advance.
- Now Playing and source/session sample-rate display.
- Background audio configuration, remote media controls, interruption and route-change handling.

Codec support still depends on iOS being able to decode the specific file/container. Album artwork, playlists, favorites, gapless playback, shuffle/repeat and crossfade are not implemented yet.

## Device acceptance checklist

- [ ] Build and install successfully on Ubuntu 24.04 and iPhone 15 / iOS 27.
- [ ] Import authorized MP3, FLAC, WAV, AAC/M4A and ALAC-in-M4A samples.
- [ ] Import cancellation, unsupported files, malformed files and insufficient storage do not corrupt existing library data.
- [ ] Library persists after terminating and reopening the app.
- [ ] Disable network access and verify local playback, seek and queue navigation.
- [ ] Lock the screen and verify continued playback and media controls.
- [ ] Test phone/audio interruptions, headphones disconnect and Bluetooth route switching.
- [ ] Check source and actual session sample rate against a known file and output route.
- [ ] Compare hashes of source and stored file where accessible to verify lossless copying.

## Documentation

- [Product principles](docs/PRODUCT.md)
- [Design and technical decisions](docs/DESIGN.md)
- [Security and threat model](docs/SECURITY.md)
- [Repository instructions for coding agents](AGENTS.md)

## Verification status

The repository must pass the portable tests and iOS build before a device release. Static checks alone are not a substitute for compiling Swift or testing audio. No sample audio files are included.
