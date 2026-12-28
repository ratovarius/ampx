# Direct Sync with rekordbox Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** BPM, key, beat grids, cues and the other exported fields reach AmpX from rekordbox's database and analysis files, with no export.

**Architecture:** `RekordboxDatabase` also reads each track's details. A new actor, `RekordboxDirectCollection`, joins them with the grids in the `ANLZ0000.DAT` files into the `RekordboxCollection` the export parser gives. `RekordboxSync` puts that through the existing planner, in the scanner's queue, each time `RekordboxRatingSync` has read the ratings.

**Tech Stack:** Swift 6, AppKit, SwiftData, vendored SQLCipher 4.22.0, XCTest. Nothing new.

**Spec:** `docs/superpowers/specs/2026-12-28-rekordbox-direct-library-design.md`. File formats: `docs/superpowers/specs/2026-12-28-rekordbox-analysis-data.md`.

## Global Constraints

- This part only reads. Ratings remain the only thing AmpX writes to rekordbox, and this import never changes a star.
- One switch. The library's format doesn't change.
- While the sync works, exports are ignored. After it stops or fails, an export not newer than the last direct read is ignored too.
- An unknown layout of any table read here stops the whole sync, ratings included.
- All tables are read in one transaction. rekordbox's sign-in data is never read.
- The key is never printed, logged, committed or put in a test, a plan or a message. Tests use `test-key`.
- **Only Tasks 1 and 8 touch the user's rekordbox data,** on copies, and only after they say so. Tests must not read it: every default in `LibraryEngineConfiguration` is "no sync".
- `docs/CODE_STANDARDS.md`: no `!`, `try!`, `as!` outside tests; actors, not locks. Few comments.
- No `Co-Authored-By`. Do not push. `docs/superpowers/` is git-ignored: add its files by name with `git add -f`.

Test command, written below as `T(<Suite>)`:

```bash
xcodebuild test -project AmpX.xcodeproj -scheme AmpX -destination "platform=macOS,arch=$(uname -m)" -only-testing:AmpXTests/<Suite> 2>&1 | grep -E 'error: |failed \(|TEST (SUCCEEDED|FAILED)'
```

## Review Focus

1. **AmpX reads while rekordbox is analyzing:** the BPM is there and the file is missing or cut short. The library's grid stays, and the next read takes the new one. Task 4.
2. **The library drive is not connected:** its tracks keep their data. Task 5.
3. **A folder is removed or relocated, or AmpX quits, during the import:** nothing is written to the wrong track, and the rest is imported afterwards. Task 6.
4. **A star is clicked during the import:** it stays. Task 5.
5. **An old export beside the music** is read again after the sync is turned off: it must not bring old BPMs, cues or stars back. Task 6.

## Files

| File | Change |
|---|---|
| Create `Sources/Library/Rekordbox/RekordboxDirectCollection.swift` | Database rows + grid files → `RekordboxCollection` |
| `RekordboxDatabase.swift` | `readTracks()`, more known tables |
| `RekordboxAnalysisFile.swift` | `beatGrid(dat:)` |
| `RekordboxCollection.swift`, `RekordboxImportPlanner.swift`, `LibraryStore+Rekordbox.swift` | An import with unknown grids and no export file |
| `RekordboxSync.swift`, `RekordboxRatingSync.swift`, `LibraryEngine.swift` | When it runs |
| `LibraryRootsMenu`, `LibraryFooterView`, `LibraryRekordboxReportView`, `LibraryModuleContent`, `LibraryController` | Texts and the Automix setup steps |
| `USAGE.md`, `BUILDING.md`, Help's rekordbox texts | |

---

### Task 1: What rekordbox saves, and when

No code. It needs the user; the other tasks don't wait for it, except where a result contradicts Task 3's cue table.

- [ ] **Step 1:** Ask the user to analyze one new track in rekordbox, set a memory cue and save a loop as a hot cue and as a memory cue on it, and leave rekordbox open.
- [ ] **Step 2:** With their OK, copy `master.db`, `master.db-wal` and `master.db-shm` to the scratchpad and read that track's `BPM`, `KeyID`, `AnalysisDataPath` and `djmdCue` rows there. Never print `agentRegistry`.
- [ ] **Step 3:** Ask them to quit rekordbox, then repeat step 2 on a new copy.
- [ ] **Step 4:** Write both answers in the spec under *Not known yet*. If a loop or a memory cue differs from Task 3's table, correct the table first. Delete the copies. Commit.

