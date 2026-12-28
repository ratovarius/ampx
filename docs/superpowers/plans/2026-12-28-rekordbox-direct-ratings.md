# Direct Ratings in rekordbox Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stars given in AmpX reach rekordbox's collection with no import, and stars given in rekordbox reach AmpX with no export.

**Architecture:** One type, `RekordboxDatabase`, knows the SQL. A pure planner compares its tracks with the library using the three-way rule the XML import already has. An actor, `RekordboxRatingSync`, decides when to read and write, and tells the XML exporter and importer to leave ratings alone while it works.

**Tech Stack:** Swift 6, AppKit, SwiftData, SQLCipher.swift 4.22.0, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-28-rekordbox-direct-ratings-design.md`

**Base:** `feature/track-ratings` (#26). Once #26 is merged, bring this branch up to `develop`; its PR goes into `develop`.

## Global Constraints

- Off by default. Only `djmdContent.Rating` and its bookkeeping (`TrackInfoUpdated`, `rb_data_status`, `rb_local_usn`, `updated_at`, and the `localUpdateCount` counter) are ever written. No row is added or deleted.
- Write only with exclusive use of the database, to version `6000` with the exact known columns, after the day's backup. Last five backups kept.
- Any problem (unknown database, no access, a write that was undone) turns direct ratings off and gives the ratings back to the XML. The spec names only the first; this treats all three alike.
- The database key is never printed, logged, committed or put in a test, a plan or a message. Tests use the key `test-key`.
- **Nothing but Task 9 opens the user's real database,** and only after they say so. Tests must not read it: every default in `LibraryEngineConfiguration` is "no sync".
- `docs/CODE_STANDARDS.md`: no `!`, `try!`, `as!` outside tests; actors, not locks; no new `@unchecked Sendable` without a reason. Few comments.
- No `Co-Authored-By`. Do not push. `docs/superpowers/` is git-ignored: add its files by name with `git add -f`.

Test command, written below as `T(<Suite>)`:

```bash
xcodebuild test -project AmpX.xcodeproj -scheme AmpX -destination "platform=macOS,arch=$(uname -m)" -only-testing:AmpXTests/<Suite> 2>&1 | grep -E 'error: |failed \(|TEST (SUCCEEDED|FAILED)'
```

## Review Focus

1. **rekordbox, or its helper, still has the database open,** or opens it at that moment: AmpX must back off, keep the ratings waiting and try again. Tasks 3 and 6.
2. **rekordbox crashed and left ratings in its `-wal` file:** they must survive AmpX's write and be in the backup. Task 3.
3. **An export older than the last database read** is read again after the sync is turned off: it must not bring old stars back. Task 7.
4. **A star clicked while a run is going on** stays, and is written by the next run. Tasks 5 and 6.
5. **Accents, `#`, letter case and moved files** must find the same rekordbox track, and never two. Task 4.

## Files

| File | Responsibility |
|---|---|
| Create `Config/AmpX.xcconfig` | Optionally includes `Config/Local.xcconfig` (ignored by git), which holds the key |
| Create `Sources/Library/Rekordbox/SQLCipherConnection.swift` | The only file that imports SQLCipher |
| Create `Sources/Library/Rekordbox/RekordboxDatabase.swift` | Recognise, read, back up, write |
| Create `Sources/Library/Rekordbox/RekordboxRatingPlanner.swift` | The three-way rule and matching; pure |
| Create `Sources/Library/Rekordbox/RekordboxRatingSync.swift` | When to run; settings; published state |
| Create `Resources/Credits.rtf` | Licenses, shown by the standard About panel |
| Modify | `LibraryStore+Ratings`, `RekordboxImportPlanner`, `RekordboxPathMatcher`, `RekordboxSync`, `RekordboxExporter`, `LibraryEngine`, `AmpXAppDelegate`, `LibraryRootsMenu`, `LibraryFooterView`, `LibraryRekordboxReportView`, `LibraryModuleContent`, `Info.plist`, `project.pbxproj`, `.gitignore`, `USAGE.md`, `BUILDING.md`, `docs/TECH_STACK.md` |

