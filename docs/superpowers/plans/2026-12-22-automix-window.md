# Automix Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A docked Automix window that shows the next mix and lets the user control it, with MIX NOW, better AUTO picks, a light in the Player and a short manual.

**Architecture:** The planner in `Sources/DJ/` returns the reason for a plain crossfade with the plan. `AutomixCoordinator` publishes one `AutomixStatus` value. Two pure types turn it and a playback clock into text (`AutomixReadout`) and geometry (`AutomixPicture`). The views draw those and decide nothing themselves.

**Tech Stack:** Swift 6 (complete strict concurrency), AppKit, AVFoundation, Accelerate, XCTest. No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-22-automix-window-design.md`. Look: `automix-window/mockup.png` and `automix-window/collapsed.png` beside it. The clickable mockup is `.superpowers/mockups/automix-window-2.html` (not in git); its `<script>` holds the exact drawing order, colours and coordinates.

## Global Constraints

- Work in `.worktrees/automix-window` on `feature/automix-window`. New files need no Xcode project edit (synchronized folders).
- With Automix off or the window closed, playback is unchanged. Never edit `AudioPlayerTests`, `PlaybackIntegrationTests` or `AudioGraphTests`.
- Unchanged values: ±6% limit, 6 s plain crossfade, prepare 10 s, freeze 5 s and arm 1 s before the mix-out.
- Outside tests: no `!`, `try!` or `as!`; every new `nonisolated(unsafe)` or `@unchecked Sendable` says why it is safe.
- Window: 490 × 255 pt, title `AUTOMIX`. Colours: playing `skin.green`, next `#4FA8FF`, swap marker `#FFB000`, warning `skin.orange`.
- Swift formatting is automatic. Never run `swiftformat`, never `--no-verify`, never add `Co-Authored-By:`. Push only when the user asks.
- `docs/superpowers` is git-ignored: add new files there with `git add -f`.
- Never launch the app against the user's library. Views are checked with offscreen renders in tests.
- **Run suites** (called `T <Suite>…` below), one `-only-testing` per suite. This Xcode prints `' failed on`:
  `xcodebuild test -project AmpX.xcodeproj -scheme AmpX -destination "platform=macOS,arch=$(uname -m)" -only-testing:AmpXTests/<Suite> 2>&1 | grep -E "error: |' failed |TEST (SUCCEEDED|FAILED)"`

## Review Focus

1. **The saved layout predates the window:** it must open closed, not appear at the next launch. Task 6.
2. **MIX NOW and the next track is slow to load, removed or replaced:** the mix joins late in time, or plans again; never silence. Task 3.
3. **The bass swap makes the next track the live one mid-mix:** the picture and the countdown must not jump. Tasks 4 and 5.
4. **Settings changed while paused:** the window shows the new plan at once, though the coordinator doesn't tick. Task 4.
5. **The next track's file can't be read:** its lane stays empty, and the rest works. Task 5.

---

### Task 1: Reasons for a plain crossfade

**Files:**
- Modify: `Sources/DJ/MixPoints.swift`, `Sources/DJ/AutomixLibrary.swift`
- Test: `MixPointsTests`, `AutomixLibraryTests`

**Interfaces:**
- Produces:
  - `enum CrossfadeReason: Equatable, Sendable { case notInLibrary(Side), missing(Side), djSet(Side), noGrid(Side), changesTempo(Side), tooShort(Side), tempoTooFar(percent: Double), tooLate(bars: Int) }` with `enum Side { case playing, next }`, in `MixPoints.swift`.
  - `MixPlan` gains `var reason: CrossfadeReason? = nil`, set exactly when `kind == .crossfade`.
  - `AutomixTrack` gains `var source = Source.library`, with `enum Source { case library, missing, outside }`. `AutomixTrack.unknown(duration:source:)` defaults to `.outside`.
  - `LibraryEngineAutomixLibrary.track` returns `.missing` for a row that exists but is unavailable.

