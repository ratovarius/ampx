# What rekordbox's analysis holds

**Date:** 2026-12-28 · **Status:** Reference, not a design · **For:** better mixes, Lights, waveforms and the visualizer
**Checked on:** rekordbox 7.3.0, a library of 2,405 tracks, and rekordbox's own program code

None of this is in the exported XML. None of it is a public format, so check it again after a rekordbox update. Everything below is only read.

## Where it is

Each track has a folder in `share/PIONEER/USBANLZ`; `djmdContent.AnalysisDataPath` names it. Numbers in `.DAT`, `.EXT` and `.2EX` are big-endian, in sections with a four-letter tag. `.3EX` is MessagePack.

| Data | File | Section | Tracks |
|---|---|---|---|
| Beat grid | `.DAT` | `PQTZ` | 2,405 (13 are empty) |
| Sections and fills | `.EXT` | `PSSI` | 2,372 |
| Color waveforms | `.EXT` | `PWV4` (1,200 columns), `PWV5` (150 a second) | 2,405 |
| 3-band waveforms | `.2EX` | `PWV6` (1,200 columns), `PWV7` (150 a second), 3 bytes a column | 2,405 |
| Vocals | `.2EX` | `PVDI` | 2,395 |
| Sound fingerprint | `.3EX` | `embedding` | 2,368 to 2,370 |
| Loudness gain | `master.db` | `djmdMixerParam` | 2,405 |

## Vocals

After a 24-byte header, one byte per 1,024 samples at 22,050 Hz (46.4 ms). It is how sure rekordbox is that there is a voice:

| Byte | 0 | 1 | 2 | 3 | 4 |
|---|---|---|---|---|---|
| Certainty | to 20% | to 40% | to 60% | to 80% | over 80% |

rekordbox counts a stretch as vocal when all of this holds. The rule gives rekordbox's own vocal share, within 0.01, for 2,366 of 2,370 tracks:

1. It is a run of bytes of 1 or more. Runs less than 6 s apart are joined.
2. It reaches 3 or more somewhere.
3. It is longer than 6 s.

Use this rule for vocal clashes. Single bytes flicker.

## Sections and fills

The section entries are 24 bytes. The first byte is byte 0:

| Bytes | Meaning |
|---|---|
| 2–3 | First beat |
| 4–5 | Kind |
| 7, 9, 19 | Variant flags |
| 21 | 1 if the section ends in a fill |
| 22–23 | The fill's first beat |

| Kind | High mood (1) | Mid mood (2) | Low mood (3) |
|---|---|---|---|
| 1 | Intro 1 (byte 7 set), Intro 2 | Intro | Intro |
| 2 | Up 1, Up 2 (byte 9 set), Up 3 (byte 19 set) | Verse 1 | Verse 1 |
| 3 | Down | Verse 2 | Verse 1 |
| 4 | – | Verse 3 | Verse 1 |
| 5 | Chorus 1 (byte 7 set), Chorus 2 | Verse 4 | Verse 2 |
| 6 | Outro 1 (byte 7 set), Outro 2 | Verse 5 | Verse 2 |
| 7 | – | Verse 6 | Verse 2 |
| 8 | – | Bridge | Bridge |
| 9 | – | Chorus | Chorus |
| 10 | – | Outro | Outro |

These are the names in rekordbox's own lighting code. They agree with the table in the Lights design.

8,055 of 55,322 sections have a fill. In 8,046 it starts inside the section: 4 beats before the end in 5,496, 2 beats in 1,977. Ignore the other 9.

## Sound fingerprint

| Field | Meaning | How it was checked |
|---|---|---|
| `d4` | Length in seconds | |
| `d5` | 64 numbers for each part of about 15 s | |
| `d6` | 64 numbers for the whole track | See below |
| `d7` | Place on a 2D map of similar tracks | Name in the code; not tested |
| `d8` | Energy, 0 to 1 | Name in the code. Average by genre: 0.65 for organic house to 0.87 for hard groove |
| `d9` | Genre, 0 to 62 | Names below fit the library's own genres |
| `d10` | Key: 0–11 are A to A♭ major, 12–23 the same in minor | Equals the export for all 2,368 |
| `d11` | BPM | Equals the export for all 2,368 |
| `d12` | Share of the track with vocals, 0 to 1 | See Vocals |

**Similar tracks:** `d6`, with each number scaled to the library's mean and spread, then compared by angle. For 24 of 60 tracks, one of the five nearest was by the same artist; chance gives about 1. rekordbox's own ranking was not worked out.

**Genre groups** that rekordbox shows:

- House: 0, 7, 15, 26, 28, 30, 34, 56
- Techno: 3
- Trance: 13 (psy), 14, 20, 57
- Drum & Bass: 10, 27, 36, 45, 48
- UK Garage: 39, 58
- Breaks: 59

It is too rough to replace the library's genre: techno and melodic house share number 3.

## Loudness gain

`GainHigh` and `GainLow` are the two halves of a 32-bit float, a factor; `PeakHigh` and `PeakLow` the same for the peak. On 24 random tracks the gain brought the loudness to −9.9 LUFS and cut its spread from 3.9 dB to 0.25 dB. ReplayGain aims lower, so tracks that have both need one common level.

## Not worked out

- Whether vocals are right by ear, and how late or early they start
- What `PVB2`, `PQT2` and `PWVC` are for
- rekordbox's BPM and key limits for similar tracks
