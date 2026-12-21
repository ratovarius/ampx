# Practice Decks (an on-screen DDJ-FLX4)

**Date:** 2026-12-21
**Status:** Proposed
**Branch:** `feature/practice-decks`, stacked on `feature/dj-mode-automix` (PR #17, unmerged: the user tests Automix before it merges). This work merges after PR #17.
**Related:** [DJ mode](./2026-09-11-dj-mode-design.md) (this design reverses part of its *Non-goals*, see below), Rehearse Transitions and Export M3U8 (short designs, same date).

## Intent

The user plays a DJ gig about two weeks from 2026-12-21, on a **Pioneer DDJ-FLX4** running rekordbox on a laptop. They don't have the controller at home and find rekordbox too complex to learn from. From AmpX they want:

1. To know the tracks, the playlists and their order.
2. To practise on a **basic version of the FLX4**: the same controls, in the same shape and position as on the controller, so what they learn carries over to the real one.

**Success:** a week before the gig, the user can mix both playlists track by track in AmpX: load the next track, find its first beat with CUE, match its tempo with the TEMPO slider and jog wheel while listening in headphones, and bring it in with the EQ, channel faders and crossfader. On the night, their hands already know where each of those controls sits.

**Deadline:** usable by about 2026-12-28, to leave a week of practice. Scope is cut to fit.

**Build order and cuts** (my call, after the builder check):

1. The console runs on **one device in Split** from the first working build, so practice can start before two-device output exists.
2. Two-device output (the aggregate) follows; its spike runs alongside the console work, not ahead of it.
3. If the week runs short, cut in this order: three-band waveform colours (plain mono instead), key labels on ⌥, dimmed controls drawn as plain outlines instead of detailed art, waveform zoom keys. **Never cut:** the position of the active controls, headphone cue, BEAT SYNC, QUANTIZE.

## Goals

- A **DECKS** window that draws the FLX4's top panel, with the controls in their real positions (source: *DDJ-FLX4 Operating Instructions*, DRI1804A, *Top panel* p. 11, *Deck section* p. 15, *Mixer section* p. 25).
- Above it, a simple screen like rekordbox's two-deck view: track info, overview waveforms and scrolling beat-lined waveforms.
- **Two outputs:** the mix on the Mac speakers, the headphone cue on a wired USB-C headphone adapter. With headphones as the only output, **split headphones**: the mix in the left ear and the cue in the right, each in mono.
- Every control works with the mouse, and the ones needed for a transition have keyboard keys.
- Controls behave as the FLX4 manual describes for **rekordbox** (Mac/Windows).

## Non-goals (v1)

- MIDI or any hardware controller (the user has none at home).
- Loops, Pad FX, Beat Jump, Sampler, Keyboard and Key Shift pad modes, Beat FX, Smart CFX, Smart Fader, the mic, scratching (vinyl mode). These controls are **drawn but dimmed and inactive**, so the panel keeps its real shape.
- Saving cues: hot cues set while practising last for the session only.
- Recording the mix.
- Writing anything back to rekordbox.
- Bluetooth latency compensation (the user chose a wired adapter).

## Anti-goals

- **A layout that doesn't match the FLX4.** Moving a control "where it's easier on screen" defeats the purpose.
- **The cued track drifting against the mix.** One audio clock for both outputs, always.
- **Breaking normal playback.** The main player, its graph and Automix are not touched.

## Reversal of the DJ mode non-goals

The DJ mode spec rules out "being a DJ controller: no jog wheels, no user-facing per-deck EQ … Live pitch-bend or manual beatmatching." The user reversed this on 2026-12-21 for a separate practice tool. The DJ mode spec's *Non-goals* gets a one-line pointer here. Automix itself is unchanged.

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| **A. Own engine on a private aggregate output** | One clock for both outputs, no drift; the main player is untouched. Costs CoreAudio aggregate-device code that's new to the project | **Chosen** (user, 2026-12-21) |
| B. Two engines, one per output device | Simple API, but every action must reach two copies of each deck at once, and the two device clocks drift, so the cue slides against the mix | Rejected |
| C. Reuse Automix's two-deck graph in the main player | One deck model, but it ties the console to the main player and its effects chain and risks normal playback; it still needs the aggregate output | Rejected |

## The window

A module **DECKS** (`AmpXModuleID.decks`), outside the stack like `library`, opened from **Window ▸ Decks**. It's a fixed-ratio window (my call: the FLX4 panel is about 1.95 : 1; the screen strip sits above it). Opening it **pauses** the main player; closing it stops the console engine (my call: two engines on the speakers would fight).

```
┌──────────────────────────────── SCREEN ────────────────────────────────┐
│ DECK 1  Artist – Title        124.0 BPM  +1.2%  8A  -3:41              │
│ [overview waveform, played part dimmed, cue marks, playhead]           │
│ [zoomed waveform deck 1, beat lines, centre playhead]                  │
│ [zoomed waveform deck 2, beat lines, centre playhead]                  │
│ [overview waveform deck 2]                                             │
│ DECK 2  Artist – Title        122.5 BPM   0.0%  9A  -5:02              │
│ BROWSE: Playlist rows, next-to-load row highlighted, loaded rows marked│
├───────────── DECK 1 ────────┬──── MIXER ───┬──── FX ──┬──── DECK 2 ────┤
│ IN OUT 4BEAT ◄LOOP► BEATSYNC│ LOAD ◎  LOAD │ MASTER   │ (identical to  │
│                             │ TRIM    TRIM │ LEVEL    │  deck 1, not   │
│        ( JOG WHEEL )        │ HI ▮▮  HI    │ [CUE]    │  mirrored)     │
│                             │ MID▮▮  MID   │ BEAT FX  │                │
│ SHIFT                 TEMPO │ LOW▮▮  LOW   │ (dimmed) │                │
│ (CUE)  [pad modes]      ┃   │ CFX     CFX  │          │                │
│ (▷/❚❚) [1][2][3][4]     ┃   │ [CUE1][CUE2] │          │                │
│        [5][6][7][8]     ┃   │  ┃      ┃    │          │                │
│                             │   ═══╪═══    │          │                │
└─────────────────────────────┴──────────────┴──────────┴────────────────┘
```

The panel is drawn after the manual's top-panel diagram: both decks are identical (TEMPO slider on each deck's right edge, CUE and PLAY/PAUSE at its bottom left, SHIFT above CUE, pad mode buttons above the 2×4 pads, the loop row and BEAT SYNC along the top). The mixer's left column holds MIC LEVEL, SMART CFX, headphones MIX, headphones LEVEL and SMART FADER; MASTER LEVEL and the master CUE sit top right, above the Beat FX section. Light grey panel, dark pads, as in the manual (my call; `docs/BRAND.md` is empty).