- [ ] **Step 1: Write the failing tests** in `MixPointsTests`, one assertion on `plan(...)?.reason` each:

| Test | Setup | Expected |
|---|---|---|
| `testReasonNotInLibrary` | B `.unknown(duration: 300)` | `.notInLibrary(.next)` |
| `testReasonMissing` | A `.unknown(duration: 300, source: .missing)` | `.missing(.playing)` |
| `testReasonClasses` | B `.set`, `.changing`, `.noGrid` in turn | `.djSet(.next)`, `.changesTempo(.next)`, `.noGrid(.next)` |
| `testReasonTempoTooFar` | A 128, B 140 | `.tempoTooFar(percent:)` = +9.375, accuracy 0.01: B's tempo against A's |
| `testReasonTooShort` | A 20 s; then B 15 s | `.tooShort(.playing)`; `.tooShort(.next)` |
| `testReasonTooLate` | position 1 s past the mix-out, blend 16 | `.tooLate(bars: 16)` |
| `testPlayingTrackComesFirst` | A `.set`, B `.unknown` | `.djSet(.playing)` |
| `testBeatmatchedHasNoReason` | 128 and 128 | `nil` |

  In `AutomixLibraryTests`, `testUnavailableRowIsMissing`: a row with `isAvailable == false` gives `track.source == .missing`, and an unknown URL gives `.outside`.
- [ ] **Step 2: Run** `T MixPointsTests AutomixLibraryTests`. Expected: compile errors for `reason` and `source`.
- [ ] **Step 3: Implement.** Make `beatmatched` return `Result<MixPlan, CrossfadeReason>` (`CrossfadeReason: Error`), so a failed match always names its cause. For one track the order is source, set, grid, changing. A track with a class that mixes but no grid is `.noGrid`.
- [ ] **Step 4: Run** the same suites. Expected: TEST SUCCEEDED.
- [ ] **Step 5: Commit** `feat(dj): say why a mix is a plain crossfade`.

### Task 2: AUTO-ADD picks

**Files:**
- Modify: `Sources/DJ/MixesWell.swift`, `Sources/DJ/AutomixSettings.swift`, `Sources/DJ/AutomixLibrary.swift`, `Sources/DJ/AutomixCoordinator.swift`, `Sources/AmpXApplicationController.swift`, `Sources/Utilities/AmpXMenuBuilder.swift`, `Sources/Utilities/AmpXMenuCatalog.swift`, `Sources/Modules/Library/LibraryModuleContent.swift` (and `LibraryAutomixLink`), `Tests/AmpXTests/MockAutomixDeck.swift`
- Test: `MixesWellTests`, `AutomixSettingsTests`, `AutomixCoordinatorTests`, `AmpXMenuBuilderTests`, `AmpXMenuCatalogTests`, `LibraryModuleContentTests`

**Interfaces:**
- Produces: `AutomixLibrary.pool() async -> [LibraryRow]` (available rows, whole library). `MixesWell.nextPick` keeps its signature.
- Removes: `PickPool`, `AutomixSettings.pickFrom`, `AutomixSettingsStore.pickFilter` and its key, `LibraryAutomixLink.settings`, `chooseAutomixPickFrom`, and `LibraryIndex.rows(matching:)` if nothing else uses it. Delete `testPickFilterRoundTrip` and the two Library filter tests in `LibraryModuleContentTests` § Automix.

