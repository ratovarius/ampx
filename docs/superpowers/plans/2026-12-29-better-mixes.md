# Better Mixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** With Automix on, tracks play at one loudness, suggestions put similar sound first, and mixes avoid two vocals at once.

**Architecture:** The library (V6) stores rekordbox's vocal stretches, sound numbers, gain and peak. The phrase job reads the first two from the analysis files; the direct sync reads the others from the database. `MixPoints` moves clashing mixes, `MixesWell` ranks by sound, and each player deck applies its own level.

**Tech Stack:** Swift 6, AppKit, SwiftData, AVAudioEngine, XCTest. Nothing new; the `.3EX` files (MessagePack) get a small reader of our own.

**Spec:** `docs/superpowers/specs/2026-12-28-better-mixes-design.md`. File formats: `docs/superpowers/specs/2026-12-28-rekordbox-analysis-data.md`.

## Global Constraints

- With Automix off, playback is exactly as before. The user's Playlist order never changes.
- Nothing is written to rekordbox. No new setting.
- An unexpected value means no data for that track, never a guess.
- An unknown layout of any database table read here stops the whole sync, ratings included.
- The database key is never printed, logged, committed or put in a test, a plan or a message. Tests use `test-key`.
- Tests never read the user's rekordbox data or library by default. Only Task 4 step 1 and Task 9's opt-in check do: read-only, databases as copies, and only after the user says so.
- **V6 is one-way:** older AmpX builds refuse a V6 library. No build of this branch opens the user's library before Task 9 step 4.
- `docs/CODE_STANDARDS.md`: no `!`, `try!`, `as!` outside tests; actors, not locks. Few comments.
- No `Co-Authored-By`. Do not push. `docs/superpowers/` is git-ignored: add its files by name with `git add -f`.
- `feature/lights-midi` and PR #25 change some of the same files. Don't merge or edit them here.

Test command, written below as `T(<Suite>)`:

```bash
xcodebuild test -project AmpX.xcodeproj -scheme AmpX -destination "platform=macOS,arch=$(uname -m)" -only-testing:AmpXTests/<Suite> 2>&1 | grep -E 'error: |failed \(|TEST (SUCCEEDED|FAILED)'
```

In every task: write the tests, see them fail for the missing feature, implement, see `TEST SUCCEEDED`, commit.

## Review Focus

1. **AmpX starts with a track already loaded:** the library opens after it. The track still gets its rekordbox level. Task 5.
2. **rekordbox is analyzing while AmpX reads:** a file is missing or cut short. Stored data stays until the file is complete. Task 3.
3. **A damaged `.3EX`** claims huge or deeply nested contents. No crash, no large allocation. Task 1.
4. **An export is imported with the sync off:** it has no gain, and must not erase the stored one. Task 4.
5. **Quick selection changes in the library:** a late answer for the previous track never replaces the current list. Task 6.

## Files

| File | Change |
|---|---|
| Create `Sources/Library/Rekordbox/RekordboxSoundAnalysis.swift`, `MessagePackReader.swift` | Vocals and sound from the analysis files |
| Create `Sources/Library/LibrarySchemaV6.swift` | New fields and migration |
| `RekordboxPhraseSync.swift`, `LibraryStore+Rekordbox.swift` | Read and store them |
| `RekordboxDatabase.swift`, `RekordboxDirectCollection.swift`, `RekordboxCollection.swift`, `RekordboxImportPlanner.swift` | Gain and peak |
| Create `Sources/Audio/DeckLevel.swift`; `AudioPlayer.swift`, `ReplayGain.swift`, `AmpXApplicationController.swift` | Loudness |
| Create `Sources/DJ/MixFeatures.swift`; `MixesWell.swift`, `AutomixLibrary.swift`, `AutomixCoordinator.swift`, `LibraryModuleContent.swift`, `LibraryBrowserModel.swift` | Order by sound |
| Create `Sources/DJ/VocalClash.swift`; `MixPoints.swift`, `AutomixReadout.swift`, `LibraryMixesSidebarView.swift` | Clashes |
| `USAGE.md`, `HelpProblemsView.swift` | Texts |

---

### Task 1: Read vocals and sound

**Files:** Create the first two files above. Test `RekordboxSoundAnalysisTests.swift`; `ANLZTestData` gets `ex2(vocals: [UInt8]) -> Data` and `ex3(d6: [Double]) -> Data`.

