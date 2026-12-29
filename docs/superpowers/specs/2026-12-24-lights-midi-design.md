# Lights: AmpX drives Lightkey over MIDI

**Date:** 2026-12-24
**Status:** Built and checked with the user's lights on 2026-12-28 (§ What the check found), except the comparison with rekordbox's phrase display. Planned in [the implementation plan](../plans/2026-12-24-lights-midi.md). The user chose the approach (§ Approaches) and answered the open questions (§ Decisions). Items marked *(my call)* were not discussed with them.
**Branch:** `feature/lights-midi` from `develop`, in its own worktree. The main checkout and the other worktrees are in use.
**Next:** [Richer looks](./2026-12-28-lights-looks-design.md)
**Related:** [DJ mode](./2026-09-11-dj-mode-design.md) (this reverses "no MIDI" in its *Non-goals*, for output only), [Automix window](./2026-12-22-automix-window-design.md)

## Intent

The user has two moving-head lights controlled by Lightkey on this Mac and wants them to move together, in time with the music. rekordbox can share only tempo and beat. AmpX also knows each track's sections and its next mix, so the lights can react to builds, drops, breakdowns and bass swaps.

**Success:** with Automix playing, the lights stay on the beat through a whole mix, and the look changes on the first beat of each build, drop and breakdown without the user touching anything.

**Priority:** the user's gig is played from **rekordbox**, not AmpX (see the Practice Decks design on `feature/practice-decks`), so this feature is not needed for it. Do not disturb `feature/practice-decks`, and expect a merge with it in `AutomixCoordinator.swift`.

## Goals

- AmpX publishes a virtual MIDI source named **AmpX**.
- It sends MIDI Beat Clock that follows the audible track's beat grid, at the tempo it is heard at.
- It sends a note when the section changes, a mix starts or ends, and the bass swaps.
- One menu item, **Playback ▸ Lights**, off by default and remembered *(my call)*. Off means no MIDI source exists.

## Non-goals (v1)

- DMX, Art-Net or any light, color or position in AmpX. All looks live in Lightkey.
- MIDI input or controllers.
- Practice Decks as a source. Keep the sender independent of Automix so they can be added later.
- Beat detection for tracks without a beat grid.
- A window or settings beyond the menu item.

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| **MIDI to Lightkey** | Looks are designed once, visually, and also work with rekordbox | **Chosen** |
| Straight to the user's DMX bridge script | Skips Lightkey, but every look must be written in code | Rejected |
| AmpX drives the USB adapter | Most work, needs a new entitlement, and Lightkey can't use the adapter at the same time | Rejected |

## What was tested (2026-12-24)

A throwaway app with only the `app-sandbox` entitlement created a virtual source with `MIDISourceCreateWithProtocol` (`._1_0`) and sent Start, then 24 clocks per beat, with `MIDIReceivedEventList`. Lightkey 6.2.1 listed it by name, showed "Receiving" and read the correct 126 bpm. **No new entitlement is needed.** Each message was sent about 20 ms early with its exact host time as the timestamp.

The Lightkey session then tested all five looks against a stand-in for AmpX: they followed the tempo and changed without dark gaps. While Lightkey follows the clock, note 60 does nothing; Start sets the bar, also mid-track.

The real app, and the delay between the sound and the light, were tested on 2026-12-28 (§ What the check found).

## The MIDI contract

This is the interface with the Lightkey project. Change it only together with the user. Notes are on **channel 1**, velocity 127 *(my call)*.

