# Practice Decks (an on-screen DDJ-FLX4)

**Date:** 2026-12-21
**Status:** Revision 2, proposed (after the design review of 2026-12-21)
**Branch:** `feature/practice-decks`, stacked on `feature/dj-mode-automix` (PR #17, unmerged: the user tests Automix before it merges). This work merges after PR #17.
**Related:** [DJ mode](./2026-09-11-dj-mode-design.md) (this design reverses part of its *Non-goals*, see below), Rehearse Transitions and Export M3U8 (short designs, same date).

## Guiding rule

**The simplest setup that lets the user practise, faithful to the FLX4 and rekordbox.** The controls, their positions and what they do match the real console running rekordbox with the *Gig setup* below. Where AmpX and rekordbox could differ, AmpX follows rekordbox. Anything that serves neither practice nor fidelity is left out.

## Intent

The user plays a DJ gig about two weeks from 2026-12-21, on a **Pioneer DDJ-FLX4** running rekordbox on **this Mac**, whose rekordbox preferences they can change. They mix **mainly by ear**. They don't have the controller at home and find rekordbox too complex to learn from. From AmpX they want:

1. To know the tracks, the playlists and their order.
2. To practise on a **basic version of the FLX4**: the same controls, in the same shape and position as on the controller, so what they learn carries over to the real one.

**Success:** a week before the gig, the user can mix both playlists track by track in AmpX: load the next track, find its first beat with CUE, match its tempo with the TEMPO slider and jog wheel while listening in headphones, and bring it in with the EQ, channel faders and crossfader. On the night, their hands already know where each of those controls sits.

**Deadline:** usable by about 2026-12-28, to leave a week of practice. Scope is cut to fit.

**Build order and cuts** (my call, after the builder check):

1. The console first runs on **one device in Split**, with headphones chosen as the main output.
2. Two-device output (the aggregate) follows; its spike runs alongside the console work. The user already has the USB-C headphone adapter.
3. If the week runs short, cut in this order: key labels on ⌥, BEAT SYNC, dimmed controls drawn as plain outlines. **Never cut:** the position of the active controls, headphone cue, the jog wheel (bend and paused movement), TEMPO, the EQ and its LOW keys.

## Goals

- A **DECKS** window that draws the FLX4's top panel, with the controls in their real positions (source: *DDJ-FLX4 Operating Instructions*, DRI1804A, *Top panel* p. 11, *Deck section* p. 15, *Mixer section* p. 25).
- Above it, a simple screen like rekordbox's two-deck view: track info, overview waveforms and scrolling beat-lined waveforms.
- **Two outputs:** the mix on the Mac speakers, the headphone cue on a wired USB-C headphone adapter. With headphones as the only output, **split headphones**: the mix in the left ear and the cue in the right, each in mono.
- Every control works with the mouse, and the ones needed for a transition have keyboard keys.
- Controls behave as the FLX4 manual describes for **rekordbox** (Mac/Windows).

## Non-goals (v1)

- MIDI or any hardware controller (the user has none at home).
- Loops, Pad FX, Beat Jump, Sampler, Keyboard and Key Shift pad modes, Beat FX, Smart CFX, Smart Fader, the mic, scratching (Vinyl mode). These controls are **drawn but dimmed and inactive**, so the panel keeps its real shape.
- Saving cues: hot cues set while practising last for the session only.
- Recording the mix.
- Coloured waveforms and waveform zoom.
- The FLX4's other shifted or held functions: Fader Start (SHIFT + fader), tap tempo (SHIFT + headphones CUE), Instant Doubles (LOAD twice), SHIFT + LOAD, choosing the sync master (holding BEAT SYNC).
- Writing anything back to rekordbox.
- Bluetooth latency compensation (the user chose a wired adapter).

## Anti-goals

- **A layout that doesn't match the FLX4.** Moving a control "where it's easier on screen" defeats the purpose.
- **The cued track drifting against the mix.** One audio clock for both outputs, always.
- **Breaking normal playback.** The main player, its graph and Automix are not touched.

## Gig setup (rekordbox)

AmpX behaves like rekordbox with these settings, so the user sets them on this Mac before the gig and tries them once the FLX4 is plugged in.

| rekordbox setting | Value | Why |
|---|---|---|
| Vinyl mode (keyboard shortcut only; the FLX4 has no button for it) | Off | Touching the top of the jog wheel bends the pitch instead of scratching |
| `Q` (quantize), both decks | On | CUE and hot cues land on the beat |
| Master Tempo, both decks | On | Tempo changes keep the pitch |
| TEMPO range, both decks | ±10% | AmpX's default |
| Controller ▸ Deck ▸ Eject/Load Lock | Lock | LOAD can't replace a playing track |
| Controller ▸ Deck ▸ Load Setting | On | A track loads at its first memory or hot cue |
| Controller ▸ Deck ▸ Auto Cue | Enable | Tracks without cues load at the first sound |
| Controller ▸ Deck ▸ Gate playback during Pause | Off | A hot cue pressed while paused starts playing |
| Controller ▸ Others ▸ Quantize: Hot Cue, and Mode | Enable, checked | Hot cue jumps happen at once and stay on the beat |

Source: *rekordbox 7.2.18 Instruction Manual*, pp. 240–241 and 245; Vinyl mode from the FLX4 manual, p. 19.

## Reversal of the DJ mode non-goals

The DJ mode spec rules out "being a DJ controller: no jog wheels, no user-facing per-deck EQ … Live pitch-bend or manual beatmatching." The user reversed this on 2026-12-21 for a separate practice tool. The DJ mode spec's *Non-goals* gets a one-line pointer here. Automix itself is unchanged.

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| **A. Own engine on a private aggregate output** | One clock for both outputs, no drift; the main player is untouched. Costs CoreAudio aggregate-device code that's new to the project | **Chosen** (user, 2026-12-21) |
| B. Two engines, one per output device | Simple API, but every action must reach two copies of each deck at once, and the two device clocks drift, so the cue slides against the mix | Rejected |
| C. Reuse Automix's two-deck graph in the main player | One deck model, but it ties the console to the main player and its effects chain and risks normal playback; it still needs the aggregate output | Rejected |

## The window

A standalone window titled **DECKS** (not a module: no docking or collapse), opened from **View ▸ Decks** (⌘D), next to the other windows; checked while open, and choosing it again brings the window forward. The panel keeps the ratio of the manual's top-panel drawing (about 1.81 : 1; the 482 × 272.8 mm in the specifications includes the rear sockets), with the screen strip above it. The whole window must fit this Mac's screen without scrolling. Opening it **pauses** the main player; closing it stops the console engine. If the main player starts while DECKS is open, both decks pause.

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
| **TEMPO** slider | Playing speed, ± the current range. Up is minus, down is plus (as printed). Default range ±10% |
| **SHIFT + BEAT SYNC** | Cycles the TEMPO range: ±6% → ±10% → ±16% → ±6% (WIDE left out) |
| **BEAT SYNC** | Matches this deck's tempo and beat phase to the other deck, if both have a beatgrid. If this deck is paused, it starts in phase on PLAY. While on, the TEMPO slider is ignored. Pressed again: cancels, and the deck **keeps its current tempo** until the slider is moved. The sync master is simply the other deck. The beats stay together while it is on, and a jog nudge is kept |
| **Jog wheel** | As with Vinyl mode off, the whole wheel does the same thing. **Playing:** turning bends the pitch by the turn rate, then the speed returns. **Paused:** turning moves the track slowly back or forward, to find the first beat by hand. **SHIFT + turn**: fast search |
| **HOT CUE** pads 1–8 | Empty pad: sets a hot cue here. Set pad: jumps there and plays, also when paused. **SHIFT + pad**: deletes it. Hot cues from the rekordbox export appear on their pads. Session only |
| **SHIFT** | Modifier, as on the hardware |
| Loop row, other pad modes | Dimmed, inactive |

**QUANTIZE** is on by default. CUE and hot cues are **set** on the nearest beat of the beatgrid. A hot cue **jump** while playing happens at once and keeps the beat phase, so the rhythm doesn't slip. The FLX4 has no QUANTIZE button, so it is a small toggle on the screen strip, not on the panel. Tracks without a grid never snap.

**LOAD positions the track** at its earliest memory or hot cue and sets the cue point there. Without cues: the beatgrid's first downbeat, else 0:00. (rekordbox uses the first sound here. Nearly every track in the user's collection has hot cues, so AmpX skips detecting it.)

