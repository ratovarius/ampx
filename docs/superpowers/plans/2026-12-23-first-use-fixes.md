# First-Use Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Someone who has never seen AmpX gets music playing and finds every window without instructions.

**Architecture:** Small changes to the existing AppKit windows. One rule for Play lives in `PlaylistManager`; drops move up to
`AmpXModuleView`; `LibraryController` publishes whether a rekordbox export exists, and the Automix window shows its setup steps from that.

**Tech Stack:** Swift 6, AppKit, Combine, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-23-first-use-design.md` (step 1 only; pictures in `docs/superpowers/specs/first-use/`)

## Global Constraints

- Branch `feature/first-use`, cut from `feature/practice-decks`, which is not in `develop` yet. Push only when asked.
- No `Co-Authored-By:` or other attribution in commits. Never `--no-verify`. Never run `swiftformat` by hand.
- Swift 6 strict concurrency; no `!`, `try!` or `as!` outside tests; classes `final`, members `private` unless needed.
- Never edit `AudioPlayerTests`, `PlaybackIntegrationTests` or `AudioGraphTests`. `AudioPlayer.swift` does not change.
- `ADD`, `REM`, `SEL`, `MISC`, `LIST OPTS` and all docking behaviour stay as they are.
- Never launch the app against the real library.
- Each "Run" step runs the named suites with `xcodebuild test … -only-testing:AmpXTests/<Suite>`, filtered as in `docs/PROCESS.md`.

## Review Focus

- Play pressed while the startup sound or a removed track is still playing: it must pause or resume that, not open a panel (Task 1).
- Text or an image dragged onto the Player: the drop is refused (Task 2).
- A Playlist shrunk to three rows while empty: the keys fit and don't overlap the edge (Task 3).
- `automix` blinking during a mix, with the new key face: still readable, still green (Task 4).
- An existing user with an export launching with the Automix window open: the setup steps never flash (Task 6).

---

### Task 1: Play always starts something

**Files:**
- Modify: `Sources/PlaylistManager.swift`, `Sources/Modules/Player/AmpXTransportActions.swift`,
  `Sources/Modules/Playlist/PlaylistFooterView.swift` (its own Play action), `Sources/Utilities/AmpXKeyRouter.swift` (key codes 49 and 7),
  `Sources/AmpXApplicationController.swift` (`togglePlayPause`, `play`)
- Test: `Tests/AmpXTests/PlaylistManagerTests.swift`, `AmpXPlayerBindingTests.swift`, `AmpXKeyRouterTests.swift`

**Interfaces:**
- Produces: `PlaylistManager.startIfNothingLoaded(isActive: Bool) -> Bool`. `isActive` is `audioPlayer.isPlaying || audioPlayer.isPaused`.
  True means the Playlist handled Play and the caller does nothing more.

- [ ] **Step 1: Write the failing tests**

```swift
// PlaylistManagerTests, with a subclass that counts showFilePicker()
func testPlayWithAnEmptyPlaylistAsksForFiles() {
    XCTAssertTrue(self.manager.startIfNothingLoaded(isActive: false))
    XCTAssertEqual(self.manager.showFilePickerCallCount, 1)
}
func testPlayWithNoCurrentTrackPlaysTheFirst() {
    self.manager.addTracks([a, b])
    XCTAssertTrue(self.manager.startIfNothingLoaded(isActive: false))
    XCTAssertEqual(self.manager.currentIndex, 0)
}
func testPlayWithNoCurrentTrackAndShufflePlaysOne() {
    self.manager.shuffleEnabled = true
    self.manager.addTracks([a, b])
    XCTAssertTrue(self.manager.startIfNothingLoaded(isActive: false))
    XCTAssertTrue([0, 1].contains(self.manager.currentIndex))
}
func testPlayLeavesACurrentOrActiveTrackAlone() {
    XCTAssertFalse(self.manager.startIfNothingLoaded(isActive: true), "the startup sound can be paused")
    self.manager.addTracks([a, b]); self.manager.playTrack(at: 1)
    XCTAssertFalse(self.manager.startIfNothingLoaded(isActive: false))
    XCTAssertEqual(self.manager.currentIndex, 1)
    XCTAssertEqual(self.manager.showFilePickerCallCount, 0)
}
// AmpXPlayerBindingTests
func testPlayButtonWithAnEmptyPlaylistShowsFilePicker()   // showFilePickerCallCount == 1, playOrResumeCallCount == 0
// AmpXKeyRouterTests: Space (49) and X (7) with an empty playlist each show the file picker once
```

`testPlayButtonCallsPlayOrResume` gets a current track first (`playlistManager.currentIndex = 0` after adding one).

- [ ] **Step 2: Run** the three suites. Expected: build fails, `startIfNothingLoaded` not found.
- [ ] **Step 3: Implement** `startIfNothingLoaded`: false when active or `currentIndex >= 0`; empty calls `showFilePicker()`;
  otherwise `advance(forward: true, wrap: true)`, which skips Automix's `nextInterceptor`. Call it first in every Play path listed above.
  Leave `RemoteCommandController` alone.
- [ ] **Step 4: Run** the three suites plus `PlaylistRowContextMenuTests`. Expected: PASS.
- [ ] **Step 5: Commit** `fix(playlist): make Play start the playlist or ask for files`

### Task 2: Drop music on the Player and the Playlist

**Files:**
- Modify: `Sources/Components/AmpXModuleView.swift`, `Sources/Modules/Playlist/PlaylistRowsView.swift` (its drag code goes),
  `Sources/Windows/AmpXHostCoordinator.swift`
- Test: create `Tests/AmpXTests/AmpXModuleDropTests.swift`

**Interfaces:**
- Produces: `AmpXModuleView.onDropFiles: (([URL]) -> Void)?`. Setting it registers for `.fileURL`; nil unregisters.
  The coordinator sets it on `.player` and `.playlist` to `playlistManager.importDroppedURLs`.

- [ ] **Step 1: Write the failing tests**, with a fake `NSDraggingInfo` over a private pasteboard:

```swift
func testDroppedFilesReachThePlaylist()      // draggingEntered == .copy; performDragOperation true; the closure gets both URLs in order
func testTextIsRefused()                     // draggingEntered == []; performDragOperation false; closure not called
func testOnlyPlayerAndPlaylistTakeDrops()    // over AmpXModuleID.allCases from a coordinator: registeredDraggedTypes has .fileURL only for those two
```

- [ ] **Step 2: Run** `AmpXModuleDropTests`. Expected: build fails, `onDropFiles` not found.
- [ ] **Step 3: Implement**, moving `draggingEntered` and `performDragOperation` from `PlaylistRowsView`. Collapsed windows need nothing more:
  their view sits inside `AmpXModuleView`.
- [ ] **Step 4: Run** `AmpXModuleDropTests`, `PlaylistImportTests`, `AmpXHostCoordinatorTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(player): accept dropped music on the Player and all of the Playlist`

### Task 3: The empty Playlist says what to do

**Files:**
- Create: `Sources/Modules/Playlist/PlaylistEmptyView.swift`
- Modify: `Sources/Modules/Playlist/PlaylistModuleContent.swift`
- Test: create `Tests/AmpXTests/PlaylistEmptyViewTests.swift`

**Interfaces:**
- Produces: `PlaylistEmptyView(skin:)` with `addFilesKey`, `addFolderKey: AmpXButton` and `showsText: Bool`; `PlaylistModuleContent.emptyView`.

Copy and sizes, centred in the row area: `DROP MUSIC HERE` 17 pt green, baseline 32 pt above the middle; `Files, folders or playlists`
12 pt green at 66%, baseline 10 pt above it; keys `ADD FILES…` and `ADD FOLDER…`, 120 × 30 pt, 6 pt apart, tops 14 pt below the middle.
Under 110 pt high, no text and the keys centred vertically.

- [ ] **Step 1: Write the failing tests**

```swift
func testShowsOnlyWhileThePlaylistIsEmpty()  // visible at first; hidden after addTracks; visible again after clearing; hidden with a referencePresentation
func testKeysOpenThePickers()                // each press calls showFilePicker / showFolderPicker once (spy manager)
func testFitsTheSmallestPlaylist()           // at 66 pt: showsText false, both keys inside bounds; at 196 pt: showsText true
func testKeysAreNamed()                      // accessibilityTitle "Add Files", "Add Folder"
```

- [ ] **Step 2: Run** the suite. Expected: build fails, `PlaylistEmptyView` not found.
- [ ] **Step 3: Implement.** The view takes no drops itself, so they reach `AmpXModuleView`. Hide it from the existing `$tracks` subscription.
- [ ] **Step 4: Run** `PlaylistEmptyViewTests`, `AmpXReferenceRenderingTests`, `AmpXPlaylistWidthTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(playlist): show how to add music while the playlist is empty`

### Task 4: `LIB` and `automix` keys on the Player

**Files:**
- Modify: `Sources/Theme/AmpXMetrics.swift`, `Sources/Modules/Player/PlayerModuleContent.swift`, `Sources/Modules/Player/AutomixLightView.swift`,
  `Sources/Modules/Player/SpectrumWellView.swift`, `Sources/Windows/AmpXHostCoordinator.swift`
- Test: `Tests/AmpXTests/AmpXPlayerPolishTests.swift`, `AmpXReferenceRenderingTests.swift`, `AmpXPlayerBindingTests.swift`, `AmpXHostCoordinatorTests.swift`

**Interfaces:**
- Produces: `updateModuleToggleStates(eqOpen:plOpen:libraryOpen:)`; `AmpXMetrics.playerLIBToggle`, `playerAutomixKey`.

| Metric | Value |
|---|---|
| `playerVolume` / `playerBalance` | x 207, width 64 / x 277, width 44 |
| `playerEQToggle` / `playerPLToggle` / `playerLIBToggle` | x 327, w 43 / x 374, w 43 / x 421, w 52; y 77, h 28 |
| lamps / label ink of the three | x 7 / x 20 |
| `playerSampleRateWell`, `playerSampleRateInk`, `playerKHzInk` | x 269, 277, 307.5 |
| `playerAutomixKey` | (333, 49, 50, 21); label centred, baseline 14 |

- [ ] **Step 1: Write the failing tests**

```swift
func testLibraryKeyTogglesTheLibraryAndLights()   // pressing it reports .library; libraryOpen: true lights it; tooltip "Show or hide the Library"
func testPlayerRowKeepsItsSpacing()               // volume–balance 6, balance–EQ 6, EQ–PL 4, PL–LIB 4, LIB.maxX == 473; each label fits inside its key
func testAutomixKeyFitsBetweenKHzAndMono()        // replaces testAutomixLightFitsBetweenKHzAndMono: ≥ 3 pt on both sides
func testMiniVisualizerExplainsItsClicks()        // toolTip == "Click: next style. Double-click: large visualizer. Right-click: options."
```

  `testPlayerControlsShareOuterEdges` now checks `playerLIBToggle.maxX`. Closing the Library through the coordinator turns the lamp off.

- [ ] **Step 2: Run** the four suites. Expected: build fails, `playerLIBToggle` not found.
- [ ] **Step 3: Implement.** `AutomixLightView` draws `skin.raisedFace` with `AmpXFaceStyle.resolve(pressed:hovered:menu:)` under its label; blinking dims
  only the label. The "Metal is unavailable" tooltip still wins over the new one.
- [ ] **Step 4: Run** the four suites. Expected: PASS, `testAutomixLightState` included.
- [ ] **Step 5: Render** the Player with `AmpXCompactCaptureSupport.capture` and compare it with `specs/first-use/windows.png`. Expected: the same.
- [ ] **Step 6: Commit** `feat(player): add a Library key and make automix look like one`

### Task 5: Clearer names, and every window in the Player's menu

**Files:**
- Modify: `Sources/Utilities/AmpXMenuCatalog.swift`, `AmpXMenuBuilder.swift`, `Sources/Modules/Playlist/PlaylistFooterView.swift`,
  `Sources/Modules/Library/LibraryFooterView.swift`, `LibraryMixesSidebarView.swift`, comments that say `ROOTS ▸`
- Test: `Tests/AmpXTests/AmpXMenuCatalogTests.swift`, `AmpXMenuBuilderTests.swift`, `LibraryChromeTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
// File menu: "Add Files…", "Add Folder to Playlist…", "Add Folder to Library…"; keys L and ⇧L unchanged
// Playlist's ADD menu: still ["Add Files…", "Add Folder…"]
func testPlayerMenuListsEveryWindow()   // Equalizer, Playlist, Library, Automix, Decks, Visualizer, then Keyboard Shortcuts; Quit AmpX last
func testLibraryKeysAreInPlainWords()   // "FOLDERS", "ADD TO PLAYLIST" (footer and MIXES WELL); at 910 pt no footer keys overlap and labels fit
```

- [ ] **Step 2: Run** the three suites plus `PlaylistRowContextMenuTests`. Expected: the new names fail.
- [ ] **Step 3: Implement.** Move the window items of `makeViewMenu` into `appendWindowItems(to:application:)` and use it in both menus. Footer widths:
  `FOLDERS` 102 with its arrow at x 80, `ADD TO PLAYLIST` 136. The Player's menu still leaves out Add Folder to Library.
- [ ] **Step 4: Run** the same suites. Expected: PASS.
- [ ] **Step 5: Commit** `feat(menus): use plain names and list every window in the Player's menu`

