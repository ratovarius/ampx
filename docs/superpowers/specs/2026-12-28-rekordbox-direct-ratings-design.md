# Direct Ratings in rekordbox: Design

**Date:** 2026-12-28 · **Status:** Approved 2026-12-28, built and tested on the real library · **Branch:** `feature/rekordbox-direct-ratings`, from `feature/track-ratings` (#26)
**Builds on:** [Track ratings](./2026-12-23-track-ratings-design.md), which left this as a possible later step.
**Changes:** its rule that AmpX never touches rekordbox's database.

## Intent

A track rated in AmpX gets its stars in rekordbox with no import, and a track rated in rekordbox gets them in AmpX with no export. Failure would be a damaged collection, or a rating that disappears without a word.

## Approaches

| Approach | Trade-off | |
|---|---|---|
| Write ratings to the database, keep the XML for new tracks | One field, tested. rekordbox must be closed for writing | **Chosen by the user** |
| Write new tracks too | No imports at all, but many linked records and analysis files, with a much higher risk | Rejected |
| XML only | Safest. Every change is imported by hand, and an import puts titles and track numbers back to the last export | Stays as the fallback |

rekordbox also has a private local service that its own helper app uses. It needs a token signed by rekordbox, so AmpX doesn't use it.

## What was measured (rekordbox 7.3.0, 2026-12-28)

- `djmdContent.Rating` is 0-5. A rating change alters only `Rating`, `TrackInfoUpdated` (+1), `rb_local_usn` and `updated_at`.
- `rb_local_usn` takes the next value of the `localUpdateCount` counter in `agentRegistry`.
- For a track synced to rekordbox's cloud (`usn` is not 0) the program also sets `rb_data_status` to 257. This comes from its own SQL and is untested: no track in the library is synced.
- **On the real database:** rekordbox showed 2 stars written this way, and then saved a change to 3 as usual.
- After rekordbox quits, its helper app is gone and nothing holds the database.
- With the finished build: the first sync wrote six ratings; one given while rekordbox was open was written after it quit; 5 stars given in rekordbox showed in AmpX; a cleared rating (0) shows as no stars in rekordbox. Only those tracks' rating columns and the counter changed, besides what rekordbox updates itself at start-up.
- Another program can read the database while rekordbox is open. Exclusive use is refused while anything has it open, even idle.
- Reading 2,405 ratings takes 4 ms, and an integrity check 0.12 s.

## What the user sees

**Set up once:** Library ▸ FOLDERS ▸ **Sync Ratings with rekordbox…**. A panel opens at `~/Library/Pioneer/rekordbox`; choosing it turns the sync on. The menu item then shows a check mark, and choosing it again turns the sync off. It is off by default. The access already given for rekordbox's analysis doesn't turn it on.

**Footer:**

```
REKORDBOX 14:30                              everything is in rekordbox
REKORDBOX 14:30 · 3 WAITING                  rekordbox is open; written when it quits
REKORDBOX 14:30 · 3 WAITING · 7 TO IMPORT    7 new tracks are in From AmpX
REKORDBOX 14:30 · RATINGS NOT SYNCED         a problem; the report says which
```

The rekordbox report lists the waiting tracks and any problem.

## Rules

### When

- **Reads** at launch, when AmpX comes to the front and when rekordbox quits.
- **Writes** when rekordbox is closed: two seconds after the last rating change, at launch and when rekordbox quits.
- If AmpX isn't running when rekordbox quits, the ratings are written the next time AmpX opens with rekordbox closed.
- A folder whose drive is away takes no part until it is back. Ratings given there meanwhile are written then.
- After rekordbox quits, its helper app can hold the database a little longer: AmpX tries again every five seconds for a minute.

### Which tracks

- Every track in a Library folder that is in rekordbox, matched by path, then by its location in the last export. Two rekordbox entries with one path are skipped and listed in the report.
- **New tracks** (3 stars or more, not in rekordbox) still go to From AmpX. Changed tracks no longer do.
- Tracks outside the Library folders are not included. They get their rating in rekordbox once their folder is in the Library.

### Who wins

The rules of the ratings design stay: the side that changed wins, and AmpX wins when both did. Stars that only came from a file's tag are never written, and any stars given in rekordbox replace them. A track taken out of rekordbox and added again without stars gets back those AmpX has. Clearing a rating writes 0. While the sync is on, ratings in an XML export are ignored, because the database is newer. BPM, key, grids and cues still come from the export.

### Writing safely

1. Get exclusive use of the database. If it is refused, wait: rekordbox is open.
2. Check that the database is one AmpX knows: version 6000 and exactly the expected columns in `djmdContent` and `agentRegistry`. If not, never write, say so in the report, and go back to the XML for changed tracks. The same goes for any other problem, such as lost access to the folder or a write that was undone.
3. Before the first write of each day, copy the database to AmpX's own folder. The last five copies are kept (about 19 MB each).
4. In one transaction, read the ratings again, apply the rules, and write the changed ones.
5. Before committing, check that only those rows changed and that the database passes its integrity check. Otherwise undo everything.

AmpX never writes any other field, adds or deletes a row, or touches playlists.

## How it fits

- **`RekordboxDatabase` (new):** opens the file, checks it, reads ratings, and writes them as above. The only code that knows SQL.
- **`RekordboxRatingSync` (new actor):** decides when to read and write, and publishes what is waiting.
- **The three-way rule** moves out of `RekordboxImportPlanner` into a small function that both use.
- **`RekordboxExporter`** leaves out changed tracks while the sync is on.
- **No new library version:** `rekordboxRating` already holds what rekordbox last had.
- **SQLCipher** 4.22.0, because the database is encrypted. It is built from source like TagLib: the release build refuses to load the official prebuilt package. Its license (BSD) must be shown in AmpX. `docs/TECH_STACK.md` gets a line.
- **The database key** is the same in every rekordbox installation and is published in open-source projects. AmpX's repository is public, so the key goes in a local build file that git ignores. A build without it only offers the XML.

## Checks

- **First, before anything else is built:** a sandboxed build opens a copy of the database through a folder chosen in the panel, writes, and SwiftData still works beside SQLCipher.
- Tests run on a small encrypted database made by the tests, with a key of their own: rules, locking, unknown structure, backup, undo, cloud field.
- By hand, on the real database after a backup: rate with rekordbox closed, rate with it open and quit, clear a rating, change one in rekordbox.

## Not included

- Adding tracks, playlists, colours, My Tags and comments to rekordbox.
- Writing while rekordbox is open.
- Windows, and USB exports.
