# AmpX

*Modern audio player. Classic spirit.*

A native macOS music player with the Winamp workflow (compact player, equalizer, playlist, visualizer) for local music libraries.

> AmpX is based on a fork of [`mbrukman/winamp-macos`](https://github.com/mbrukman/winamp-macos) (by Matt Greenwood, MIT), a tribute to the original Winamp by Nullsoft.
> Development continues at [`ratovarius/ampx`](https://github.com/ratovarius/ampx).

<img src="docs/images/ampx.png" alt="AmpX player, equalizer and playlist" width="490">

## Features

- MP3, FLAC, WAV, AIFF, M4A, Opus and Ogg Vorbis playback
- 10-band equalizer with presets and Winamp `.eqf` import
- Music library with search, for the folders you choose
- Playlist with M3U load/save, drag and drop, sort and multi-select
- Automix: plays the playlist as a continuous beat-matched set, using your rekordbox beat grids, with a window that shows each mix
- Lights: keeps [Lightkey](https://lightkeyapp.com) on the beat over MIDI and changes its look with each track's sections, also while you play from rekordbox
- Mini visualizer with 8 modes and color palettes
- Every part is its own window: they snap and move together, and any of them collapses or closes
- Media keys and macOS Now Playing
- Built-in Help (`⌘?`) with live pictures of every window to try

<img src="docs/images/visualizers.png" alt="Mini visualizer modes: classic spectrum, mirrored spectrum, waterfall, line waveform" width="480">

## Quick start

Requires macOS 26.0+ to run. Building needs Xcode 26.4+.

```bash
./build.sh --run
```

## Docs

- [USAGE.md](USAGE.md): how to use the app
- [BUILDING.md](BUILDING.md): build, test, lint
- [RELEASE.md](RELEASE.md): cut a release

## Credits

- [`mbrukman/winamp-macos`](https://github.com/mbrukman/winamp-macos): the upstream project, © 2024 Matt Greenwood
- [Webamp](https://github.com/captbaritone/webamp) ([webamp.org](https://webamp.org/)): reference for the classic Winamp 2.x layout
- Winamp by Nullsoft: the original

## License

MIT.