### Task 6: Automix shows how to set it up

**Files:**
- Create: `Sources/Modules/Automix/AutomixSetupView.swift`
- Modify: `Sources/Library/LibraryController.swift`, `Sources/Modules/Automix/AutomixModuleContent.swift`, `Sources/Windows/AmpXHostCoordinator.swift`,
  `Sources/AmpXApplicationController.swift`
- Test: `Tests/AmpXTests/LibraryControllerTests.swift`, `AutomixModuleContentTests.swift`

**Interfaces:**
- Produces: `LibraryController.hasRekordboxExport: Bool?` (`@Published private(set)`): nil until known or after a failed open; false when no library is
  configured; otherwise `RekordboxSyncState.status != .hidden`, followed from `engine.rekordbox.states()` and cancelled in `stop()`.
- Produces: `AutomixModuleContent.follow(export: AnyPublisher<Bool?, Never>)`, `onAddLibraryFolder: (() -> Void)?`, `setupView: AutomixSetupView`.

Copy, in the frame of the waveforms (green 12 pt title, then 12 pt text, last line 10.5 pt dim):

```text
TO MATCH BEATS, AUTOMIX NEEDS REKORDBOX DATA
1  rekordbox: File > Export Collection in xml format
2  Save the file in your music folder
3  Add that folder to the AmpX library          [ADD FOLDER…]
Without it, tracks still blend with a 6-second crossfade.
```