**LOAD moves nothing else:** TEMPO, knobs and faders stay where they are, as on the hardware.

**Master tempo** (key lock) is always on: tempo changes keep the pitch, as in the *Gig setup*.

### Mixer

| Control | Behaviour |
|---|---|
| **LOAD** (left / right) | Loads the highlighted BROWSE row into deck 1 / 2. The highlight stays; the user turns the selector to the next track, as on the console. Refused while that deck plays (rekordbox's Load Lock) |
| **Rotary selector** | Moves the BROWSE highlight |
| **TRIM** | −∞ … +9 dB, as printed |
| **HI / MID / LOW** | −26 … +6 dB, as printed. Three-band EQ (my call: 13 kHz shelf, 1 kHz bell, 200 Hz low shelf). LOW fully down takes at least 20 dB off at 60 and 100 Hz, for a bass swap; the user judges it by ear |
| **CFX** | Filter (rekordbox's default Sound Color FX): centre off, left low-pass, right high-pass |
| Channel level meters | Pre-fader level, as the manual says |
| **CUE 1 / CUE 2** | Sends that channel to the headphones. Either or both |
| **Channel faders**, **crossfader** | Volume; crossfader with a constant-power curve (my call) |
| **MASTER LEVEL** | Master volume |
| **Master CUE** | Sends the master to the headphones, together with any cued channels |
| **Headphones MIX** | Balance between cued channels (CUE) and master (MST). Starts at CUE, so only cued channels are heard (user, 2026-12-23) |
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
| EQ LOW down / up | `R` / `T` | `Y` / `U` |
| Headphones CUE | `C` | `N` |
| LOAD | `Tab` | `\` |

Crossfader: `←` / `→` (hold moves it), `Space` centres it. BROWSE: `↑` / `↓`, plus `Return` to load into the deck that isn't playing. HI, MID, TRIM and CFX use the mouse. Other plain keys do nothing here, so they never reach the main player. Two keys held together both work (for example, one fader down while the other goes up). Keys show as small labels on the controls while ⌥ is held.

## The screen

- Per deck: artist and title, **effective BPM** (file BPM × tempo), tempo %, Camelot key, time remaining.
- **Overview waveform** of the whole track, played part dimmed, the cue point and hot cues marked, the playhead. Click to jump there (my call; it's how rekordbox users find a spot).
- **Zoomed waveforms**, one per deck, stacked so the two beat patterns can be compared, with the playhead in the centre and beat lines from the beatgrid (bar lines stronger). About 8 s visible.
- Waveforms are computed on load by decoding the file in the background into mono peaks (about 150 per second). Kept in memory for the window's lifetime.
- **BROWSE**: the current Playlist, in order, with BPM, key and length. Loaded rows are marked with their deck number.

## Audio

### Engine

A separate `AVAudioEngine` owned by the console. Per deck:

```
player → timePitch → eq (HI/MID/LOW) → filter (CFX) → trim ┬→ channel fader × crossfader → master sum → MASTER LEVEL
                                                          └→ cue send (CUE on/off) → cue sum
headphones = MIX(cue sum + master if master CUE is on, master) × LEVEL
```

Meters read the trim output. `timePitch.rate = tempo × sync correction × jog bend`. The deck's position comes from the player's sample time and the rate, as in Automix's `AudioDeck`. Beat maths (BEAT SYNC phase, beat lines) uses `MixGrid` from the Automix branch.

### Outputs

- **Outputs** menu (in the DECKS window's menu): **Main output** and **Headphones output**, each a list of current output devices. Defaults (my call), chosen by device type, not by the system default: main = the built-in speakers; headphones = a USB audio device if present, else the built-in headphone jack ("External Headphones", a separate device on Apple silicon), else **none**: the mix plays, the cue is muted, and the screen shows `NO HEADPHONES`. The user's choice is remembered by device UID and wins when that device is present.
- With two devices, the console makes a **private aggregate device** (`AudioHardwareCreateAggregateDevice`, private, not shown to other apps) with the main device as the clock source and drift correction on the headphone device. Master goes to the main device's channels 1–2, headphones to the other device's 1–2.
- **Split:** master summed to mono on the left channel, headphones summed to mono on the right channel, on one device. Split is only ever chosen by the user, for practising with headphones alone (main output = the headphones); it is not offered when the main output is the built-in speakers.
- **Unplugging the headphones device** (my call): the mix carries on on the main device (a short gap is fine) and the cue is muted, as on a real controller when the headphones come out. The screen shows `HEADPHONES DISCONNECTED`. Plugging back in restores the cue.
- The aggregate is destroyed when the window closes and on app quit.

The 4-channel route through `AVAudioEngine` onto the aggregate (channel map on the output unit, or a multi-channel final mixer) is the riskiest part. **A spike comes before it** and proves it: two tones, one per device, from one engine, for 10 minutes with no drift or glitch. The spike also measures the **fixed delay** between the speakers and the headphones: sharing one clock prevents drift, not an offset. If the offset is audible when beatmatching by ear, the earlier output is delayed to match. If the spike fails, the fallback is a manual-rendering engine driven by a CoreAudio IOProc on the aggregate.

**As built:** `AVAudioEngine` plays the aggregate as four channels. Each stereo mix goes through a converter unit whose channel map puts it on 1–2 (main) or 3–4 (headphones), and a mixer adds them up. A matrix mixer was tried first, but `AVAudioEngine` throws when it is torn down. On this Mac with the USB-C adapter, the devices *report* about 17.6 ms (speakers) and 2.1 ms (adapter) of latency, so the headphones may lead by about 15 ms. Still to do by the user: the 10-minute listening check and hearing whether that offset matters.

## Data

- BROWSE shows AmpX's current Playlist, so the gig sets are loaded the usual way (open an `.m3u8`; the user keeps practice sets in `~/Music/DJ/Practice Sets`). Rehearse Transitions (uses Automix, not this console) and Export for rekordbox (writes a file for rekordbox, not for BROWSE) do not depend on the console.
- Memory cues from the export (`Num −1`) are used only to position a track on load; hot cues 0–7 map to pads 1–8.
- Track data comes from the library index: BPM, key, beatgrid and rekordbox hot cues. A track not in the library still plays, with the BPM from its tags, no beat lines and BEAT SYNC disabled.
- Nothing is written to the library. Output choices are saved in `UserDefaults`.

## What's left to the builder

- The exact pixel geometry, traced from the manual's diagrams.
- Jog scaling (bend and paused movement), tempo-step feel, the waveform colour.
- Whether the panel is drawn with AppKit custom views (as the rest of AmpX) or a single custom-drawn view.
- Logging categories and test structure, following `docs/PROCESS.md`.

## Testing

- **Pure logic (unit tests):** CUE state machine (set, Back Cue, held sampler, SHIFT + CUE), with and without QUANTIZE; position on load (earliest memory or hot cue, first downbeat, 0:00); jog while playing and while paused; TEMPO range cycling and slider mapping; BEAT SYNC rate and phase from two grids, and the tempo held after it is cancelled; hot cue set/jump/delete, with the beat phase kept on a jump; crossfader and MIX curves; LOAD lock; controls and highlight unchanged by LOAD; keyboard map.
- **Audio graph (unit tests):** the node chain per deck; the cue send with CUE off is silent; Split routing puts master left and cue right.
- **Manual checks (the user, with the adapter):** both outputs play in time over a 10-minute mix; a track's first beat can be found with the paused jog wheel and CUE; a bass swap with LOW sounds clean; unplugging the headphones keeps the mix playing with the cue muted; QUANTIZE snaps a sloppy CUE press onto the beat; beat lines line up with the kick on rekordbox-analysed tracks; a full transition is possible with the keyboard alone.

## Risks

| Risk | Mitigation |
|---|---|
| Aggregate-device routing in `AVAudioEngine` doesn't work cleanly | Spike first; IOProc fallback |
| Two-week deadline | Inactive controls are drawn only; hot cues session-only; one spike before the rest |
| Time-stretch artefacts at ±16% | It is practice audio; master tempo can't be turned off in v1 |
| The layout drifts from the real FLX4 | Traced from the manual's diagrams; the user compares against the manual |
| rekordbox on the night isn't set up like AmpX | The *Gig setup* list, tried with the FLX4 before the set |
