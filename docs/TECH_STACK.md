# Tech stack

## Audio

- Decoding: AVFoundation and CoreAudio (`AVAudioFile`). This covers MP3, FLAC, WAV, AIFF, M4A, and Ogg Opus and Vorbis, with no bundled decoder.
- Tag writing: vendored TagLib (MP3, WAV, AIFF, FLAC and MP4 only).

## Lights

- CoreMIDI: a virtual source named AmpX, which Lightkey listens to. No entitlement is needed.

## Test fixtures

- Generated with Python via uv: `lameenc` (MP3), `mutagen` (tags), the system `afconvert` (FLAC, AIFF, M4A) and FFmpeg (Opus, Vorbis).