---

### Task 1: SQLCipher works in the sandboxed app

**If this fails, stop and tell the user: the rest depends on it.**

**Files:** Create `Config/AmpX.xcconfig`, `SQLCipherConnection.swift`, `Resources/Credits.rtf`, `Tests/AmpXTests/SQLCipherConnectionTests.swift`. Modify `project.pbxproj`, `Info.plist`, `.gitignore`, `docs/TECH_STACK.md`.

**Interfaces — Produces:**

```swift
/// Not Sendable: opened, used and closed inside one call.
final class SQLCipherConnection {
    enum Mode { case readOnly, readWrite, create }
    init(file: URL, key: String, mode: Mode) throws(RekordboxDatabaseError)
    @discardableResult func execute(_ sql: String, _ values: [String] = []) throws(RekordboxDatabaseError) -> Int  // rows changed
    func query(_ sql: String) throws(RekordboxDatabaseError) -> [[String?]]
    /// `sqlite3_backup_*`, to a new file with the same key.
    func backup(to file: URL) throws(RekordboxDatabaseError)
}
enum RekordboxDatabaseError: Error, Equatable { case inUse, unknownStructure, cannotOpen(String), undone(String) }
```

- [ ] **Step 1: Add the package** `https://github.com/sqlcipher/SQLCipher.swift`, exact version 4.22.0, to the AmpX target only. `*.xcworkspace` is ignored, so add `AmpX.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` with `git add -f`: it pins the commit.
- [ ] **Step 2: Add the key's place.** `Config/AmpX.xcconfig` holds `#include? "Local.xcconfig"` and is the base configuration of the AmpX target's Debug and Release. `Info.plist` gets `AmpXRekordboxDatabaseKey` = `$(REKORDBOX_DATABASE_KEY)`. `.gitignore` gets `Config/Local.xcconfig`. Write the local file from the scratchpad's Python package without showing the value, then check that `git status --short` doesn't list it.
- [ ] **Step 3: Write the failing tests** in `SQLCipherConnectionTests`:

```swift
func testWritesAndReadsAnEncryptedFile() throws   // create, insert "ñ", reopen → [["ñ"]]; the file doesn't start with "SQLite format 3"
func testWrongKeyCannotOpen() throws              // .cannotOpen
func testMissingFileIsNotCreated() throws         // .readWrite → .cannotOpen, and no file appears
func testReadsWALFileOpenOrClosedElsewhere() throws // journal_mode=wal; .readOnly works with and without a second connection
func testSwiftDataStillWorksBesideIt() throws     // open a connection, then save and fetch in a LibraryContainerFactory store on disk
```

