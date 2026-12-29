# Tech stack

## Audio

- Decoding: AVFoundation and CoreAudio (`AVAudioFile`). This covers MP3, FLAC, WAV, AIFF, M4A, and Ogg Opus and Vorbis, with no bundled decoder.
- Tag writing: vendored TagLib (MP3, WAV, AIFF, FLAC and MP4 only).
- Star ratings in files: `POPM` in MP3, WAV and AIFF, the `RATING` comment in FLAC. rekordbox gets new tracks through an XML file that AmpX writes, and changed ratings directly in its database when the user turns that on.

## rekordbox

- Its database is encrypted with SQLCipher 4, so AmpX includes SQLCipher 4.22.0, built from source like TagLib. The official Swift package is a prebuilt framework, which the ad-hoc signed release build refuses to load.
- The database key comes from `Config/Local.xcconfig`, which git ignores. A build without it only offers the XML.
- With the key, BPM, key, cues and other track data are read from the database, and beat grids from rekordbox's `ANLZ0000.DAT` files. AmpX writes only ratings.

## Lights

- CoreMIDI: a virtual source named AmpX, which Lightkey listens to. No entitlement is needed.
- Core Audio process tap: hears rekordbox's master output to follow its playing track. Needs the system audio recording permission (`NSAudioCaptureUsageDescription`) and the `com.apple.security.device.audio-input` entitlement.
- An XPC service without the sandbox, `RekordboxFiles`: lists the audio files that rekordbox has open, because a sandboxed app can't ask that about another process. It takes no arguments and does nothing else.

## Test fixtures

- Generated with Python via uv: `lameenc` (MP3), `mutagen` (tags), the system `afconvert` (FLAC, AIFF, M4A) and FFmpeg (Opus, Vorbis).
