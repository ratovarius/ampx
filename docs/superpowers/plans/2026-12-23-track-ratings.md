# Track Ratings Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rate any track by clicking stars in the Playlist or Library, and have the rating reach rekordbox and the audio file.

**Architecture:** The library row (or, for a file outside the Library, a small JSON store) is the source of a rating. One `@MainActor` object, `TrackRatings`, serves both windows and routes each click. Three followers react: the file-tag writer, the rekordbox import (now a three-way merge) and a writer of `AmpX for rekordbox.xml`.

**Tech Stack:** Swift 6, AppKit, SwiftData, vendored TagLib (Objective-C++), XCTest.

**Spec:** `docs/superpowers/specs/2026-12-23-track-ratings-design.md`

## Global Constraints

- Rating by click only: no keyboard shortcuts, no stars in the Player, Decks or compact windows.
- Stars: 11 pt, 13 pt apart (63 pt wide). Lit `skin.green`; empty outline `skin.green` at 55%. Reference: `docs/superpowers/specs/track-ratings/stars-mockup.png`.
- `POPM` 1, 64, 128, 196, 255 (0 = none). FLAC `RATING` 20, 40, 60, 80, 100 (removed = none). M4A, Ogg and Opus are never written.
- XML: `AmpX for rekordbox.xml`, `PRODUCT Name="AmpX"`, playlist `From AmpX`, `Rating` = stars × 51. New tracks need 3 or more stars.
- AmpX never opens rekordbox's database.
- Swift rules in `docs/CODE_STANDARDS.md`: no `!`, `try!`, `as!` outside tests; `@Observable` for new state; no new `@unchecked Sendable`.
- No `Co-Authored-By`. Do not push. Tests: only the named suites per task, the full suite once at the end.

Test command, written below as `T(<Suite>)`:

```bash
xcodebuild test -project AmpX.xcodeproj -scheme AmpX -destination "platform=macOS,arch=$(uname -m)" -only-testing:AmpXTests/<Suite> 2>&1 | grep -E 'error: |failed \(|TEST (SUCCEEDED|FAILED)'
```

## Review Focus

1. **A star clicked while an export is importing** (1-2 s) must not be overwritten by it. Task 3.
2. **A star clicked right after launch,** before the library has opened, on a Library file: it must land on the library row, not in the outside store. Task 6.
3. **Quitting within two seconds of a click:** the file still gets its stars. Task 5.
4. **Accented names and `#`** must point to the same rekordbox track, not create a duplicate. Tasks 1 and 9.
5. **A quick double-click on a star:** it must not start playback; the second click clears the rating, as two single clicks would. Tasks 7 and 8.

## Files

| File | Responsibility |
|---|---|
| Create `Sources/Library/LibrarySchemaV4.swift` | V3 plus `rekordboxRating`; migration |
| Create `Sources/Library/LibraryStore+Ratings.swift` | `setRating`, rows for tag writing, rows for the XML |
| Create `Sources/DJ/TagFileWriter.swift` | The safe write (hidden copy, checks, replace), moved out of `TagWriteService` |
| Create `Sources/Ratings/OutsideRatingStore.swift` | Ratings of files outside the Library, in JSON |
| Create `Sources/Ratings/TrackRatings.swift` | What the windows read and call |
| Create `Sources/Ratings/AmpXStars.swift` | Star drawing, hit test and the Rating submenu |
| Create `Sources/Library/Rekordbox/RekordboxExportWriter.swift` | Pure: rows in, XML out |
| Create `Sources/Library/Rekordbox/RekordboxExporter.swift` | Decides when to write the XML; publishes what is waiting |
| Modify | `RekordboxImportPlanner`, `LibraryStore+Rekordbox`, `LibraryValues`, `LibraryIndex`, `LibraryQuery`, `LibraryScanner`, `LibraryEngine`, `AmpXTagFile`, `TagFileIO`, `TagWriteService`, `PlaylistRowLayout`, `PlaylistRowsView`, `LibraryColumns`, `LibraryTrackTableView`, `LibraryModuleContent`, `LibraryFooterView`, `LibraryRekordboxReportView`, `AmpXHostCoordinator`, `AmpXAppDelegate` |

**Base:** before Task 2, merge `feature/practice-decks` and `feature/playlist-drag` into `feature/track-ratings` (Task 7 edits the same rows view as playlist-drag). Build once to confirm.

---

