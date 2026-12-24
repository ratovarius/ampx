# Track ratings, in sync with rekordbox

**Date:** 2026-12-23 · **Status:** Approved 2026-12-23 · **Branch:** `feature/track-ratings`, from `feature/practice-decks`
**Builds on:** [rekordbox Collection Sync](./2026-09-28-rekordbox-sync-design.md) (import) and [DJ mode Revision 2](./2026-09-11-dj-mode-design.md) § Tag writing.
**Changes:** DJ mode's rule that ratings never go into files, and both specs' rule that nothing goes back to rekordbox. AmpX still never touches rekordbox's database.

## Intent

The user listens to new music in AmpX and wants to rate it there, so that every keeper ends up in rekordbox with its stars, and the library stays organized. Ratings must be visible and editable in AmpX and stay in sync with rekordbox.

This is part 1 of 3. Each later part gets its own design:

1. **Ratings and the "From AmpX" playlist** (this document).
2. **Inbox and filing:** `_Inbox` in the DJ folder; 1-2 stars go to the Trash, and picking a genre moves a keeper into that folder before it reaches rekordbox.
3. **Previews:** YouTube rips in `~/Music/DJ Previews`, kept out of rekordbox. Rated 3 or more, they form the "to buy" list; the proper copy takes over the rating once the user confirms the match.

## What rekordbox accepts

Tested by the user on rekordbox 7.3.0 with generated files (2026-12-23):

| Format | Stars from the file, new track | Reload Tag, existing track | XML, Import To Collection |
|---|---|---|---|
| MP3, AIFF | Yes (`POPM`) | Yes | Not tested |
| FLAC | No (7 variants) | Not tested | Yes, new and existing |
| M4A | No (2 variants) | Not tested | Yes, existing |
| WAV | No; it read no tags from the file | Not tested | Not tested |

An existing FLAC and M4A kept their key although the XML had none. Existing tracks bring up a prompt, "load information in the tag of the library being imported?", with a "Don't ask me again" box. rekordbox can export its collection when it closes (Preferences > Advanced > Others > XML Auto Export).

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| **XML for every format, plus the rating in the file where it can hold one** | One routine whatever the format, and it also adds the new tracks. A manual import in rekordbox | **Chosen by the user** |
| File tags for MP3 and AIFF, XML for the rest | No XML for most tracks, but two routines | Rejected |
| File tags only, converting FLAC and WAV to AIFF | Larger files, and existing tracks need relinking | Rejected |
| Write to rekordbox's database | No clicks for rating changes. rekordbox must be closed, updates can break it, AlphaTheta advises against such tools, and new tracks still need an import | Possible later step |

## What the user sees

