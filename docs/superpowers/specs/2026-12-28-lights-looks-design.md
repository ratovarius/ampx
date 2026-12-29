# Lights: richer looks for techno and psytrance

**Date:** 2026-12-28
**Status:** Approved by the user on 2026-12-28, with the new notes. Items marked *(my call)* were in the approved draft but not discussed.
**Builds on:** [Lights over MIDI](./2026-12-24-lights-midi-design.md), which must be finished first
**Data:** `2026-12-28-rekordbox-analysis-data.md` on `feature/rekordbox-library`

## Intent

The user wants the two moving heads to give a great room show for techno and psytrance, and asked for recommendations. Today's four looks use one tilt, no patterns, no strobe and no spin, and every drop section looks the same.

**Success:** the lights visibly follow the track's energy, a long drop doesn't repeat one look, techno and psytrance look different, and everything still lands on the beat.

## Goals

- Use the unused features: tilt, strobe, MH1's patterns, pattern shake and LED strip, MH2's dot rotation and white LEDs.
- The looks and accents below, all following AmpX's clock.
- Looks that also work by hand, for a set played from rekordbox.
- Strobe the user can switch off with one click.

## Non-goals

- MH2's green laser. A moving beam could hit someone's eyes.
- Reacting to live sound, or to the 3-band waveforms. Maybe later.
- Sound fingerprint and loudness. They help mixes, not lights.
- DMX in AmpX.

## The looks

| Moment | Movement | Light |
|---|---|---|
| **Groove** | Slow figure-eights, heads mirrored, 8 beats a round | Two colors, slow dot rotation |
| **Build** | Swings on every beat, narrower than today so MH1 finishes them | Brightness pulses on every beat |
| **Build end**, last 8 beats before a drop | Heads close in on the center | One pulse, then a strobe for 6 beats, then 1 beat dark |
| **Drop A** | Today's wide crossing swings, every 2 beats | Heads flash in turn, colors change on the beat |
| **Drop B** | Short swings on every beat | Fast dot rotation, shaking pattern |
| **Break** | Slow, tall sweeps up to the ceiling, 16 beats | One deep color, a pattern, slow dots |
| **Vocals in a break** | Almost still | Soft white |
| **Fill**, 2 to 4 beats | Unchanged | A short white accent |
| **Bass swap** | Unchanged | Both heads swap colors |

Beat counts were starting values *(my call)*. What was built is in **Final settings**, which wins where the two differ.

- Drop A and B alternate at each new drop section, counted from the start of the track, so a seek gives the same look as playing through.
- **Techno:** few colors, white and red, hard cuts. **Psytrance:** more colors, more rotation.

## Limits to design within

- **Motors:** MH1 needs 0.45 to 0.48 s for Drop's full swing. A beat is 0.46 s at 130 bpm and 0.39 s at 155. In Build, at one swing a beat, it covers about two thirds of a swing a third as wide. High speed must come from strobe, rotation and brightness.
- **Color wheel:** MH1 takes about 0.1 to 0.25 s to change color and shows two colors meanwhile. MH2's LEDs change at once. Put on-the-beat color accents on MH2.
- **Beams:** never tilt a beam down to face height.
- **Strobe:** it can trigger seizures in people with photosensitive epilepsy. Use it only in Build end, for at most 6 beats at a time, and in Fill, for at most 4. The user raised Build end from 3 beats to 6 on 2026-12-29, after seeing it on the lights. A **No strobe** button in Lightkey overrides both.
- **Channels:** the project uses 24, which is the limit without a Lightkey license.

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| **Lightkey looks, then a few new notes from AmpX** | Keeps the timing already measured on the real lights. Movement needs hand-drawn curves | **Chosen** |
| Lightkey only | No AmpX work, but no Drop B, build end, fills or genre by itself | First step of the chosen one |
| Move to QLC+ | See below | Rejected |

**QLC+ 5.3.1**, checked in its documentation and source code. The user asked to move only if it adds value:

- **For it:** free without a channel limit, open source, and ready-made movement shapes such as figure-eight and Lissajous.
- **Against it:** its movement effects have no beat mode (`efx.cpp`, `efxfixture.cpp`). They run on a duration in milliseconds, so they would drift as Automix changes the tempo. Its chasers can follow beats.
- Its documentation says it takes no notice of bars, so AmpX's Start would not set beat 1.
- Every look, trigger and timing check would have to be redone.

Lightkey's ready-made movement paths can't follow the beat either. Its **curve effects** can, and they can drive pan and tilt. A figure-eight is one pan curve plus a tilt curve at twice the speed.

## New notes in the MIDI contract

Approved by the user on 2026-12-28. Channel 1, velocity 127, all held. Notes 60 to 67 don't change, except that exactly one of 61 to 65 **or 68** is now held while playing.