### Task 1: Prove the import is safe in rekordbox (with the user)

Nothing in the product changes. **Do not start Task 9 until this is answered**; Tasks 2-8 don't depend on it.

- [ ] **Step 1: Prepare the test set** in the scratchpad: copies of one real MP3, AIFF, WAV and FLAC from the DJ folder, one of them renamed to `Ñandú #1 & más`, plus one tagged MP3 with artwork that stays out of rekordbox.
- [ ] **Step 2: Ask the user** to add the four copies to rekordbox, let it analyze them, and give each a hot cue, a comment, a genre and a colour.
- [ ] **Step 3: Write `AmpX for rekordbox.xml`** with a `uv run` script: the four with only `TrackID`, `Name`, `Artist`, `Rating="204"` and `Location`; the fifth as a new track with the fields in Task 9.
- [ ] **Step 4: The user imports it.** Record for each file: stars, cue, grid, comment, genre, colour, and whether the accented one was duplicated. For the new one: artwork and album.
- [ ] **Step 5: Change one rating in the XML** and record what makes rekordbox show it: nothing, its refresh button, or a restart.
- [ ] **Step 6: The user tries XML Auto Export** over a test `collection.xml` in a normal folder, then closes rekordbox. Record whether the file was replaced.
- [ ] **Step 7: Write the answers** into the spec's "Checks" section and commit. If anything was lost or duplicated, Task 9 uses the spec's fallback: copy the track's whole `TRACK` element from the latest export and replace only `Rating`.

---

### Task 2: Store a rating in the library

**Files:** Create `LibrarySchemaV4.swift`, `LibraryStore+Ratings.swift`, `Tests/AmpXTests/LibraryRatingTests.swift`. Modify `LibrarySchemaV1.swift` (plan, factory), `LibrarySchemaV2.swift` (`RatingSource`), `LibrarySchemaV3.swift` (typealiases move to V4), `LibraryValues.swift`, `LibraryIndex.swift`, `LibraryQuery.swift`. Rename `LibraryTestSchemaV4` to `LibraryTestSchemaV5` (version 5.0.0, stamps 5) and update its users.

**Interfaces — Produces:**
- `LibraryTrack.rekordboxRating: Int?` (nil = not in the latest export)
- `RatingSource.fileTag`, a third case: the stars came from the file's tag
- `LibraryRow.rating: Int` (default 0); `LibrarySortColumn.rating`
- `LibraryStore.setRating(_ stars: Int, rowIDs: Set<UUID>) throws`: clamps to 0...5, sets `ratingSource = .user`, publishes `.rowsChanged` once per root

- [ ] **Step 1: Write the failing tests**

```swift
func testSetRatingStoresUserRatingAndPublishesOncePerRoot() async throws // 2 rows in one root → rating 4, source .user, exactly one .rowsChanged(rootID:)
func testSetRatingClearsToZeroAndStaysUser() async throws                // 4 then 0 → rating 0, source .user
func testSetRatingIgnoresUnknownRows() async throws                      // no throw, no change published
func testRowCarriesRating() async throws                                 // index.everyRow().first?.rating == 4
func testSortByRatingPutsUnratedLastBothWays() throws                    // [0,5,2] ascending → [2,5,0]; descending → [5,2,0]
```

In `LibrarySchemaMigrationTests`:

```swift
func testV3StoreMigratesToV4AndRereadsExports() throws {
    // seed a V3 store: one track (rating 3, .rekordbox), one RekordboxSource with a stamp
    XCTAssertEqual(track.schemaVersion, 4)
    XCTAssertEqual(track.rating, 3)
    XCTAssertNil(track.rekordboxRating)
    XCTAssertNil(source.stampSize)
    XCTAssertNil(source.stampModifiedAt)
}
```