- [ ] **Step 1: Write the failing tests** in `MixesWellTests` (reference 128 BPM, 8A, Techno):
  - `testPickPrefersGenreThenKeyThenTempo`: pool `sameGenre` (131, 9A, `techno`), `otherGenre` (128, 8A, House), `closest` (128, 3B, Techno). Picks `sameGenre`; without it `otherGenre`; without both `closest`.
  - `testPickClosestTempoInsideGroup`: `far` (126, 8A, Techno) and `near` (128.5, 9A, Techno) → `near`.
  - `testPickWithoutReferenceGenre`: genre `nil`; `a` (130, 8A, nil) and `b` (128, 8A, House) → `b`.
  - `testPickOutsideWindowIsLastResort`: only `x` (150, 8A, Techno) → `x`.

  In `AutomixCoordinatorTests`, replace the `poolRequests` assertion with a count of 1. In the menu tests, expect no **Pick From** group and the title `Auto-Add Tracks When the Playlist Ends`. In `AutomixSettingsTests`, `testOldSettingsStillLoad`: stored JSON with a `pickFrom` key keeps `enabled == true` and `blendBars == 32`.
- [ ] **Step 2: Run** the six suites. Expected: the new pick tests fail; the menu tests fail on the title.
- [ ] **Step 3: Implement**, then `grep -rn "pickFrom\|PickPool\|pickFilter\|Pick From" Sources Tests` finds only the old-settings test.
- [ ] **Step 4: Run** the six suites. Expected: TEST SUCCEEDED.
- [ ] **Step 5: Commit** `feat(dj): AUTO picks stay in the genre and drop Pick From`.

### Task 3: MIX NOW

**Files:**
- Modify: `Sources/DJ/MixPoints.swift`, `Sources/DJ/AutomixCoordinator.swift`, `Sources/AmpXApplicationController.swift`, `Sources/Utilities/AmpXMenuBuilder.swift`, `Sources/Utilities/AmpXMenuCatalog.swift`
- Test: `MixPointsTests`, `AutomixCoordinatorTests`, `AudioPlayerTransitionTests`, `AmpXMenuBuilderTests`, `AmpXMenuCatalogTests`

**Interfaces:**
- Consumes: `CrossfadeReason` (Task 1).
- Produces:
  - `MixPoints.planNow(outgoing:incoming:outgoingRate:outgoingPosition:settings:) -> MixPlan?`, with the parameter types of `plan`, and `static let nowLead = 2.0` (seconds of playback).
  - `AutomixCoordinator.canMixNow: Bool` and `func mixNow() async`.
  - `PlaybackItem.mixNow = "Mix Now"`, after Automix Options. It calls `mixNow(_:)` on the application controller and is enabled when `canMixNow`.

- [ ] **Step 1: Write the failing planner tests** (128 BPM, bar 1.875 s, A 375 s, content end at bar 200):
  - `testNowStartsAtNextBarTwoSecondsAway`: position 10 → `outgoingStart` 13.125 (bar 7), `blendBars` 16.
  - `testNowCountsPlaybackSeconds`: position 10, rate 1.05 → still at least 2 s of playback away: 13.125.
  - `testNowShortensBlendToFit`: blend 32, position at bar 176.5 → starts at bar 178, 16 bars. At bar 188.5 → bar 190, 8 bars.
  - `testNowTooCloseToEndCrossfades`: position at bar 194 → `.crossfade`, `.tooLate(bars: 8)`, starts 2 s later.
  - `testNowUnmatchedCrossfades`: B unknown, position 10 → `.crossfade`, start 12, length 6, `.notInLibrary(.next)`.
- [ ] **Step 2: Write the failing coordinator tests:**
  - `testMixNowPreparesAtOnceAndArms`: at 100 s, `mixNow()` prepares B with the bar-55 plan (103.125 s); it arms once within 1 s of it.
  - `testMixNowReplacesPreparedPlan`: at 321 s (B already prepared for 330), `mixNow()` cancels once and prepares 324.375.
  - `testMixNowForgottenAfterPauseSeekStopOrTrackChange`: each in turn before the start. The next prepared plan is the normal one, at 330 s.
  - `testMixNowReplansWhenNextIsRemoved`: remove B with C queued more than 5 s before the start → C is prepared.
  - `testMixNowWithSlowLoadArmsLate`: with `completesAsynchronously`, B finishes loading 0.5 s after the planned start → it arms at once with the same plan, and `DeckSync.start` brings B in where it should be by then.
  - `testCanMixNow`: false when off, paused, without a next track, 4 s before the mix-out, armed, blending, and after `mixNow()`; true otherwise.
