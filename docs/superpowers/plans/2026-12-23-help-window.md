# Help Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A native Help window (`⌘?`) where a newcomer can learn AmpX by trying it.

**Architecture:** `HelpWindowController` hosts one `HelpContentView` with six chapter views. Pictures are the app's own module contents with
sample data, scaled and made inert by `HelpStageView`. A part is found in the live view tree, so the same code marks it in the picture
and in the real window (Show Me). The Automix chapter feeds the real waveform and status views from a small pure model.

**Tech Stack:** Swift 6, AppKit, XCTest. Nothing new.

**Spec:** `docs/superpowers/specs/2026-12-23-first-use-design.md` § Step 2. **Look and every text:**
`docs/superpowers/specs/first-use/help-mockup.html` (JS constants `ST`, `X`, `HEAD`, `K`, `ROWS`, `PR`, `OR`, the `djs` cards and `adraw`'s `N`)
and `help.png`. Copy the texts word for word, except where a task says otherwise.

## Global Constraints

- Branch `feature/help`, cut from `feature/practice-decks`. Push only when asked.
- No `Co-Authored-By:` or other attribution in commits. Never `--no-verify`. Never run `swiftformat` by hand.
- Swift 6 strict concurrency; no `!`, `try!` or `as!` outside tests; classes `final`, members `private` unless needed.
- Never edit `AudioPlayerTests`, `PlaybackIntegrationTests` or `AudioGraphTests`. `AudioPlayer.swift` and `PlaylistManager.swift` don't change.
- Nothing in Help changes playback, the playlist or settings. No explanation of "bars".
- Colours, fonts and key faces come from the skin (`docs/BRAND.md`). Invented artist names only, never real ones.
- Never launch the app against the real library.
- Each "Run" step runs the named suites with `xcodebuild test … -only-testing:AmpXTests/<Suite>`, filtered as in `docs/PROCESS.md`.
- New files need no project edit (synchronized folders). Sources go in `Sources/Help/`, tests in `Tests/AmpXTests/`.

## Review Focus

- `Space`, `B`, `L` or `R` pressed while Help is in front, also during a rehearsal: nothing plays, skips, opens or gets marked (Task 1).
- Help last closed on a screen that is now disconnected: it opens centred on the main one (Task 1).
- Arrow keys and `Delete` in the real Playlist while Help shows its sample Playlist: they still act on the real one (Task 2).
- Show Me with the window closed, collapsed or minimized, wider than the sample, or without that part on screen (Task 4).
- Someone using only the keyboard can leave the Keyboard chapter (Task 5).
- Help closed, minimized or on another chapter: no animation keeps running (Task 6).

## Layout

Points, top-left origin. Window 1000 × 652: title bar 0–29 high; chapter keys at x 22, y 44, 172 × 38, 5 apart; "Open Help any time with ⌘?"
at the bottom of that column; the chapter area is (208, 44, 770 × 586). Inside a chapter: 10 between blocks, keys 28 high, 6 apart.

| Chapter | Blocks from the top |
|---|---|
| Start here | three step keys 54 high · picture · text well 92 |
| Explore | window keys 28, `n of m` at the right · picture · text well 112 |
| How Automix works | picture · `PAUSE` 84 wide and a seek slider · text well 104 |
| Keyboard | scope keys 28 · keyboard: five rows of 50, 5 apart, 12 padding · text well |
| Problems | one scrolling well |
| For DJs | four wells, 2 × 2, 10 apart |

Picture scale: Player, Equalizer and Automix 1.5, Playlist 1.27, Library 0.78; Automix chapter 1.55; Start here 1.12, 1.5 and 0.5.

---

### Task 1: A Help window that stays out of the player's way

**Files:**
- Create: `Sources/Help/HelpChapter.swift`, `HelpWindowController.swift`, `HelpContentView.swift` (chapter keys, `HelpHeaderView`),
  `HelpText.swift` (wrapping `NSTextField` in the skin font)
- Modify: `Sources/AmpXApplicationController.swift`, `Sources/Utilities/AmpXMenuBuilder.swift`, `Sources/Utilities/AmpXKeyRouter.swift`,
  `Sources/Windows/AmpXHostCoordinator.swift` (`closeKeyModule`)
- Test: create `HelpWindowTests.swift`; modify `AmpXMenuBuilderTests.swift`

**Interfaces:**
- Produces:
  - `enum HelpChapter: Int, CaseIterable { case start, explore, automix, keyboard, problems, djs; var title: String }`
  - `class HelpChapterView: AmpXDrawingView` with overridable `func begin()`, `func end()` (stop everything that moves),
    `func handleKey(_ event: NSEvent) -> Bool` (default false) and `var focusView: NSView?`
  - `HelpContentView.chapter: HelpChapter`, `show(_:)`, `chapterView: HelpChapterView`
  - `HelpWindowController(skin:hosts:audioPlayer:playlistManager:)`, `show(_ chapter: HelpChapter?)`, `content`, `onClose`
  - `AmpXApplicationController.showHelp(_:)` and `helpWindow: HelpWindowController?`, released on close like `decksWindow`
- Until its task is done, a chapter is an empty `HelpChapterView`, and Keyboard Shortcuts still opens the old window.

- [ ] **Step 1: Write the failing tests**

```swift
// HelpWindowTests
func testOpensAtStartHereAndReopensAtTheOpenChapter()  // show(nil) → .start; show(.problems); show(nil) → still .problems; close, showHelp → .start
func testPlainKeysNeverReachThePlayer() {
    // Space 49, X 7, B 11, L 37, R 15, G 5, ↑ 126, ⇧L; MockAudioPlayer, spy playlist, and a rehearsal that is on
    XCTAssertNotNil(AmpXKeyRouter.handle(event, window: help, …), "not consumed by the router")
    XCTAssertTrue(help.contentView!.performKeyEquivalent(with: event), "not left for the menu")
    // no call on the audio player, playlist or rehearsal
}
func testCommandKeysStillReachTheMenu()       // outside the Keyboard chapter performKeyEquivalent(⌘L) == false
func testEscapeAndCommandWCloseHelpOnly()     // window hidden, helpWindow nil, terminate not called
func testReturnAndSpacePressTheFocusedKey()   // focus PROBLEMS, Return → chapter .problems; the same with Space
func testTabWalksTheChapterKeysAndTheChapter()
func testASavedPlaceOffEveryScreenIsCentred() // frame (90000, 90000) → inside a visibleFrame
func testMinimizeActsOnHelpAndCollapseIsOff() // like the Decks window
// AmpXMenuBuilderTests
// Help menu: ["AmpX Help", "Keyboard Shortcuts"]; the first is "?" with .command. The Player's menu lists both.
```

- [ ] **Step 2: Run** `HelpWindowTests`, `AmpXMenuBuilderTests`. Expected: build fails, `HelpWindowController` not found.
- [ ] **Step 3: Implement.** `AmpXHostWindow` with `[.borderless, .miniaturizable]`, dark appearance, `setFrameAutosaveName("AmpX.Help")`.
  `HelpHeaderView` draws the brand glyph, gold rules, `AmpX HELP` and a close key like `AmpXModuleHeaderView`, and drags with `performDrag(with:)`.
  `yieldsKeys(to:)` also returns true for Help. `performKeyEquivalent` offers the event to the chapter first, then handles Esc, Tab, Return and
  Space, then swallows anything without `⌘` or `⌃`. `closeKeyModule` closes Help directly: `performClose` only beeps on a borderless window.
  Generalize `keyDecksWindow` to the key Decks or Help window.
- [ ] **Step 4: Run** both suites plus `AmpXKeyRouterTests`, `DecksWindowTests`, `AmpXHostCoordinatorTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(help): add the Help window with its chapters`

### Task 2: The app's own windows as pictures

**Files:**
- Create: `Sources/Help/HelpSamples.swift`, `HelpStageView.swift`
- Modify: `Sources/Modules/Playlist/PlaylistModuleContent.swift` (`updateEmptyView`), `Sources/Modules/Automix/AutomixModuleContent.swift`
  (`show(_ settings:)` becomes internal)
- Test: create `HelpSamplesTests.swift`

**Interfaces:**
- Produces:
  - `HelpSamples(skin:audioPlayer:playlistManager:)` with `func module(_ id: AmpXModuleID) -> AmpXModuleView` (`.player`, `.equalizer`,
    `.playlist`, `.library`, `.automix`), laid out at 490 × 224, 490 × 224, 490 × 305, 980 × 458 and 490 × 255.
    `static let playing, idle: PlayerReferencePresentation`; `static let tracks, noTracks: PlaylistReferencePresentation`
  - `HelpStageView(module: AmpXModuleView, scale: CGFloat, clickable: [NSView] = [])`: frame is size × scale, bounds the module's size;
    `hitTest` returns only `clickable` views; hidden from VoiceOver except those

Samples: the 14 invented tracks of the mockup's Library picture (artists Luna Vale, Mar Azul, The Kites, Ferro, Ada Finch, Rio Santos, Nova Park),
the first 7 of them in the Playlist with the fourth playing; the Library follows its selection, Luna Vale – Night Drive.

- [ ] **Step 1: Write the failing tests**

```swift
func testSamplesNeverTouchTheRealThings() {
    // Build and show all five, then compare: playlistManager.tracks, currentIndex, shuffle, repeat; audioPlayer volume, balance, EQ;
    // UserDefaults.standard.dictionaryRepresentation() for keys of the app: all unchanged
}
func testTheRealPlaylistKeepsTheKeyboard() {
    // real PlaylistModuleContent visible; build the sample; AmpXPlaylistKeyboard.moveSelection(by: 1) moves the real selection.
    // Release the sample: still true.
}
func testClicksDontReachThePicture()          // hitTest at Play, ADD and FOLDERS → nil; at a view in `clickable` → that view
func testEmptySamplePlaylistShowsHowToAddMusic()  // noTracks: emptyView visible although the real playlist has tracks; tracks: hidden
func testLibrarySampleFillsIn() async         // 14 rows; sidebar shows Night Drive and matches; nothing read from LibraryController
```

- [ ] **Step 2: Run** the suite. Expected: build fails, `HelpSamples` not found.
- [ ] **Step 3: Implement.** Use the live audio player and playlist with `referencePresentation`; they are only observed. Never call
  `setEffectivelyVisible` on the sample Playlist: that takes over `AmpXPlaylistKeyboard`. The Library gets an in-memory
  `LibraryBrowserServices` and throwaway `UserDefaults`, controller and audio player nil. An empty `referencePresentation.rows` shows `emptyView`.
- [ ] **Step 4: Run** `HelpSamplesTests`, `PlaylistEmptyViewTests`, `AmpXReferenceRenderingTests`, `AutomixDisplayTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(help): draw the real windows with sample music`

### Task 3: Explore

**Files:**
- Create: `Sources/Help/HelpPart.swift` (the 55 parts), `HelpExploreView.swift`
- Test: create `HelpExploreTests.swift`

**Interfaces:**
- Consumes: `HelpSamples.module(_:)`, `HelpStageView`, `HelpChapterView`
- Produces:
  - `struct HelpPart { let name, text: String; let keys: [String]; let locate: @MainActor (AmpXModuleView) -> CGRect? }`, with
    `static func parts(of id: AmpXModuleID) -> [HelpPart]` and `static let windows: [AmpXModuleID]`
  - `HelpExploreView.show(_ window: AmpXModuleID, part: Int)`, `selected: (window: AmpXModuleID, part: Int)`

`locate` finds the live control and returns its rect in the module's coordinates, nil when it is hidden. Helpers: by accessibility label (one or
several, united), by view type, by key path into a content's views, and the title bar without its keys. No copied coordinates.

