# Automix Window (second part of the Automix rework)

**Date:** 2026-12-22 · **Status:** Implemented and checked by the user · **Branch:** `feature/automix-window`, on top of `feature/dj-mode-automix` (PR #17)
**Follows:** [Automix Sound](./2026-12-22-automix-sound-design.md). **Changes:** [DJ mode](./2026-09-11-dj-mode-design.md) § Continue with MIXES WELL. Where they differ, this one applies.

Items marked **(my call)** were not discussed with the user.

## Intent

Automix works, but you can only hear it. The user asked for "some feedback, not just audio, that looks modern and is useful", with Automix's controls in the same place. On the day of the request the library had lost access to its folder: every mix would have been a plain crossfade, and nothing in AmpX said so.

## Goals

- See when the next mix comes, what it will do, and each part of it as it happens.
- See why a mix isn't beat-matched.
- Turn Automix on and off, change its settings and start a mix from the same window.
- `AUTO` picks that stay in the genre.
- A short manual.

## Non-goals

- Editing mix points by hand, or scrubbing the waveforms (clicks came later: [Automix navigation](./2026-12-29-automix-navigation-design.md)). Practising is what the Practice Decks are for.
- Measuring alignment live. **BEATMATCHED** means the mix is planned that way.
- Changing how Automix blends.

## Anti-goals

- Any effect on the audio: no dropouts, and no change to playback with Automix off or the window closed.
- A display that disagrees with what you hear.

## Approaches

| Question | Options | Outcome |
|---|---|---|
| Where | **A new docked window**; Playlist rows (too narrow); a Library panel (often closed while listening); only the Player (no room) | New window, plus a light in the Player (user) |
| Controls | Display only, settings in the menu; **settings as keys in the window** | Keys (user) |
| Waveforms | **Decode the file, and measure loudness and bass**; read rekordbox's own waveforms (only for analysed tracks, and only after the user grants the folder) | Decode **(my call)** |
| Tempo of the picture | Fixed zoom (either the mix or the beats are out of view); **zoom in as the mix approaches** | Zoom (user, in the mockup) |

## Design

![Six states: before a mix, bass swap, after a mix, plain crossfade, Automix off, 32-bar crossfade](./automix-window/mockup.png)

The approved mockup is the reference for layout and look. The reasons below replace its orange line.

### Window

- A module like the Equalizer: 490 × 255 pt, fixed size, with docking, collapse, close and saved position. Title **AUTOMIX**.
- **View ▸ Automix** shows and hides it. It starts closed, also for people whose saved layout predates it. Turning Automix on doesn't open it.
- First position: flush left of the Player, tops aligned, if the screen has room; otherwise flush below the stack **(my call)**.
- Collapsed, it is as tall as the collapsed Equalizer and shows the ON key, the countdown and the bar cells, without waveforms **(my call)**: [picture](./automix-window/collapsed.png).

### Keys

| Key | Does | Same as in the menu |
|---|---|---|
| **ON** | Automix on or off | Automix ▸ Automix On |
| **8 · 16 · 32** BARS | Blend length | Automix ▸ Blend |
| **BASS SWAP · CROSSFADE** | Transition | Automix ▸ Transition |
| **AUTO-ADD** | Adds a track that mixes well when the Playlist runs out | Automix ▸ Auto-Add Tracks When the Playlist Ends (renamed from Continue with MIXES WELL…, **my call**) |
| **MIX NOW** | Starts the next mix | Automix ▸ Mix Now (new, **my call**) |

- Keys and menu show one stored setting, so they always agree.
- As today, a mix that has started finishes as planned, also when Automix is turned off. From 5 s before a mix, new Blend and Transition choices apply to the one after it.
- The keys keep working with Automix off.

### MIX NOW

- The mix starts at the playing track's first bar line at least 2 s away, so within about 4 s. That leaves time to load the next track. The bar can fall mid-phrase; starting now matters more.
- It uses the current settings. If the blend no longer fits before the track's end, it uses the longest of 16 or 8 bars that does, and otherwise the plain crossfade.
- If the pair can't be beat-matched, the plain crossfade starts 2 s later, which leaves time to load the next track.
- A pause, seek, stop or track change before it starts cancels it, and Automix plans normally again.
- Disabled with Automix off, while paused or stopped, without a next track, from 5 s before a mix, and during one.

### Display

**Waveforms.** The playing track is on top in green, the next one below in blue. A white line marks now, and time runs left to right. The bright core is the bass (below about 150 Hz), the paler edge the rest.

- They show what the mix does to the sound: each track's height follows its fade, and its core disappears while its bass is cut. Volume and the Equalizer are not shown.
- A lighter band marks the blend, and an amber dashed line the bass swap.
- The view reaches past the start of the next mix, so its scale tightens as the mix approaches, to about 9 s ahead. Below about 16 s, beat lines appear, with bar lines brighter. They come from Automix's own beat positions.
- When a mix ends, the next track moves to the top and turns green, and the view zooms out to the following mix.
- Titles, tempo and Camelot key sit above and below. Tempo is what is being played, so it moves during easing.
- With Reduce Motion on, the view changes scale in steps instead of gliding, and nothing blinks **(my call)**.

**Status.** Left: a countdown. Middle: what is happening, one cell per bar of the blend (a short next track can make it 4 or 12), and a detail line. Right: a lamp.

| State | Countdown | Line, then detail | Lamp |
|---|---|---|---|
| Mix planned | MIX IN | `16 BARS · BASS SWAP`, `SAME KEY · NEXT TEMPO −0.8%` | green BEATMATCHED |
| Mixing | BASS SWAP IN until the swap (Bass Swap only), then MIX ENDS IN | `MIXING · BAR 6 OF 16`, `TEMPO MATCHED 128.0 → 127.0` | green BEATMATCHED |
| Easing back | MIX IN | `BACK TO ITS OWN TEMPO`, `127.06 → 128.00 BPM` | for the next mix |
| Plain crossfade | MIX IN, then MIX ENDS IN | `6-SECOND CROSSFADE`, the reason in orange | orange CROSSFADE |
| No next track | TRACK ENDS IN | `LAST TRACK`, `AUTO-ADD IS OFF` or `NOTHING TO ADD` | off |
| Automix off | TRACK ENDS IN | `AUTOMIX IS OFF`, `TRACKS PLAY ONE AFTER ANOTHER` | off NOT MIXING |
| Stopped | blank | `NOTHING PLAYING` | off |

Paused, everything stands still. If a key relation isn't one MIXES WELL accepts, the detail shows both keys, such as `2A → 7B`.

**Reasons.** The first that applies, about the playing track (`THIS TRACK…`) before the next one (`NEXT TRACK…`):

| Cause | Text |
|---|---|
| Not in the library | `… IS NOT IN THE LIBRARY` |
| In the library, but its file or folder can't be reached | `… IS MARKED MISSING` |
| A recorded set | `… IS A DJ SET` |
| No beat grid | `… HAS NO BEAT GRID` |
| Tempo varies by more than 8% | `… CHANGES TEMPO` |
| Outside ±6% | `TEMPO TOO FAR: +9.4%` |
| Track too short for a blend | `… IS TOO SHORT` |
| Playback is already past the mix point | `TOO LATE FOR 16 BARS` |

### Player light

A small `automix` beside `mono` and `stereo`: green when on, dim when off, blinking during a mix. Clicking it shows or hides the Automix window **(my call)**. It isn't in the collapsed Player.

### AUTO-ADD picks

- **Pick From** is removed, with its code and the stored Library filter. Picks come from the whole library.
- Order, each group closest tempo first:
  1. same genre, compatible key, inside ±6%
  2. any genre, compatible key, inside ±6%
  3. closest tempo, any key. Beyond ±6% that mix is a plain crossfade.
- Compatible means the same Camelot key, ±1, or the relative key. Genres match when equal, ignoring case. A playing track without a genre starts at group 2.
- As today: tempo is compared with the track's own, half and double tempo don't count, and tracks already played, already queued, `AUTO` tracks the user removed, missing files, and tracks without a grid, of changing tempo, or that are recorded sets are left out.
- The Library's MIXES WELL list keeps its own order.

### Manual

An **Automix** section in `USAGE.md`, at most one page: turning it on, what the window shows, each key, what each reason means and how to fix it, and what Automix needs from rekordbox. The README lists Automix under Features.

## How it fits the code

- **State:** the coordinator publishes one value for the window and the light: state, plan, both tracks and the reason. The planner returns the reason with the plan, so the two can't disagree. Views never work out a mix themselves.
- **Position:** `currentTime` updates every 100 ms, too coarse for smooth motion. The view draws at the display's rate from the deck's clock, interpolated. The picture stays within 30 ms of the player's output; delay added by Bluetooth speakers is not corrected.
- **Waveforms:** computed off the main thread at low priority, only while the window is open and expanded, and kept only for the playing and next track. Until one is ready its lane stays empty and everything else works.
- **Practice Decks:** `feature/practice-decks` has a loudness-only `WaveformPeaks`. This one takes the same name and shape and adds the bass, so that branch can drop its own when it merges.
- **Drawing** pauses when the window is closed, collapsed, hidden or covered, like the other animated views.
- **Brand:** `docs/BRAND.md` gains one line: blue for the next track, amber for the swap marker and orange for warnings.

## Left to the builder

Type names, how the drawing is split into views, waveform resolution, the menu shortcut for the window if a free one fits, and exact spacing in the collapsed form.

## Testing

- **State:** each row of the status table from the coordinator with fake decks; each reason, and their order.
- **Settings:** a key changes the menu and the reverse; changes inside the last 5 s and during a mix leave that mix alone.
- **MIX NOW:** next bar at least 2 s away; blend that doesn't fit; no beat match; cancelled by pause, seek, stop and track change; every disabled case. One muted two-deck test checks that the kicks stay together, as in the pause test.
- **Picks:** each group, order inside it, missing genre, empty groups.
- **Waveforms:** a synthetic kick and hi-hat land in the right band and at the right time; an 8-minute track takes under 2 s on the user's Mac.
- **Layout:** default position with and without room on the left; a saved layout without the window opens with it closed; docking and collapse.
- **Cost:** CPU with the window open during a mix is measured, compared with it closed, and reported.
- **Regression:** `AudioPlayerTests`, `PlaybackIntegrationTests` and `AudioGraphTests` pass unedited; full suite green.
- **By eye and ear (user):** before and after screenshots of the Player, then one Practice Set with the window open.

## Landing

PR #17 merges first, after the listening check. This is then a second PR into `develop`.