### Task 2: The whole beat grid

**Files:** Modify `RekordboxAnalysisFile.swift`. Test `RekordboxAnalysisFileTests.swift`.

**Produces:** `static func beatGrid(dat: Data) -> [RekordboxBeat]?`. nil: no readable `PQTZ`. Empty: rekordbox found no beats.

`PQTZ`: 24-byte header, beat count (u32) at 20, then 8 bytes a beat: position in the bar (u16), BPM × 100 (u16), milliseconds (u32).

- [ ] **Step 1: Write the failing tests**, with a helper `dat(_ beats: [(beat: Int, bpm: Double, ms: Int)]) -> Data`:
  - `testSteadyGridIsOneSegment`: 64 beats at 128 BPM, times rounded to 1 ms → one `RekordboxBeat(start: first / 1000, bpm: 128, meter: "4/4", beat: 1)`
  - `testTempoChangeStartsASegment`: 8 beats at 120, then 8 at 125 → two, the second starting at the ninth beat
  - `testDriftStartsASegment`: equal BPM, one gap 3 ms longer → two; 2 ms longer → one
  - `testBrokenBarOrderStartsASegment`: 1, 2, 3, 4, 1, 2, 1, 2 → the second starts at the seventh beat with `beat == 1`
  - `testBeatsThatDontAdvanceAreSkipped`: times 0, 500, 500, 400, 1000 → every segment starts later than the one before
  - `testNoBeatsIsEmptyAndDamageIsNil`: count 0 → `[]`; a section cut short, or a count larger than the section holds → `nil`
- [ ] **Step 2:** `T(RekordboxAnalysisFileTests)`. Expected: `error: ` for the missing `beatGrid`.
- [ ] **Step 3: Implement.** For each beat later than the last one kept, start a segment when it is the first, its BPM differs from the segment's, its bar position isn't `previous % 4 + 1`, or its time is more than 2 ms from `segment.start + n × 60 / bpm`, where `n` counts the beats kept since the segment's start.
- [ ] **Step 4:** `T(RekordboxAnalysisFileTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5:** Commit `feat(rekordbox): read the whole beat grid from an analysis file`.

### Task 3: Track details from the database

**Files:** Modify `RekordboxDatabase.swift`, `RekordboxDatabaseTestSupport.swift`. Test `RekordboxDatabaseTests.swift`.

**Produces:**

```swift
struct RekordboxDatabaseDetails: Sendable, Equatable {
    let path: String            // as stored
    let size: Int64?
    let duration: Double?
    let bpm: Double?            // nil for 0
    let tonality: String?
    let rating, playCount: Int  // 0 when missing
    let label, remixer, composer, grouping, mix: String?  // nil when empty
    let title, artist: String   // "" when missing
    let trackNumber, discNumber: Int
    let analysisPath: String?   // "/PIONEER/USBANLZ/…/ANLZ0000.DAT"
    let cues: [RekordboxCue]
}
func readTracks() throws(RekordboxDatabaseError) -> [RekordboxDatabaseDetails]
```

| Field | Column |
|---|---|
| `bpm` | `BPM` / 100 |
| `tonality` | `djmdKey.ScaleName` by `KeyID` |
| `label` | `djmdLabel.Name` by `LabelID` |
| `artist`, `remixer`, `composer` | `djmdArtist.Name` by `ArtistID`, `RemixerID`, `ComposerID` |
| `grouping` | `djmdColor.Commnt` by `ColorID` |
| `mix`, `playCount` | `Subtitle`, `DJPlayCount` |

Cues, from `djmdCue` by `ContentID`, sorted by number and then start:

| `Kind` | `number` |
|---|---|
| 0 | −1 (memory cue) |
| 1, 2, 3 | 0, 1, 2 |
| 5 to 9 | 3 to 7 |
| Anything else | skip the cue |

`start` is `InMsec` / 1000 and `name` is `Comment` or `""`. With `OutMsec` above 0 it is a loop: `type` 4 and `end` is `OutMsec` / 1000. Otherwise `type` is 0 and `end` nil.

- [ ] **Step 1:** In the test support, create `djmdCue`, `djmdKey`, `djmdLabel`, `djmdArtist` and `djmdColor` with these columns, in this order. All five end with `UUID VARCHAR(255), rb_data_status INTEGER, rb_local_data_status INTEGER, rb_local_deleted TINYINT(1), rb_local_synced TINYINT(1), usn BIGINT, rb_local_usn BIGINT, created_at DATETIME, updated_at DATETIME`:
  - `djmdCue`: `ID VARCHAR(255), ContentID VARCHAR(255), InMsec INTEGER, InFrame INTEGER, InMpegFrame INTEGER, InMpegAbs INTEGER, OutMsec INTEGER, OutFrame INTEGER, OutMpegFrame INTEGER, OutMpegAbs INTEGER, Kind INTEGER, Color INTEGER, ColorTableIndex INTEGER, ActiveLoop INTEGER, Comment VARCHAR(255), BeatLoopSize INTEGER, CueMicrosec INTEGER, InPointSeekInfo VARCHAR(255), OutPointSeekInfo VARCHAR(255), ContentUUID VARCHAR(255)`
  - `djmdKey`: `ID VARCHAR(255), ScaleName VARCHAR(255), Seq INTEGER`
  - `djmdLabel`: `ID VARCHAR(255), Name VARCHAR(255)`
  - `djmdArtist`: `ID VARCHAR(255), Name VARCHAR(255), SearchStr VARCHAR(255)`
  - `djmdColor`: `ID VARCHAR(255), ColorCode INTEGER, SortKey INTEGER, Commnt VARCHAR(255)`
- [ ] **Step 2: Write the failing tests:** `testReadsEveryDetail` (one track with every field), `testMissingDetailsAreNil` (an unanalyzed track: BPM 0, no joins), `testReadsEveryCueSlot` (each row of the table above, kinds 4 and 10 skipped, a deleted cue skipped), `testReadsALoop` (`OutMsec` 9000 → `type` 4, `end` 9), `testSkipsDeletedTracks`. In `testUnknownStructuresAreRefused` add `alter table djmdCue add column New INTEGER` and `drop table djmdColor`.
- [ ] **Step 3:** `T(RekordboxDatabaseTests)`. Expected: `error: ` for the missing `readTracks`.
- [ ] **Step 4: Implement.** `recognise` hashes the tables `djmdContent, agentRegistry, djmdCue, djmdKey, djmdLabel, djmdArtist, djmdColor`, in that order; `knownColumns` becomes `059d97e505511a1943d5842cecb0b924dc1324830aeb2694ed2c6de33bd8ec11`. `readTracks` runs both queries between `begin` and `commit` on a read-only connection.
- [ ] **Step 5:** `T(RekordboxDatabaseTests)` and `T(RekordboxRatingSyncTests)`. Expected: `TEST SUCCEEDED` twice.
- [ ] **Step 6:** Commit `feat(rekordbox): read each track's details and cues from the database`.