- [ ] **Step 4:** `T(SQLCipherConnectionTests)`. Expected: compile error, `cannot find 'SQLCipherConnection'`.
- [ ] **Step 5: Implement.** Give the key with `PRAGMA key`, quoted, so no codec build flag is needed; then read `sqlite_master` once, so a wrong key fails in `init`. `SQLITE_BUSY` and `SQLITE_LOCKED` → `.inUse`; other open errors → `.cannotOpen`. Error texts never contain SQL or the key. `busy_timeout` 1000.
- [ ] **Step 6:** `T(SQLCipherConnectionTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 7: Check the Release build,** which has the hardened runtime and ad-hoc signing: `./build.sh --release`, then open the built app. Expected: it starts, and `codesign --verify --deep` passes. If macOS refuses to load SQLCipher, stop and ask: the way around it (`disable-library-validation`) weakens a protection.
- [ ] **Step 8: Check the sandbox by hand.** Copy the scratchpad's test copy to `~/Desktop/AmpX sandbox check/`. A temporary DEBUG-only launch argument opens a folder panel, then reads the ratings, writes one and makes a backup there. Expected: all three work on a launch after the panel, through the saved bookmark. Remove the temporary code before committing.
- [ ] **Step 9:** `Credits.rtf` holds the SQLCipher and TagLib license texts. `docs/TECH_STACK.md`: replace "never through its database" with a line for direct ratings, and add SQLCipher (first package dependency, pinned, why).
- [ ] **Step 10: Commit** `feat(rekordbox): add SQLCipher and a place for the database key`

### Task 2: Recognise and read the database

**Files:** Create `RekordboxDatabase.swift`, `Tests/AmpXTests/RekordboxDatabaseTestSupport.swift`, `RekordboxDatabaseTests.swift`.

**Interfaces — Produces:**

```swift
struct RekordboxDatabaseTrack: Sendable, Equatable { let id, path: String; let rating: Int }
struct RekordboxDatabase: Sendable {
    static let fileName = "master.db"
    let file: URL, key: String, backupFolder: URL
    var now: @Sendable () -> Date = { Date() }
    func readRatings() throws(RekordboxDatabaseError) -> [RekordboxDatabaseTrack]
}
```

Test support: `RekordboxDatabaseTestSupport.make(in: URL, tracks: [(id: String, path: String, rating: Int?)]) throws -> RekordboxDatabase`, a WAL file with key `test-key`, the real column lists of `djmdContent` (78) and `agentRegistry` (13), `djmdProperty.DBVersion` `6000` and `localUpdateCount` 100. Take the lists from a scratch copy with `pragma table_info`.

- [ ] **Step 1: Write the failing tests:**

```swift
func testReadsPathAndRating() throws             // NULL rating → 0; path comes back NFC
func testSkipsDeletedRows() throws               // rb_local_deleted = 1
func testUnknownVersionIsRefused() throws        // DBVersion 6001 → .unknownStructure
func testExtraOrMissingColumnIsRefused() throws  // alter table add column → .unknownStructure; the same for agentRegistry
func testTriggerIsRefused() throws               // create trigger → .unknownStructure
func testMissingCounterIsRefused() throws        // no localUpdateCount row → .unknownStructure
func testReadsWhileOpenElsewhere() throws
```

- [ ] **Step 2:** `T(RekordboxDatabaseTests)`. Expected: compile error, `cannot find 'RekordboxDatabase'`.
- [ ] **Step 3: Implement** with a `.readOnly` connection. The structure is one constant: the SHA-256 of `table.name type` lines, joined with `\n`, for `djmdContent` then `agentRegistry` in `table_info` order. It is `2ad6933fb690328ce72be87dfcb109c8663efb7544c2772181058169879eb8e3`, the same in all of the user's backups from 2026-12-23 to 2026-12-28.
- [ ] **Step 4:** `T(RekordboxDatabaseTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5: Commit** `feat(rekordbox): read ratings from rekordbox's database`

### Task 3: Write ratings safely

**Files:** Modify `RekordboxDatabase.swift`, `RekordboxDatabaseTests.swift`.

**Interfaces — Produces:**

```swift
struct RekordboxDatabaseRating: Sendable, Equatable { let trackID: String; let rowID: UUID; let stars: Int }
/// `decide` gets the ratings as they are inside the transaction. Returns what was written.
func write(_ decide: ([RekordboxDatabaseTrack]) -> [RekordboxDatabaseRating]) throws(RekordboxDatabaseError) -> [RekordboxDatabaseRating]
```

- [ ] **Step 1: Write the failing tests:**

```swift
func testWritesOnlyTheRatingAndItsBookkeeping() throws
// 5→2: Rating 2 (typeof integer), TrackInfoUpdated +1 (typeof text, NULL → '1'), rb_local_usn 101, counter 101,
// updated_at like "2026-12-28 12:52:19.123 +00:00"; every other column of every row is the same
func testEachTrackTakesTheNextCounterValue() throws       // 3 tracks → 101, 102, 103
func testClearedRatingWritesZero() throws
func testCloudTrackIsMarkedForUpload() throws             // usn 7 → rb_data_status 257; usn NULL → 0
func testRefusesWhileOpenElsewhere() throws               // idle second connection → .inUse; nothing changed, no backup
func testNothingToWriteMakesNoBackup() throws             // decide returns [] → no file, counter still 100
func testFirstWriteOfTheDayBacksUp() throws               // backup opens with the key and has the old stars; second write adds none
func testKeepsTheLastFiveBackups() throws                 // 7 days → the newest 5; other files in the folder stay
func testBackupHasRatingsLeftInTheWAL() throws            // un-checkpointed change by a copied db + -wal → in the backup and kept after the write
func testFailedBackupWritesNothing() throws               // backupFolder is a file → .undone, database unchanged
func testUnknownTrackUndoesEverything() throws            // [good, missing id] → .undone, the good one unchanged
func testUnknownStructureIsNeverWritten() throws          // DBVersion 6001 → .unknownStructure, unchanged
```

- [ ] **Step 2:** `T(RekordboxDatabaseTests)`. Expected: compile error, no member `write`.
- [ ] **Step 3: Implement** on one `.readWrite` connection, in this order:
  1. `PRAGMA locking_mode = EXCLUSIVE`, then `BEGIN EXCLUSIVE`; busy → `.inUse`. Check the structure, read, call `decide`. Nothing to write → `ROLLBACK`, return `[]`.
  2. `ROLLBACK` (this mode keeps the lock), then back up to `master-YYYY-MM-DD.db` if today's is missing: write `….partial`, then rename. **Use `backup(to:)`, never a file copy:** closing another handle on the file drops SQLite's lock.
  3. `BEGIN IMMEDIATE`, then for each rating the two statements that were tried on the real database:

```sql
update agentRegistry set int_1 = int_1 + 1, updated_at = strftime('%Y-%m-%d %H:%M:%f +00:00','now') where registry_id = 'localUpdateCount';
update djmdContent set Rating = ?, TrackInfoUpdated = cast(coalesce(TrackInfoUpdated,'0') + 1 as text),
  rb_data_status = case when coalesce(usn,0) != 0 then 257 else 0 end,
  rb_local_usn = (select int_1 from agentRegistry where registry_id = 'localUpdateCount'),
  updated_at = strftime('%Y-%m-%d %H:%M:%f +00:00','now') where ID = ?;
```

  4. Before `COMMIT`: every statement changed exactly one row, reading again gives the old ratings plus these changes, and `PRAGMA integrity_check` says `ok`. Otherwise `ROLLBACK` and throw `.undone`.

- [ ] **Step 4:** `T(RekordboxDatabaseTests)`. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5: Commit** `feat(rekordbox): write ratings to rekordbox's database`

### Task 4: Decide what each side gets

**Files:** Create `RekordboxRatingPlanner.swift`, `Tests/AmpXTests/RekordboxRatingPlannerTests.swift`. Modify `RekordboxImportPlanner.swift`, `RekordboxPathMatcher.swift`.

**Interfaces — Produces:**

```swift
struct RekordboxRatingRow: Sendable, Equatable {
    let id, rootID: UUID; let relativePath: String; let rating: Int; let source: RatingSource?
    /// What rekordbox last had; and where, in its last export.
    let lastSeen: Int?; let location: String?
}
struct RekordboxRatingLibrary: Sendable { let roots: [RekordboxRootPath]; let rows: [RekordboxRatingRow] }
struct RekordboxRatingWrite: Sendable, Equatable {
    let rowID: UUID; var rekordboxRating: Int?
    /// nil keeps the row's own stars.
    var rating: Int?
    let seenRating: Int; let seenSource: RatingSource?
}
struct RekordboxRatingPlan: Sendable, Equatable {
    var libraryWrites: [RekordboxRatingWrite] = [], databaseWrites: [RekordboxDatabaseRating] = []
    var waiting: [String] = [], duplicates: [String] = [], conflicts: [String] = []   // sorted paths
}
enum RekordboxRatingPlanner {
    enum Outcome: Equatable { case same, takeRekordbox, keepLibrary(conflict: Bool) }
    static func outcome(library: Int, source: RatingSource?, lastSeen: Int?, rekordbox: Int) -> Outcome
    static func plan(_ tracks: [RekordboxDatabaseTrack], library: RekordboxRatingLibrary) -> RekordboxRatingPlan
}
```

`RekordboxPathMatcher` gets `init(roots: [RekordboxRootPath], rows: [(id: UUID, rootID: UUID, relativePath: String)])`; the old `init` calls it. `RekordboxImportPlanner.target` uses `outcome` in place of `agreedRating`, which goes away.

- [ ] **Step 1: Write the failing tests.** `outcome` as a table: `(library, source, lastSeen, rekordbox) → outcome`

```swift
(3, .user, 3, 3) → .same                          (3, .user, 3, 5) → .takeRekordbox
(4, .user, 3, 3) → .keepLibrary(conflict: false)  (4, .user, 3, 5) → .keepLibrary(conflict: true)
(5, .user, 3, 5) → .same                          (0, .user, 3, 3) → .keepLibrary(conflict: false)
(4, .user, nil, 0) → .keepLibrary(conflict: false) (4, .user, nil, 2) → .keepLibrary(conflict: true)
(4, .fileTag, nil, 2) → .takeRekordbox            (0, nil, nil, 2) → .takeRekordbox
```

```swift
func testTagStarsAreNeverWritten()        // .fileTag 4, rekordbox 0 → no databaseWrites, not waiting
func testMatchesByPathThenLastLocation()  // moved file found through "file://localhost/…/%C3%91and%C3%BA%20%231.mp3"; path wins over location
func testMatchesAccentsAndCase()          // NFD against NFC; "Track.MP3" against "track.mp3" on a case-insensitive root only
func testTwoEntriesForOneRowAreSkipped()  // both paths in duplicates, no writes, lastSeen untouched
func testRemovedFromRekordboxForgetsLastSeen() // write with rekordboxRating nil, stars kept
func testNothingChangedPlansNothing()     // equal sides and lastSeen → an empty plan
```

- [ ] **Step 2:** `T(RekordboxRatingPlannerTests)`. Expected: compile error, `cannot find 'RekordboxRatingPlanner'`.
- [ ] **Step 3: Implement.** `waiting` lists the rows in `databaseWrites`.
- [ ] **Step 4:** `T(RekordboxRatingPlannerTests)`, `T(RekordboxImportPlannerTests)`. Expected: `TEST SUCCEEDED` twice, with no change to the import's tests.
- [ ] **Step 5: Commit** `feat(rekordbox): plan rating changes for both sides`

### Task 5: The library side

**Files:** Modify `LibraryStore+Ratings.swift`, `Tests/AmpXTests/LibraryStoreRekordboxTests.swift`, `RekordboxExporterTests.swift`.

**Interfaces — Produces:**

```swift
func rekordboxRatingLibrary(caseSensitivity: [UUID: Bool]) throws -> RekordboxRatingLibrary
func applyRekordboxRatings(_ writes: [RekordboxRatingWrite]) throws
func rekordboxPending(rootID: UUID, includesChanged: Bool = true) throws -> [RekordboxExportTrack]?
```

- [ ] **Step 1: Write the failing tests:**

```swift
func testAppliesStarsFromRekordbox() async throws        // rating 5, source .rekordbox, rekordboxRating 5, one .rowsChanged
func testStarClickedSinceThePlanStays() async throws     // seenRating differs → rating and source kept, rekordboxRating still set
func testNoWritesPublishNothing() async throws
func testPendingLeavesChangedTracksOut() async throws    // includesChanged false → only new3.mp3
func testTrackFoundInTheDatabaseIsNotNew() async throws  // no entry, rekordboxRating 0, 5 stars → not listed as new
```

- [ ] **Step 2:** `T(LibraryStoreRekordboxTests)`, `T(RekordboxExporterTests)`. Expected: compile errors for the three functions.
- [ ] **Step 3: Implement.** A track is new when it has neither an entry nor a `rekordboxRating`.
- [ ] **Step 4:** the same two suites. Expected: `TEST SUCCEEDED` twice.
- [ ] **Step 5: Commit** `feat(library): store ratings read from rekordbox's database`

### Task 6: When to read and write

**Files:** Create `RekordboxRatingSync.swift`, `Tests/AmpXTests/RekordboxRatingSyncTests.swift`. Modify `RekordboxSync.swift` (its case-sensitivity lookup becomes `LibraryFileSystem.caseSensitivity(of:)`, used by both).

**Interfaces — Consumes:** Tasks 2-5. **Produces:**

```swift
struct RekordboxRatingSyncState: Sendable, Equatable {
    enum Problem: Sendable, Equatable { case noAccess, unknownDatabase, undone }
    var isOn = false, problem: Problem?, lastRead: Date?
    var waiting: [String] = [], duplicates: [String] = [], conflicts: [String] = []
    /// While true, ratings don't go through the XML.
    var isActive: Bool { self.isOn && self.problem == nil }
}
/// Keys `AmpX.syncsRekordboxRatings` and `AmpX.rekordboxRatingsReadAt`; same shape as `TagWriteSettings`.
final class RekordboxRatingSyncSettings
struct RekordboxRatingSyncConfiguration: Sendable {
    let settings: RekordboxRatingSyncSettings
    let folder: @Sendable () -> URL?                    // security-scoped; opened per run
    let database: @Sendable (URL) -> RekordboxDatabase
    let isRekordboxRunning: @Sendable () -> Bool
    let triggers: @Sendable () -> AsyncStream<Void>
    var delay: Duration = .seconds(2), retryDelay: Duration = .seconds(5)
    static func live(access: RekordboxAnalysisAccess) -> Self?   // nil without a key in Info.plist
}
actor RekordboxRatingSync {
    init(store: LibraryStore, fileSystem: any LibraryFileSystem, configuration: RekordboxRatingSyncConfiguration)
    func start() async                                  // returns after the first run
    func stop() async                                   // one last run if a change was still waiting for its delay
    func waitUntilIdle() async
    /// Turning on runs once; a problem turns it off again, and the returned state says which.
    func setOn(_ on: Bool) async -> RekordboxRatingSyncState
    func state() -> RekordboxRatingSyncState
    func states() -> AsyncStream<RekordboxRatingSyncState>
    func setOnActiveChanged(_ handler: @escaping @Sendable (Bool) async -> Void)
    func setOnLibraryChanged(_ handler: @escaping @Sendable () async -> Void)
}
```

- [ ] **Step 1: Write the failing tests,** on a real test database, a `ScanHarness` library, a 50 ms delay and a trigger stream the test controls:

```swift
func testOffNeverOpensTheDatabase() async throws          // a counting `database` closure stays at 0
func testStarReachesRekordboxAfterTheDelay() async throws // setRating 4 → Rating 4, waiting [], lastSeen 4
func testWaitsWhileRekordboxRuns() async throws           // running → waiting ["…/a.mp3"], Rating unchanged; quit + trigger → written
func testReadsRekordboxStarsWhileItRuns() async throws    // Rating 2 there → 2 in the library
func testRetriesWhileTheHelperHoldsTheFile() async throws // not running but open elsewhere → waiting; closed → written with no new trigger
func testBothChangedKeepsAmpXAndSaysSo() async throws     // conflicts ["…/a.mp3"], AmpX's stars written
func testStarClickedDuringARunIsWrittenNext() async throws
func testUnknownDatabaseBecomesInactive() async throws    // problem .unknownDatabase, onActiveChanged(false) once, nothing written
func testUndoneStopsUntilTurnedOnAgain() async throws     // no further database opens
func testStarsGivenBeforeLaunchAreWrittenAtLaunch() async throws
func testStopWritesAStarStillInItsDelay() async throws
func testItSettles() async throws                         // after one change, the count of database opens stops growing
```

- [ ] **Step 2:** `T(RekordboxRatingSyncTests)`. Expected: compile error, `cannot find 'RekordboxRatingSync'`.
- [ ] **Step 3: Implement.** One run: read → plan → apply to the library; if something waits and rekordbox isn't running, take the library again and call `write` with the planner as `decide`, then apply that plan with the written stars as `rekordboxRating`. Runs never overlap; changes restart the delay, as in `RekordboxExporter.schedule`. `.inUse` is not a problem: retry every `retryDelay`, 12 times at most, while rekordbox isn't running. `.cannotOpen` → `.noAccess`. Live values: bundle ids `com.pioneerdj.rekordboxdj` and `com.electron.rekordboxagent`; triggers are `NSApplication.didBecomeActiveNotification` and `NSWorkspace.didTerminateApplicationNotification` for rekordbox; backups in `Application Support/AmpX/rekordbox backups`.
- [ ] **Step 4:** `T(RekordboxRatingSyncTests)`, `T(RekordboxSyncTests)`. Expected: `TEST SUCCEEDED` twice.
- [ ] **Step 5: Commit** `feat(rekordbox): keep ratings in sync with rekordbox's database`

### Task 7: The XML steps back

**Files:** Modify `LibraryEngine.swift`, `RekordboxExporter.swift`, `RekordboxSync.swift`, `RekordboxImportPlanner.swift`, `AmpXAppDelegate.swift`, and tests `RekordboxExporterTests`, `RekordboxImportPlannerTests`, `RekordboxSyncTests`, `LibraryEngineTests`.

**Interfaces — Produces:**

```swift
LibraryEngineConfiguration.ratingSync: RekordboxRatingSyncConfiguration? = nil
LibraryEngine.ratingSync: RekordboxRatingSync?                       // nonisolated let
RekordboxExporter.init(store:delay:leavesChangedOut: @escaping @Sendable () async -> Bool = { false })
RekordboxExporter.refresh()                                          // schedule(), for the engine
RekordboxSync.init(…, readsRatings: @escaping @Sendable (RekordboxFileStamp) async -> Bool = { _ in true })
RekordboxImportPlanner.plan(…, readsRatings: Bool = true)
```

- [ ] **Step 1: Write the failing tests:**

```swift
// planner: readsRatings false → rating, source and rekordboxRating stay, no conflicts, no forgetting; BPM, key, cues and entry still update
func testExportRatingsAreIgnoredWhileTheDatabaseIsRead()
// sync: export stamped before the last database read, sync now off → old stars don't come back; stamped after → they are read
func testExportOlderThanTheLastDatabaseReadKeepsStars() async throws
// exporter: only new tracks while active; changed ones return after refresh() once inactive
func testChangedTracksLeaveTheXMLWhileActive() async throws
// engine: no ratingSync configured → nil, and nothing under ~/Library/Pioneer is opened
func testEngineHasNoRatingSyncByDefault() async throws
```

- [ ] **Step 2:** those four suites. Expected: compile errors for the new parameters.
- [ ] **Step 3: Implement.** `readsRatings` is `!isActive && stamp.modifiedAt > lastRead`. In `start()`, the rating sync's first run comes before the rekordbox checks and the exporter. `onActiveChanged` calls `refresh()` and, when it became inactive, forces a check of every present export. `onLibraryChanged` calls `tagWriter.requestAutomaticWrite()`, as an import does. `stop()` stops the rating sync before the exporter. `waitUntilIdle()` includes it. The app delegate passes `.live(access:)`.
- [ ] **Step 4:** the same suites. Expected: `TEST SUCCEEDED` four times.
- [ ] **Step 5: Commit** `feat(library): leave ratings to the database sync while it works`

### Task 8: Menu, footer and report

No new look: one menu item, footer text as in the approved design, and report lines.

**Files:** Modify `LibraryRootsMenu.swift`, `LibraryFooterView.swift`, `LibraryRekordboxReportView.swift`, `LibraryModuleContent.swift`, and tests `LibraryRootsMenuTests`, `LibraryChromeTests`, `LibraryModuleContentTests`.

**Interfaces — Produces:** `RekordboxState.ratingSync: Bool?` (nil hides the item), `Actions.toggleRatingSync`, `LibraryFooterView.rekordboxText(_:toImport:waiting:syncsRatings:now:calendar:)`, `LibraryModuleContent.toggleRatingSync() async`.

- [ ] **Step 1: Write the failing tests:**

```swift
// menu: with a folder and a key, "Sync Ratings with rekordbox…" is there even with no export; checked when on; absent without a key
func testRatingSyncItem()
// footer
"REKORDBOX 14:30 · 3 WAITING"   "REKORDBOX 14:30 · 3 WAITING · 7 TO IMPORT"   "REKORDBOX 14:30"   // off or nothing waiting
"REKORDBOX · 3 WAITING"         // .hidden, but the sync is on; .hidden and off stays nil
// report headings, in this order before TO IMPORT IN REKORDBOX
"WRITTEN WHEN REKORDBOX QUITS", "CHANGED IN BOTH: AMPX'S STARS KEPT", "TWICE IN REKORDBOX: STARS NOT SYNCED"
// toggle: panel opens at RekordboxAnalysisAccess.suggestedFolder; cancel leaves it off; a folder without master.db shows the error;
// choosing the item again turns it off with no panel
func testToggleRatingSync() async throws
```

- [ ] **Step 2:** those suites. Expected: compile errors for the new members.
- [ ] **Step 3: Implement.** The time shown is the later of the last import and the last database read. With no export, the report opens with only the sync's lines. Copy:
  - Wrong folder: `That folder has no rekordbox collection (master.db).`
  - `.unknownDatabase`: `AmpX doesn't know this version of rekordbox's collection. Ratings go through From AmpX.`
  - `.noAccess`: `AmpX can't open rekordbox's collection. Ratings go through From AmpX.`
  - `.undone`: `The last write to rekordbox was undone. Ratings go through From AmpX.`

  When turning on fails, the panel shows the line and the sync stays off. Later problems appear as a line in the report's summary.
- [ ] **Step 4:** the same suites. Expected: `TEST SUCCEEDED` for each.
- [ ] **Step 5: Commit** `feat(library): turn on rating sync from the ROOTS menu`

### Task 9: Documents, full checks and the real library

**Files:** Modify `USAGE.md`, `BUILDING.md`, the spec (status and anything learned).

- [ ] **Step 1:** `USAGE.md`, "Send ratings to rekordbox": the direct sync comes first, then From AmpX for new tracks. Include where the backups are and how to put one back (quit rekordbox, then replace `master.db`). `BUILDING.md`: what `Config/Local.xcconfig` is for, that a build without it only offers the XML, and that each worktree needs its own copy.
- [ ] **Step 2:** `./scripts/run-tests.sh`. Expected: `✅ tests passed`.
- [ ] **Step 3:** `./scripts/lint-swift.sh`. Expected: no findings that `develop` doesn't have.
- [ ] **Step 4:** search the whole branch for the key, printing only a count: `git log -p develop..HEAD | grep -c -F "$KEY"`, with `KEY` read from the local file. Expected: `0`.
- [ ] **Step 5: On the real library, with the user.** Ask first. Make a separate backup outside AmpX, then run the build:
  1. rekordbox closed: rate a "Check" track → AmpX writes it; open rekordbox → the stars are there.
  2. rekordbox open: rate it again → `1 WAITING`; quit rekordbox → written.
  3. Change it in rekordbox, switch to AmpX → the new stars show.
  4. Clear it in AmpX → no stars in rekordbox (0 has never been written directly before).

  After each, compare with the backup: only the four rating columns of that track and the counter differ, besides what rekordbox itself changes. If anything else differs, stop, tell the user, and offer to put the backup back.
- [ ] **Step 6: Commit** `docs(rekordbox): explain direct ratings`

## Known limits

- Tracks synced to rekordbox's cloud get the mark rekordbox's own SQL uses, but no such library was available to try it on.
- The DMG is built on GitHub (`release.yml`), which has no key, so a released AmpX only offers the XML. Direct ratings need a build made on a Mac with `Config/Local.xcconfig`.