**Produces:**

```swift
struct VocalStretch: Equatable, Sendable { let start, end: Double } // file seconds
enum RekordboxSoundAnalysis {
    static func vocals(ex2: Data) -> [VocalStretch]? // nil: no readable data; empty: no vocals
    static func sound(ex3: Data) -> [Float]? // 64 numbers
    static func pack(vocals: [VocalStretch]) -> Data
    static func unpackVocals(_ data: Data) -> [VocalStretch]?
    static func pack(sound: [Float]) -> Data
    static func unpackSound(_ data: Data) -> [Float]?
}
```

- `PVDI`, big-endian: 1,024 at byte 12 (u32), 22,050 at 16 (u16), 1 at 18 (u16), count at 20 (u32), then one byte per step from 24. Any other header, a count that differs from the bytes present, or a byte over 4 gives nil. A step is 1,024 / 22,050 s.
- Stretch rule: *Vocals* in the format reference.
- `.3EX`: map `embedding` → map → `d6`, an array of exactly 64 finite numbers. Files mix 64-bit and 32-bit floats. `MessagePackReader` decodes nil, bools, integers, floats, strings, binary, arrays and maps; anything else, more than 16 levels, or data that ends early gives nil. It never reserves space from a claimed count.
- Packing: a version byte `1`, then little-endian Float32 values (start and end for each stretch).

- [ ] **Step 1: Failing tests**
  - `testVocalRunsUnderSixSecondsApartJoin`: 100×`3`, 129×`0`, 100×`1` is one stretch, 0 to 329 steps. With 130×`0`, none: each part is too short.
  - `testVocalsNeedCertaintyAndLength`: 130×`3` is a stretch; 129×`3` is not; 200×`2` is not.
  - `testUnexpectedVocalsAreNoData`: a byte `5`, sample rate 44,100, a count one too high, a file cut in half → nil. All zeros → empty.
  - `testSoundReadsBothFloatSizes`: values 0…63 with every third as Float32 come back equal.
  - `testUnexpectedSoundIsNoData`: 63 numbers, a NaN, a string among them, no `d6`, empty data → nil.
  - `testDamagedSoundFileIsSafe`: an array claiming 4 billion items, and 10,000 nested arrays → nil in under 0.1 s. (Review Focus 3)
  - `testPacking`: both round-trip; empty vocals stay empty, not nil; another version byte or a cut value → nil.
- [ ] **Step 2:** Implement. `T(RekordboxSoundAnalysisTests)`.
- [ ] **Step 3:** Commit `feat(library): read vocals and sound from rekordbox's analysis`.

### Task 2: Library version 6

**Files:** Create `LibrarySchemaV6.swift` (copy of V5; the three typealiases move here). Modify `LibrarySchemaV1.swift` (plan and `make`), `LibraryStore+Rekordbox.swift`, `AutomixLibrary.swift`. Rename `LibraryTestSchemaV6.swift` and its enum to `V7`, version 7.0.0, from V6. Test `LibrarySchemaMigrationTests.swift`, `LibraryStoreTests.swift`.

**Produces:** on `LibraryTrack`, all optional: `vocals`, `vocalsStamp`, `sound`, `soundStamp: Data?`, `rekordboxGain`, `rekordboxPeak: Double?`. And:

```swift
struct RekordboxLevel: Equatable, Sendable { let gain, peak: Double } // factors; in RekordboxCollection.swift
struct LibraryMixData: Sendable { let beatGrid, phrases, vocals: Data?; let level: RekordboxLevel? }
func mixData(rowID: UUID) throws -> LibraryMixData? // replaces the tuple
```