- [ ] **Step 1: Write the failing tests**

```swift
func testEveryPartIsFoundInItsPicture() {
    XCTAssertEqual(HelpPart.windows.map { HelpPart.parts(of: $0).count }, [18, 7, 10, 11, 9])
    // each locate(module) is non-nil, at least 14 × 14 and inside the module; names are unique in a window
}
func testEveryPartIsFoundInTheRealWindow()    // the same with an AmpXHostCoordinator's module views, Playlist 700 wide, Library 1300 × 700
func testClickingAPartShowsItsTextAndKeys()   // click Previous → "Previous", "Plays the track before this one.", ["Z"], "4 of 18"
func testArrowsAndNextWalkTheParts()          // → from 18 wraps to 1; ← from 1 to 18; ▶ and ◀ the same
func testLongestTextFits()                    // for all 55 parts the text ends above the well's bottom edge
func testVoiceOverReadsEachPart()             // 18 buttons: label = name, help = text and keys; the selected one says so
```

- [ ] **Step 2: Run** the suite. Expected: build fails, `HelpPart` not found.
- [ ] **Step 3: Implement.** One button per part over the stage. The chosen part keeps its brightness under a gold outline; the rest of the picture is
  covered with #060A14 at 66%. Hover shows only the outline.
- [ ] **Step 4: Run** `HelpExploreTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(help): explain every part of each window`

