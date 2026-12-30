# Between the Playlist and the Library Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Go from a Playlist track to the Library in one click, drag MIXES WELL matches to any place in the Playlist, and stop suggesting songs the set already has.

**Architecture:** A pure `SongIdentity` decides "same song" and `MixesWell` uses it; the Library content filters out Playlist tracks. The MIXES WELL sidebar starts the same file drag as the table. `PlaylistRowsView` scrolls during drags with one repeating main-actor task. The host connects the Playlist's menu to the Library content.

**Tech Stack:** Swift 6, AppKit, Combine, XCTest. Nothing new.

**Spec:** `docs/superpowers/specs/2026-12-30-library-playlist-navigation-design.md`

## Global Constraints

- `docs/CODE_STANDARDS.md`: no `!`, `try!`, `as!` outside tests; `async`/`await`, not GCD or timers; few comments.
- Menu title, exactly: `Show in Library`. No new setting. The order of suggestions stays.
- New files under `Sources/` and `Tests/` join the project by themselves; don't edit `project.pbxproj`.
- No `Co-Authored-By`. Do not push. Leave `dj-set-wish-list.md` and the two modified 2026-12-28 lights documents alone: add files to commits by name. `docs/superpowers/` is git-ignored: `git add -f`.
- Test command, written below as `T(<Suite>)`: `./scripts/run-tests.sh --suite <Suite>`.

In every task: write the tests, see them fail for the missing feature, implement, see them pass, commit.

## Review Focus

1. **The Library window was closed and has a saved search or stale rows:** Show in Library still ends on the right track. Task 4.
2. **The playing track's row is out of view during a drag:** the Playlist doesn't jump back to it. Task 3.
3. **A title that is only a version or only brackets** (`(Intro)`, `Radio Edit`): two such tracks by different artists aren't the same song. Task 1.
4. **Accented file names, composed or decomposed:** a track in the Playlist is recognised in the Library. Task 2.
5. **A double-click with a slightly moving pointer:** adds the match once and starts no drag. Task 2.

---

### Task 1: Same song

**Files:**
- Create: `Sources/DJ/SongIdentity.swift`
- Modify: `Sources/DJ/MixesWell.swift` (`matches`, `nextPick`)
- Test: `Tests/AmpXTests/SongIdentityTests.swift`, `Tests/AmpXTests/MixesWellTests.swift`

**Interfaces — Produces:**
```swift
struct SongIdentity: Sendable {
    init(title: String, artist: String)
    func isSameSong(as other: SongIdentity) -> Bool
}
```

- [ ] **Step 1: Tests.** `SongIdentityTests`, with a helper `same(_ a: (artist, title), _ b: (artist, title)) -> Bool`, checked in both directions:

| Same | |
|---|---|
| `Astrix` / `Techno Widows` | `Astrix` / `Techno Widows (Sonic Species Remix)` |
| `MALUGI` / `Be The Only` | `Hustler` / `Malugi & Interplanetary Criminal - Be The Only` |
| `DJ Rolando` / `Jaguar (Jeff Mills Remix)` | `Dj Rolando` / `Dj Rolando - Jaguar (original mix)` |
| `Visage` / `Fade to grey` | `Visage` / `Fade To Grey - Extended Mix` |
| `Crusy` / `New Life  (feat. Lubó)` | `CRUSY` / `New Life [Extended Mix]` |
| `Beyoncé` / `Déjà Vu` | `Beyonce` / `Deja Vu` |
| empty / `nf rvnz edit` | `Unknown Artist` / `nf rvnz edit [DP Master]` |

| Different | |
|---|---|
| `Faithless` / `Insomnia` | `Karretero` / `Insomnia` |
| empty / `Nu - Past 1644 Master` | empty / `Nu - Drug 1644 Master` |
| `Astrix` / `Poison` | `Astrix` / `Sapana` |
| `Astrix` / `Sapana - Extended Mix` | `Astrix` / `Poison - Extended Mix` |
| `Banause` / `Radio Edit` | `Lisandro` / `Radio Edit` |
| `A` / `(Intro)` | `B` / `(Intro)` |
| empty / `Insomnia` | `Faithless` / `Insomnia` |

