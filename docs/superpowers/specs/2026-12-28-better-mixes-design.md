# Better mixes

**Date:** 2026-12-28 · **Status:** Approved 2026-12-29 · **Branch:** `feature/better-mixes`
**Uses:** [What rekordbox's analysis holds](./2026-12-28-rekordbox-analysis-data.md)
**Changes:** [DJ mode](./2026-09-11-dj-mode-design.md) § MIXES WELL and [Automix sound](./2026-12-22-automix-sound-design.md) § Blend. Where they differ, this one applies.

## Intent

Automix sets should play evenly and without two voices at once, and MIXES WELL should put the tracks that sound alike first. rekordbox has already measured what this needs.

Measured on the user's collection (2,344 tracks, read only):

| Problem | Result |
|---|---|
| Loudness step between a track and the one AmpX would pick (599 mixes) | Over 2 dB in 40%, over 3 dB in 22% |
| Vocals over each other for more than 4 s (same mixes) | 6%; 0% if the best of the 10 closest tempos is taken |
| Tracks that fit by key and BPM | About 200 for each track (median) |
| Five nearest tracks by sound that share the genre | 54%; chance gives 8% |

## Goals

1. With Automix on, all tracks with rekordbox data play at one loudness.
2. MIXES WELL and AUTO-ADD rank by sound, among tracks that fit by key and BPM.
3. AUTO-ADD avoids vocal clashes. For tracks the user queued, Automix moves the mix **(user)**.

## Non-goals

A new setting; similarity without a matching key and BPM; AmpX's own vocal, loudness or sound analysis; writing anything to rekordbox.

## Anti-goals

Changing playback when Automix is off. Changing the user's Playlist order.

## Approaches

| Question | Options | Outcome |
|---|---|---|
| Clash between queued tracks | **Move the mix**; only warn | Move (user) |
| Where the data lives | **Copy it into the library on sync**, so it also works with rekordbox's folder unavailable; read the files at each mix | Copy (my call) |
| Common loudness | rekordbox's own level, about −10 LUFS: 21% of tracks can't reach it within 2 dB without distorting; **4 dB lower, about −14 LUFS**: 3% | −14 LUFS (my call) |
| Ranking | **Key and BPM as a filter, then sound**; one mixed score, hard to explain | Filter, then sound (my call) |

## Design

### Loudness

- Gain = rekordbox's gain − 4 dB. A boost never takes the track's peak over full scale; rekordbox's peak gives the limit.
- It applies on each deck's player, where ReplayGain does now, and replaces ReplayGain while Automix is on. ReplayGain aims at another level, so the two are never added.
- Without rekordbox data a track uses its ReplayGain tag plus 4 dB, which is the same level. With neither it plays 4 dB lower: unchanged, it would stand out against the rest.
- Turning Automix on or off while a track plays moves it to its new level over about 30 s, so there is no jump then or at the next mix.

### Suggestions by sound

- The key and ±6% BPM rules decide what is listed, as today. The order is by sound, closest first. Tracks without a fingerprint follow in today's order.
- Closeness: the 64 numbers for the whole track, each scaled to the library's mean and spread, compared by angle.
- AUTO-ADD keeps its groups: same genre and compatible key, then compatible key, then any key within ±6% BPM. It takes the closest sound whose mix has no clash, from the first group that has one; if every mix clashes, the closest sound in the first group. With nothing within ±6%, it takes the closest tempo, as today.

### Vocal clashes

- A stretch is vocal by rekordbox's own rule (see the reference). A clash is more than 4 s of both tracks' vocals inside the blend, at the blend's tempo.
- When the planned mix clashes, Automix takes the first of these that doesn't:
  1. The same blend 16 bars earlier (about 30 s).
  2. A shorter blend at its normal place: 16 bars when 32 is chosen, then 8.
  3. The same blend 32, 48 or 64 bars earlier.
  4. The planned mix, with a warning.
- The order keeps as much of the track as it can. No mix moves into the first half of a track.
- Only mixes still ahead of the playhead count, so a seek past a moved mix falls to the next choice. A shortened mix can start after the usual place, and stays planned until then.
- In 900 random pairs with matching tempo, 39 clashed: moving or shortening cleared 29, and 10 keep the warning (16-bar blends).
- MIX NOW starts where the user asked and is never moved. It shows the warning when it clashes.
- Only beat-matched mixes are checked. A plain crossfade lasts 6 s at most.
- Tracks without vocal data never count as a clash.

### On screen

Text only, in the existing places ([mockup](./better-mixes/mockup.png), drawn by the app's own views):

- `VOCALS` in a suggestion: its mix with the reference would clash even after moving. Orange, as other warnings.
- Automix window: `MOVED 32 BARS EARLIER: VOCALS` or `SHORTENED TO 8 BARS: VOCALS` in the normal color, `VOCALS OVERLAP` in orange.

### Data

- A new library version (V6) stores for each track the vocal stretches, the 64 sound numbers, and rekordbox's gain and peak.
- Vocals (`.2EX`) and sound (`.3EX`) are read by the job that reads phrases, only for files that changed; the first run after the update reads them all. Gain and peak come with the direct read of the database, so without the database key only loudness is missing.
- Any unexpected value means no data for that track, never a guess.

## Left to the builder

Names, storage format, and where the fingerprint comparison runs, as long as MIXES WELL updates without a visible delay.

## Testing

- **Loudness:** boost held at the peak; ReplayGain fallback; no data at all; Automix toggled while playing, both ways; both decks in a blend.
- **Ranking:** order, tracks without a fingerprint, AUTO-ADD groups, all candidates clashing.
- **Clashes:** each step in order, the half-track limit, a seek past a moved mix, 8 and 32 bars, different tempos, no vocal data, MIX NOW.
- **Files:** damaged, missing and changed `.2EX` and `.3EX`.
- **Real collection (opt-in):** repeat the measurements above with the app's own code.
- **By ear (user):** rekordbox's vocal positions were right in the ranges checked (2026-12-29). After the build: one set for loudness and moved mixes.

## Results

Measured with the app's own code on copies of the real library and database (`BetterMixesGateTests`, 2026-12-29):

| Check | Result |
|---|---|
| Tracks with phrases whose file is there | 2,189: all have vocals and a level, 2,164 have sound |
| Ratings after the migration and both imports | Unchanged |
| Held more than 2 dB short by their peak | 2.1% |
| Random pairs with matching tempo (8,742) | 4.2% clash; moving or shortening clears 76% of those, and each stays planned until it starts |
| Five closest by sound that share the genre | 53% |
| MIXES WELL for one track | Under 13 ms (debug build) |
| First read of the analysis files; later ones | 11–12 s; under 3 s |

First launch with the real library, after a backup (2026-12-29):

- The library moved to version 6 with its ratings unchanged. 2,190 tracks have vocals, 2,165 sound and 2,380 a level.
- A mix moved 16 bars earlier played beat-matched, and its text matches the mockup. The user confirmed the orange `VOCALS` tag.