### Task 4: Show Me

**Files:**
- Create: `Sources/Help/HelpOutlineView.swift`
- Modify: `Sources/Windows/AmpXHostCoordinator.swift`, `Sources/AmpXApplicationController.swift` (`findInLibrary` uses `reveal`),
  `Sources/Help/HelpExploreView.swift`
- Test: create `HelpShowMeTests.swift`

**Interfaces:**
- Produces: `AmpXHostCoordinator.reveal(_ id: AmpXModuleID) -> AmpXModuleView?` (unminimizes, reopens, expands, makes key and front);
  `HelpOutlineView.show(_ part: HelpPart, in module: AmpXModuleView)`; `HelpWindowController.showMe(_ window: AmpXModuleID, _ part: HelpPart)`

- [ ] **Step 1: Write the failing tests**

```swift
func testShowMeOpensAClosedOrCollapsedWindow()   // Library closed; Playlist collapsed: open, expanded, key, one outline each
func testShowMeBringsBackAMinimizedPlayer()
func testOutlineFollowsAWiderPlaylist()          // at 700 wide the outline equals LIST OPTS' real frame, padded 3
func testAPartThatIsNotShownOutlinesTheWindow()  // Automix showing its setup steps, part "The two tracks" → the module's bounds
func testOutlineGoesByItselfAndNeverTakesClicks()// hitTest nil; gone after 4 s (injected duration), on a second Show Me, and when Help closes
func testShowMePressesNothing()                  // for all 55 parts: playback, playlist, EQ and Automix settings unchanged
```

