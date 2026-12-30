# Using AmpX

AmpX opens as three windows docked together: **Player**, **Equalizer** and **Playlist**.

New here? Press `⌘?` in the app (**Help → AmpX Help**): it shows how each window works, with pictures to try.

- **Play:** [Add music](#add-music) · [Windows](#windows) · [Player](#player) · [Equalizer](#equalizer) · [Playlist](#playlist) · [Library](#library) · [Ratings](#ratings)
- **DJ:** [rekordbox](#rekordbox) · [Automix](#automix) · [Lights](#lights)
- **Look up:** [Keyboard shortcuts](#keyboard-shortcuts) · [Troubleshooting](#troubleshooting)

## Add music

- Drag files, folders or M3U playlists onto the Player or the Playlist. Dropped between two songs, they land there
- **File → Add Files…** (`L`) or **Add Folder to Playlist…** (`⇧L`); folders are scanned recursively
- In the Finder, **Open With → AmpX** adds the files and plays the first one
- The eject button on the player
- Press Play: with an empty playlist it asks for files, otherwise it starts the playlist
- **File → Load Playlist… / Save Playlist…** for M3U files

Supported formats: MP3, FLAC, WAV, AIFF, M4A, Opus and Ogg Vorbis.

## Windows

- **Move:** drag a window by its title bar. It snaps to other windows and to the screen's edges. Dragging the Player moves every window docked to it.
- **Title bar buttons:** minimize (Player only; it takes the other windows with it), collapse/expand, close.
- **Show/hide:** the **EQ**, **PL**, **LIB** (library) and `automix` buttons on the player, the player's menu button, or the **View** menu.
- **Window menu:** minimize (`⌘M`), collapse or expand the focused window (`⌥⌘C`), close (`⌘W`), show all windows.

## Player

- Transport buttons, seek bar, volume and balance, **Shuffle** and **Repeat**
- **Playback → Normalize Volume (ReplayGain)** evens out the volume of tracks that have ReplayGain tags. Automix uses its own levels instead.
- **Mini visualizer:** click to cycle through modes. Right-click to choose a mode or color palette.

## Equalizer

- 10 bands (60 Hz to 16 kHz) plus preamp, ±12 dB
- **ON** enables the EQ. **PRESETS** has built-in presets, **Save Preset…**, **Load EQF…** and **Reset**.

## Playlist

- Double-click or `Return` plays a track. Click, `⇧`-click and `⌘`-click to select.
- Drag a track to move it. Dragging a selected track moves the whole selection. Hold it at the top or bottom edge to scroll; this also works for files and Library tracks dragged in.
- Right-click a track → **Show in Library** opens the library at that track. It clears the library's filters if they hide it.
- Footer menus: **ADD**, **REM** (remove/crop/clear), **SEL**, **MISC** (sort, reverse, randomize, get info), **LIST OPTS** (new/save/load playlist).
- Drag the bottom-right corner to resize.

## Library

Shows all the music in the folders you choose, to search and filter. Open it with **LIB** on the player (`⌘L`), then add a folder with **FOLDERS → Add Folder…**. AmpX finds new and changed files in it by itself.

- **Find:** type in the search box (`⌘F`), pick a **GENRE** or **ARTIST**, or set a **BPM** range. **CLEAR** removes every filter.
- **Columns:** click a column key to sort, and again to reverse. Right-click the keys to choose the columns.
- Double-click or `Return` replaces the playlist and plays. `⌘↩` or **ADD TO PLAYLIST** adds to the playlist instead.
- Right-click a track for **Play Now** (adds it and plays, keeping the playlist), **Add to Playlist**, **Get Info** and **Show in Finder**.
- Drag a track to a place in the playlist. Dragging a selected track takes the whole selection.
- **MIXES WELL** lists tracks that fit the playing or selected one by key and tempo. With rekordbox data, those that sound most alike come first. An orange `VOCALS` means both would sing at the same time during the mix. Double-click a match to add it to the end of the playlist, or drag it to a place there. Tracks already in the playlist and other versions of the same song are left out.

## Ratings

Click the stars beside a track in the Playlist or in the library's **RATING** column. Click the same star again to clear them. To rate several tracks, select them and right-click → **Rating**.

Any track can be rated. The stars are also saved in MP3, AIFF, WAV and FLAC files; for M4A, Ogg and Opus they stay in AmpX.

To share them with rekordbox, see [below](#rekordbox).

## rekordbox

rekordbox analyzes your tracks: tempo, beats, key, sections and vocals. AmpX uses that to match, mix and light them. It never changes your cues, beat grids or playlists.

What works depends on where you got AmpX. The download reads the XML file that rekordbox exports. Reading rekordbox directly takes a key that the download doesn't have, so for that you [build AmpX yourself](BUILDING.md#rekordboxs-database-key).

| | Download | Your own build with the key |
|---|---|---|
| BPM, key, beat grids and play counts | From an export | Directly, with no export |
| Sections, drops, vocals and tracks that sound alike | With access to rekordbox's analysis | The same |
| Ratings | Through XML files, both ways | Directly, both ways |
| Automix's equal loudness | From ReplayGain tags | From rekordbox |
| [Follow rekordbox](#follow-rekordbox) | No | Yes |

### Use an export

1. In rekordbox, choose **File → Export Collection in xml format** and save the file in your music folder, not in a folder inside it.
2. In the library, add that folder with **FOLDERS → Add Folder…**. AmpX finds the export by itself, and the footer shows `REKORDBOX` and its time.
3. For sections, drops and vocals, choose **FOLDERS → Allow Access to rekordbox Analysis…** and then the folder it opens at.

Export again when you analyze new tracks or correct a grid. AmpX notices the new file.

### Sync with rekordbox

*Needs [your own build](#rekordbox).*

In the library, choose **FOLDERS → Sync with rekordbox…** and then the folder it opens at, `~/Library/Pioneer/rekordbox`. From then on AmpX reads rekordbox directly, with no export: BPM, key, beat grids, cues, label, remixer, composer, color, mix name and play count.

It reads at launch, when you switch to AmpX, when rekordbox quits and after it finds new files. rekordbox can be open. While the sync works, AmpX ignores exports and you can turn XML Auto Export off.

Tracks that are already in rekordbox also have the same stars in both:

- **From AmpX:** your stars are written when rekordbox is closed. While it is open the footer says how many are `WAITING`, and they are written when you quit it, or the next time you open AmpX.
- **From rekordbox:** AmpX reads its stars together with the rest.
- **The first time:** where the two differ, stars you gave in AmpX replace those in rekordbox, which can be many tracks at once.
- If you changed the same track in both, AmpX's rating wins and the report lists the track. Click `REKORDBOX` in the footer to see it.

If the footer says `NOT SYNCED`, click it to see why. AmpX then writes nothing to rekordbox and reads your exports again, except one older than its last direct read.

AmpX only ever writes the rating. Choose the menu item again to turn the sync off.

Before its first write of each day, AmpX copies rekordbox's collection and keeps the last five copies in `~/Library/Containers/com.ampx.macos/Data/Library/Application Support/AmpX/rekordbox backups`. To put one back:

1. Quit rekordbox and AmpX.
2. In `~/Library/Pioneer/rekordbox`, move `master.db` to another place, and `master.db-wal` and `master.db-shm` too if they are there.
3. Copy the backup there and name it `master.db`.

Everything changed in rekordbox after that copy is lost, and AmpX takes over the stars in it.

### Send new tracks to rekordbox

In every library folder that holds a rekordbox export, AmpX keeps a file named `AmpX for rekordbox.xml`. It holds one playlist, **From AmpX**: new tracks with 3 stars or more and, without the sync above, tracks whose rating you changed.

Set it up once, in rekordbox's **Preferences → Advanced**:

1. **Database → rekordbox xml → Imported Library:** choose `AmpX for rekordbox.xml`. The file appears once AmpX has found an export in that folder (see [Use an export](#use-an-export)); keep that export there.
2. Not needed with the sync above. **Others → XML Auto Export:** turn it on and choose the same folder. Each time you quit rekordbox it saves `rekordbox.xml` there, and AmpX reads whichever export is newest. It ignores one older than the last it read.

Then, whenever the library's footer says `TO IMPORT`:

1. In rekordbox, open **rekordbox xml** in the sidebar and click its refresh icon. rekordbox doesn't notice changes by itself.
2. Open **From AmpX**, select all the tracks and choose **Import To Collection**. For tracks you already have it asks whether to load the information: choose **Yes**.
3. Switch to AmpX with the sync above, or quit rekordbox without it, and the tracks leave the list.

Cues, beat grids, comments and genres stay as they are. The title, artist, track and disc numbers and play count go back to what the last export said, so quit rekordbox after editing those and before importing.

Without the sync, ratings changed in rekordbox reach AmpX with the next export. If you changed the same track in both since the last export, AmpX's rating wins.

### Export the playlist

**File → Export Playlist for rekordbox…** saves the playlist as an M3U8 file. In rekordbox, choose **File → Import → Import Playlist**.

### Keep the data in your files

rekordbox doesn't write everything it knows to the files. **FOLDERS → Keep rekordbox Data in File Tags** does: BPM, key, label, remixer, composer and grouping, in MP3, WAV, AIFF, FLAC and M4A files. It shows a summary before it writes for the first time. **Write rekordbox Tags to Selected Tracks** does it once, for the tracks you select.

## Automix

Automix plays the playlist as one continuous set: it matches tempos, lines up the beats and blends the tracks.

1. In rekordbox, check the tracks' beat grids and choose **File → Export Collection in xml format**. Save the file in your music folder. With [Sync with rekordbox](#sync-with-rekordbox) you can skip this step.
2. Add that folder with **File → Add Folder to Library…**, or **ADD FOLDER…** in the Automix window. Optional: **FOLDERS → Allow Access to rekordbox Analysis…** in the library places mixes by rekordbox's sections, and shows drops and vocals.
3. Fill the playlist, open **View → Automix** and press **ON**.

`automix` on the player also opens the window. It is green when Automix is on, and blinks during a mix.

**The window.** Without rekordbox data it shows these steps while Automix is off or nothing plays. Otherwise, the playing track is on top in green, the next one below in blue. The white line is now. The bright core is the bass, with mids and highs around it. Yellow triangles are drops and white lines below a track are vocals. The lighter band is the blend, and the amber line is where the bass changes over. Below are a countdown, the next mix and one cell for each bar of the blend.

- **Click** the playing track to jump there, or a yellow triangle to jump exactly to the drop. A click on the blend or on the next track jumps to 15 seconds before the mix. During a mix, clicks do nothing.
- **Right-click** to choose **Shades of Green and Blue** or **Colors** (bass amber, mids green, highs blue).

**The keys** are also in the **Automix** menu.

- **ON:** Automix on or off. A mix that has started finishes.
- **8 · 16 · 32:** how many bars a blend lasts.
- **BASS SWAP:** only one track's bass plays at a time. **CROSSFADE** fades everything together.
- **AUTO-ADD:** when the playlist ends, adds a track with a matching key and a close tempo, from the same genre if there is one. Among those it takes the one that sounds most like the playing track and avoids overlapping vocals.
- **MIX NOW:** starts the next mix at the next bar, within about 4 seconds.

New settings apply to the next mix, unless it is under 5 seconds away.

**Loudness.** While Automix is on, all tracks play equally loud. When you switch it on or off, the playing track changes gradually, over 30 seconds. This needs [Sync with rekordbox](#sync-with-rekordbox); other tracks use their ReplayGain tags.

**Vocals.** When both tracks would sing at the same time for more than 4 seconds, Automix starts the mix earlier or makes it shorter, and the line says so. This needs access to rekordbox's analysis (step 2). **MIX NOW** mixes where you press it.

**Orange text** says why a mix is a plain 6-second crossfade, or that its vocals overlap:

| It says | Meaning | What to do |
|---|---|---|
| NOT IN THE LIBRARY | AmpX only knows the beats of library tracks | Add its folder to the library |
| MARKED MISSING | The file or its folder can't be reached | Reconnect the drive, or use **FOLDERS → your folder → Relocate…** in the library |
| HAS NO BEAT GRID | rekordbox hasn't analyzed it, or AmpX hasn't read it yet | Analyze it and, without the sync, export again |
| CHANGES TEMPO | Its tempo varies too much to match | Nothing |
| IS A DJ SET | Genre `Sets & Mixes`, or over 30 minutes long | Correct a wrong genre |
| TEMPO TOO FAR | More than 6% apart | Play a track with a tempo in between |
| IS TOO SHORT | No room for a blend | Try fewer bars |
| TOO LATE FOR 16 BARS | You skipped past the mix point | Nothing |
| VOCALS OVERLAP | Both tracks sing during the mix, and there was no better place for it | Try fewer bars or another track |

### Rehearse a set

**Automix → Rehearse Transitions** plays only the transitions of the playlist, with Automix's own blends: 30 seconds before each mix, the blend and 15 seconds after, then the next pair. It turns Automix on and starts at the playing track, or at the first pair if none is left. The player's title shows the pair, the bar where the mix starts, the keys, the tempos and the blend.

- `G` marks the transition as good (`✓`), `R` marks it to practise (`•`). The mark shows on the incoming track's row. During a rehearsal `R` doesn't switch Repeat.
- `Z` / `B` jump to the previous / next pair.
- **Automix → Only Pairs Marked to Practise** skips the rest. It is available once a pair is marked `•`.
- Choose **Rehearse Transitions** again to stop. Automix stays on.

## Lights

AmpX can drive [Lightkey](https://lightkeyapp.com) on the same Mac: the lights follow the beat, also through a mix, and change with each track's sections.

1. Turn on **Playback → Lights**.
2. In Lightkey, click the tempo and choose **External → AmpX**.
3. Link a look to each note below, on MIDI channel 1.

| Note | Held while | rekordbox sections |
|---|---|---|
| 61 | The track has no beat grid | |
| 62 | Groove | Intro, Verse, Outro, or none known |
| 63 | Build | Up |
| 64 | Drop | Chorus: the first, third and so on |
| 65 | Break | Down, Bridge |
| 66 | A mix is running | |
| 68 | Drop B, in place of 64 | Every second Chorus |
| 69 | The last 8 beats of a build before a drop | Up |
| 70 | A fill, until its section ends; not together with 69 | Fill |
| 71 | The track's genre is Psy-Trance, Psychedelic or Trance | |
| 73 | The music is paused | |
| 74 | The music is paused in Drop B, together with 73 | |

Note 67 is a short note on the bass change. Note 60 is one on the downbeat when the beat starts or the look changes; Lightkey doesn't need it while it follows AmpX's tempo.

The beat comes from rekordbox, set up as for [Automix](#automix), which can stay off. The sections also need **FOLDERS → Allow Access to rekordbox Analysis…** in the library; without it every track is Groove. Pausing freezes the look and turns 69 and 70 off; stopping turns the lights off after half a second.

Give 68 a look too, or every second drop is dark. Notes 69 and 70 are meant for a short strobe on top of the look, so give them a higher priority. Strobe can trigger seizures in people with photosensitive epilepsy: keep it to a few beats.

### Follow rekordbox

*Needs [your own build](#rekordbox).*

While you play from rekordbox, on its own or with a controller, AmpX listens to it, finds the track and runs the lights from that track's beats and sections. AmpX only listens: nothing changes in rekordbox. The track doesn't have to be in AmpX's library.

1. Choose **Playback → Follow rekordbox**, and let AmpX record system audio when macOS asks. The sound stays in memory and is never saved.
2. Turn on **Playback → Lights**, set up as above.
3. Open **View → Rekordbox** to see the track, its sections, a countdown to the next one and what the lights do.

AmpX usually finds a track in 2 to 4 seconds. The window says what is going on:

| It says | Meaning |
|---|---|
| ON THE BEAT | The lights follow the track |
| SEARCHING | AmpX is looking for the track |
| HOLDING | Two tracks are playing, or the match is weak. The lights keep their look until one track is clear |
| PAUSED | The lights are frozen |
| NO DATA | AmpX can't read rekordbox's tracks, or this one can't be followed: it is streamed, over 30 minutes long or not analyzed |

When AmpX plays music itself, the lights follow AmpX.

## Keyboard shortcuts

Also in the app, on a keyboard you can try: **Help → Keyboard Shortcuts**. Nothing you press there reaches the player.

| Key | Action |
|---|---|
| `Space` | Play / pause |
| `X` | Play (restarts a playing track) |
| `C` | Pause / unpause |
| `V` | Stop |
| `Z` / `B` | Previous / next track |
| `S` / `R` | Shuffle / repeat |
| `←` / `→` | Seek −/+ 5 s (also with the playlist focused) |
| `↑` / `↓` | Volume |
| `L` / `⇧L` | Add files / add folder |
| `⌘O` / `⌘S` | Load / save playlist |
| `⌘L` / `⌘F` | Show or hide the library / find in it |
| `⌥3` | Get info (selected track in the playlist, otherwise the current track) |
| `⌘T` | Elapsed / remaining time |

With the playlist focused:

| Key | Action |
|---|---|
| `↑` `↓` `Home` `End` `PgUp` `PgDn` | Move the selection (add `⇧` to extend it) |
| `Return` | Play |
| `Delete` | Remove selected |
| `⌘⌫` / `⌘⇧⌫` | Crop to selection / clear playlist |
| `⌥↑` / `⌥↓` | Move selected tracks |
| `⌘A` / `⌘I` | Select all / invert |
| `⌘⇧1` / `⌘⇧2` / `⌘⇧3` | Sort by title / file name / path |
| `⌘R` / `⌘⇧R` | Reverse / randomize |

Right-click a playlist row for Play, Get Info, Show in Finder, Show in Library, Remove from Playlist and Move to Trash.

## Troubleshooting

- **A file won't play:** make sure it is a supported format (above), and check the volume and system output device.
- **A file can't be opened:** add it with Add Files or Add Folder so macOS grants access.
- **Tracks in the library are marked missing:** their drive or folder can't be reached. Connect the drive or, if you moved the folder, choose **FOLDERS → your folder → Relocate…**.
- **macOS won't open AmpX:** see [Install](README.md#install).
- **Something else:** the **Problems** chapter in Help (`⌘?`) has more answers.