- [ ] **Step 1: Failing tests**
  - `testV5StoreMigratesToV6KeepingValues`: a V5 row with rating 4, `rekordboxRating`, `beatGrid`, `phrases`, `phrasesStamp` and `rekordboxEntry` keeps them all, has `schemaVersion` 6 and nil new fields; its `RekordboxSource` keeps its stamp (exports aren't read again).
  - Existing tests: newest version 5 → 6; the test-only version 6 → 7, and `newerSchema(found: "7.0.0")`.
- [ ] **Step 2:** Implement; `migrateFromV5` only stamps the version. `T(LibrarySchemaMigrationTests)`, `T(LibraryStoreTests)`, `T(LibraryControllerTests)`, `T(AutomixLibraryTests)`.
- [ ] **Step 3:** Commit `feat(library): add version 6 for vocals, sound and level`.

### Task 3: The phrase job reads them

**Files:** Modify `RekordboxPhraseSync.swift`, `LibraryStore+Rekordbox.swift`, `LibraryValues.swift`. Test `RekordboxPhraseSyncTests.swift`; its `FakeAnalysis` also holds `.2EX` and `.3EX`, and counts reads by extension.

**Produces:**

```swift
enum RekordboxAnalysisPart: CaseIterable, Sendable { case phrases, vocals, sound } // ANLZ0000.EXT, .2EX, .3EX
struct RekordboxAnalysisWrite: Sendable, Equatable { let rowID: UUID; let part: RekordboxAnalysisPart; let value: Data?; let stamp: Data }
func analysisStamps() throws -> [UUID: [RekordboxAnalysisPart: Data]] // replaces phraseStamps()
func applyRekordboxAnalysis(_ writes: [RekordboxAnalysisWrite]) throws // replaces applyRekordboxPhrases
case mixDataChanged // new LibraryChange
```

- Each part has its own stamp and is checked on its own, with one shared function. The phrase stamp keeps its present format, so phrases aren't read again. The stamps of vocals and sound are JSON of the file's stamp plus `format: 1`.
- A file that is missing or can't be read writes nothing, so it is tried again. A file that reads but doesn't decode writes nil with its stamp, unless the row already has that part: rekordbox may still be writing it, so the row keeps it and the next run tries again.
- `mixDataChanged` is published by `applyRekordboxAnalysis` and `writeRekordbox` when they wrote something. The index and the engine ignore it.

- [ ] **Step 1: Failing tests**
  - `testImportsVocalsAndSound`: one run stores both, unpacked equal to the input.
  - `testRowsWithPhrasesGetTheNewParts`: a row with a current phrase stamp gets vocals and sound without reading its `.EXT` again.
  - `testOnlyChangedFilesAreRead`: a second run reads none of the three; a new `.2EX` stamp reads only that file.
  - `testMissingOrUnreadableFileKeepsData`: the stored value and stamp stay; the file is read once it is back. (Review Focus 2)
  - `testDamagedFileLeavesOnlyItsPartEmpty`: a new, damaged `.2EX` gives nil vocals and leaves sound and phrases.
  - `testCutShortFileKeepsData`: a changed file that is cut short keeps the stored part and its stamp.
  - `testMixDataChangedIsPublishedOnce` for a run with writes, and not for one without.
- [ ] **Step 2:** Implement. `T(RekordboxPhraseSyncTests)`, `T(LibraryChangePublicationTests)`, `T(LibraryEngineTests)`.
- [ ] **Step 3:** Commit `feat(library): store vocals and sound with the phrases`.

### Task 4: Gain and peak from the database

**Files:** Modify the four rekordbox files in the table and `LibraryStore+Rekordbox.swift`. Test `RekordboxDatabaseTests`, `RekordboxDirectCollectionTests`, `RekordboxImportPlannerTests`, `RekordboxDatabaseTestSupport`.

**Consumes:** `RekordboxLevel`, `rekordboxGain`, `rekordboxPeak` (Task 2).
**Produces:** `level: RekordboxLevel?` on `RekordboxDatabaseDetails`, `RekordboxTrack`, `RekordboxRowSnapshot` and `RekordboxRowValues`.

- [ ] **Step 1: The table's layout.** With the user's go-ahead, copy `master.db`, `-wal` and `-shm` to the scratchpad. Print only: `djmdMixerParam`'s columns and types, whether a track has more than one row, the smallest and largest decoded gain and peak, and how many are 0. Compute the new `knownColumns` over the present tables plus `djmdMixerParam`, last. Delete the copy. If a value found there is outside the limits in step 3, correct the limits first.
- [ ] **Step 2: Failing tests** (the test database gets the same table)
  - `testReadsGainAndPeak`: halves 16320 and 0 → gain 1.5; 16128 and 0 → peak 0.5.
  - `testUnexpectedLevelIsNoData`: gain 0, NaN, a half of 70,000, a missing half, two different rows for one track, a deleted row → nil. The track's other details are still read.
  - `testUnknownMixerTableStopsTheSync`: an extra column → `unknownStructure`.
  - `testImportStoresTheLevel`: gain and peak reach the row; `report.updated` stays 0 when nothing else changed.
  - `testExportKeepsTheLevel`: a track with a nil level leaves the stored one. (Review Focus 4)
- [ ] **Step 3:** Implement. Value = `Float(bitPattern: high << 16 | low)`, both halves 0…65,535. Accept a gain from 0.05 to 20 and a peak from 0.01 to 10. Read it with a query of its own, as `cues`, in the same transaction. nil keeps the row's level.
- [ ] **Step 4:** `T(RekordboxDatabaseTests)`, `T(RekordboxDirectCollectionTests)`, `T(RekordboxImportPlannerTests)`, `T(RekordboxRatingSyncTests)`. Commit `feat(library): read rekordbox's gain and peak`.

### Task 5: One loudness

**Files:** Create `DeckLevel.swift`. Modify `ReplayGain.swift`, `AudioPlayer.swift`, `AmpXApplicationController.swift`, `AutomixLibrary.swift`. Test `DeckLevelTests.swift` (new), `AudioPlayerTransitionTests.swift`.

**Consumes:** `LibraryMixData.level` (Task 2).
**Produces:**

```swift
enum LevelMode: Equatable, Sendable { case off, replayGain(preferAlbum: Bool), automix }
struct DeckLevel: Sendable {
    static let automixOffsetDB: Float = -4
    static let rideSeconds = 30.0
    var replayGain = ReplayGain()
    var rekordbox: RekordboxLevel?
    func gain(_ mode: LevelMode) -> Float // includes a running ride
    mutating func startRide(from gain: Float)
    mutating func advanceRide(by seconds: Double)
}
// ReplayGain
func normalizationGain(preferAlbum: Bool, maxBoostDB: Float = 12, offsetDB: Float = 0) -> Float
// AudioPlayer
var rekordboxLevel: @MainActor @Sendable (URL) async -> RekordboxLevel? // nil by default
func setAutomixLevels(_ enabled: Bool)
func reloadRekordboxLevels()
// LibraryEngineAutomixLibrary
func level(url: URL) async -> RekordboxLevel?
```

- `.automix`: `min(gain × 0.631, max(1, 1 / peak))`; without rekordbox data the ReplayGain **track** gain + 4 dB, limited by its own peak; with neither, 0.631. `.off` is 1.
- `deckReplayGains` becomes `deckLevels: [DeckLevel]`, so every place that sets, resets or swaps one covers both. The level is read in the two tasks that read ReplayGain, also with Automix off, and set at the same moment.
- `setAutomixLevels` while playing or paused starts a ride on every deck with a track, from the gain it has now; otherwise it applies at once. Rides are linear in dB and advance in `tickPlaybackUI`, so they stop during a pause. A newly loaded or prepared track has none.
- The app controller follows `automixSettings` (enabled) and calls `reloadRekordboxLevels()` when `LibraryController.state` shows an open library. A level that arrives this way while a track plays also rides.

- [ ] **Step 1: Failing tests** (accuracy 0.001)
  - `testRekordboxGain`: gain 1.5, peak 0.5 → 0.946.
  - `testBoostStopsAtThePeak`: gain 2.5, peak 0.8 → 1.25; gain 2, peak 1.1 → 1; gain 1.2, peak 1.1 → 0.757.
  - `testReplayGainStandsIn`: track gain +2 dB, peak 0.4 → 1.995; peak 0.8 → 1.25; an album gain is ignored.
  - `testNoDataPlaysFourDecibelsLower` → 0.631.
  - `testAutomixReplacesReplayGain`: with both, only rekordbox's counts; `.replayGain` gives today's value.
  - `testRideIsEvenInDecibels`: from 1 to 0.631: 0.794 after 15 s, 0.631 after 30 s and later.
  - In `AudioPlayerTransitionTests`: `testBothDecksGetTheirOwnLevel`; `testTogglingAutomixWhilePlayingRides` (no change at once; done after 30 s of ticks; both ways, and again in the middle of a ride); `testTogglingAutomixWhileStoppedAppliesAtOnce`; `testTogglingDuringABlendRidesBothDecks`; `testAutomixOffKeepsTodaysGain` with ReplayGain on and off; `testLevelsReloadForALoadedTrack` (Review Focus 1); `testLateLevelOfAnotherTrackIsDropped`.
- [ ] **Step 2:** Implement. `T(DeckLevelTests)`, `T(AudioPlayerTransitionTests)`, `T(ReplayGainTests)`, `T(VolumeModelTests)`.
- [ ] **Step 3:** Commit `feat(dj): play Automix sets at one loudness`.

### Task 6: Order by sound

**Files:** Create `MixFeatures.swift`. Modify `MixesWell.swift`, `AutomixLibrary.swift`, `AutomixCoordinator.swift`, `LibraryEngine.swift`, `LibraryBrowserModel.swift`, `LibraryModuleContent.swift`. Test `MixFeaturesTests.swift` (new), `MixesWellTests`, `AutomixCoordinatorTests`, `LibraryModuleContentTests`; `MockAutomixLibrary` gets `features`.

**Consumes:** `mixDataChanged` (Task 3), `RekordboxSoundAnalysis` (Task 1).
**Produces:**

```swift
struct MixFeatures: Sendable { let sound: [Float]?; let grid: MixGrid?; let phrases: RekordboxPhraseAnalysis?; let vocals: [VocalStretch]? }
struct MixFeatureSet: Sendable {
    static let empty: MixFeatureSet
    init(tracks: [UUID: MixFeatures]) // scales each of the 64 numbers to the set's mean and spread, then to length 1
    func closeness(_ a: UUID, _ b: UUID) -> Float? // cosine; nil when either has no sound
}
actor MixFeatureIndex { // LibraryEngine.mixFeatures
    init(container: ModelContainer, changes: AsyncStream<LibraryChange>)
    func current() async -> MixFeatureSet
    func matches(reference: LibraryRow, tempo: Double, rows: [LibraryRow], settings: AutomixSettings) async -> MixesWellResult
}
// MixesWell: both get `features: MixFeatureSet = .empty`; nextPick also `clashes: (LibraryRow) -> Bool = { _ in false }`
// AutomixLibrary
func features() async -> MixFeatureSet
```

- `MixFeatureIndex` reads only rows with a grid or sound, in a context of its own. It loads when the engine opens and again after `mixDataChanged`, one load at a time. Only the first load makes callers wait; later ones answer from the previous set. A number with no spread counts as 0.
- Both lists (matches, half and double tempo): by closeness, highest first; ties and tracks without sound in today's order, the latter last.
- `nextPick` groups: same genre and compatible key; compatible key; any key within ±6%. Inside a group by closeness, then closest tempo. It takes the first track without a clash from the first group that has one; if all clash, the first track of the first group with any. With nothing within ±6%, the closest tempo. `clashes` is called only as far as needed.
- The library window asks the actor and drops an answer when the reference or tempo has changed since. It also asks again when the blend length changes. The coordinator loads `features()` with the pool, before its check that nothing changed meanwhile.

- [ ] **Step 1: Failing tests**
  - `testClosenessIgnoresScale`: one number ×1,000 for all tracks changes nothing; the same direction gives 1, the opposite −1; one track alone gives 0, not NaN.
  - `testMatchesAreOrderedBySound`: a same-key, same-tempo track with distant sound comes after a `+1` track with close sound; two tracks without sound follow in today's order. Same for the half-tempo list.
  - `testReferenceWithoutSoundKeepsTodaysOrder`.
  - `testPickTakesTheClosestSoundInItsGroup`; `testPickSkipsClashes` (next in the group, then the next group); `testPickWithOnlyClashes` → closest sound of the first group; `testPickNeverLeavesTheTempoLimitForSound`.
  - `testReloadsAfterMixDataChanged`; `testAnswersFromTheOldSetWhileLoading`.
  - `testMatchesAreFast`: 11,000 rows, 2,400 with 500-segment grids: a loaded `matches` takes under 50 ms.
  - `testContinuationPicksBySound` in the coordinator.
  - `testLateMatchesOfAnotherTrackAreDropped` in the library window. (Review Focus 5)
- [ ] **Step 2:** Implement. `T(MixFeaturesTests)`, `T(MixesWellTests)`, `T(AutomixCoordinatorTests)`, `T(LibraryModuleContentTests)`, `T(LibraryChromeTests)`, `T(LibraryBrowserModelTests)`.
- [ ] **Step 3:** Commit `feat(dj): suggest tracks that sound alike first`.

### Task 7: Move mixes off vocal clashes

**Files:** Create `VocalClash.swift`. Modify `MixPoints.swift`, `AutomixLibrary.swift`, `AutomixReadout.swift`. Test `MixPointsTests`, `AutomixReadoutTests`, `AutomixCoordinatorTests`, `AutomixLibraryTests`.

**Consumes:** `VocalStretch`, `LibraryMixData.vocals`.
**Produces:** `AutomixTrack.vocals: [VocalStretch]?` (default nil) and `MixPlan.vocals: MixVocals?` (default nil: nothing to say).

```swift
enum MixVocals: Equatable, Sendable { case moved(bars: Int), shortened(bars: Int), overlap }
enum VocalClash {
    static let limit = 4.0
    static func seconds(_ plan: MixPlan, outgoing: AutomixTrack, incoming: AutomixTrack, outgoingRate: Double) -> Double
}
```

- The overlap is measured in seconds as heard: the incoming stretches are placed on the outgoing track's time through both rates, cut to the blend, and the sum is divided by `outgoingRate`. A clash is more than `limit`. Encoder padding (under 50 ms) is ignored.
- `plan`: today's plan first. If the playhead is past its start, today's crossfade, unchanged. If it clashes, try in order: 16 bars earlier; each shorter choice of 8, 16 and 32 at its own normal place, longest first; 32, 48 and 64 bars earlier. Take the first that is beat-matched, doesn't clash, starts at or after the playhead and, if moved, not before half of the track's duration and with the same blend length. Else today's plan with `.overlap`.
- `planNow` only adds `.overlap`.

- [ ] **Step 1: Failing tests** (128 BPM, 375 s, Crossfade style; vocals in seconds; the next track's are 0–60 unless given)

| Test | Blend | Playing track's vocals | Position | Expected start, blend, `vocals` |
|---|---|---|---|---|
| `testNoClashKeepsThePlan` | 16 | 200–329 | 0 | 330, 16, nil |
| `testMovesSixteenBarsEarlier` | 16 | 335–350 | 0 | 300, 16, moved 16 |
| `testShortensBeforeMovingFar` | 16 | 302–350 | 0 | 360, 8, shortened 8 |
| `testMovesThirtyTwoBars` | 16 | 302–375 | 0 | 270, 16, moved 32 |
| `testLongBlendShortensToSixteen` | 32 | 242–325 | 0 | 330, 16, shortened 16 |
| `testLongBlendMovesFortyEight` | 32 | 272–375 | 0 | 210, 32, moved 48 |
| `testNeverMovesIntoTheFirstHalf` | 32 | 262–375 | 0 | 300, 32, overlap |
| `testSeekPastAMovedMix` | 16 | 335–350 | 305 | 360, 8, shortened 8 |
| `testShortenedMixLastsUntilItStarts` | 16 | 302–350 | up to 359.9 | 360, 8 bars, shortened |
| `testPastEveryChoiceIsTooLate` | 16 | 335–350 | 361 | today's crossfade, nil |

  Also `testFourSecondsIsNotAClash` (335–339: nil; 335–339.1: moved); `testClashCountsHeardSeconds` (next track at 132 BPM with vocals 10–13.95: clash; at 128 BPM: none; 4.1 s of both at `outgoingRate` 1.05: none); `testNoVocalDataIsNoClash`, either side; `testMixNowOnlyWarns`; `testCrossfadeIsNotChecked`.
  - `AutomixReadoutTests.testVocalTexts`: planned: `MOVED 32 BARS EARLIER: VOCALS` and `SHORTENED TO 8 BARS: VOCALS` with `isWarning` false, `VOCALS OVERLAP` with true; the lamp stays `BEATMATCHED`. During the mix only `VOCALS OVERLAP` stays; the others give way to the tempo line.
  - `AutomixCoordinatorTests.testArmsAMovedMix`: prepared and armed at 300, not 330. `testMixNowShowsTheOverlap`.
- [ ] **Step 2:** Implement. `T(MixPointsTests)`, `T(AutomixReadoutTests)`, `T(AutomixCoordinatorTests)`, `T(AutomixLibraryTests)`, `T(RehearsalCoordinatorTests)`.
- [ ] **Step 3:** Commit `feat(dj): move mixes off vocal clashes`.

### Task 8: Clashes in suggestions

**Files:** Modify `MixFeatures.swift`, `MixesWell.swift`, `AutomixCoordinator.swift`, `LibraryMixesSidebarView.swift`. Test their suites and `LibraryChromeTests`.

**Consumes:** `MixPlan.vocals` (Task 7), `nextPick(clashes:)` (Task 6).
**Produces:** `MixesWellMatch.vocalsClash: Bool` (default false) and

```swift
// MixFeatureSet
func clashes(_ outgoing: LibraryRow, _ incoming: LibraryRow, outgoingRate: Double, position: Double, settings: AutomixSettings) -> Bool
```

- True when `MixPoints.plan` for the pair has `.overlap`. The list uses position 0, so it doesn't change while the track plays, and `tempo / bpm` as the rate. AUTO-ADD uses the current position and rate 1, since the track returns to its own tempo before the mix.
- `VOCALS` is the last of `tags`. The sidebar draws it in `skin.orange` after the others, two spaces apart.

- [ ] **Step 1: Failing tests**
  - `testTagsAPairThatClashesEvenAfterMoving`; no tag when moving clears it, or without vocal data.
  - `testAutoAddSkipsAClashingTrack` in the coordinator: the closest sound clashes, the second is added; if both clash, the closest.
  - `testVocalsTagIsOrange`: draw a row into a bitmap; orange pixels only with the tag. The accessibility text ends in `VOCALS`.
- [ ] **Step 2:** Implement. `T(MixFeaturesTests)`, `T(MixesWellTests)`, `T(AutomixCoordinatorTests)`, `T(LibraryChromeTests)`. Run `testMatchesAreFast` again, now with vocals on all 2,400: still under 50 ms.
- [ ] **Step 3:** Commit `feat(dj): mark and avoid suggestions whose vocals clash`.

### Task 9: Texts and real checks

**Files:** `USAGE.md`, `HelpProblemsView.swift`, `HelpProblemsTests.swift`. Create `Tests/AmpXTests/BetterMixesGateTests.swift`.

- [ ] **Step 1: Texts.** `USAGE.md`:
  - *Automix*: one loudness while it is on, instead of ReplayGain; mixes move or shorten to avoid two vocals; both need the sync or the analysis access. AUTO-ADD adds the track that sounds closest.
  - The orange table's heading no longer says every orange text means a crossfade; new row `VOCALS OVERLAP`: both tracks have vocals in the mix and no better place was found; try fewer bars or another track.
  - *Library*: MIXES WELL lists similar sound first; `VOCALS` in orange.
  - Normalize Volume: not used while Automix is on.
  - Help gets the `VOCALS OVERLAP` answer in `problems` (count 6 → 7; the crossfade list stays). `T(HelpProblemsTests)`. Commit.
- [ ] **Step 2: Real collection, opt-in** (`AMPX_LIBRARY_GATE=1`, `AMPX_MIX_STORE`, `AMPX_DIRECT_FOLDER`): on a copy of the AmpX library and of `master.db`, with rekordbox's `share` read in place. Run the migration, the direct import and the analysis job, then attach a report. Expected:
  - Vocals, sound and level for at least 95% of the tracks that have phrases; ratings unchanged.
  - Tracks held more than 2 dB short by their peak: about 3%.
  - 900 random pairs within ±6%: about 39 clash, about 29 of them cleared. More than 10 away from either is a finding to explain.
  - The closest five by sound share the genre in about 54%.
  - A loaded `matches` under 50 ms; the time of the first analysis run, reported.
- [ ] **Step 3:** `./scripts/run-tests.sh`. Expected: no failures.
- [ ] **Step 4: In the app.** Tell the user that older AmpX builds can't open the library after this, and get their go-ahead. Quit AmpX, back up its library folder, open this branch's build. Screenshot the Automix window with a moved mix and MIXES WELL with a `VOCALS` tag; compare both with the mockup.
- [ ] **Step 5: By ear (user).** One set: loudness from track to track, Automix switched on and off mid-track, one moved mix, MIX NOW.
- [ ] **Step 6:** Write the results in the spec. Commit.