### Task 4: The direct collection

**Files:** Create `RekordboxDirectCollection.swift`, `Tests/AmpXTests/RekordboxDirectCollectionTests.swift`. Modify `RekordboxCollection.swift`, `project.pbxproj`.

**Consumes:** `readTracks()`, `beatGrid(dat:)`, `RekordboxCollectionParser.standardized(_:)`.

**Produces:**

```swift
actor RekordboxDirectCollection {
    init(folder: @escaping @Sendable () -> URL?, database: @escaping @Sendable (URL) -> RekordboxDatabase)
    func read() throws -> RekordboxCollection
    static func location(_ path: String) -> String
}
// RekordboxTrack: the grid is unknown, not empty.
var keepsBeatGrid = false
```

- `read()` opens the folder's security scope for its own duration. No folder throws `RekordboxDatabaseError.cannotOpen`.
- The grid file is `folder/share` + `analysisPath`. Grids are kept in the actor by path, with the file's `RekordboxFileStamp`, and read again only when the stamp differs.
- `keepsBeatGrid` is true when there is no `analysisPath`, or the file is missing or gives nil. A nil result isn't remembered.
- A path that doesn't start with `/` (streaming) counts in `droppedWithoutLocation`.
- `location`: `file://localhost`, then the NFC path with everything but ASCII letters, digits and `/:-()._!,+#@$=` percent-encoded in **lowercase** hex, as rekordbox writes it. `RekordboxExportWriter.location` stays as it is.