In `MixesWellTests`: `testOtherVersionsOfTheReferenceAreLeftOut` — reference `Song`, rows `Song (Remix)` and `Other`, all 128 BPM and 8A; `matches` gives only `Other`, and so does a half-tempo `Song (Dub)` leave `chapter` empty. `testThePickIsNotAnotherVersionOfTheReference` — `nextPick` from the same rows gives `Other`; with only `Song (Remix)` in the pool it gives nil.

- [ ] **Step 2:** `T(SongIdentityTests)` fails to compile: `SongIdentity` is missing.
- [ ] **Step 3: Implement.** Fold case, accents and width with `String.folding`. Remove `(…)` and `[…]`; split on a dash (`-`, `–`, `—`) with whitespace on both sides; drop trailing parts while more than one is left and the last contains a version word: `mix remix edit version rework bootleg dub remaster remastered`. The song is the last part's letter-and-digit words joined by spaces. The artist words are those longer than 2 characters in the artist and the earlier parts, except `the and feat various unknown artist artists original mix`; when only shorter ones exist (`UR`), use those. An empty song equals nothing. `MixesWell.matches` checks after key and BPM, since only about 220 of 2,300 rows get that far; `nextPick` filters `eligible`.
  The helper rows in `MixesWellTests` use the artist `Artist`, which the word list drops: two rows with no artist words compare by title alone, as the spec says.
- [ ] **Step 4:** `T(SongIdentityTests)`, `T(MixesWellTests)`, `T(MixFeaturesTests)` and `T(AutomixCoordinatorTests)` pass.
- [ ] **Step 5:** Commit `feat(dj): leave other versions of the song out of the suggestions`.

---

### Task 2: MIXES WELL and the Playlist

**Files:**
- Create: `Sources/Modules/Library/LibraryRowDrag.swift`
- Modify: `Sources/Modules/Library/LibraryMixesSidebarView.swift`, `LibraryTrackTableView.swift` (`mouseDragged`), `LibraryModuleContent.swift`
- Test: `Tests/AmpXTests/LibraryChromeTests.swift`, `Tests/AmpXTests/LibraryModuleContentTests.swift`

**Interfaces — Produces:**
```swift
extension NSView {
    /// Drags the rows' files; moved here from the table.
    func beginDrag(of rows: [LibraryRow], at point: CGPoint, event: NSEvent, source: any NSDraggingSource)
}
// LibraryMixesSidebarView: NSDraggingSource (.copy)
var onDragBegan: ((LibraryRow) -> Void)?
/// Replaces the drag session in tests.
var startDrag: ((LibraryRow, CGPoint, NSEvent) -> Void)?
```

- [ ] **Step 1: Tests.**
  - `LibraryChromeTests.testDraggingAMatchCarriesItsFile`: a press on the first match and a 10 pt move call `onDragBegan` and `startDrag` once with that row; a 2 pt move, a press on the `CHANGE CHAPTER` heading, and a second move after the drag began call neither again.
  - `LibraryChromeTests.testADoubleClickThatMovesAddsOnce`: `clickCount` 1, up, `clickCount` 2, then a 10 pt move: `onQueue` once, `startDrag` never.
  - `LibraryModuleContentTests.testMatchesLeaveOutThePlaylist` (with `mixingContent()`, reference `a`): lines show `b` and `c`; after `playlist.addTracks` with `b`'s URL `b` goes; after `playlist.clearPlaylist()` it is back.
  - `testPlaylistMatchIgnoresUnicodeForm`: a row at `/Music/Lubó.mp3` composed and a Playlist track with the decomposed path: the row is left out.