| Message | Meaning | Lightkey side |
|---|---|---|
| Clock (`F8`), 24 per beat | The audible beat | Beat source: AmpX |
| Start (`FA`) | The next clock is a downbeat. Also sent while the clock runs, without a Stop, when the bar position shifts | Sets the bar |
| Stop (`FC`) | Paused, stopped, or no beat grid | |
| Note 60, short | Downbeat, sent with every Start, and when the look changes on beat 1 of a bar | Optional: Lightkey ignores it while it follows AmpX's clock |
| Note 61, held | Playing, but the track has no beat grid | Home look |
| Note 62, held | **Groove**: intro, verse, outro, or sections unknown | Groove look |
| Note 63, held | **Build** | Build look |
| Note 64, held | **Drop** | Drop look |
| Note 65, held | **Break** | Break look |
| Note 66, held | A mix is running, from its start to its end | Optional |
| Note 67, short | The bass swap | Optional |
| Notes 68 to 71, held | Drop B, Build end, Fill, Psytrance | See [the richer looks](./2026-12-28-lights-looks-design.md#new-notes-in-the-midi-contract), approved on 2026-12-28 and 2026-12-29 |
| Notes 73 and 74, held | Paused, and paused in Drop B | Stops what the heads move by themselves, see the same table |

"Held" is Note On at the start and Note Off at the end. While playing, exactly one of 61 to 65 or 68 is held: send the new Note On before the old Note Off, so the lights never go dark between looks. When paused, send Stop and keep the held notes, so the look freezes. When stopped, send Stop at once and release every held note 0.5 s later, so a track change without a mix doesn't go dark. **69 and 70 are the exception:** they strobe, so pause, stop and a seek release them at once, before Stop. When Lights is turned off, release them at once. A short note is Note On, then Note Off 50 ms later.

## Behaviour

- **Which track:** the live one, as in `MixClock`: `now`, then `next` once `hasSwitched` is true.
- **Tempo:** `grid.localBPM × rate`, including Automix's easing back to the track's own tempo.
- **Bass swap in a beat-matched mix:** the clock continues without a Stop or a gap. If the new track's bars don't fall where the old one's did, Start is sent again at its next bar line. Automix lines up the bars, so this is rare: for example, Next pressed partway through a half- or double-tempo mix.
- **Seek, a new track without a beat-matched mix, resume:** Stop, then Start at the next bar line.
- **Sections:** change on the phrase's own beat, not on the next timer tick.

| rekordbox phrase kind | High mood (1) | Mid (2) and low (3) mood |
|---|---|---|
| 1 | Intro → Groove | Intro → Groove |
| 2 | Up → Build | Verse → Groove |
| 3 | Down → Break | Verse → Groove |
| 4 | – | Verse → Groove |
| 5 | Chorus → Drop | Verse → Groove |
| 6 | Outro → Groove | Verse → Groove |
| 7 | – | Verse → Groove |
| 8 | – | Bridge → Break |
| 9 | – | Chorus → Drop |
| 10 | – | Outro → Groove |

Source for the kinds: [Deep Symmetry, song structure tag](https://djl-analysis.deepsymmetry.org/rekordbox-export-analysis/anlz.html). It is a third-party description. Check the mapping against rekordbox's own phrase display for a few of the user's tracks before relying on it.

## How it fits the code

Checked on `develop` at `ef32590`.

1. **Keep the section kinds.** `RekordboxAnalysisFile.phrases(ext:)` reads each kind but stores only `intro`, `outro` or `other`. `RekordboxPhraseKind` needs the kinds above. `MixPoints` tests for `.intro`; its results must not change.
2. **Refresh stored phrases.** They are packed in `LibraryTrack.phrases` with `packVersion = 1`, `unpack` rejects any other version, and `RekordboxPhraseSync.check` skips files whose stamp has not changed. Raising the version alone would therefore leave every track without phrases, which also breaks Automix's mix points. Rows with an old version must be read again, and version 1 must stay readable until they are. The installed app and the other branches open the same library: store the format in the stamp too, so they also read again what they can't unpack.
3. **Let the sender see the phrases.** `AutomixStatus.Deck` has the grid but not the phrases, although `AutomixTrack` has both.
4. **Work with Automix off.** `AutomixCoordinator.tick()` then loads the live track only while its window is open (`isShown`). Lights being on must count too.
5. **Timing.** `AudioPlayer.liveClock(at:)` gives the position and rate at a host time. The coordinator's 250 ms tick is too coarse to place beats: use it to learn state, and schedule from the clock. Send only a short way ahead, so a pause or seek doesn't leave wrong beats queued.
6. **Menu:** `AmpXMenuCatalog`, `AmpXMenuBuilder` and `AmpXApplicationController`, next to the Automix items.

Suggested shape *(my call)*: a pure `LightsTimeline` that turns a status, position and rate into timed messages, and a small `LightsMIDISender` that owns CoreMIDI. Nearly all tests then need no MIDI.

## Checks

Follow `AGENTS.md` and `docs/PROCESS.md`. Add tests for:

- 24 clocks per beat at a fixed tempo, across a tempo change within the grid, and while easing.
- No gap or doubled beat across a beat-matched bass swap.
- Stop and Start on pause, seek and a track without a grid.
- Exactly one of notes 61 to 65 or 68 held while playing, and none after a stop.
- Every phrase kind and mood in the table.
- Phrases stored as version 1 still work, and are read again and upgraded.
- `MixPoints` results unchanged.

Then check with the user, in Lightkey: tempo and beat over a full mix, and whether the light lands on the beat by eye. If it is consistently early or late, add one fixed offset. Don't guess a value in advance.

## What the check found (2026-12-28)

Four filmed rounds with techno and psytrance at 130 to 155 bpm, on a build that also had `feature/track-ratings`. AmpX's MIDI, the values Lightkey sent to the lights and the video were compared.

- **Beat:** AmpX's kick stayed 84 to 88 ms after its MIDI beat in the video, also through a bass swap, while a track was stretched and while the tempo eased back. The phone recorded sound about 68 ms after the picture (measured with claps), so the real gap is about 20 ms.
- **Light against sound:** MH2's colors change within about 10 ms of the kick. **No offset is needed.** Without the claps they had looked 75 ms early.
- **Looks:** every look, pause, jump and stop arrived on time. The lights go dark about 1 s after a stop: 0.5 s in AmpX, then Lightkey's own fade.
- **Mixes:** two crossfades between tempos 7 to 8% apart, a full bass swap, and Next pressed before the bass swap. The values sent had no jumps and the lights never went dark.
- **Lightkey** starts a swing 8 to 33 ms after the beat on average, 42 ms at worst, and reconnects by itself after AmpX restarts.
- **Not checked:** the section names against rekordbox's own phrase display.

**Lightkey settings that work** (6.2.1):

| Sequence | Beat multiplier | Fade | MH1 |
|---|---|---|---|
| Groove sweep | ×2 | 0.6 s | |
| Build sweep | ×1 | 0.3 s | Covers about two thirds of its small swing |
| Drop sweep | ×2 | 0.3 s | Finishes in 0.45 to 0.48 s, then rests. At ×1 it turns back halfway |
| Break sweep | ×8 | 3.0 s | |

- **Smooth movements** is off for all four.
- Lightkey doesn't apply a new multiplier to a look that is already running. Set it before the look starts.
- In the drawing, the top is the TV side. MH2's beam direction was corrected to match the room. The values sent didn't change.

## Decisions (2026-12-24)

The user's answers, already applied above:

1. An outro looks like Groove.
2. When paused, the look freezes: Stop is sent and its note stays held, but 69 and 70 go off. The first draft released it.
3. Note 60 is sent at a section change only when the look changes and the beat is a downbeat. In the user's 2,222 analysed tracks, about 2% of phrases start off beat 1, where it would move Lightkey's downbeat, and about half of phrase changes keep the same look.
4. After a stop, held notes are released 0.5 s later. The first draft released them at once.
5. Start is sent again when the bar position shifts, and note 60 is optional in Lightkey, because the Lightkey session found that only Start sets the bar.

## Prompt for the agent

> Read `AGENTS.md` and the four docs it lists, then `/Users/santiagorodriguez/ampx/docs/superpowers/specs/2026-12-24-lights-midi-design.md`. Create the worktree and branch it names, copy the spec into it and commit it there (`docs/superpowers/` is git-ignored, so it needs `git add -f`, like the other specs). Ask me its open questions, write the implementation plan, and wait for my OK before you write code. The spec's MIDI contract is shared with my Lightkey project: don't change it without asking me.