- [ ] **Step 1: Write the failing tests:**
  - `testLocationIsWrittenAsRekordboxDoes`: `/Music/Ñandú & Co [1] 100%.mp3` → `file://localhost/Music/%c3%91and%c3%ba%20%26%20Co%20%5b1%5d%20100%25.mp3`; `/a/b's (x) #1, c+d.mp3` → `file://localhost/a/b%27s%20(x)%20#1,%20c+d.mp3`
  - `testEqualsTheExportOfTheSameTracks`: build a database and `.DAT` files, and an export of the same tracks with `RekordboxXML`; both collections have equal `tracks`
  - `testMissingOrDamagedGridIsUnknown`: `keepsBeatGrid`, and BPM and key still read; writing the good file and reading again gives the grid
  - `testNoBeatsIsAnEmptyGrid`: `beatGrid == []`, `keepsBeatGrid == false`
  - `testUnchangedGridFilesAreReadOnce`: read, replace the file's bytes keeping size and date, read → the old grid; change the date → the new one
  - `testStreamingTracksAreLeftOut`
- [ ] **Step 2:** `T(RekordboxDirectCollectionTests)`. Expected: `error: ` for the missing type.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `T(RekordboxDirectCollectionTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5:** Commit `feat(rekordbox): build the collection from the database and analysis files`.

### Task 5: An import without an export

**Files:** Modify `RekordboxImportPlanner.swift`, `LibraryStore+Rekordbox.swift`. Tests `RekordboxImportPlannerTests.swift`, `LibraryStoreRekordboxTests.swift`.

**Produces:**

```swift
// Planner: nil means every folder.
static func plan(_:fileName:sourceRootID: UUID?, library:readsRatings:) -> RekordboxImportPlan
// Store: checks every token, writes the rows, and leaves the folders' export records alone.
func applyRekordbox(_ plan: RekordboxImportPlan, tokens: [RekordboxSyncToken]) throws
```

Both `applyRekordbox` functions share the row writing.

- [ ] **Step 1: Write the failing planner tests:** `testUnknownGridKeepsTheLibrarys` (`keepsBeatGrid` → `values.beatGrid == row.beatGrid`, other fields updated), `testNoSourceRootReportsEveryFolder` (`noLongerInRekordbox` holds rows of two roots), `testTwoEntriesForOneFileAreAmbiguous` (no write).
- [ ] **Step 2: Write the failing store tests:** `testDirectImportLeavesExportRecordsAlone` (`rekordboxSources()` equal before and after), `testDirectImportNeverChangesAStar` (rate the row between plan and apply; `rating`, `ratingSource` and `rekordboxRating` stay), `testDirectImportWritesUnavailableFolders`, `testDirectImportNeedsEveryToken` (one revoked → `revokedToken`, nothing written).
- [ ] **Step 3:** `T(RekordboxImportPlannerTests)` and `T(LibraryStoreRekordboxTests)`. Expected: compile errors for the new parameters.
- [ ] **Step 4:** Implement.
- [ ] **Step 5:** Run both again. Expected: `TEST SUCCEEDED` twice.
- [ ] **Step 6:** Commit `feat(library): apply a rekordbox import that has no export file`.

### Task 6: When it runs

**Files:** Modify `RekordboxSync.swift`, `RekordboxRatingSync.swift`, `LibraryEngine.swift`. Tests `RekordboxSyncTests.swift`, `RekordboxRatingSyncTests.swift`, `LibraryEngineIntegrationTests.swift`.

**Produces:**

```swift
// RekordboxSync
init(store:scanner:fileSystem:
     readsExport: @escaping @Sendable (RekordboxFileStamp) async -> Bool = { _ in true },
     directCollection: @escaping @Sendable () async throws -> RekordboxCollection? = { nil })