- [ ] **Step 2: Run** the suite. Expected: build fails, `reveal` not found.
- [ ] **Step 3: Implement.** The gold outline pulses at 1 s; with Reduce Motion it stands still.
- [ ] **Step 4: Run** `HelpShowMeTests`, `AmpXHostCoordinatorTests`, `AmpXMenuBuilderTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(help): show a part in the real window`

### Task 5: Keyboard, instead of the Keyboard Shortcuts window

**Files:**
- Create: `Sources/Help/HelpShortcut.swift` (table and key layout), `HelpKeyboardView.swift`
- Delete: `Sources/Windows/AmpXShortcutsWindow.swift`
- Modify: `Sources/AmpXApplicationController.swift` (`showKeyboardShortcuts` opens this chapter), `Tests/AmpXTests/AmpXMenuBuilderTests.swift`
- Test: create `HelpKeyboardTests.swift`

**Interfaces:**
- Produces:
  - `struct HelpShortcut { enum Scope: CaseIterable { case anywhere, playlist, library, rehearsal, decks }; let scope: Scope;
    let modifiers: NSEvent.ModifierFlags; let keyCode: UInt16; let short, action: String }`, `static let all: [HelpShortcut]`
  - `struct HelpKeyboardKey { let label: String; let keyCode: UInt16; let width: CGFloat }`, `static let rows: [[HelpKeyboardKey]]`
  - `HelpKeyboardView.scope`, `modifiers`, `keyCode`, `press(_ keyCode: UInt16)`

Beyond the mockup's table: Anywhere gets `⇧⌘/` ("Help", "Open Help"). In Decks, `⇧` ("SHIFT", "The console's SHIFT") and `⌥` ("Keys", "Show every
control's key while held") are keys of their own, as in today's window. Keys go by position, as AmpX itself reads them.

- [ ] **Step 1: Write the failing tests**

