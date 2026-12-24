# Product

## Vision

A standalone, local-first iOS music player that makes a personal audio library easy to import, browse and listen to without an internet connection.

## Users

People who own or have permission to use local audio files and want a reliable, lightweight, privacy-respecting listening experience.

## Product principles

- Offline is the default. A connection must not be required for playback.
- The original imported file is authoritative; never reduce its quality to save storage.
- Playback should feel native on iOS, including background audio and system controls.
- Be honest about audio quality. File format and sample rate are not proof of bit-perfect output.
- Prefer an uncluttered library and player over social or discovery features.
- Ask for no account, tracking permission or network access in the initial product.
- Use a simple, accessible interface with system type, controls and colors.

## Initial product scope

- Import supported local files from the iOS Files picker.
- Retain the original bytes and read the title, artist, album, duration and available sample rate.
- Browse and search the library offline.
- Select a track, play, pause, seek, advance or restart within a sequential queue.
- Show source and audio-session information.
- Continue playback while the device is locked, and integrate system media controls.
- Store the music library locally and restore it at app launch.

Playlist editing, favorites, album artwork, shuffle/repeat, playback state restoration and advanced audio processing are desirable future additions, not claims about the initial implementation.

## Non-goals

- Spotify cache access, download, stream ripping, or evasion of access controls.
- A streaming service, social feed, cloud backend, account system or remote analytics.
- An exact copy of an existing music player's interface.
- Guaranteed bit-perfect output on every iOS route.
- A desktop or Android client.

## Success criteria

On the intended iPhone, a user can import an authorized audio file, switch off connectivity, play it, lock the device, and control playback using the system UI. Imported bytes remain identical to the source file; the library survives a restart. Errors are visible and actionable without damaging existing audio. Device verification is required before these criteria can be considered met.