- [ ] **Step 3: Write the failing audio test** `testMixNowKeepsKicksTogether` in `AudioPlayerTransitionTests`, using `ClickTrack` and `ClickRecorder` as `testPauseMidBlendKeepsBeatsTogether` does: 128 against 125 BPM, a `planNow` plan prepared and armed while A plays, every gap under 4 ms.
- [ ] **Step 4: Run** the five suites. Expected: compile errors for `planNow`, `canMixNow` and `mixNow`.
- [ ] **Step 5: Implement.** Share the body of `beatmatched`, taking the start bar and end bar as inputs. The coordinator keeps `manual: (plan: MixPlan, nextTrackID: UUID)?`, and `planNext` uses that plan instead of calling `MixPoints.plan` while the next track is the same. Clear it in `trackChanged`, `liveTrackStarted`, `onTransitionCancelled`, `enabledChanged(false)`, and in `tick` when the deck isn't playing.
- [ ] **Step 6: Run** the five suites. Expected: TEST SUCCEEDED.
- [ ] **Step 7: Commit** `feat(dj): start the next mix now`.

### Task 4: Status and text

**Files:**
- Create: `Sources/DJ/AutomixStatus.swift`, `Sources/DJ/AutomixReadout.swift`, `Tests/AmpXTests/AutomixReadoutTests.swift`
- Modify: `Sources/DJ/AutomixCoordinator.swift`
- Test: `AutomixCoordinatorTests`

**Interfaces:**
- Consumes: `MixPlan.reason` (Task 1), `canMixNow` (Task 3), `MixesWell.keyRelation`.
- Produces:
  - ```swift
    struct AutomixStatus: Equatable, Sendable {
        enum Phase: Equatable, Sendable { case stopped, off, lastTrack(autoAdd: Bool), planned, mixing }
        struct Deck: Equatable, Sendable {
            let trackID: UUID; let url: URL?; let title: String   // "Artist - Title"
            let bpm: Double?; let camelot: String?; let grid: MixGrid?; let duration: Double
        }
        var phase = Phase.stopped
        /// The track on top: until the blend ends this is A, also after the bass swap made B live.
        var now: Deck?
        var next: Deck?
        var plan: MixPlan?
        /// 0…1 through the return to the track's own tempo; nil when not easing.
        var easing: Double?
        var canMixNow = false
    }
    ```
  - `AutomixCoordinator.status: AutomixStatus` (`private(set)`), and `var isShown = false`: set by the window. While it is true and Automix is off, the coordinator still looks up both tracks for display.
  - `struct MixClock: Equatable, Sendable { let status: AutomixStatus; let liveTrackID: UUID?; let fileTime: Double; let rate: Double }` with `var mixTime: Double`: seconds of playback since the mix-out, negative before it. If A is live, `(fileTime − outgoingStart) / rate`; if B is, `(fileTime − incomingStart) / rate`. Without a plan it counts from A's end.
  - `struct AutomixReadout: Equatable { let label: String; let seconds: Int?; let line: String; let detail: String; let cells: Int; let filled: Double; let swapCell: Int?; let lamp: Lamp; let lampText: String; let isWarning: Bool; init(clock: MixClock) }`, with `enum Lamp { case off, on, warning }`.