func requestDirect()
func endDirect()                              // clears the report
// RekordboxSyncState
var direct: RekordboxSyncReport?              // fileName "rekordbox"
// RekordboxRatingSync
func setOnRead(_ handler: @escaping @Sendable () async -> Void)   // after each run that read the ratings
```

- `readsExport` replaces `readsRatings`. An export it refuses is skipped whole; its record keeps saying it is present. The engine's rule is the one it has now: `!state.isActive && stamp.modifiedAt > state.lastRead ?? .distantPast`.
- `directCollection` in the engine: nil unless `ratingSync.state().isActive`, else `RekordboxDirectCollection.read()` with the rating sync's folder and database.
- `requestDirect` and `requestCheck` share the job. The direct import comes first and takes a token for every folder.
- It plans with `sourceRootID: nil, readsRatings: false`. Only a plan with writes shows `REKORDBOX SYNCING` and calls `onImported`. Every finished import publishes `direct`.
- A revoked token asks for the import again, unless the sync has stopped. Other errors are logged; the next read tries again.
- Engine: `ratingSync.setOnRead { await rekordbox.requestDirect() }`; when the sync stops being active, `endDirect()` and then the forced export checks it already does.

- [ ] **Step 1: Write the failing tests.**
  - `RekordboxSyncTests`: `testDirectImportWritesTheRows`, `testDirectImportWithoutChangesIsQuiet` (second run: no `.syncing` state, `onImported` not called), `testRefusedExportChangesNothing`, `testNewerExportIsReadAfterTheDirectSyncEnds`, `testFolderRemovedDuringADirectImport` (the other folder's rows are imported in the end), `testStopDuringADirectImport` (nothing written, `stop()` returns), `testFailedDirectReadKeepsTheLibrary`.
  - `RekordboxRatingSyncTests`: `testOnReadFollowsEachRead`, `testOnReadIsNotCalledWithAProblem`.
  - `LibraryEngineIntegrationTests`: `testNewFileGetsItsDataWithoutAnExport` (scan adds a file rekordbox has → BPM, grid and cues arrive), `testImportedTrackLeavesFromAmpX` (a rated new track is pending; add it to the test database → no longer pending), `testUnknownDatabaseGoesBackToANewerExport`.
- [ ] **Step 2:** Run the three suites. Expected: compile errors for the new functions.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run the three suites, `T(RekordboxExporterTests)` and `T(RekordboxPhraseSyncTests)`. Expected: `TEST SUCCEEDED` each time.
- [ ] **Step 5:** Commit `feat(rekordbox): import from rekordbox's database when its ratings are read`.

### Task 7: What the user sees

**Files:** Modify the five UI files in *Files*, `AmpXHostCoordinator.swift` for the rename, `USAGE.md`, `BUILDING.md`, Help's rekordbox texts. Tests: `LibraryRatingSyncUITests`, `LibraryRootsMenuTests`, `LibraryChromeTests`, `LibraryControllerTests` and the suites of any Help text changed.

| Where | Text or rule |
|---|---|
| Menu item | `Sync with rekordbox…` |
| Menu | The file tag items and the analysis folder item also show while the sync is on |
| Footer | `NOT SYNCED` replaces `RATINGS NOT SYNCED` |
| Report | Shows `direct` when it is there, else the export's. Its first line is `rekordbox` |
| Report, with a problem | The cause as now, then ` AmpX reads your export instead.` with an export, or ` Export your collection to update AmpX.` without one |
| Automix setup steps | Hidden while the sync is active. `hasRekordboxExport` becomes `hasRekordboxData`: an export is shown, or the sync is active |

The question the menu item asks before it turns on names BPM, key, grids and cues as well as ratings, and still says that only ratings are written.

- [ ] **Step 1:** Change the expected texts in the tests and add `testSetupStepsAreHiddenWhileTheSyncIsActive`, `testReportPrefersTheDirectImport` and `testFileTagItemsShowWithoutAnExport`. Run them. Expected: they fail on the old texts.
- [ ] **Step 2:** Implement. Run them again. Expected: `TEST SUCCEEDED`.
- [ ] **Step 3:** Update the documents: how to turn it on, what is read and when, that XML Auto Export is only needed without it, and the two known limits in the spec.
- [ ] **Step 4:** Commit `feat(library): one switch to sync with rekordbox`.

### Task 8: The user's library

**Files:** Create `Tests/AmpXTests/RekordboxDirectGateTests.swift`, skipped unless `TEST_RUNNER_AMPX_LIBRARY_GATE=1`, like `RekordboxCollectionGateTests`. It takes the copy's folder and the export from the environment, and the key from the app's Info.plist.

- [ ] **Step 1:** Ask the user for a fresh export and for rekordbox to be closed. With their OK, copy `master.db` and the `.DAT` files to the scratchpad.
- [ ] **Step 2:** Run the gate test. Expected: the same tracks; every field but the grid equal, titles compared with tabs as spaces; every grid within 2 ms of the `.DAT` beats, apart from beats that don't advance. It attaches how long a first and a second read take, and how many tracks change between steady and variable tempo.
- [ ] **Step 3:** If a second read with nothing changed takes over 1 s, skip the import when neither the database's tracks nor the library's files changed. Test that first.
- [ ] **Step 4:** Full suite: `./scripts/run-tests.sh`. Expected: no failures.
- [ ] **Step 5:** With the user, in the app: turn the sync on; analyze a new track and look for it in AmpX with rekordbox open and after it quits; check Task 1's loop and memory cue; import one track from From AmpX; check that no star changed.
- [ ] **Step 6:** Record the results in the spec, delete the copies, and commit.
