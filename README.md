# AmpX

*Modern audio player. Classic spirit.*

A native macOS music player with the Winamp workflow: small windows that dock together, an equalizer, a playlist and visualizers. It also has a music library, and mixes your tracks into one continuous set.

**[Download the latest version](https://github.com/ratovarius/ampx/releases/latest)** · [What's new](CHANGELOG.md) · [How to use it](USAGE.md)

> AmpX is based on a fork of [`mbrukman/winamp-macos`](https://github.com/mbrukman/winamp-macos) (by Matt Greenwood, MIT), a tribute to the original Winamp by Nullsoft.
> Development continues at [`ratovarius/ampx`](https://github.com/ratovarius/ampx).

<img src="docs/images/ampx.png" alt="AmpX player, equalizer and playlist" width="490">

## Install

AmpX needs macOS 26.0 or later, on Apple Silicon or Intel.

1. Download the DMG from the [latest release](https://github.com/ratovarius/ampx/releases/latest), open it and drag AmpX to Applications.
2. Open AmpX. The first time, macOS blocks it because it isn't notarized: click **Done**.
3. Open **System Settings → Privacy & Security** and click **Open Anyway**.

Then drop some music on the player. `⌘?` opens Help, with live pictures of every window to try.

## Play

- MP3, FLAC, WAV, AIFF, M4A, Opus and Ogg Vorbis
- 10-band equalizer with presets and Winamp `.eqf` import
- Playlist with M3U load/save, drag and drop, sort and multi-select
- Star ratings, saved in the files
- Every part is its own window: they snap and move together, and any of them collapses or closes
- Media keys and macOS Now Playing
- Mini visualizer with 8 modes and color palettes

<img src="docs/images/visualizers.png" alt="Mini visualizer modes: classic spectrum, mirrored spectrum, waterfall, line waveform" width="480">

## Find

The library searches and filters the folders you choose. **MIXES WELL** lists the tracks that fit the one you play or select, by key and tempo.

<img src="docs/images/library.png" alt="AmpX library: genres and artists, the track table and the MIXES WELL list" width="800">

## Mix

Automix plays the playlist as one beat-matched set, using rekordbox's beat grids. It shows each mix as it happens, and you can rehearse only the transitions.

<img src="docs/images/automix.png" alt="AmpX Automix: two waveforms in the middle of a mix, and a countdown to the bass swap" width="490">

AmpX also keeps [Lightkey](https://lightkeyapp.com) on the beat over MIDI, and changes the lights with each track's sections.

[What works with rekordbox](USAGE.md#rekordbox) depends on the build. The download reads rekordbox's XML exports. Syncing directly with rekordbox, and lights that follow what you play in it, need your own build with rekordbox's database key.

## Build it

Building needs Xcode 26.4+.

```bash
./build.sh --run
```

## Docs

- [USAGE.md](USAGE.md): how to use the app
- [CHANGELOG.md](CHANGELOG.md): what changed in each release
- [BUILDING.md](BUILDING.md): build, test, lint
- [RELEASE.md](RELEASE.md): cut a release

## Credits

- [`mbrukman/winamp-macos`](https://github.com/mbrukman/winamp-macos): the upstream project, © 2024 Matt Greenwood
- [Webamp](https://github.com/captbaritone/webamp) ([webamp.org](https://webamp.org/)): reference for the classic Winamp 2.x layout
- Winamp by Nullsoft: the original

## License

MIT.
