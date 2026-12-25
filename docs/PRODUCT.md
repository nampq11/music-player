# Product

## Purpose

A standalone local music player for people who own or are authorized to use their files. It should work in airplane mode after import, feel native while browsing and listening, and keep library and listening history on the device. No signup, tracking, advertisements, catalog, service-cache access or downloads.

## Interface principles

Fermata is music-first: no promotional feed, video or decorative content that competes with listening. Keep common controls within comfortable one-handed reach and use progressive disclosure for secondary actions. Navigation should preserve the selected tab, collection, scroll and search context. Prefer reversible actions where supported; confirm destructive operations when undo is not available. Every gesture needs an accessible button or menu equivalent. Support VoiceOver, Dynamic Type, Reduce Motion and the native system appearance. Give listeners control over library presentation, including whether Pins are displayed, without changing their saved organization or playback.

## Product contract

- Import from Files without moving, rewriting or transcoding the source. Extract available tags, embedded artwork and factual audio properties. Skip byte-identical duplicates; do not infer duplicates from artist or title. Codec support depends on the file, operating system and decoder.
- Keep compilation tracks together when an album artist is tagged. Play albums in disc/track order and let older libraries refresh these details without reimporting music.
- Import multiple files or a selected folder from Files when the provider permits folder selection. Discover nested visible audio files, show progress with cancellation, and report imported, duplicate, unsupported, failed and cancelled items. Previously committed tracks remain available if the batch stops.
- Pin songs, albums, artists, playlists, Favorites and Recently Played in Library. Pins are ordered local shortcuts, separate from Favorites and playback; a collection opens without starting playback, and a song's explicit Play action starts only that song.
- Browse by song, album or artist. Search the whole library or the current playlist or collection with accent-insensitive names, bounded typo matching and local tag filters. Play Results and Play Full Collection make the queue scope explicit; browsing and sorting never start playback or rewrite a playlist. A confirmed removal affects only the app’s copy, including saved references.
- Play, pause, seek, skip, reorder and remove queue occurrences independently, including multiple occurrences of one song. Shuffle is reversible and ends when the queue is empty; manually reordering a shuffled queue adopts the displayed sequence. Repeat One repeats at end-of-item, not on an explicit Next.
- Queue a song, album or playlist with Play Next or Play Last in collection order, without interrupting playback. Adding to an empty queue selects its first song paused.
- Keep Now Playing and a compact mini player while browsing. Support system media commands, background audio, native route selection, interruption handling and a local sleep timer. Restore queue, modes, selection and playhead paused at launch.
- Show offline lyrics already embedded in an authorized track or associated from a selected local .lrc file. Highlight supplied timing only and allow seeking by tapping a timed line without changing playback intent; never fetch, infer or generate missing lyric text.
- Start any nonempty collection with Play All or Shuffle All. Play All starts at the first displayed song; Shuffle All creates one complete order of eligible occurrences without changing the collection. Standard is uniform; optional Fresh favors songs outside the last 20 recorded playback starts. Neither removes intentional duplicates, and both retain the repeat setting.
- Maintain editable local playlists, favorites, recent songs (distinct) and the newest 500 individual playback starts. Offer on-device listening totals, Top Tracks and Fermata Recap for completed periods, based on measured audio advancement, not track length. Private Listening suppresses history and Recap until explicitly turned off. Support confirmed removal of an individual retained play, accurate complete periods, or all listening data without changing audio or the queue.
- Organize manual playlists into nested folders without changing song membership or playback. A confirmed folder removal moves its contents up one level and never removes playlists or audio.
- Use visible song menus, context actions or safe swipes to queue, favorite, or skip a song in Shuffle and Local Autoplay. Skipped songs remain in the library and existing queues, can be played explicitly, and can be restored. From Now Playing, open the current album or performer without losing the underlying browsing context.
- Add a selection to an existing or new playlist in source order without duplicates or playback changes. Confirm clearing a queue: keep only the current occurrence, its playhead, transport state and repeat setting; never remove files.
- In Playlists, distinguish editable manual membership from automatically updating smart collections. Pin either kind without starting playback. A local smart playlist matches all or any of its typed rules; absent metadata and cleared/private listening are not inferred.
- Local Autoplay is Off by default. When enabled and a queue naturally finishes with Repeat Off, continue with one available, visibly marked local suggestion or stop. An explicit queue action takes priority; no service or music download is involved.
- Back up local library organization through Files without an account. Recovery requires authorized original audio and an explicit preview and confirmation; it never recreates music from names or alters audio.
- Show local library storage usage and support confirmed multi-song removal. The app never cleans unindexed files automatically or deletes source files in Files.
- Present factual container/codec properties and the negotiated audio-session rate. Direct Playback bypasses optional processing regardless of saved gain selections. Only Enhanced Playback permits optional ReplayGain attenuation, with Off as the default gain selection. When enabled, reduce playback volume from supported track or album metadata without boosting quieter songs or changing stored audio. Do not promise full normalization, gapless transitions, EQ, bit-perfect output or improved sound without verification.

## Acceptance

The target is iPhone 15 on iOS 27. A user must be able to import an authorized sample, play offline, lock the phone, control playback and resume the same library after restart. Controls must remain usable with VoiceOver and larger text. File errors must be actionable and must not destroy the original music. The [device checklist](../README.md#verification-and-release-gate) is the release gate, not a claim that physical tests have passed.