## Controls (v1)

Behaviour as the manual gives it for rekordbox, unless marked.

### Deck

| Control | Behaviour |
|---|---|
| **PLAY/PAUSE** | Plays or pauses |
| **CUE** | Paused: sets the cue point here. Playing: returns to the cue point and pauses (Back Cue). Held while at the cue point: plays until released (Cue Point Sampler). **SHIFT + CUE**: back to the start of the track |
| **TEMPO** slider | Playing speed, ± the current range. Up is minus, down is plus (as printed). Default range ±10% (my call) |
| **SHIFT + BEAT SYNC** | Cycles the TEMPO range: ±6% → ±10% → ±16% → ±6% (WIDE left out) |
| **BEAT SYNC** | Matches this deck's tempo and beat phase to the other deck, if it is playing and both have a beatgrid. Pressed again: cancels. While on, the TEMPO slider is ignored. "Master" is simply the other deck (my call; no master assignment) |
| **Jog wheel** | Turning bends the pitch (vinyl mode off, as the manual describes): speed changes by the turn rate while turning, then returns. **SHIFT + turn**: fast search through the track |
| **HOT CUE** pads 1–8 | Empty pad: sets a hot cue here. Set pad: jumps there (playing: keeps playing; paused: stays paused at it). **SHIFT + pad**: deletes it. Hot cues from the rekordbox export appear on their pads. Session only |
| **SHIFT** | Modifier, as on the hardware |
| Loop row, other pad modes | Dimmed, inactive |