- [ ] **Step 2:** Both suites fail to compile or fail on the missing behaviour.
- [ ] **Step 3: Implement.** The sidebar keeps the pressed point and row from `mouseDown` with `clickCount` 1, uses the table's drag threshold, and clears them in `mouseUp` and `cancelInteraction`. In the content, `onDragBegan` calls `registerRoots(of:)`. For the filter, keep `queuedIDs: Set<UUID>`, rebuilt when `playlist.$tracks` or `libraryRows` change by comparing `standardizedFileURL.path` strings (Swift compares them by canonical equivalence); pass `libraryRows` without them to `model.matches`. The reference itself is looked up in all rows, as now. Only refresh the sidebar when `queuedIDs` changed.
- [ ] **Step 4:** `T(LibraryChromeTests)`, `T(LibraryModuleContentTests)` and `T(LibraryTrackTableViewTests)` pass.
- [ ] **Step 5:** Commit `feat(library): drag matches to the Playlist and hide those already in it`.

---

### Task 3: The Playlist scrolls during a drag

**Files:**
- Modify: `Sources/Modules/Playlist/PlaylistRowLayout.swift`, `PlaylistRowsView.swift`, `PlaylistModuleContent.swift` (`revealPlayingRow`)
- Test: `Tests/AmpXTests/PlaylistRowDragTests.swift`

**Interfaces — Produces:**
```swift
// PlaylistRowLayout: points per second, negative toward the top, 0 outside the zones; y is clamped to 0...viewport
static func dragScrollSpeed(y: CGFloat, viewport: CGFloat) -> CGFloat
// PlaylistRowsView
var isDragging: Bool { get }              // moving rows, or files held over them
func scrollDrag(by seconds: Double)       // one step; the task calls it, tests call it directly
```

- [ ] **Step 1: Tests** (12 tracks in a view 6 rows high unless given):
  - `testScrollSpeedGrowsTowardTheEdge`: viewport 200: y 100 → 0; 24 → −60; 0 → −600; −50 → −600; 176 → 60; 200 → 600; viewport 40 (zone 10): y 20 → 0, y 10 → −60.
  - `testHoldingFilesAtTheBottomScrollsAndDropsThere`: `draggingUpdated` at the bottom edge, then `scrollDrag(by: 0.1)`: the offset grows by 60 (or to its maximum if that is less), `onScrollOffsetChange` gets the same value, and `dropIndex` is the row now under the pointer. After `scrollDrag(by: 10)` the offset is the maximum, and a drop at the bottom edge lands last.
  - `testLeavingStopsTheScroll`: after `draggingExited(nil)`, `scrollDrag(by: 1)` changes nothing and `isDragging` is false.
  - `testMovingATrackScrolls`: press row 0, drag to the bottom edge, `scrollDrag(by: 10)`: the first track is last, the offset is the maximum. After `mouseUp`, `scrollDrag` changes nothing.
  - `testPointerFarBelowMovesOnlyToTheVisibleEdge`: dragging row 0 to y = viewport + 500 without a step puts it on the last visible row.
  - `testScrollRunsWhileThePointerStandsStill`: `draggingUpdated` once at the bottom edge, then wait up to 2 s for the offset to grow without more calls.
  - `testTheListDoesNotJumpToThePlayingTrackDuringADrag`: in a `PlaylistModuleContent` scrolled away from the playing row, a `currentIndex` change while files are held over the rows leaves `scrollOffset` alone; the same change after the drag reveals the row.
- [ ] **Step 2:** `T(PlaylistRowDragTests)` fails to compile.
- [ ] **Step 3: Implement.** Zone: `min(24, viewport / 4)`; speed is linear from 60 to 600. Split the body of `mouseDragged` into a method taking a point, with y clamped to the view, so a scroll step can repeat it with the last point. One `Task` on the main actor, started when the speed at the last point isn't 0 and ended when it is, when the offset can't move, or when the drag ends; it sleeps 1/60 s and passes the measured time to `scrollDrag(by:)`, at most 0.1 s. A step sets the offset as `scrollWheel` does, then recomputes `dropIndex` or moves the dragged rows. `revealPlayingRow` returns early while `rowsView.isDragging`.
- [ ] **Step 4:** `T(PlaylistRowDragTests)`, `T(PlaylistRowContextMenuTests)`, `T(PlaylistRowRatingTests)` and `T(AmpXModuleDropTests)` pass.
- [ ] **Step 5:** Commit `feat(playlist): scroll while dragging near the edge`.