- **Rating is by clicking the stars.** Empty stars are always visible. Those up to the pointer light up; a click sets them, and clicking the current rating clears it. There are no keyboard shortcuts (the user's decision).
- **Where:** the Library and the Playlist ([mockup](./track-ratings/stars-mockup.png)). The Player has no stars (the user's decision).
- **Library:** a sortable RATING column after TITLE, visible by default. Right-click ▸ Rating applies to all selected rows.
- **Playlist:** stars in every row, left of the duration, so a song can be rated without playing it. The title is clipped before them, and the `AUTO` and rehearsal marks move left of them. Right-click ▸ Rating applies to the selected rows.
- **A click on a star** only rates: it never selects, plays or drags the row. The second click of a double-click counts only on the same track, because rating can move the rows.
- **Any track can be rated**, inside or outside the Library folders. See "Tracks outside the Library".
- **Colours:** green for lit stars and a dim green outline for empty ones, like the other displays. Gold stays reserved for menus and branding.
- **In rekordbox:** a playlist named **From AmpX** in the rekordbox xml section. Select all, Import To Collection.
- **Footer:** `REKORDBOX 14:30 · 7 TO IMPORT` while the playlist has tracks. The rekordbox report lists them.

## Rules

### Which tracks are in From AmpX

Only folders that hold a rekordbox export at their top level take part, so a previews folder never does.

- **New:** rated 3 or more and never seen in an export.
- **Changed:** in the latest export with a different rating, where the change was made in AmpX. Stars that only came from the file's tag don't count.

A track removed from rekordbox doesn't come back as new.

A track leaves the playlist when an export shows the same rating.

An export older than the last one read is ignored, so deleting `rekordbox.xml` never brings back an old `collection.xml`. A file moved in the Library is still recognised by the location in its last export, although writing its tag changed its size.

### Tracks outside the Library

- AmpX keeps their rating in its own list and writes it to the file under the same rules as any other track.
- When the file later turns up in a Library folder, its row takes over the rating. It is matched by content fingerprint, then by the stars in its tag. The fingerprint is refreshed after each tag write, because writing changes it.
- A file that AmpX may open but whose folder it may not write to (macOS grants access per file) keeps its stars in AmpX only. Downloads and folders added or dropped whole are fine.
- They don't appear in From AmpX until they are in a folder with a rekordbox export, so previews never reach rekordbox by accident.

### Who wins

Each row remembers the rating rekordbox last had (`rekordboxRating`). A sync compares three values:

| Since the last export | Result |
|---|---|
| Only AmpX changed | AmpX keeps its rating; the track waits in From AmpX |
| Only rekordbox changed | AmpX takes rekordbox's rating |
| Both changed | AmpX wins; the track waits in From AmpX |
| Neither changed | Nothing |

A track seen in an export for the first time counts as unrated in rekordbox before that. Stars that only came from the file's tag are not an AmpX change: a rekordbox rating replaces them. Clearing a rating is a change like any other. The report's "rating conflicts" become the "both changed" rows.

### The XML

- **File:** `AmpX for rekordbox.xml`, at the top level of the folder that holds the export. Its path never changes, because rekordbox's setting points to it. The existing discovery ignores it: its `PRODUCT` name is `AmpX`, not `rekordbox`.
- **Format:** `DJ_PLAYLISTS` with a `COLLECTION` and one playlist node. `Rating` is stars × 51. `Location` is `file://localhost` plus the percent-encoded path, with `#` encoded.
- **New tracks** carry title, artist, album, genre, track number, duration, size and rating.
- **Changed tracks** carry the rating and what the latest export says about them: location, title, artist, track number, disc number and play count. An import would otherwise replace the title and reset the three numbers. If any of these is edited in rekordbox after its last export, the import puts the exported value back.
- **Written** atomically after a rating change, a sync or a scan, once changes settle, and only when the content differs. That stops a loop with the folder watcher. An empty playlist is written too, so rekordbox never shows old entries.

### The rating in the file

| Format | Field | Value |
|---|---|---|
| MP3, AIFF, WAV | `POPM` | 1, 64, 128, 196, 255; 0 for none |
| FLAC | `RATING` comment | 20, 40, 60, 80, 100; removed for none |
| M4A, Ogg, Opus | Not written | M4A has no agreed field, and AmpX's tag writer doesn't cover Ogg or Opus |

- Existing `POPM` frames (Traktor and Windows Media Player leave theirs) all get the new value and keep their owner and play counter. With none, AmpX adds one with an empty owner, the form that worked in the test.
- It is always on, because the user asked for it by rating, and is separate from *Keep rekordbox Data in File Tags*.
- It goes through the existing safe write: hidden copy, read-back, duration and other-tags check, atomic replace. It waits about two seconds after the last click, and runs in the scanner's queue.
- Ratings not yet written when AmpX quits, or while a drive is away, are kept in the preferences and written at the next launch or when the drive returns.
- A read-only or damaged file keeps its rating in the library. The failure goes to the log and the tag report, with no alert.
- A file **new to the library** starts with the stars in its tag. After that the library is the source, and an outside tag edit does not change the rating.

## How it fits

- **Schema V4 and V5:** V4 adds `rekordboxRating: Int?` to `LibraryTrack`, V5 `rekordboxEntry: Data?`. Each migration clears the export's stamp, so the next check reads it again and fills them. nil means "not in the latest export". `rekordboxEntry` keeps the values that changed tracks repeat; it stays when a track leaves the export. Until then, rows whose `ratingSource` is `.rekordbox` use their current rating as the last seen value; all others use 0.
- **`RekordboxImportPlanner`:** the three-way rule replaces the current one, where a user rating is never updated.
- **`RekordboxExportWriter` (new, pure):** rows in, XML out. A small owner beside `RekordboxSync` decides when to write.
- **Outside ratings:** a small JSON file beside the library store (path, fingerprint, rating), not a SwiftData model, so rating works before any Library folder exists.
- **`LibraryStore`:** a `setRating` for row IDs, publishing the usual `LibraryChange`.
- **`AmpXTagFile`, `TagWriteService`:** a rating field, handled apart from the text fields because `POPM` holds a number and an owner.

## Checks before building the UI

Done on rekordbox 7.3.0 (2026-12-24) with copies of four of the user's tracks and one new file, comparing exports before and after each import.

1. **An import keeps the rest, except three numbers.** Hot cues, beatgrid, key, comment, genre, album, year and colour stay when the XML leaves them out. `TrackNumber`, `DiscNumber` and `PlayCount` go to 0, and `Name` replaces the title. So changed tracks repeat those values from the latest export.
2. **WAV, MP3, AIFF and FLAC** take the rating from an XML, including names with accents, `#` and `&`. No duplicates.
3. **New tracks** get the tags the XML leaves out from their file, except the track number, which the XML therefore carries. Artwork is not checked: the test file had none.
4. **Refreshing:** rekordbox does not reread a changed XML by itself. The refresh icon beside `rekordbox xml` does it; no restart is needed.
5. **Auto-export** asks for a folder, not a file. When rekordbox quits it writes `rekordbox.xml` there, replacing an existing one. In `~/Music/DJ` that file sits beside `collection.xml`, and AmpX reads the newest.

## Not included

- Inbox, filing and previews (parts 2 and 3).
- Writing rekordbox's database. The XML writer is one component so that a direct writer could replace it later: off by default, rating only, rekordbox closed, backup first.
- Half stars, colours, My Tags and comments.
- Stars in the Player.
- Rating from the keyboard, the Decks window, the compact windows or macOS media controls.

## Failure would be

Losing cues or grids in rekordbox, rating the wrong track, damaging a music file, or needing a different routine for each format.

## Testing

- **Planner:** each row of "Who wins", first sight in an export, clearing, and the migration default.
- **Playlist membership:** new, changed, below 3 stars, folder without an export, and leaving after a matching export.
- **Writer:** rating scale, accented names, `#` and `&` in paths, an empty playlist, and no rewrite when nothing changed. The output parses with `RekordboxCollectionParser`.
- **Tags:** round trip per format, foreign `POPM` frames kept, clearing, and an unwritable file.
- **Stars:** hit areas, hover, set and clear in the Library and Playlist; a star click leaves the selection and playback alone.
- **Outside tracks:** rate, relaunch, move into a Library folder and keep the rating, including for a format with no file tag.
- **By hand:** rate a new FLAC and a new MP3, import, close rekordbox, and see both leave From AmpX. Then change a rating in rekordbox and see it arrive in AmpX.

## Done when

1. A track rated in AmpX appears in rekordbox with the same stars after one import, whatever its format.
2. A rating changed in rekordbox appears in AmpX after the next export.
3. No cue, beatgrid or tag is lost in either program.

## Left to the builder

The exact delay before writing, menu wording beyond the names above, and how the star drawing is shared between the Playlist and the Library.