- [ ] **Step 1: Write the failing tests**

```swift
func testExportIsUnknownUntilTheLibraryAnswers()  // nil before startIfConfigured(); false after it with no roots; true once a root's export is found; nil after a failed open
func testSetupShowsOnlyWithoutAnExportWhileIdle() // (export, phase): (false, .stopped) and (false, .off) show; (nil, any), (true, any), (false, .planned), (false, .mixing) don't
func testSetupKeyAddsALibraryFolder()             // press calls onAddLibraryFolder once
```

- [ ] **Step 2: Run** both suites. Expected: build fails, `hasRekordboxExport` not found.
- [ ] **Step 3: Implement.** Showing the setup hides `waveformView`. The application controller wires `onAddLibraryFolder` to `addLibraryFolder(nil)`.
  VoiceOver reads the lines as one static text.
- [ ] **Step 4: Run** both suites plus `LibraryWiringTests`, `AutomixDisplayTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(automix): show the rekordbox steps when beats can't be matched`

### Task 7: The guide, and the full check

**Files:**
- Modify: `USAGE.md`, `README.md`, `docs/images/ampx.png`

- [ ] **Step 1:** `USAGE.md`: opens as three docked windows; drag any title bar, windows snap at 10 pt; the Player's `LIB` key; double-click the mini
  visualizer; drop music on the Player or Playlist; new names everywhere. `README.md`: the "Modules stack in one window" line describes docking.
- [ ] **Step 2:** Replace `docs/images/ampx.png` with `stack-static.png` from `AmpXReferenceRenderingTests`, and look at it.
- [ ] **Step 3: Run** `grep -rnE 'ROOTS|ENQUEUE|Add Library Folder|\+ QUEUE' USAGE.md README.md Sources`. Expected: no user-facing match.
- [ ] **Step 4: Run** `./scripts/run-tests.sh`. Expected: 0 failures. Rerun a timing-sensitive failure alone and report both results.
- [ ] **Step 5: Commit** `docs: describe the docked windows and the new names`