- [ ] **Step 2: Run** `T(LibraryRatingTests)`. Expected: build errors for the missing names.
- [ ] **Step 3: Implement.** V4 follows V3's pattern: full model copies, `schemaVersion = 4`, and a custom stage `migrateFromV3` that stamps the version and clears source stamps. Existing `schemaVersion == 3` assertions become 4.
- [ ] **Step 4: Run** `T(LibraryRatingTests)`, `T(LibrarySchemaMigrationTests)`, `T(LibraryQueryTests)`, `T(LibraryControllerTests)`, `T(LibraryModuleContentTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5: Commit** `feat(ratings): store star ratings in the library`

---

### Task 3: Merge ratings both ways on import

**Files:** Modify `RekordboxImportPlanner.swift`, `LibraryStore+Rekordbox.swift`. Test: `RekordboxImportPlannerTests.swift`, `LibraryStoreRekordboxTests.swift`.

**Interfaces — Produces:** `RekordboxRowSnapshot.rekordboxRating: Int?`; `RekordboxRowValues.rekordboxRating: Int?`; `RekordboxRowWrite.seenRating: Int` and `seenSource: RatingSource?` (the row's rating when the plan was made).

The rule, for a matched row with AmpX rating `a` and export rating `r` (a missing `Rating` attribute counts as 0):

```swift
let base = row.rekordboxRating ?? {
    switch row.ratingSource {
    case .rekordbox: row.rating
    case .fileTag where r > 0: row.rating   // a tag is not an AmpX change
    default: 0
    }
}()
if r != base {
    if a == base { a = r; source = .rekordbox } else if a != r { /* conflict: AmpX keeps a, report it */ }
}
values.rekordboxRating = r   // always
```

Rows of the source's root that the export doesn't contain get `rekordboxRating = nil`. Ambiguous rows are left alone.

- [ ] **Step 1: Write the failing planner tests**

| Test | last seen, AmpX (source), export | rating, last seen, conflict |
|---|---|---|
| `testOnlyAmpXChangedKeepsAmpX` | 3, 5 (user), 3 | 5, 3, no |
| `testOnlyRekordboxChangedTakesRekordbox` | 3, 3 (user), 4 | 4 (`.rekordbox`), 4, no |
| `testBothChangedAmpXWinsAndIsReported` | 3, 5 (user), 2 | 5, 2, yes |
| `testConflictIsReportedOnce` | 2, 5 (user), 2 | 5, 2, no |
| `testBothChangedToTheSame` | 3, 5 (user), 5 | 5, 5, no |
| `testClearedInAmpXStaysCleared` | 4, 0 (user), 4 | 0, 4, no |
| `testClearedInRekordboxClearsAmpX` | 4, 4 (rekordbox), 0 | 0, 0, no |
| `testFirstSightKeepsAmpXRating` | nil, 4 (user), 0 | 4, 0, no |
| `testFirstSightTagGivesWayToRekordbox` | nil, 4 (fileTag), 3 | 3, 3, no |
| `testAfterMigrationTakesRekordboxChange` | nil, 3 (rekordbox), 5 | 5, 5, no |

Plus `testRowMissingFromExportForgetsLastSeen` (last seen 4 → nil, rating kept) and `testSecondIdenticalImportWritesNothing`.

- [ ] **Step 2: Write the failing store test** `testRatingClickedDuringImportSurvives`: snapshot, `setRating(5)`, then apply a plan built from the snapshot. Expect rating 5, source `.user`, and the plan's `rekordboxRating` stored.
- [ ] **Step 3: Run** `T(RekordboxImportPlannerTests)`, `T(LibraryStoreRekordboxTests)`. Expected: the new tests fail.
- [ ] **Step 4: Implement.** When the stored rating or source differs from `seenRating`/`seenSource`, `apply` keeps the row's rating and source and writes everything else. Replace the old tests that expect a user rating never to change.
- [ ] **Step 5: Run** both suites and `T(RekordboxSyncTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 6: Commit** `feat(rekordbox): merge ratings changed on either side`

---

### Task 4: Read and write the stars in a file

**Files:** Modify `AmpXTagFile.h/.mm`, `TagFileIO.swift`. Test: `TagFileIOTests.swift`.

**Interfaces — Produces:**
- `+ (nullable NSNumber *)readRatingAtPath:(NSString *)path error:(NSError **)error;` (stars 0-5)
- `+ (BOOL)writeRating:(NSInteger)stars toPath:(NSString *)path error:(NSError **)error;`
- `TagFileIO.canHoldRating(_ url: URL) -> Bool` (mp3, aif, aiff, wav, flac, any case)
- `TagFileIO.readRating(_ url: URL) throws -> Int`; `TagFileIO.writeRating(_ stars: Int, to url: URL) throws`

Reading `POPM`: 0 → 0, 1-31 → 1, 32-95 → 2, 96-159 → 3, 160-223 → 4, 224-255 → 5; with several frames, the first that isn't 0. Reading FLAC: 1-5 are stars, 6-100 are divided by 20 and rounded (at least 1), anything else is 0.

- [ ] **Step 1: Write the failing tests**

```swift
func testRatingRoundTripsInEveryContainer() throws      // mp3, aiff, wav, flac × 1...5
func testClearingRating() throws                        // 4 then 0 → reads 0; FLAC has no RATING left
func testClearingWithoutFrameAddsNone() throws          // otherKeys has no POPM after writeRating(0)
func testForeignPopmFramesKeepOwnerAndCounter() throws  // "traktor@native-instruments.de", counter 7, and a second owner → both 196, owners and 7 kept
func testNewPopmHasEmptyOwner() throws
func testRatingWriteKeepsOtherTagsAndArtwork() throws
func testReadsForeignScales() throws                    // POPM 255→5, 186→4; FLAC "5"→5, "80"→4, "abc"→0
func testM4ACannotHoldRating() throws                   // canHoldRating false; writeRating throws .unsupported
```

- [ ] **Step 2: Run** `T(TagFileIOTests)`. Expected: build errors for the missing names.
- [ ] **Step 3: Implement** with `TagLib::ID3v2::PopularimeterFrame` and `XiphComment`. Reuse `unsafeID3`, `versionOf` and each container's existing save call.
- [ ] **Step 4: Run** `T(TagFileIOTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5: Commit** `feat(tags): read and write star ratings`

---

### Task 5: Write the stars after a click

**Files:** Create `TagFileWriter.swift`. Modify `TagWriteService.swift`, `LibraryStore+Ratings.swift`, `LibraryEngine.swift`. Test: `TagWriteServiceTests.swift`.

**Interfaces — Produces:**
- `struct TagFileWriter { let files: TagFileAccess; func write(_ changes: [TagField: String], to url: URL, isHalted: () -> Bool) -> TagWriteOutcome; func writeRating(_ stars: Int, to url: URL, isHalted: () -> Bool) -> TagWriteOutcome }`
- `enum TagWriteOutcome { case written, unchanged, unsupported, readOnly, failed, halted }`
- `TagFileAccess.readRating` and `.writeRating` closures; `TagWriteReport.ratingsNotWritten: [String]` (absent in an old saved report reads as empty)
- `TagWriteService.requestRatingWrite(rowIDs: Set<UUID>)`: joins clicks made within `ratingDelay: Duration = .seconds(2)` and runs in the scanner's queue
- `TagWriteService.flushRatings() async`: writes what is waiting now
- `LibraryStore.ratingWriteRows(rowIDs: Set<UUID>) throws -> [(url: URL, rating: Int)]`: present rows in available roots

- [ ] **Step 1: Write the failing tests**

```swift
func testRatingWrittenOnceForSeveralClicks() async throws        // 3, 4, 5 within the delay → one write, file reads 5
func testRatingWrittenWithTagSettingOff() async throws           // isEnabled false → still written
func testUnsupportedFormatIsNotAFailure() async throws           // m4a → ratingsNotWritten empty
func testReadOnlyFileKeepsLibraryRatingAndIsReported() async throws
func testFlushWritesWithoutWaiting() async throws                // delay 60 s, flush → file has the stars
func testFlacRatingCanBeCleared() async throws                   // the lost-tag check must accept RATING going away
func testUnchangedRatingDoesNotRewriteFile() async throws        // same modification date
```

- [ ] **Step 2: Run** `T(TagWriteServiceTests)`. Expected: the new tests fail.
- [ ] **Step 3: Move** `writeAtomically`, `missing` and `matches` into `TagFileWriter` with no change in behaviour. Run the suite: all old tests pass.
- [ ] **Step 4: Implement the rating path.** `LibraryEngine.stop()` awaits `flushRatings()` before it halts the tag writer.
- [ ] **Step 5: Run** `T(TagWriteServiceTests)`, `T(LibraryEngineTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 6: Commit** `feat(ratings): write stars into the audio file`

---

### Task 6: Rate any track, inside or outside the Library

**Files:** Create `OutsideRatingStore.swift`, `TrackRatings.swift`, `Tests/AmpXTests/OutsideRatingStoreTests.swift`, `Tests/AmpXTests/TrackRatingsTests.swift`. Modify `LibraryScanner.swift`, `LibraryValues.swift`, `LibraryStore.swift` (insert), `LibraryEngine.swift` (configuration), `AmpXAppDelegate.swift`, `AmpXHostCoordinator.swift`.

**Interfaces — Consumes:** `setRating`, `requestRatingWrite`, `TagFileWriter.writeRating`, `TagFileIO.readRating`.
**Produces:**

```swift
actor OutsideRatingStore {
    init(fileURL: URL?, writer: TagFileWriter, ratingDelay: Duration = .seconds(2))  // nil keeps it in memory
    static var defaultURL: URL                                    // OutsideRatings.json beside Library.store
    func all() -> [String: Int]                                   // path key → stars
    func set(_ stars: Int, for url: URL) async                    // saves at once, writes the tag after the delay, then refreshes the fingerprint
    func rating(fingerprint: Data) -> Int?
    func flush() async
}
struct InitialRating: Sendable, Equatable { let stars: Int; let source: RatingSource }
// LibraryEngineConfiguration.initialRating: @Sendable (URL, Data?) async -> InitialRating? = { _, _ in nil }
// LibraryParseWrite.initialRating: InitialRating? = nil, applied to inserted rows only

@MainActor @Observable final class TrackRatings {
    init(controller: LibraryController?, outside: OutsideRatingStore)
    func stars(for url: URL?) -> Int
    func rate(_ stars: Int, urls: [URL])
    @ObservationIgnored var onChange: [() -> Void]
    static func pathKey(_ url: URL) -> String                     // standardized, symlinks resolved, NFC
}
```

`stars` reads a cache built from `index.versions()` and `outside.all()`; a library row wins over an outside entry. `rate` updates the cache at once, then stores. The live `initialRating` asks the outside store by fingerprint (source `.user`), then reads the tag (source `.fileTag`), and returns nil for 0 stars.

- [ ] **Step 1: Write the failing tests**

```swift
// OutsideRatingStoreTests
func testRatingSurvivesReopen() async throws
func testClearingRemovesTheEntry() async throws
func testFingerprintFollowsTheTagWrite() async throws      // rate a real mp3, flush → rating(fingerprint: of the file now) == 4
func testUnwritableFileKeepsRating() async throws
func testDamagedFileStartsEmptyAndIsKeptAside() async throws // renamed to OutsideRatings.damaged.json
// TrackRatingsTests
func testRatesOutsideFileWithoutAnyLibrary() async throws
func testRatesLibraryRow() async throws                    // row updated, outside store empty
func testClickBeforeLibraryOpensLandsOnTheRow() async throws // controller .opening when rate() is called
func testStarsShowAtOnce() throws                          // stars(for:) right after rate(), before any store reply
func testUnicodeSpellingsShareARating() throws             // NFC and NFD paths
// LibraryScannerTests
func testMovedPreviewKeepsItsRating() async throws         // outside m4a rated 4, copied into the root, scanned → 4, .user
func testNewFileTakesStarsFromItsTag() async throws        // POPM 196 → 4, .fileTag
func testRescanNeverTouchesARating() async throws          // user rating 5, tag changed to 1 → 5
```

- [ ] **Step 2: Run** the three suites. Expected: build errors for the missing names.
- [ ] **Step 3: Implement.** While the controller is `.opening`, `rate` waits for it before choosing where to store. App shutdown awaits `outside.flush()` alongside the library's stop.
- [ ] **Step 4: Run** `T(OutsideRatingStoreTests)`, `T(TrackRatingsTests)`, `T(LibraryScannerTests)`, `T(LibraryWiringTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5: Commit** `feat(ratings): rate any track, in the library or not`

---

### Task 7: Stars in the Playlist

**Files:** Create `AmpXStars.swift`, `Tests/AmpXTests/AmpXStarsTests.swift`. Modify `PlaylistRowLayout.swift`, `PlaylistRowsView.swift`, `PlaylistModuleContent.swift`, `AmpXHostCoordinator.swift`. Test: new `PlaylistRowRatingTests.swift`.

**Interfaces — Produces:**

```swift
enum AmpXStars {
    static let size: CGFloat = 11, pitch: CGFloat = 13, width: CGFloat = 63
    static func star(at x: CGFloat, in rect: CGRect) -> Int?          // 1...5; each star owns its 13 pt; nil outside
    static func result(clicking star: Int, current: Int) -> Int       // 0 when star == current
    static func draw(rating: Int, hover: Int?, in rect: CGRect, context: CGContext, skin: any AmpXSkin)
    static func menuItem(current: Int?, rate: @escaping (Int) -> Void) -> NSMenuItem // "Rating" ▸ ★ … ★★★★★, None; checkmark on current, none when mixed
}
// PlaylistRowLayout.starsRect(in row: CGRect) -> CGRect   full row height, 6 pt left of the duration
// PlaylistRowsView.ratings: TrackRatings?
```

- [ ] **Step 1: Write the failing tests**

```swift
// AmpXStarsTests
func testEachStarOwnsItsWidth()          // x at each star's centre → 1...5; just outside → nil
func testClickingCurrentRatingClears()   // result(clicking: 4, current: 4) == 0; (2, 4) == 2
// PlaylistRowRatingTests
func testClickRatesWithoutSelectingOrPlaying()   // selection and current track unchanged
func testDoubleClickOnStarNeverPlays()           // second click clears; playTrack not called
func testPressOnStarNeverStartsADrag()
func testHoverFollowsPointerAndEndsOnExit()
func testTitleAutoAndPairMarksStayLeftOfStars()  // rects do not intersect at 490 pt
func testMenuRatesEverySelectedRow()
func testStarsScrollWithRows()                   // scrolled by 1.5 rows, a click still rates the row under it
```

- [ ] **Step 2: Run** both suites. Expected: build errors for the missing names.
- [ ] **Step 3: Implement.** A press on a star is handled fully in `mouseDown`/`mouseUp` before the selection and drag code. Hover uses one tracking area. Each row's accessibility text gains "rated 4 of 5" or "not rated".
- [ ] **Step 4: Run** both suites and `T(PlaylistRowDragTests)`, `T(AmpXReferenceRenderingTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5: Look at it.** Render the Playlist as in the mockup and compare: spacing, colours, a selected row, a long title, the playing row.
- [ ] **Step 6: Commit** `feat(playlist): rate tracks by clicking their stars`

---

### Task 8: RATING column in the Library

**Files:** Modify `LibraryColumns.swift`, `LibraryTrackTableView.swift`, `LibraryModuleContent.swift`. Test: `LibraryColumnsTests.swift`, `LibraryTrackTableViewTests.swift`, `LibraryModuleContentTests.swift`.

**Interfaces — Consumes:** `AmpXStars`, `TrackRatings`. **Produces:** `LibraryColumn.rating` after `.title`: title `RATING`, minimum width 82, weight 0, sorts by `.rating`, last in `narrowingOrder`; `LibraryTrackTableView.ratings: TrackRatings?`.

- [ ] **Step 1: Write the failing tests**

```swift
func testRatingIsShownByDefaultAfterTitle()
func testSavedColumnsGainRatingOnce()              // a version 2 set gains RATING; hidden again and saved, it stays hidden
func testRatingIsTheLastToHide()                   // only ARTIST, TITLE, RATING remain at their minimums
func testStarClickRatesOnlyThatRow() throws        // selection, focus and playlist unchanged
func testDoubleClickOnStarNeverEnqueues() throws
func testStarPressNeverStartsAFileDrag() throws
func testRatingHeaderSorts() throws
func testRowMenuRatesTheSelection() throws
func testMissingFileCanStillBeRated() throws       // the library keeps it; nothing is written to disk
```

- [ ] **Step 2: Run** the three suites. Expected: the new tests fail.
- [ ] **Step 3: Implement.** Column set version 3. Draw from `ratings.stars(for: row.url)`, so a click shows at once while the index catches up.
- [ ] **Step 4: Run** the three suites. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5: Look at it** at 910 pt and full width, against the mockup.
- [ ] **Step 6: Commit** `feat(library): RATING column with clickable stars`

---

### Task 9: The From AmpX playlist

**Files:** Create `RekordboxExportWriter.swift`, `RekordboxExporter.swift`, `Tests/AmpXTests/RekordboxExportWriterTests.swift`, `Tests/AmpXTests/RekordboxExporterTests.swift`. Modify `LibraryStore+Ratings.swift`, `LibraryEngine.swift`.

**Interfaces — Produces:**

```swift
struct RekordboxExportTrack: Sendable, Equatable {
    let path, title, artist: String; let album, genre: String?
    let duration: Double; let size: Int64; let rating: Int; let isNew: Bool
}
enum RekordboxExportWriter {
    static let fileName = "AmpX for rekordbox.xml"
    static func location(_ path: String) -> String     // file://localhost + percent-encoding, "#" and "&" included
    static func xml(_ tracks: [RekordboxExportTrack]) -> Data
}
// LibraryStore.rekordboxPending(rootID: UUID) throws -> [RekordboxExportTrack], sorted by path
actor RekordboxExporter {
    init(store: LibraryStore, delay: Duration = .seconds(1))
    func start() async; func stop() async; func waitUntilIdle() async
    func pending() -> AsyncStream<[UUID: [String]]>    // root → paths waiting for an import
}
```

**Waiting in From AmpX:** the root's source `isShown`, the row isn't missing, and either `rekordboxRating == nil && rating >= 3` (new) or `rekordboxRating` differs from `rating` (changed). New tracks carry `TrackID`, `Name`, `Artist`, `Album`, `Genre`, `TotalTime`, `Size`, `Rating`, `Location`; changed ones only `TrackID`, `Name`, `Artist`, `Rating`, `Location`. The document has the shape the user already imported: `PRODUCT`, `COLLECTION Entries`, then `PLAYLISTS` ▸ `ROOT` ▸ `From AmpX` with `Type="1" KeyType="0" Entries` and `TRACK Key`.

- [ ] **Step 1: Write the failing tests**

```swift
// RekordboxExportWriterTests
func testParsesBackWithTheSameRatings() throws         // RekordboxCollectionParser: 0...5
func testAccentsHashAndAmpersandSurvive() throws       // "/Music/Ñandú #1 & más.mp3" round-trips
func testChangedTrackCarriesOnlyIdentityAndRating() throws
func testEmptyPlaylistIsValid() throws                 // Entries="0"
func testIsNotTakenForARekordboxExport() throws        // isCollectionExport(prefix:) == false
// RekordboxExporterTests
func testMembership() async throws                     // new 3★ in, new 2★ out, changed in, cleared in, equal out, missing out
func testRootWithoutExportGetsNoFile() async throws
func testTrackLeavesAfterAMatchingExport() async throws
func testUnchangedListIsNotRewritten() async throws    // same modification date
func testSeveralClicksWriteOnce() async throws
func testReadOnlyFolderIsLoggedNotShown() async throws
```

- [ ] **Step 2: Run** both suites. Expected: build errors for the missing names.
- [ ] **Step 3: Implement** with `XMLDocument`, fixed attribute order and UTF-8, written with `.atomic`. Compare bytes before writing. If Task 1 called for the fallback, a changed track's element comes from the latest export instead, and the first and third writer tests say so.
- [ ] **Step 4: Run** both suites, `T(RekordboxSyncTests)`, `T(LibraryEngineIntegrationTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5: Commit** `feat(rekordbox): list ratings to import in a From AmpX playlist`

---

### Task 10: Show what is waiting, document it, check it for real

**Files:** Modify `LibraryFooterView.swift`, `LibraryRekordboxReportView.swift`, `LibraryModuleContent.swift`, `USAGE.md`, `docs/TECH_STACK.md`, and one line in each superseded spec (dj-mode, rekordbox-sync). Test: `LibraryModuleContentTests.swift`.

- [ ] **Step 1: Write the failing tests**

```swift
func testFooterShowsTracksToImport()     // "REKORDBOX 14:30 · 7 TO IMPORT"; no suffix at 0
func testFooterFitsAt910Points()         // button widens for the longer text; no overlap with MISSING
func testReportListsTracksToImport()     // first group "TO IMPORT IN REKORDBOX"
func testReportListsRatingsNotWritten()  // under "TAGS NOT WRITTEN"
```

- [ ] **Step 2: Run** `T(LibraryModuleContentTests)`. Expected: the new tests fail.
- [ ] **Step 3: Implement**, then run again. Expected: `TEST SUCCEEDED`.
- [ ] **Step 4: Write `USAGE.md` ▸ Ratings:** how to rate and clear; the one-time rekordbox setup (choose `AmpX for rekordbox.xml`, turn on XML Auto Export); importing From AmpX; what Task 1 found about refreshing. `TECH_STACK.md`: ratings in files use `POPM` and `RATING`.
- [ ] **Step 5: Run the full suite** `./scripts/run-tests.sh`, split into parallel parts with `-only-testing`. Expected: 0 failures.
- [ ] **Step 6: Check with the user,** on a copy of the library store: rate a new FLAC, a new MP3 and a file in Downloads; import; close rekordbox; both leave From AmpX. Change a rating in rekordbox; it arrives in AmpX.
- [ ] **Step 7: Commit** `docs(ratings): explain rating and the rekordbox import`
