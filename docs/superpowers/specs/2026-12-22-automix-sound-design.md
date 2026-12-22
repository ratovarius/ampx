# Automix Sound (first part of the Automix rework)

**Date:** 2026-12-22 · **Status:** Implemented, pending the listening check · **Branch:** `feature/dj-mode-automix` (PR #17)
**Changes:** [DJ mode](./2026-09-11-dj-mode-design.md) § Delivery 2. Where the two differ, this one applies.

## Intent

Automix plays a Playlist at home as one continuous, beat-matched set. Its planning rules, run on the user's three Practice Sets and library (2026-12-22), showed that the defaults don't do that:

- Each track keeps the previous track's tempo, so a rising set stays flat and then jumps. *03 Night* plays eight tracks at 127 BPM, then goes to 136 in an unmatched crossfade. Each of the three sets does this once.
- Two thirds of same-genre pairs get a blend of only 4 or 8 bars.
- Beats clash between files from different encoders, by up to 51 ms.

This part fixes the sound and merges first, because Rehearse Transitions and Practice Decks build on it and the user has a gig in early January 2027.

## Goals

- All 29 transitions in the Practice Sets are beat-matched, each at the outgoing track's own tempo.
- The kicks of both tracks land together, whatever the file format.
- Fewer settings, with defaults that sound right.

## Non-goals (second PR)

`AUTO` pick order and the **Pick From** setting, an Automix light and next-mix display in the player, and the manual. Agreed pick order, for that PR: same genre and compatible key, then any genre and compatible key, then the closest tempo in any key; the closest tempo first within each of the first two, inside ±6%.

## Anti-goal

Changing playback when Automix is off.

## Approaches

| Question | Options | Outcome |
|---|---|---|
| Tempo after a blend | **Return to the track's own tempo**; slide both tracks during the blend (harder to keep aligned); keep the matched tempo (today) | Return (user) |
| Blend | Today's Intro / Outro crossfade of 4–8 bars; 16 bars Crossfade; **16 bars Bass Swap** | Bass Swap (user, by ear from rendered clips) |
| Beat correction | **Fixed shift from the MP3 header**; measure each track's kick (only about one in five MP3s gave a clear reading); none | Header (user, with the design) |
| Landing | **Sound first, rest in a second PR**; everything in PR #17; merge now and fix later | Sound first (user) |

## Design

### Tempo

- B matches A's current tempo during the blend, with the pitch kept, as today.
- When the blend ends, B eases to its own tempo over about 60 s, in equal steps, one per bar. It then plays unstretched.
- Easing always runs to the track's own tempo, whatever plays next. It stops 10 s before the next mix-out, when the next transition is prepared, and that blend matches the tempo playing then.
- Turning Automix off during the easing lets it finish.
- The time-stretch unit rounds every rate to the nearest 1/512. Uncorrected, the kicks drift up to about 30 ms apart over 16 bars, so B's rounding error is made up in the next bar (within 2 ms, measured).
- The MIXES WELL continuation picks against the last track's own tempo, because the track is back there by its mix-out.
- The ±6% limit, half/double tempo and the plain 6 s crossfade beyond the limit stay as they are.

### Blend

- One method replaces Intro / Outro and Last Phrase. A mixes out at its last 16-bar boundary, counted from its first downbeat, from which the whole blend fits before A's content end. B starts at its first downbeat.
- Default: **16 bars, Bass Swap**.
- The bass changes over at the bar where B's intro ends, if that is at least 4 bars from both ends of the blend. Otherwise, or without phrases, or in a half/double tempo mix, it changes halfway.
- The player and Playlist switch to B when the bass does. With Crossfade, they switch halfway.
- Pausing during a blend freezes both tracks. On resume, B restarts from A's position about 0.1 s after A, so the beats stay together.
- Short tracks, sets, tracks without a grid and variable-tempo tracks keep their current rules.

### Beat correction

rekordbox counts the padding at the start of an MP3 as audio; macOS skips it. The kicks therefore sit before the imported grid by a fixed number of samples. Automix moves the grid earlier by that amount, divided by the file's sample rate:

| MP3 header | Shift (samples) | At 44.1 kHz | Measured against WAV |
|---|---|---|---|
| `Xing`/`Info` with a `LAME` encoder tag | 2257 | 51.2 ms | 50 ms (68 files) |
| `Xing`/`Info` with any other encoder tag, or none | 1105 | 25.1 ms | 24–26 ms (164 files) |
| No header | 529 | 12.0 ms | 14 ms (44 files) |
| WAV, AIFF, FLAC, M4A | 0 | 0 | AIFF 8 ms (12 files), M4A too few to tell |

- The tag comparison is exact: `Lame` is not `LAME` (12 such files measured with the second group).
- The first two values match what [another rekordbox tool reports](https://github.com/SutobeHD/LibraryManagementSystem/pull/104). The third rests on our measurement alone; that report gives 0 for it.
- Online reports disagree about files whose LAME checksum is invalid. The library has one, so it follows the table.
- The shift is computed from the file's header when Automix looks the track up. The stored grid, the tags and rekordbox's data don't change.

### Settings (Playback ▸ Automix Options)

| Setting | Values | Default |
|---|---|---|
| Blend | 8 · 16 · 32 bars | 16 |
| Transition | Bass Swap · Crossfade | Bass Swap |
| Continue with MIXES WELL When the Playlist Ends | on / off | on |
| Pick From | unchanged until the second PR | Current view |

Mix Points, Longest Blend, Glide Back and Glide Speed are removed, with their code. Saved settings from this unreleased build may reset to the defaults.

### Code

- Merge `develop` and resolve the six conflicting files.
- Remove the PR's force unwraps outside tests, and say why each `nonisolated(unsafe)` it adds is safe.
- When the playing track changes outside a transition, the coordinator drops its transition state, so it can't stay armed and stop mixing.

## Left to the builder

Names, where the header reader lives, and how the easing is divided between the coordinator and the planner.

## Testing

- **Tempo:** equal steps, up and down; ends exactly at the original; frozen once the next transition is prepared; finishes with Automix off.
- **Blend:** mix-out bar; bass change at the intro's end, at both 4-bar limits, and halfway without phrases; 8 and 32 bars; short B.
- **Header:** `LAME`, `Lame`, `Lavc`, `Xing` without an encoder tag, no header, ID3 before the first frame, WAV; 44.1 and 48 kHz.
- **Real library (opt-in):** after the correction, typical kick positions for the three MP3 groups fall within 10 ms of WAV's.
- **Regression:** `AudioPlayerTests`, `PlaybackIntegrationTests` and `AudioGraphTests` pass unedited by this work; full suite green.
- **By ear (user), before merging:** *03 Night* from start to end, skipping ahead to about a minute before each mix.

## Afterwards

`feature/practice-decks` merges this in. Its rehearsal caption names the removed mix-point method, so it needs a small edit, and its decks need the same beat correction.