| Note | Held while | If Lightkey has no cue for it |
|---|---|---|
| 68 | **Drop B**, in place of 64 | Lights go dark, so add the cue first |
| 69 | **Build end**: the last 8 beats of a Build that leads into a Drop, or all of a shorter one | Build continues |
| 70 | **Fill**: from the fill's first beat to the section's end | Nothing happens |
| 71 | **Psytrance**: the live track's genre is Psy-Trance, Psychedelic or Trance | Techno colors stay |
| 72 | **Vocals** during a Break | Break continues |
| 73, held | **Paused**, added 2026-12-29 with the user: MH2's dots stop turning | They go on turning in a pause |
| 74, held | **Paused in Drop B**, with 73: MH1's pattern stops shaking | It goes on shaking in a pause |

- **64 and 68 go off and on again** on the first beat after Start, unless they come on there. Lightkey's steps go on from where they stood before it, also when the note came while the beat stood still, and Drop A's swings only land on the beat from step 1.
- 73 and 74 are held from Stop until the track plays again, with the look's note. Lightkey's cues for them are in `Lightkey Looks early swings.lightkeyproj`.
- 69 and 70 are never held together. Build end wins.
- 68 and 71 behave like the look notes: a pause keeps them, Stop releases them after 0.5 s.
- **69 and 70 are held only while the clock runs** (approved by the user on 2026-12-29). Pause, Stop and a seek release them at once, because both cues strobe and Lightkey's steps stand still without a clock. They come back at the next bar line if they still apply.
- A bass swap or a new track updates all of them for the new track.
- Trance counting as psytrance is *(my call)*. Every other genre gets the techno colors.

## What the lights can do

Measured on 2026-12-28 from Lightkey's output and one filmed run at 60 frames a second.

**Lightkey**

- **Curves** keep the beat through a tempo change, within 20 ms from 130 to 139 bpm. They follow Lightkey's own 8-beat grid, not the moment their note arrives, so Build end has to be a sequence.
- **Sequences** begin at step 1 on their note's beat, 20 of 20. The first step comes 27 to 69 ms after the beat, the later ones are on time. **Build end** therefore leaves its first half beat without a flash *(my call)*.
- **Notes 68 to 72 must never be sent before their beat.** A note 32 ms early shifts the whole sequence one beat early. Up to 88 ms late is fine.
- **Priorities** work: 8 over 5 and 9 over 8, also when the lower cue starts later, and the lower one is back about 50 ms after the higher one ends. 6 and 7 were not tried against each other.
- **A color cue** over a look changes the colors without restarting its movement or brightness.

**Movement**, from the command to 90% of the move:

| Step (DMX) | MH1 pan | MH1 tilt | MH2 pan | MH2 tilt |
|---|---|---|---|---|
| 8 | 0.24 s | 0.20 s | – | – |
| 16 | 0.28 s | 0.20 s | – | – |
| 33 | 0.43 s | 0.28 s | 0.34 to 0.49 s | 0.30 s |

MH2's small steps could not be read. A swing on every beat may be 16 wide, wider ones need two beats.

**Tilt:** at today's tilt (MH1 196, MH2 219) MH1's spot stays on the ceiling over the whole pan range. Nothing lower was tried, so this is the limit. MH2's dots spread so wide that a few reach the furniture.

**Light**

- **Strobe:** MH1 flashes 1.3 times a second at 63 and 5 times at 127, and is steady at 255. MH2 flashes 1.7 times at 22, 3 at 71, 4.6 at 132 and about 24 at 255. Measured later from video: MH1 6.1 a second at 153, 7.7 at 178 and 10.6 at 216; MH2 5.6 at 169, 6.5 at 193 and 8.2 at 218. The looks use 216 and 218.
- **MH1's shutter:** Lightkey's profile has no "open" for it, and sends 255 instead. **No strobe** and every accent must use 0.
- **MH1's patterns:** 1 open, 2 sun, 3 star of lines, 4 rose, 5 swirl, 6 flower, 7 small stars, 8 broken glass. Shake runs at 3 or 8.7 times a second.
- **MH2's dots** turn at a speed from 128 to 191. At 128 a dot moves its own width in 0.2 s, at 169 in 0.07 s.

**Picks, to be tuned with the user** *(my calls)*: swirl in Break, broken glass with the fast shake in Drop B, dots at 128 in Groove and Break and at 169 in the drops. LED strip steady red in Groove and Build, white in the drops, blue in Break: its chases can't follow the beat.

## Final settings

Built in `Lightkey Looks.lightkeyproj`, a copy of the user's project, and accepted by the user on 2026-12-29 after a filmed run and a preview on the real lights. Swings are to each side of the center. Both heads mirror each other in pan.

