# Security

## Threat model

The initial app is a single-user, standalone player on a personal iPhone. There is no backend, listening network socket, user account or remote content retrieval. The file picker is the only content ingestion boundary. A malicious or malformed file may be supplied by an external Files provider; the app must handle it without exposing other data or crashing unnecessarily. A device with a compromised OS is outside the app's protection boundary.

## Assets

- Imported audio and library metadata.
- Listening habits and any future playback history.
- Apple signing credentials and provisioning data on the build host.
- Application integrity and availability.

## Trust boundaries and controls

- Treat file names, extensions, tags, durations, file sizes and format descriptions as untrusted.
- Import through the system file picker; access security-scoped URLs only for the duration of the copy.
- Generate destination UUID file names and reject unsafe paths in the local index.
- Do not overwrite the user's source, and remove a failed import's partial copy where possible.
- Validate the local audio asset after copying. AVFoundation is responsible for parsing supported audio formats.
- Store imported originals and metadata inside the app's sandbox. Use atomic metadata writes and never automatically replace a corrupt index.
- No analytics, cloud sync, remote requests, credentials, Spotify authentication or third-party downloaders in the initial app.
- Use the smallest possible signing capabilities. Background audio is an Info.plist mode, not a reason to add unrelated entitlements.
- Keep secrets, Apple SDK archives and provisioning files out of the repository and build artifacts shared with others.
- Review any future dependency, license, vulnerability and build script before adding it.

## Accepted risks and open items

- Media parsing remains an OS-framework attack surface. Keep the device up to date.
- Very large files may fail due to storage exhaustion; the initial app has no user-facing quota, free-space preflight or import size cap.
- A crash between the audio copy and index write may leave orphaned files in the app sandbox.
- iOS sandbox and system data protection are the baseline; this starter does not implement custom encryption or encrypted backups.
- iOS device backups may include Application Support data; backup policies and explicit consent for any future synchronization must be decided before shipping.
- Device and interruption behavior, including security-scoped Files providers, must be tested on hardware.
- Never circumvent DRM or import protected service caches. Users must have permission to use the files they provide.

Revisit this threat model whenever network features, metadata providers, external decoders, or sharing are introduced.