**QUANTIZE** (my call, to match rekordbox's performance-mode default): on by default, so CUE, hot cue set and hot cue jumps snap to the nearest beat of the beatgrid. The FLX4 has no QUANTIZE button, so it is a small toggle on the screen strip, not on the panel. Tracks without a grid never snap.

**LOAD positions the track** like rekordbox's Auto Cue (my call): at the first memory cue if the export has one, else at the beatgrid's first downbeat, else at 0:00. The cue point is set there, so the first CUE press already finds the first beat.

**Master tempo** (key lock) is always on: tempo changes keep the pitch (my call; rekordbox's default view shows it as on for most users, and it sounds less confusing while learning).

### Mixer

| Control | Behaviour |
|---|---|
| **LOAD** (left / right) | Loads the highlighted BROWSE row into deck 1 / 2, then moves the highlight to the next row. Refused while that deck plays and its channel is audible (fader up and crossfader not fully away), like rekordbox's load lock (my call) |
| **Rotary selector** | Moves the BROWSE highlight |
| **TRIM** | −∞ … +9 dB, as printed |
| **HI / MID / LOW** | −26 … +6 dB, as printed. Three-band EQ (my call: 13 kHz shelf, 1 kHz bell, 70 Hz shelf, like rekordbox's DJM-style EQ) |
| **CFX** | Filter (rekordbox's default Sound Color FX): centre off, left low-pass, right high-pass |
| Channel level meters | Pre-fader level, as the manual says |
| **CUE 1 / CUE 2** | Sends that channel to the headphones. Either or both |
| **Channel faders**, **crossfader** | Volume; crossfader with a constant-power curve (my call) |
| **MASTER LEVEL** | Master volume |
| **Master CUE** | Sends the master to the headphones |
| **Headphones MIX** | Balance between cued channels (CUE) and master (MST) |
| **Headphones LEVEL** | Headphone volume |
| MIC LEVEL, SMART CFX, SMART FADER, Beat FX | Dimmed, inactive |

### Mouse

- Knobs: drag up/down or scroll. **Option-click** resets to the default (centre for EQ, CFX and MIX).
- Faders: drag; the crossfader drags sideways.
- Jog wheel: drag around the circle. Turn speed sets the bend.
- Buttons and pads: click; **SHIFT** is held by the Shift key or by clicking the on-screen SHIFT (it latches until the next press, my call).

### Keyboard (my call)

Left hand plays deck 1, right hand deck 2. Shift is SHIFT.

| Action | Deck 1 | Deck 2 |
|---|---|---|
| CUE | `Z` | `M` |
| PLAY/PAUSE | `X` | `,` |
| Jog: slow down / speed up (hold) | `A` / `S` | `K` / `L` |
| TEMPO −0.05% / +0.05% (hold repeats) | `Q` / `W` | `O` / `P` |
| BEAT SYNC | `E` | `I` |
| Hot cues 1–4 | `1` `2` `3` `4` | `7` `8` `9` `0` |
| Channel fader down / up | `D` / `F` | `H` / `J` |
| Headphones CUE | `C` | `N` |
| LOAD | `Tab` | `\` |

Crossfader: `←` / `→` (hold moves it; `↓` centres it). BROWSE: `↑` (up), plus `Return` to load into the deck that isn't playing. Keys show as small labels on the controls while ⌥ is held.

## The screen

- Per deck: artist and title, **effective BPM** (file BPM × tempo), tempo %, Camelot key, time remaining.
- **Overview waveform** of the whole track, played part dimmed, the cue point and hot cues marked, the playhead. Click to jump there (my call; it's how rekordbox users find a spot).
- **Zoomed waveforms**, one per deck, stacked so the two beat patterns can be compared, with the playhead in the centre and beat lines from the beatgrid (bar lines stronger). About 8 s visible; ⌘+/⌘− zoom.
- Waveforms are computed on load by decoding the file in the background into peaks (about 150 per second, with low/mid/high band energy for rekordbox-style colours if it's cheap; plain mono otherwise). Kept in memory for the window's lifetime.
- **BROWSE**: the current Playlist, in order, with BPM, key and length. Loaded rows are marked with their deck number. A row's key is shown in green when it is Camelot-compatible with the other deck's track (MIXES WELL's rule), to help learn the order.

## Audio

### Engine

A separate `AVAudioEngine` owned by the console. Per deck:

```
player → timePitch → eq (HI/MID/LOW) → filter (CFX) → trim ┬→ channel fader × crossfader → master sum → MASTER LEVEL
                                                          └→ cue send (CUE on/off) → cue sum
headphones = MIX(cue sum, master) × LEVEL
```

Meters read the trim output. `timePitch.rate = tempo × sync correction × jog bend`. The deck's position comes from the player's sample time and the rate, as in Automix's `AudioDeck`. Beat maths (BEAT SYNC phase, beat lines) uses `MixGrid` from the Automix branch.

### Outputs

- **Outputs** menu (in the DECKS window's menu): **Main output** and **Headphones output**, each a list of current output devices. Defaults (my call), chosen by device type, not by the system default: main = the built-in speakers; headphones = a USB audio device if present, else the built-in headphone jack ("External Headphones", a separate device on Apple silicon), else **Split** on the main device. The user's choice is remembered by device UID and wins when that device is present.
- With two devices, the console makes a **private aggregate device** (`AudioHardwareCreateAggregateDevice`, private, not shown to other apps) with the main device as the clock source and drift correction on the headphone device. Master goes to the main device's channels 1–2, headphones to the other device's 1–2.
- **Split:** master summed to mono on the left channel, headphones summed to mono on the right channel, on one device.
- **Unplugging the headphones device** (my call): the mix keeps playing on the main device and the cue is muted, as on a real controller when the headphones come out. The screen shows `HEADPHONES DISCONNECTED`. Split is never switched on automatically while the main device is speakers, because it would play the cue track out loud. Plugging back in restores the cue.
- If Split is chosen with the speakers as the only device, the Outputs menu warns that the cue will be audible.
- The aggregate is destroyed when the window closes and on app quit.

The 4-channel route through `AVAudioEngine` onto the aggregate (channel map on the output unit, or a multi-channel final mixer) is the riskiest part. **The plan starts with a spike** that proves it: two tones, one per device, from one engine, for 10 minutes with no drift or glitch. If it fails, the fallback is a manual-rendering engine driven by a CoreAudio IOProc on the aggregate.

## Data

- BROWSE shows AmpX's current Playlist, so the gig sets are loaded the usual way (open an `.m3u8`; the user keeps practice sets in `~/Music/DJ/Practice Sets`). Rehearse Transitions (uses Automix, not this console) and Export for rekordbox (writes a file for rekordbox, not for BROWSE) do not depend on the console.
- Memory cues from the export (`Num −1`) are used only for Auto Cue on load; hot cues 0–7 map to pads 1–8.
- Track data comes from the library index: BPM, key, beatgrid and rekordbox hot cues. A track not in the library still plays, with the BPM from its tags, no beat lines and BEAT SYNC disabled.
- Nothing is written to the library. Output choices are saved in `UserDefaults`.

## What's left to the builder

- The exact pixel geometry, traced from the manual's diagrams.
- Jog-bend scaling, tempo-step feel, the waveform colour scheme.
- Whether the panel is drawn with AppKit custom views (as the rest of AmpX) or a single custom-drawn view.
- Logging categories and test structure, following `docs/PROCESS.md`.

## Testing

- **Pure logic (unit tests):** CUE state machine (set, Back Cue, held sampler, SHIFT + CUE), with and without QUANTIZE; Auto Cue on load (memory cue, first downbeat, 0:00); TEMPO range cycling and slider mapping; BEAT SYNC rate and phase from two grids; hot cue set/jump/delete; crossfader and MIX curves; LOAD lock; BROWSE advancing; keyboard map.
- **Audio graph (unit tests):** the node chain per deck; the cue send with CUE off is silent; Split routing puts master left and cue right.
- **Manual checks (the user, with the adapter):** both outputs play in time over a 10-minute mix; unplugging the headphones keeps the mix playing with the cue muted; QUANTIZE snaps a sloppy CUE press onto the beat; beat lines line up with the kick on rekordbox-analysed tracks; a full transition is possible with the keyboard alone.

## Risks

| Risk | Mitigation |
|---|---|
| Aggregate-device routing in `AVAudioEngine` doesn't work cleanly | Spike first; IOProc fallback |
| Two-week deadline | Inactive controls are drawn only; hot cues session-only; one spike before the rest |
| Time-stretch artefacts at ±16% | It is practice audio; master tempo can't be turned off in v1 |
| The layout drifts from the real FLX4 | Traced from the manual's diagrams; the user compares against the manual |