| Cue | Note | Priority | Movement | Brightness | Colors | Pattern, dots, LED strip |
|---|---|---|---|---|---|---|
| **Groove** | 62 | 5 | Figure-eight curve, 25° pan, 16° of tilt upward, 8 beats a round | 60% | Red and white, opposite on the two heads, swapped every 4 beats | Open, dots 128, strip red |
| **Build** | 63 | 5 | 15°, one swing a beat | 84% for half a beat, 15% for the other half | Red | Open, dots 128, strip red |
| **Drop A** | 64 | 5 | 35°, one swing every 2 beats | Heads take turns each beat, 96% and 10% | MH2 white, red, red, white, one a beat. MH1 red and white, 4 beats each | Open, dots 169, strip white |
| **Drop B** | 68 | 5 | 15°, one swing a beat, 8° higher in beats 3 and 4 of every 4 | MH1 steady at 96%. MH2 96% for half a beat, 15% for the other half | MH2 red and white, one a beat. MH1 red and white, 4 beats each | Broken glass with the fast shake, dots 169, strip white |
| **Break** | 65 | 7 | Curve, 35° pan, 35° of tilt upward, 12 beats a round | 35% | Blue | Swirl, dots 128, strip blue |
| **Build end** | 69 | 8 | Both heads at the center | See below | White | Open, dots 128, strip off |
| **Fill** | 70 | 8 | Unchanged | MH1 dark, MH2 strobes for 4 beats, then steady | MH2 white | Strip off |
| **Psytrance colors** | 71 | 6 | Unchanged | Unchanged | MH2 one color a beat: green, magenta, cyan, violet, magenta, green, violet, cyan. MH1 green, magenta, cyan, blue, 4 beats each | Unchanged |
| **No strobe** | button | 9 | Unchanged | Holds both shutters open | Unchanged | Unchanged |

**Build end**, 8 beats:

| Beats | MH1 | MH2 |
|---|---|---|
| 1 | Dark, while its color wheel turns | One pulse: full for half a beat, 10% for the other half |
| 2 to 7 | Strobe, 10.6 a second | Strobe, 8.2 a second |
| 8 | Dark | Dark |

**Home**, note 61, is as it was.

What differs from the approved table, and why:

- **Build end pulses once**, then strobes for 6 beats. Pulses on half beats came out as 5 flashes a second at 150 bpm, close to the strobe that follows, and a strobe of 3 beats was too short for the user.
- **Fill darkens MH1.** With it lit, the room only dipped to 62% and the strobe got lost.
- **Drop B flashes MH2.** Without it, Drop B moved less than Drop A and looked weaker.
- **Break is 12 beats a round**, not 16, the longest Lightkey's curve ran. Its ends stay on beats, but not always on the bar.
- **MH1 shows blue for violet**, which its wheel doesn't have.
- **Bass swap, note 67, does nothing.** Swapping colors would need a cue that outlives the short note.

Known limits: at 150 bpm MH1 reaches about 85% of a 15° swing. MH2's swings could not be measured on video.

In this copy MH1's profile has 0 as the open shutter and corrected shake values for swirl and broken glass. The three new accent buttons and **No strobe** stand 20 points apart, because Lightkey treats touching buttons as one group with one active.

## How it fits

**Lightkey.** Work in a copy of the project, so the current one stays usable. Lightkey resolves overlapping cues by priority, then by the most recent:

- **Look cues** hold movement, brightness, pattern and the techno colors, so those need no note of their own.
- **Psytrance colors**, 71, sit above the looks, but below Break and Vocals, which keep their own color.
- **Accents**, 69 and 70, sit above them, and **No strobe** above everything.

**AmpX.**

- `LightsLook` gains Drop B, and `LightsTimeline` schedules the accents on their own beats, as it does for sections.
- Fills come from `PSSI` bytes 21 to 23, which `RekordboxAnalysisFile.phrases(ext:)` reads. It ignores a fill that doesn't start inside its section.
- Stored phrases are in pack version 3. Versions 1 and 2 stay readable until the tracks are read again.
- Genre comes from the library row.
- Vocals come from `PVDI` in the `.2EX` file, with rekordbox's own rule for joining and dropping short stretches.

## Order of work

1. **Try what is unknown**, on the real lights: how fast MH2 pans and both heads tilt, whether pan and tilt curves stay on the beat through a tempo change, whether a cue's 8-beat pattern starts at its first step when its note arrives, whether priorities layer as described, and how the strobe and patterns look.
2. **Build the looks in Lightkey.** Groove, Build, Drop A and Break improve at once with today's notes. The rest get buttons to press by hand. Film and tune them with a techno and a psytrance track.
3. **AmpX sends 68 to 71**, on a new branch *(my call: `feature/lights-looks`)*, after the first Lights version is merged.
4. **Vocals, note 72**, last. First check by ear on about ten tracks that rekordbox's vocal data is right and on time.

If step 1 shows that an 8-beat pattern can't start with its note, split Build end into separate notes and ask the user again.

## Checks

- Tests: Drop A and B alternate and survive a seek; Build end and Fill start and end on their beats, also while the tempo eases; never two looks held; every note released after a stop; phrases in versions 1 and 2 still work; `MixPoints` results unchanged.
- On the real lights, by video: MH1 finishes its swings in every look at 130 and 155 bpm, accents land on the beat, and **No strobe** stops every strobe.
- By eye, with the user: a long drop doesn't feel repetitive, and the two genres look different.