```swift
func testTableMatchesTheApp() {
    // .decks: exactly DecksKeyMap.bindings' key codes, plus ⇧ and ⌥
    // .playlist and .library: AmpXKeyRouter.route with that module focused is .playlist / .library
    // .rehearsal G and R: AmpXKeyRouter.rehearsalMark is .good / .practise
    // .anywhere: route is .global, or moduleCommand, playerCommand or a main menu item has it
    // back the other way: every AmpX item with a key in the main menu (not Edit's text commands, Hide, Quit) is in the table
}
func testEveryShortcutIsOnTheDrawnKeyboard()     // its keyCode is in `rows`; its short label fits its key
func testPressingLightsTheKeyAndListsEveryUse()  // B → "Next track", "Next pair"; ⌘ held + L → Library's row is the lit one
func testCommandKeysOnlyLightUp()                // ⌘L, ⌘S, ⌘D swallowed, no menu action; ⌘W, ⌘M, ⌘Q, ⌘H and ⌘? are not
func testTheKeyboardIsNoTrap()                   // Tab lights ⇥ and moves focus to the first scope key; there Return presses it
func testKeysOffThePictureDoNothing()            // F5 and the ISO § key: no change, no beep
func testKeyboardShortcutsOpensThisChapter()     // replaces the old window's assertions
```

- [ ] **Step 2: Run** `HelpKeyboardTests`, `AmpXMenuBuilderTests`. Expected: build fails, `HelpShortcut` not found.
- [ ] **Step 3: Implement.** The keyboard view is the chapter's `focusView`; `flagsChanged` shows held modifiers, clicking one keeps it held. Keys with
  an action look raised, the rest flat and muted; the chosen one is green, held modifiers gold.
- [ ] **Step 4: Run** both suites plus `AmpXKeyRouterTests`, `DecksKeyMapTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(help): replace the shortcuts window with a keyboard to try`

### Task 6: How Automix works

**Files:**
- Create: `Sources/Help/HelpAutomixDemo.swift` (pure), `HelpAutomixView.swift`
- Test: create `HelpAutomixTests.swift`

**Interfaces:**
- Consumes: `HelpSamples.module(.automix)`, `HelpStageView(clickable:)`
- Produces: `struct HelpAutomixDemo { var bars = 16; var transition = TransitionStyle.bassSwap; private(set) var position = -3.0;
  mutating func advance(by seconds: Double); mutating func move(to fraction: Double); mutating func step(); var fraction: Double;
  var clock: MixClock; var caption: (title: String, text: String) }`. `position` is in bars from the start of the mix, −4 … bars + 4.

Night Drive at 127.0 BPM into Skyline at 128.0, both 8A, 400 s, the mix at bar 160. A blend takes 11 s here whatever its length. After it, Skyline
plays and eases back to its own tempo with Static Bloom planned next.

- [ ] **Step 1: Write the failing tests**

```swift
func testTheRealReadoutFollowsTheDemo() {
    // AutomixReadout(clock:) at −2: "MIX IN", "16 BARS · BASS SWAP"; at 5.2: "BASS SWAP IN", "MIXING · BAR 6 OF 16",
    // "TEMPO MATCHED 128.0 → 127.0"; at 12: "MIX ENDS IN"; at 17: "BACK TO ITS OWN TEMPO", now "Nova Park - Skyline"
}
func testCaptionsFollowTheMix()          // the mockup's five Bass Swap titles in order, and "Both tracks fade together" for Crossfade
func testBlendTakesElevenSecondsAndRepeats()  // for 8, 16 and 32: advance(11) from 0 → bars; past bars + 4 it starts at −4
func testTheKeysChangeTheMixHereOnly()   // 32 and CROSSFADE pressed: demo changed, keys lit, real AutomixSettingsStore unchanged; ON, AUTO-ADD, MIX NOW inert
func testReduceMotionStandsStill()       // starts at 0.3 of the blend, no display link; the key says NEXT STEP and moves a quarter
func testNothingRunsOutOfSight()         // display link stopped after end(), window close, minimize and PAUSE
```

- [ ] **Step 2: Run** the suite. Expected: build fails, `HelpAutomixDemo` not found.
- [ ] **Step 3: Implement.** `HelpAutomixView` holds one `AmpXContinuousView` whose tick advances the demo and calls `show(_:at:)` on the real waveform
  and status views. Their `WaveformStore` returns made-up kicks and hats, as in `AutomixDisplayTests`. The blend and transition keys get
  the demo's actions. The slider uses the seek artwork; dragging it pauses.
- [ ] **Step 4: Run** `HelpAutomixTests`, `AutomixDisplayTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(help): show how Automix blends two tracks`

### Task 7: Start here

**Files:**
- Create: `Sources/Help/HelpStartView.swift`
- Test: create `HelpStartTests.swift`

**Interfaces:**
- Consumes: `HelpSamples`, `HelpStageView`, `HelpContentView.show(_:)`
- Produces: `HelpStartView.step: Int` (0…2), `show(step:)`

