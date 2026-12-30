# Changelog

What changed in each release of AmpX. Downloads are on the [Releases page](https://github.com/ratovarius/ampx/releases).

## [1.2.0] - 2026-12-30

AmpX grows from a player into a tool for preparing and playing sets. It adds a music library, beat-matched mixing with Automix, star ratings, stage lights and a built-in Help.

Some of it uses the analysis that rekordbox makes of your tracks. The download below reads it from a rekordbox XML export. Reading rekordbox directly needs [your own build](https://github.com/ratovarius/ampx/blob/main/BUILDING.md#rekordboxs-database-key), and those features are marked **own build**. [What each one can do](https://github.com/ratovarius/ampx/blob/main/USAGE.md#rekordbox).

### Added

**Library** (`⌘L`, or **LIB** on the Player)

- Browse, search and filter the music in the folders you choose: genre and artist lists, a BPM range, and sortable columns you can show or hide. New and changed files appear by themselves.
- BPM, key, Camelot key, label, remixer and more, from the files' tags or from rekordbox.
- **MIXES WELL** lists the tracks that fit the playing or selected one by key and tempo. With rekordbox's analysis, the ones that sound most alike come first.
- Drag tracks and matches to any place in the Playlist, one or a whole selection.
- Optional: keep rekordbox's BPM, key, label and other data in the files' own tags.

**Automix** (View ▸ Automix)

- Plays the Playlist as one continuous set. It matches tempos, lines up the beats and blends over 8, 16 or 32 bars, with a bass swap or a crossfade.
- A window with both waveforms, their drops and vocals, the blend and a countdown. Click a waveform to jump there.
- **MIX NOW** starts the next mix at the next bar. **AUTO-ADD** keeps the set going when the Playlist ends.
- Moves or shortens a mix so that two voices don't sing over each other.
- All tracks play equally loud, from their ReplayGain tags or from rekordbox's own measurement (**own build**).
- **Rehearse Transitions** plays only the mixes, and you mark each one as good or to practise.

**Ratings**

- Rate any track with stars, in the Playlist or the Library. They are saved in MP3, AIFF, WAV and FLAC files.
- New tracks with 3 stars or more, and changed ratings, reach rekordbox through an XML playlist that AmpX keeps up to date.

**rekordbox**

- Reads your collection's XML export from a library folder: BPM, key, beat grids, ratings and play counts.
- **File ▸ Export Playlist for rekordbox…** saves the Playlist for rekordbox to import.
- **Sync with rekordbox…** reads the collection directly, with no export, and keeps ratings the same in both. Ratings are the only thing it writes, after a daily backup (**own build**).

**Lights** (Playback ▸ Lights)

- Drives [Lightkey](https://lightkeyapp.com) over MIDI: the lights follow the beat, also through a mix, and change with each track's groove, build, drop and break.
- **Follow rekordbox** does the same while you play from rekordbox, and a new Rekordbox window shows the track, its sections and what the lights do (**own build**).

**Player and Playlist**

- Plays AIFF, M4A, Opus and Ogg Vorbis, besides MP3, FLAC and WAV.
- Drop music, folders and M3U playlists anywhere on the Player or the Playlist. Between two tracks, they land there.
- Dragging a selected track moves the whole selection, and the Playlist scrolls when you hold a drag at its edge.
- Right-click a track for **Show in Finder** and **Show in Library**.
- **Normalize Volume (ReplayGain)**, off by default.
- **Save Preset…** in the Equalizer.

**Help** (`⌘?`)

- Shows how every window works, with live pictures to try, the keyboard shortcuts and answers to common problems.

### Changed

- Every window has a new look, closer to real audio hardware.
- The menus are reorganized. Automix has its own menu, and Window gains Minimize and Show All Windows.
- Play always does something: it starts the Playlist, or asks for files when the Playlist is empty.
- **Open With → AmpX** in the Finder adds the files and plays the first one.
- VoiceOver can use the Player, the Equalizer and the title bars.
- The Playlist scrolls to the playing track only when another track starts.

### Fixed

- All of AmpX's windows come forward together when you switch to it.
- Move to Trash acts on the whole selection. It used to affect only the clicked track.
- AmpX no longer loses its permission to open your files when the Mac restarts.
- The startup sound no longer plays when there is a saved playlist.
- A shuffled playlist started with Play goes through every track once.

### Good to know

- Without rekordbox data, Automix blends tracks with a plain 6-second crossfade.
- If the lights use strobe: it can trigger seizures in people with photosensitive epilepsy. Keep it to a few beats.

## [1.1.3] - 2026-09-26

### Changed

- Each part is now its own window, docked as in Winamp. Windows snap to each other and to the screen's edges, and dragging the Player moves everything docked to it.

### Fixed

- The first click in an inactive window works.
- Windows reopen docked, in the place where you left them.

## [1.1.2] - 2026-09-24

### Changed

- New dark controls that respond to the pointer and to clicks.
- The Equalizer's curve is animated.

### Fixed

- A track can be played again after it ends. Thanks to [@amaschio](https://github.com/amaschio).

## [1.1.1] - 2026-09-22

### Fixed

- AmpX opens on macOS 26.0 to 26.3. Version 1.1.0 asked for 26.4.

## [1.1.0] - 2026-09-20

### Added

- A new native interface: Player, Equalizer and Playlist, each collapsible with a double-click on its title bar.
- Mini visualizers.
- A right-click menu for Playlist tracks, a scrolling track title and Winamp's keyboard shortcuts.

Versions before 1.1.0 were released by the original project, [`mbrukman/winamp-macos`](https://github.com/mbrukman/winamp-macos).

[1.2.0]: https://github.com/ratovarius/ampx/compare/v1.1.3...v1.2.0
[1.1.3]: https://github.com/ratovarius/ampx/compare/v1.1.2...v1.1.3
[1.1.2]: https://github.com/ratovarius/ampx/compare/v1.1.1...v1.1.2
[1.1.1]: https://github.com/ratovarius/ampx/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/ratovarius/ampx/releases/tag/v1.1.0