---

### Task 4: Show in Library

**Files:**
- Modify: `Sources/Ratings/TrackRatings.swift`, `Sources/Modules/Playlist/PlaylistRowsView.swift`, `PlaylistModuleContent.swift`, `Sources/Modules/Library/LibraryModuleContent.swift`, `Sources/Library/LibraryBrowserModel.swift` (comment on `waitForRefresh`), `Sources/Windows/AmpXHostCoordinator.swift`, `USAGE.md`
- Test: `Tests/AmpXTests/PlaylistRowContextMenuTests.swift`, `TrackRatingsTests.swift`, `LibraryModuleContentTests.swift`

**Interfaces — Produces:**
```swift
// TrackRatings, which already keeps every library row by path
func isInLibrary(_ url: URL?) -> Bool
// PlaylistRowsView, and PlaylistModuleContent forwarding to it; nil leaves the item out
var onShowInLibrary: ((URL) -> Void)?
// LibraryModuleContent
func show(_ url: URL) async
```

- [ ] **Step 1: Tests.**
  - `TrackRatingsTests.testKnowsWhichFilesAreInTheLibrary`: false for the library's file before the library opens, true after; false for another file, a stream URL and nil.
  - `PlaylistRowContextMenuTests.testShowInLibrary`: with `onShowInLibrary` set, the menu reads `Play, Get Info, Show in Finder, Show in Library, -, …`; without ratings knowing the file it is disabled; for a library file it is enabled and passes the clicked track's URL. The existing menu test stays as it is (no handler, no item).
  - `LibraryModuleContentTests.testShowSelectsTheTrack`: 40 rows, `show` the last: it alone is selected and focused, its index is in `visibleRowRange`, the sort and an unrelated filter that doesn't hide it are unchanged.
  - `testShowClearsAFilterThatHidesTheTrack`: search `a`, sort by title descending, `show(c)`: `filter.search` is empty, the toolbar's field too, the sort is still title descending, `c` is selected.
  - `testShowFindsAMissingFile`: a row with `isAvailable` false is selected.
  - `testShowRightAfterReopening`: `windowDidClose()`, attach a new model over changed rows, `show` at once: the row is selected, and still is after the queued row updates arrive.
  - `testShowClosesTheReport`: with the report visible, `show` hides it.
  - `testShowIgnoresAFileThatLeftTheLibrary`: selection and filters stay.
- [ ] **Step 2:** The three suites fail to compile.
- [ ] **Step 3: Implement `show`.** Find the row in `model.allRows()` by `standardizedFileURL.path`; without one, return. Wait for `model.waitForRefresh()`; if `model.rows` lacks the id, `filter.clear()`, `applyFilter()` and wait again. Then apply `model.rows` through `rowsChanged`, hide `reportView` and `tagSummaryView`, click-select the id, `selectionChanged`, `scrollToFocused()`, and make the table first responder. `waitForRefresh` is no longer only a test hook: update its comment. In the host: `reveal(.library)`, then `Task { await content.show(url) }`.
- [ ] **Step 4:** In `USAGE.md`: Show in Library in the Playlist's menu line; the drag from MIXES WELL and what it leaves out in the Library section; scrolling at the edge in the Playlist section.
- [ ] **Step 5:** The three suites and `T(AmpXHostCoordinatorTests)` pass.
- [ ] **Step 6:** Commit `feat(playlist): show a track in the library`.

---

### Task 5: Check the whole

- [ ] **Step 1:** `./scripts/run-tests.sh` (full) and `./scripts/lint-swift.sh`: no failures.
- [ ] **Step 2:** `./build.sh --run`, then the four checks under the spec's § Testing, with the user's Playlist restored afterwards. Mouse drags are the user's to confirm if they can't be driven from here.
- [ ] **Step 3:** Report results. Push or open a PR only when asked.