- [ ] **Step 1: Write the failing readout tests.** One test per row of the spec's Status table with its exact strings, one per row of the Reasons table, and:
  - `testMixTimeContinuousAcrossSwitch`: A at its switch time, then B at the matching file time, differ by less than 1 ms (rates 1 and 127/128).
  - `testCountdownRoundsUp`: `mixTime` −61.2 → `seconds` 62; −0.3 → 1.
  - `testMixingCountsBars`: bar 5.7 of 16 → `MIXING · BAR 6 OF 16`, `filled` 5.7, `swapCell` 8.
  - `testKeyDetail`: 8A→8A `SAME KEY`, 8A→9A `KEY +1`, 8A→8B `RELATIVE KEY`, 2A→7B `2A → 7B`, unknown key: no key part.
  - `testTempoDetailUsesMinusSign`: `NEXT TEMPO −0.8%` (U+2212).
  - `testEasingFillsCells`: `easing` 0.25 → 16 cells, `filled` 4, `swapCell` nil.
  - `testCrossfadeStyleHasNoSwap`: label `MIX ENDS IN` throughout, `swapCell` nil.
- [ ] **Step 2: Write the failing coordinator tests:**
  - `testStatusPlanned`: at 100 s: `.planned`, titles, plan at 330 s, `canMixNow`.
  - `testStatusKeepsOutgoingOnTopUntilBlendEnds`: after the switch `now` is still A; after `isBlending` turns false it is B and `next` is C.
  - `testStatusFollowsSettingsWhilePaused`: paused, set blend 32 → `status.plan?.blendBars == 32` without a tick.
  - `testFrozenMixIgnoresSettings`: 4 s before the mix-out, set blend 32 → still 16.
  - `testStatusOffWithWindow`: off and `isShown` → `.off` with both titles. Off and not shown → no library request.
  - `testStatusStopped`: no current track, or not playing and `isPaused == false` → `.stopped`. Paused keeps the last status.
  - `testStatusLastTrack`: AUTO-ADD off → `.lastTrack(autoAdd: false)`; on with an empty pool → `true`.
- [ ] **Step 3: Run** `T AutomixReadoutTests AutomixCoordinatorTests`. Expected: compile errors for the new types.
- [ ] **Step 4: Implement.** Add `isPaused` to `AutomixDeckControlling` and the mock. Keep the running mix (A, B, plan) from arming until `isBlending` turns false or it is cancelled. Update the status at the end of each tick and when settings change; the plan shown is the prepared one once frozen.
- [ ] **Step 5: Run** the same suites. Expected: TEST SUCCEEDED.
- [ ] **Step 6: Commit** `feat(dj): publish what Automix is doing`.

### Task 5: Waveforms, clock and geometry

**Files:**
- Create: `Sources/DJ/WaveformPeaks.swift`, `Sources/DJ/WaveformStore.swift`, `Sources/DJ/AutomixPicture.swift`, `Tests/AmpXTests/WaveformPeaksTests.swift`, `Tests/AmpXTests/WaveformStoreTests.swift`, `Tests/AmpXTests/AutomixPictureTests.swift`
- Modify: `Sources/AudioPlayer.swift`
- Test: `AudioPlayerTransitionTests`

**Interfaces:**
- Consumes: `MixClock` (Task 4), `BlendCurve`.
- Produces:
  - `struct WaveformPeaks: Sendable { static let perSecond = 150; let values: [Float]; let bass: [Float]; let duration: Double; let level: Float; static func compute(url: URL) async throws -> WaveformPeaks; func slice(from: Double, to: Double, columns: Int) -> [Float]; func bassSlice(from:to:columns:) -> [Float] }`. `values`, `duration` and `slice` behave as in `feature/practice-decks` (`git show feature/practice-decks:Sources/Decks/WaveformPeaks.swift`). `bass` is the peak below 150 Hz (fourth-order low-pass); `level` the 99.5th percentile of `values`, for scaling.
  - `@MainActor final class WaveformStore { init(compute: @escaping @Sendable (URL) async throws -> WaveformPeaks = WaveformPeaks.compute); func keep(_ urls: [URL]); func peaks(for url: URL) -> WaveformPeaks? }`. `keep` starts missing ones at `.utility` priority, one at a time, and cancels and drops the rest. A failure is not retried until the URL leaves and returns.
  - `AudioPlayer.liveClock(at hostTime: UInt64) -> (fileTime: Double, rate: Double)?`: `currentTime`'s sample together with the host time it was rendered at, moved forward by the elapsed time × rate. While paused it returns the paused position.
  - `struct AutomixPicture { init(clock: MixClock, width: CGFloat, playheadX: CGFloat); let ahead: Double; func x(mixTime: Double) -> CGFloat; func mixTime(x: CGFloat) -> Double; func fileTime(_ side: CrossfadeReason.Side, mixTime: Double) -> Double?; func gain(_ side:, mixTime:) -> Double; func bassIsCut(_ side:, mixTime:) -> Bool; var beatLines: [(x: CGFloat, isBar: Bool)] }`.
  - `ahead` in seconds: before a mix `1.25 × secondsToMix + 9`; during it `9`; without a plan `70`.