1. A folder and an empty Playlist. The folder drops itself once (0.7 s wait, 1.5 s glide), or people drag it; Return on it also drops it.
2. An idle Player with Play outlined. It is pressed once by itself after 1.9 s, or by the user; the picture then shows `HelpSamples.playing`.
3. Small Player, Equalizer and Playlist, with Library and Automix hidden. `EQ`, `PL`, `LIB` and `automix`, on the picture or as four keys, show and hide
   them, and the Player's lamps follow.

- [ ] **Step 1: Write the failing tests**

```swift
func testDraggingTheFolderFillsThePlaylist()   // released outside → back to its place; over the Playlist → sample tracks and the new title
func testTheDemoRunsOnceAndStopsWhenTouched()  // injected clock: filled after 2.2 s; mouse down on the folder cancels it
func testPlayStartsThePictureOnly()            // picture shows playing; MockAudioPlayer has no calls
func testTheFourKeysShowAndHide()              // EQ hides, LIB shows; the Player's reference and lamps match
func testNextLeadsToExplore()                  // NEXT ▶, NEXT ▶, EXPLORE ▶ → chapter .explore
func testReduceMotionWaitsForTheUser()         // nothing moves; dragging and clicking still work
func testARealFileIsNotAccepted()              // a Finder drag over Help: registeredDraggedTypes is empty everywhere
```

- [ ] **Step 2: Run** the suite. Expected: build fails, `HelpStartView` not found.
- [ ] **Step 3: Implement.** `end()` cancels the running demo. The folder is drawn in code, as in the mockup.
- [ ] **Step 4: Run** `HelpStartTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(help): teach the first three steps`

### Task 8: Problems and For DJs

**Files:**
- Create: `Sources/Help/HelpProblemsView.swift`, `HelpDJsView.swift`
- Test: create `HelpProblemsTests.swift`

**Interfaces:**
- Consumes: `HelpWindowController.showMe(_:_:)`, `HelpKeyboardView.scope`, `HelpContentView.show(_:)`
- Produces: `struct HelpAnswer { let question, answer: String }`, `static let problems` (6), `static let automixMessages` (8)

- [ ] **Step 1: Write the failing tests**

```swift
func testEveryOrangeMessageIsExplained() {
    // for each CrossfadeReason case, with .playing and .next: AutomixReadout's detail contains exactly one automixMessages question
}
func testQuestionsOpenAndClose()        // closed at first; click or Return opens; VoiceOver: disclosure triangle with its state
func testTheListScrollsToTheEnd()       // all 14 open: the last answer can be scrolled into view, also by focus
func testCardKeysLeadToTheRightPlace()  // SHOW ME → FOLDERS, Automix's ON; HOW IT WORKS → .automix; ITS KEYS → .rehearsal, .decks
func testCardTextsFit()
```

- [ ] **Step 2: Run** the suite. Expected: build fails, `HelpAnswer` not found.
- [ ] **Step 3: Implement** with an `NSScrollView` around the answers and `AmpXScrollbar` beside it.
- [ ] **Step 4: Run** `HelpProblemsTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(help): answer common problems and guide DJs`

### Task 9: Written guide and final checks

**Files:**
- Modify: `USAGE.md` (a line at the top about `⌘?`; the two mentions of Keyboard Shortcuts now say the keyboard can be tried), `README.md`
  (one line), the design's status line

- [ ] **Step 1:** Render each chapter at 2× in a throwaway test, as `AmpXReferenceRenderingTests` does, and compare with `help.png`. Fix differences
  that aren't the real controls drawing themselves. Put the pictures side by side for the user, then delete the test.
- [ ] **Step 2:** Add `testClosingFreesEverything` to `HelpWindowTests`: show all six chapters, close Help, and weak references to its
  content, the five sample modules and the demo are nil. Fix what keeps them alive.
- [ ] **Step 3: Run** `./scripts/run-tests.sh` and `./scripts/lint-swift.sh`. Expected: no failures, no new lint findings, coverage of `Sources/Help` at least 80%.
- [ ] **Step 4: Commit** `docs(help): mention Help in the guide and README`

By hand, by the user, in the running app: `⌘?` on their keyboard layout, Show Me next to docked windows, and VoiceOver through one chapter.
