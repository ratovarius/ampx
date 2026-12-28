# Direct Sync with rekordbox: Design

**Date:** 2026-12-28 · **Status:** Approved 2026-12-28 · **Branch:** `feature/rekordbox-library`, from `develop` (after #28)
**Builds on:** [Direct ratings](./2026-12-28-rekordbox-direct-ratings-design.md) and [rekordbox sync](./2026-09-28-rekordbox-sync-design.md).
**Changes:** the first one's rule that BPM, key, grids and cues still come from the export.

## Intent

A track analyzed in rekordbox shows its BPM, key, beat grid and cues in AmpX without an export, so Automix can beat-match it. Failure would be a good grid or BPM lost or replaced by a worse one, or data that is quietly out of date.

## Approaches

| Approach | Trade-off | |
|---|---|---|
| Read everything the export gives from rekordbox's database and analysis files | The most work, but one source for everything, and the existing import does the rest | **Chosen by the user** |
| Read only BPM and key | Smaller, but Automix would still wait for an export to get the grid | Rejected |
| Keep the export and make it easier to set up | Works without the database key, but every update needs rekordbox to quit | Stays as the fallback |

## What was measured (rekordbox 7.3.0, 2026-12-28)

Copies of the database, compared with exports of the same 2,405 tracks:

- **Same for every track as an export made after the analysis:** BPM, key, play count, label, remixer, composer, mix, size, length, path and cues.
- **An export made while tracks were being analyzed** had no BPM or key for 81 tracks that the database had.
- **Grouping** in an export is the name of the track's color.
- **Location:** AmpX's own way of writing a path as a location gives exactly what the export has, for all tracks.
- **Beat grids** are not in the database. They are in the track's `ANLZ0000.DAT`, which lists every beat with its time, BPM and position in the bar. The database says which file belongs to which track.
- 1,696 grids match the export exactly. The others differ because the export rounds or simplifies: on 14 tracks it drifts 50 ms or more from rekordbox's own beats.
- Four long recordings have a few beats that don't come after the previous one.
- Every exported grid is in 4/4. The analysis file doesn't name a meter.
- All 2,392 grids are 24 MB of files.

**Confirmed with a test track, 2026-12-28:**

- rekordbox saves an analysis at once, while it is open: BPM, key, cues and all analysis files. The `.DAT` and `.EXT` files were written 1 ms apart.
- A memory cue is `Kind` 0 with `OutMsec` -1. A loop has its end in `OutMsec`: `Kind` 7 for hot cue F, `Kind` 0 for a memory loop. An export of the same track says the same.
- Slots E, G and H follow from the others; no track with one was seen.

**A copy of the whole collection against an export saved at the same time, 2026-12-28:**

- 2,406 tracks in both. Every field is equal, apart from the spacing in one title and the order of one track's cues.
- 2,393 grids, each beat within 2 ms of its analysis file. No track changes between steady and variable tempo.
- The first read takes 2.9 s. A second read with nothing changed takes 0.3 s, and 0.7 s with its import, so it needs no skip.

**In the app, with rekordbox open, 2026-12-28:**

- A track added and analyzed in rekordbox showed its BPM, key, grid and phrases in AmpX, with no export that had it.
- The first sync changed 960 grids and no BPM or rating. No track lost its grid.
- 23 of 2,213 steady tracks have beats that don't agree with the BPM rekordbox shows, by 0.03 to 0.08 BPM. An export has the BPM, the analysis file has the beats, and rekordbox draws the file's. Against the kick in the audio the file is right in 13, the BPM in 5, and 5 are unclear. AmpX uses the file, so it shows what rekordbox shows.

## What the user sees

The menu item becomes Library ▸ FOLDERS ▸ **Sync with rekordbox…**. It is the same switch: if the ratings sync is on, this is on too. Turning it on and off, and the folder it asks for, stay as they are.

```
REKORDBOX 14:30                              up to date with rekordbox
REKORDBOX 14:30 · 3 WAITING                  3 ratings are written when it quits
REKORDBOX 14:30 · 7 TO IMPORT                7 new tracks are in From AmpX
REKORDBOX 14:30 · NOT SYNCED                 a problem; the report says which
```

- XML Auto Export is no longer needed while the sync is on.
- A track imported from **From AmpX** leaves the list when AmpX next reads rekordbox, with no new export.
- The Automix window doesn't ask for an export while the sync works: it would be ignored.
- Without the key, as in the downloaded version, or with the sync off, everything works as today.

## Rules

### When

AmpX reads at the same moments as for ratings: at launch, when it comes to the front, when rekordbox quits and when the sync is turned on. It also reads after a scan finds new or moved files. rekordbox can be open.

### What

- Everything the export gives today, for the same tracks and matched in the same way: path, then last known location, then size and length.
- Ratings stay with the ratings sync and its rules. This part never changes a star.
- A grid holds as few segments as keep every beat within 2 ms of rekordbox's. A beat that doesn't come after the previous one is skipped. The meter is 4/4.
- If a track's analysis file can't be read, its grid in AmpX stays as it is. If rekordbox has no analysis for the track, BPM and key stay as they are, as with an export.

### The export

- While the sync works, exports are ignored.
- On any problem, AmpX goes back to exports, but ignores one older than its last direct read: it would bring old data back.
- `AmpX for rekordbox.xml` is still how new tracks get into rekordbox. Its place and contents don't change.

### Safety

- This part only reads. Ratings remain the only thing AmpX writes to rekordbox.
- The check that the database is one AmpX knows also covers the tables read here. If any of them differs, the whole sync stops, ratings included, as today.
- All tables are read in one transaction, so a track never gets half of a change.
- rekordbox's sign-in data is never read, and the key is never logged.

## Non-goals

- Writing BPM, key, grids or cues to rekordbox
- Adding tracks to rekordbox directly
- Playlists, history, My Tag and artwork
- Reading other DJ programs

## Structure

| Part | Change |
|---|---|
| `RekordboxDatabase` | Also reads each track's details, cues and analysis path. Still the only code that knows the SQL |
| `RekordboxAnalysisFile` | Also reads the whole grid, not only its first beat |
| New: the direct collection | Turns both into the `RekordboxCollection` that the export parser gives |
| `RekordboxSync` | Imports that collection with the existing planner, in the scanner's queue |
| `RekordboxRatingSync` | Asks for the import after it has read the ratings |

- The library's format doesn't change. Grid files are remembered by size and date while AmpX runs, and read again only when they change.
- Phrases keep their own import, which already runs after this one.

**Left to the builder:** names, how the store records an import that has no export file, and how to share one database connection between both parts.

## Tests

- With a small encrypted test database and made-up analysis files: every field; each cue slot; a loop; a track with no analysis; a missing or damaged file; beats out of order; tempo changes; an unknown table layout.
- The collection made from the database and the one parsed from an export of the same tracks are equal, apart from grid precision.
- An export is ignored while the sync works, and an older one also after it fails. A newer one is imported.
- A track imported in rekordbox leaves From AmpX. No star changes.
- On the real library, with the user:
  1. compare a dry run on a copy with a fresh export
  2. analyze a new track and check it in AmpX, with rekordbox open and after it quits
  3. set a loop and a memory cue, and check both

`USAGE.md`, `BUILDING.md` and Help's rekordbox texts are updated with the change.

## Calls made while writing

- **One switch for everything.** Separate switches for ratings and the rest would add a choice without a clear use.
- **All or nothing on an unknown database.** A rekordbox update that changes only the cue table also stops the ratings until AmpX is updated. The alternative is two sets of checks and two kinds of problem to explain.
- **The more exact grid replaces the export's.** The first sync rewrote 960 grids, mostly by a few milliseconds.

## Known limits

- With the sync off again, a newly added library folder needs a new export if the one it holds is older than the last direct read.
- A change in rekordbox shows only at the moments above, not while both apps stay side by side.