- [ ] **Step 1: Write the failing tests.**
  - `WaveformPeaksTests`: copy the branch's two tests. Add `testBassIsSeparated`: 60 Hz in the first second and 5 kHz in the second, both at 0.8 → bass over 0.7 then under 0.05, values over 0.75 in both. Add `testLongTrackIsQuick`: 8 minutes of 44.1 kHz stereo in under 2 s.
  - `WaveformStoreTests`: `testKeepsOnlyWantedTracks`, `testComputesOneAtATime`, `testUnreadableFileStaysEmpty` (throws once, and `keep` with the same URL doesn't call `compute` again).
  - `AutomixPictureTests`: `testMixStaysInView` (from 300 s to 0 s before the mix, `x(mixTime: 0)` lies between the playhead and `width`); `testAheadIsContinuousAtMixStart` (difference under 0.05 s either side of 0); `testBeatsOfBothTracksShareLines` (128 against 125 BPM: every B beat maps within 0.5 pt of an A beat, mid-mix); `testGainAndBassFollowTheBlend` (equal to `BlendCurve` at 0, ¼, the swap and 1); `testNoBeatLinesFarAway` (none when `ahead > 16`).
  - `AudioPlayerTransitionTests`: `testLiveClockIsSmooth`: over 1 s of playback at rate 1.02, reads 10 ms apart advance by 10.2 ms ± 3 ms, never go back, and stay within 30 ms of `liveEffectiveState()`. `testLiveClockStopsWhilePaused`.
- [ ] **Step 2: Run** the four suites. Expected: compile errors for the new types.
- [ ] **Step 3: Implement.** Use vDSP (`vDSP_biquad`, `vDSP_maxmgv`) per bin: the tests run a debug build, where a per-sample loop misses the 2 s limit.
- [ ] **Step 4: Run** the four suites. Expected: TEST SUCCEEDED.
- [ ] **Step 5: Commit** `feat(dj): waveforms with bass and a smooth playback clock`.

### Task 6: The window and its keys

**Files:**
- Create: `Sources/Modules/Automix/AutomixModuleContent.swift`, `Tests/AmpXTests/AutomixModuleContentTests.swift`
- Modify: `Sources/Modules/AmpXModuleID.swift`, `AmpXModuleState.swift`, `AmpXLayout.swift`, `AmpXLayoutStore.swift`, `AmpXModuleContent.swift` (same folder), `Sources/Theme/AmpXMetrics.swift`, `Sources/Components/AmpXModuleHeaderView.swift`, `Sources/Windows/AmpXHostCoordinator.swift`, `Sources/AmpXApplicationController.swift`, `Sources/Utilities/AmpXKeyRouter.swift`, `Sources/Utilities/AmpXMenuBuilder.swift`, `Sources/Utilities/AmpXMenuCatalog.swift`
- Test: `AmpXLayoutTests`, `AmpXLayoutStoreTests`, `AmpXHostCoordinatorTests`, `AmpXMenuBuilderTests`, `AmpXMenuCatalogTests`

**Interfaces:**
- Consumes: `AutomixCoordinator` (Tasks 3 and 4), `AutomixSettingsStore`.
- Produces:
  - `AmpXModuleID.automix`, last case, title `Automix`; `AmpXMetrics.automixHeight: CGFloat = 255`; in `AmpXModuleState.closed` by default; `ViewPanel.automix = "Automix"` after Library, with `toggleAutomixWindow(_:)`.
  - `AutomixModuleContent(skin:settings:audioPlayer:)` with `var coordinator: AutomixCoordinator?`, set by `AmpXHostCoordinator.automix` when the application controller creates it, as `automixLink` is today.
  - Keys as `AmpXButton`s: `onKey`, `blendKeys` (8, 16, 32), `bassSwapKey`, `crossfadeKey`, `autoAddKey`, `mixNowKey`.

- [ ] **Step 1: Write the failing tests.**
  - `AmpXLayoutTests`: `testAutomixSize` (490 × 255; collapsed as tall as the collapsed Equalizer); `testAutomixDefaultsLeftOfPlayer` (visible width 1600: `maxX == player.minX`, tops equal); `testAutomixDefaultsBelowStackWithoutRoom` (visible width 1200: flush below the Playlist, left edges equal).
  - `AmpXLayoutStoreTests`: `testLayoutBeforeAutomixKeepsItClosed` (a version 2 payload with `"closed": []` and no `automixOpen`; also version 1); `testAutomixOpenRoundTrips`. Add `.automix` to the existing `closed` expectations.
  - `AutomixModuleContentTests`: each key changes its setting; a changed setting lights the right key; `mixNowKey` is disabled when `status.canMixNow` is false; every key has an accessibility title and a tooltip; `isShown` follows `setEffectivelyVisible`, also while collapsed.
  - `AmpXHostCoordinatorTests`: `testAutomixWindowOpensDocksAndCloses`.
- [ ] **Step 2: Run** the six suites. Expected: compile errors for `.automix`.
- [ ] **Step 3: Implement.** Store `automixOpen` the way `libraryOpen` is stored. In the key router the window behaves like the Equalizer: Space and the arrow keys go to the focused key, otherwise to the player. Key frames in content points, from the mockup: top 36, height 25; ON x 18 w 50; 8/16/32 x 76/104/132 w 28; BASS SWAP x 204 w 76; CROSSFADE x 280 w 76; AUTO-ADD x 374 w 98; MIX NOW x 374 y 195 w 98.
- [ ] **Step 4: Run** the six suites. Expected: TEST SUCCEEDED.
- [ ] **Step 5: Commit** `feat(automix): window with Automix's settings as keys`.

### Task 7: The display

**Files:**
- Create: `Sources/Modules/Automix/AutomixWaveformView.swift`, `Sources/Modules/Automix/AutomixStatusView.swift`, `Sources/Modules/Automix/AutomixCompactContent.swift`, `Tests/AmpXTests/AutomixDisplayTests.swift`
- Modify: `Sources/Modules/Automix/AutomixModuleContent.swift`, `Sources/Windows/AmpXHostCoordinator.swift`, `Sources/Theme/AmpXCompactMetrics.swift`

**Interfaces:**
- Consumes: `AutomixReadout`, `AutomixPicture`, `WaveformStore`, `AudioPlayer.liveClock(at:)`.
- Produces: `AutomixWaveformView` and `AutomixStatusView`, both `AmpXContinuousView`s with `var clock: MixClock?`; `AutomixCompactContent: AmpXCompactModuleView`.

- [ ] **Step 1: Write the failing tests.**
  - `testDisplayPausesWhenHiddenOrCollapsed`: no display link and no waveform work when closed, collapsed or covered.
  - `testDisplayStopsWhilePlaybackIsPaused`: rendering is parked when paused or stopped and wakes on play, on a setting change and on a new status.
  - `testReduceMotionStepsZoom`: `ahead` is rounded up to 9, 18, 36, 72, 144, 288 or 576 s.
  - `testStatusIsReadByVoiceOver`: the status view's accessibility value is `label, m:ss, line, detail`.
  - `testRendersEveryState`: renders the window offscreen at 2× in the mockup's six states and the collapsed window in its four, with synthetic waveforms, to `$TMPDIR/automix-render/`. It asserts that each image isn't blank and that the six differ.
- [ ] **Step 2: Run** `T AutomixDisplayTests`. Expected: compile errors for the views.
- [ ] **Step 3: Implement** in the mockup's drawing order: blend band, beat lines, waveforms (pale edge, then bass core; 38% opacity left of the playhead), swap marker, playhead, titles. When a mix ends, the next lane moves up over 0.9 s and the view zooms out over 2.2 s; with Reduce Motion both are immediate. `AmpXSegmentDigits` draws the countdown. With Automix off, the next track's title, tempo and key are all dim (the mockup leaves tempo and key blue by mistake).
- [ ] **Step 4: Run** `T AutomixDisplayTests`. Expected: TEST SUCCEEDED.
- [ ] **Step 5: Compare** the renders with `mockup.png` and `collapsed.png`, side by side. Fix differences in position, colour, clipping or unjoined frame corners, and run Step 4 again.
- [ ] **Step 6: Commit** `feat(automix): show the mix as it happens`.

### Task 8: Player light, manual and docs

**Files:**
- Modify: `Sources/Modules/Player/PlayerModuleContent.swift`, `Sources/Windows/AmpXHostCoordinator.swift`, `USAGE.md`, `README.md`, `docs/BRAND.md`
- Test: `AmpXPlayerPolishTests`

**Interfaces:**
- Consumes: `AutomixSettingsStore.$settings`, `AudioPlayer.$isBlending`, `onToggleModule(.automix)`.
- Produces: `PlayerMetadataLayout.Role.automix`, text `automix`, 10 pt, between `kHz` and `mono`.

- [ ] **Step 1: Write the failing tests:** `testAutomixLightFitsBetweenKHzAndMono` (no overlap, at least 3 pt on both sides); `testAutomixLightState` (green on, dim off, alternating every 0.35 s while blending, steady green with Reduce Motion); `testAutomixLightTogglesWindow` (a click inside its rectangle calls `onToggleModule(.automix)`, with a tooltip and a button accessibility element).
- [ ] **Step 2: Run** `T AmpXPlayerPolishTests`. Expected: compile error for `.automix`.
- [ ] **Step 3: Implement.** The Player redraws for the blink only while blending.
- [ ] **Step 4: Write the docs.** `USAGE.md` gains **Automix** after Library, at most 450 words, covering what the spec's § Manual lists. The reasons go in a table of text, meaning and fix. README Features gains one line. `docs/BRAND.md` § Controls gains: "In the Automix window, use blue (#4FA8FF) for the next track, amber (#FFB000) for the bass swap marker and orange for warnings."
- [ ] **Step 5: Run** `T AmpXPlayerPolishTests`. Expected: TEST SUCCEEDED.
- [ ] **Step 6: Commit** `feat(automix): light in the Player and manual`.

## Final checks

- [ ] `./scripts/run-tests.sh`. Expected: no failures.
- [ ] `git diff --name-only feature/dj-mode-automix...HEAD | grep -E 'AudioPlayerTests|PlaybackIntegrationTests|AudioGraphTests'`. Expected: no output.
- [ ] Measure CPU for 30 s of an offscreen mix, with the window's views running and without, in a Release build of the test host. Report both numbers. Over 10 percentage points of one core is a finding to fix.
- [ ] `./scripts/lint-swift.sh`: report files this branch adds to the list; don't format by hand.
- [ ] Set the spec's Status to "Implemented, pending the user's check".
- [ ] **For the user:** a before and after picture of the Player, the window renders, then one Practice Set with the window open.
