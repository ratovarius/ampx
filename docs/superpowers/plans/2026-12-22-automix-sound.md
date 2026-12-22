# Automix Sound Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Automix plays each track at its own tempo between blends, blends 16 bars with Bass Swap, and lands both kicks together whatever encoder made the files.

**Architecture:** The two-deck engine in `AudioPlayer` stays. The changes are in the pure planners in `Sources/DJ/` (grid shift, one mix-point method, tempo easing), in `AutomixCoordinator`, which applies the easing, and in the settings and menu.

**Tech Stack:** Swift 6 (complete strict concurrency), AVFoundation, AppKit, XCTest. No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-22-automix-sound-design.md`

## Global Constraints

- Work in `.worktrees/dj-automix` on `feature/dj-mode-automix`. New files need no Xcode project edit (synchronized folders).
- Automix off: playback exactly as today. This work never edits `AudioPlayerTests`, `PlaybackIntegrationTests` or `AudioGraphTests`; the merge in Task 1 may bring in `develop`'s version.
- Outside tests: no `!`, `try!` or `as!`; every new `nonisolated(unsafe)` says why it is safe.
- Unchanged values: ±6% limit, 6 s plain crossfade, blends of at least 4 bars in steps of 4, prepare 10 s before the mix-out.
- Swift formatting is automatic. Never run `swiftformat`, never `--no-verify`, never add `Co-Authored-By:`. Push only when the user asks.
- `docs/superpowers` is git-ignored: add new files there with `git add -f`.
- **Run suites** (called `T <Suite>…` below), one `-only-testing` per suite:
  `xcodebuild test -project AmpX.xcodeproj -scheme AmpX -destination "platform=macOS,arch=$(uname -m)" -only-testing:AmpXTests/<Suite> 2>&1 | grep -E 'error: |failed \(|TEST (SUCCEEDED|FAILED)'`

## Review Focus

1. **A first downbeat earlier than the correction** (grid starts at 0.03 s, shift 51 ms): the bars still line up; B just starts a moment later. Task 2.
2. **Embedded artwork before the first MP3 frame:** the header is still found. Task 2.
3. **A seek while a track is easing:** the tempo moves one step at the next bar; it never jumps. Task 3.
4. **Stop then Play, or a double-click, while easing:** the track stays at its own tempo. Task 3.
5. **The next mix arrives before the easing ends:** B matches the tempo playing then. Task 3.

---

### Task 1: Merge `develop`

**Files:** the six conflicting files: `Sources/AudioPlayer.swift`, `Sources/Modules/Library/LibraryMixesSidebarView.swift`, `Sources/Utilities/AmpXMenuBuilder.swift`, `Sources/Utilities/AmpXMenuCatalog.swift`, `Tests/AmpXTests/AmpXMenuBuilderTests.swift`, `Tests/AmpXTests/AmpXMenuCatalogTests.swift`.

- [ ] **Step 1:** `git merge develop`. Expected: conflicts in exactly those six files.
- [ ] **Step 2: Resolve.** Keep both sides' features:
  - **`AudioPlayer`:** keep `stepVolume(up:)`. `setVolumeNormalizationEnabled` also saves `eqSettingsStore.normalizesVolume`. Keep the branch's per-deck `playerGain(deck:)`; drop `normalizationLinearGain`, `recomputeNormalizationGain()` and every call to it. Normalization is still restored at launch.
  - **`LibraryMixesSidebarView`:** take `develop`'s two-line card (`referenceLines`), and re-apply `updateReference(_ row: LibraryRow?, tempo: Double? = nil)`. When `tempo` is set, the facts line starts `@ 126.4 BPM` (one decimal) instead of the rounded file BPM.
  - **Playback menu and catalog order:** …, Repeat, separator, Automix, Automix Options, separator, Show Remaining Time, Normalize Volume (ReplayGain). Keep both test sets, and expect this order in `AmpXMenuCatalogTests`.
- [ ] **Step 3: Test.** `./scripts/run-tests.sh`. Expected: no failures.
- [ ] **Step 4: Commit** the merge with its default message.

### Task 2: Beat correction

**Files:**
- Create: `Sources/DJ/EncoderPadding.swift`, `Tests/AmpXTests/EncoderPaddingTests.swift`, `Tests/AmpXTests/AutomixRealLibraryTests.swift`
- Modify: `Sources/DJ/MixGrid.swift`, `Sources/DJ/MixPoints.swift`, `Sources/DJ/DeckSync.swift`, `Sources/DJ/AutomixLibrary.swift`
- Test: `MixGridTests`, `MixPointsTests`, `DeckSyncTests`, `AutomixLibraryTests`

**Interfaces:**
- Produces:
  - `enum EncoderPadding { static func seconds(audio: Data) -> Double; static func seconds(for url: URL) -> Double }`. `audio` starts right after any ID3v2 tag.
  - `MixGrid.init?(segments: [RekordboxBeat], duration: Double, shift: Double = 0)`: subtracts `shift` from every segment start.
  - `MixPlan.incomingStart` may be negative: B's first downbeat then falls before the file's start.

- [ ] **Step 1: Write the failing tests.** Frame builder for `EncoderPaddingTests`:

```swift
/// An MPEG-1 Layer III stereo frame; `tag` is the encoder tag after a Xing header with all four fields.
private func frame(marker: String?, tag: String? = nil, rate48k: Bool = false) -> Data {
    var data = Data([0xFF, 0xFB, rate48k ? 0x94 : 0x90, 0x00]) + Data(count: 413)
    guard let marker else { return data }
    data.replaceSubrange(36 ..< 40, with: Data(marker.utf8))
    data[43] = 0x0F
    if let tag { data.replaceSubrange(156 ..< 160, with: Data(tag.utf8)) }
    return data
}
```

  | Test | Input | Expected |
  |---|---|---|
  | `testLAME` | `Xing` + `LAME`; `Info` + `LAME` | 2257 / 44100 |
  | `testLAME48k` | `Xing` + `LAME`, 48 kHz | 2257 / 48000 |
  | `testOtherEncoders` | `Info` + `Lavc`; `Xing` + `Lame`; `Xing`, no tag | 1105 / 44100 |
  | `testNoHeader` | no marker | 529 / 44100 |
  | `testNotMPEG1LayerIII` | empty data; `Data(count: 500)` | 0 |
  | `testFileSkipsID3Artwork` | temp `.mp3`: ID3v2 tag with a 300,000-byte body (syncsafe size), then a `LAME` frame | 2257 / 44100 |
  | `testOtherFormatsAndMissingFile` | temp `.wav` holding a `LAME` frame; a missing `.mp3` | 0 |

  And:
  - `MixGridTests.testShiftMovesEveryBeatEarlier`: the `testTwoSegments` grid with `shift: 0.05`: beat 0 at −0.05, beat 20 at 9.95, beat 21 at 10.43.
  - `MixPointsTests.testIncomingDownbeatBeforeFileStart`: B's grid starts at 0.03 with `shift: 0.05`; `plan.incomingStart == -0.02` within 1e-9.
  - `DeckSyncTests.testNegativeIncomingStartDelaysB`: `start(now: 50, rateB: 1.05, incomingStart: -0.02)` gives `requestedDelay` 10.52 and `incomingStart` 0.
  - `DeckSyncTests.testNegativeIncomingStartLate`: `start(now: 61, incomingStart: -0.02)` gives `incomingStart` 1.03.
  - `AutomixLibraryTests.testMP3GridIsShifted`: root in a temp folder (as in `testRegisterRootSavesRootBookmark`), a `LAME` file, grid at 0.1 s; `grid.time(ofBeat: 0) == 0.1 - 2257 / 44100` within 1e-9.
- [ ] **Step 2:** `T EncoderPaddingTests MixGridTests MixPointsTests DeckSyncTests AutomixLibraryTests`. Expected: build errors for the missing names.
- [ ] **Step 3: Implement `EncoderPadding`.**
  - `seconds(for:)`: 0 unless the extension is `mp3` (any case). Skip an ID3v2 tag by its syncsafe size, plus 10 for a footer (flag 0x10). Pass the next 8 KB to `seconds(audio:)`. Unreadable: 0.
  - `seconds(audio:)`: the first MPEG-1 Layer III frame header with a valid bitrate and sample rate. Look for `Xing` or `Info` in its first 200 bytes. The encoder tag follows the fields named by the flags: frames 4, bytes 4, table 100, quality 4. Compare it exactly with `LAME`.
  - One comment gives the reason: rekordbox counts this padding as audio, macOS skips it.
- [ ] **Step 4: Implement the shift.**
  - `LibraryEngineAutomixLibrary.track` passes `EncoderPadding.seconds(for: url)` to `MixGrid`.
  - `MixPoints` stops clamping `incomingStart` to 0 (the playing time left still counts from 0).
  - `DeckSync.start` turns a negative `incomingStart` into extra delay, `-incomingStart / rateB`, then uses 0.
- [ ] **Step 5:** `T` as in Step 2. Expected: `TEST SUCCEEDED`.
- [ ] **Step 6: Write the opt-in check** `AutomixRealLibraryTests.testKicksLineUpAcrossEncoders`. Skip it like `RekordboxCollectionGateTests` does.
  - **Tracks:** from `~/Music/DJ/collection.xml` through `RekordboxCollectionParser`: a one-segment grid and a file that exists. Group by WAV and by MP3 padding (2257, 1105, 529 samples); at most 120 per group, spread evenly. Measure them concurrently.
  - **Reading:** 20 s of the left channel from 40% of the track. Two one-pole low-passes at 120 Hz, squared, averaged into 1 ms bins of the beat phase against the shifted grid; square root; 9-bin moving average (`e`). The reading is the offset in −70…70 ms with the largest `e[ms + 10] − e[ms − 10]`.
  - **Clear readings only:** that rise is over 0.55 of `max(e) − min(e)`, and `max(e)` is over 4 × `min(e)`.
  - **Typical value of a group:** the offset with the most readings within ±5 ms.
  - **Assert:** at least 10 clear readings per group, and each MP3 group's typical value within 10 ms of WAV's. Print all four.
- [ ] **Step 7:** `TEST_RUNNER_AMPX_LIBRARY_GATE=1 T AutomixRealLibraryTests`. Expected: `TEST SUCCEEDED`, not skipped. On 2026-12-22 a script gave WAV 15 ms and, once shifted, about 16, 14 and 13 ms. If a group misses, stop and report the numbers; don't tune the constants.
- [ ] **Step 8: Commit** `fix(dj): line up beats across MP3 encoders`.

### Task 3: Ease back to the track's own tempo

**Files:**
- Modify: `Sources/DJ/TempoPlan.swift`, `Sources/DJ/AutomixCoordinator.swift`, `Sources/AudioPlayer.swift` (`finishTransitionOnQueue`), `Sources/DJ/AutomixSettings.swift`, `Sources/Utilities/AmpXMenuBuilder.swift`, `Sources/Utilities/AmpXMenuCatalog.swift`, `Sources/AmpXApplicationController.swift`
- Test: `TempoPlanTests`, `AutomixCoordinatorTests`, `AudioPlayerTransitionTests`, `AutomixSettingsTests`, `AmpXMenuBuilderTests`

**Interfaces:**
- Produces: `struct TempoEase: Equatable, Sendable { init(startRate: Double, originalBPM: Double); func rate(afterBars bars: Int) -> Double }` in `TempoPlan.swift`.
- Removes: `TempoPlan.glideStep`, `AutomixSettings.glideBack`, `.glideSpeed`, `.glideSpeedChoices`, and their menu items, titles and actions.

- [ ] **Step 1: Write the failing tests.** `TempoEaseTests` replaces `TempoPlanGlideTests`. 60 s at 128 BPM is 32 bars.

```swift
func testEasesDownInEqualStepsToExactlyOne() {
    let ease = TempoEase(startRate: 1.032, originalBPM: 128)
    XCTAssertEqual(ease.rate(afterBars: 0), 1.032, accuracy: 1e-12)
    XCTAssertEqual(ease.rate(afterBars: 1), 1.031, accuracy: 1e-12)
    XCTAssertEqual(ease.rate(afterBars: 16), 1.016, accuracy: 1e-12)
    XCTAssertEqual(ease.rate(afterBars: 32), 1)
    XCTAssertEqual(ease.rate(afterBars: 40), 1)
}

func testEasesUp() {
    XCTAssertEqual(TempoEase(startRate: 0.968, originalBPM: 128).rate(afterBars: 1), 0.969, accuracy: 1e-12)
}
```

  `AutomixCoordinatorTests` (these replace `testGlideOnlyOnBarBoundariesAndNotWhilePrepared`). The live track is A at 128 BPM with `deck.rate = 1.032`, started at 20 s, where a bar is 1.875 s:
  - `testEasesOneStepPerBar`: no rate set at 20 or 20.5; at 22, `rates == [1.031]` within 1e-9.
  - `testEasingStopsWhilePrepared`: after 22, ticks at 321 and 324 set no rate.
  - `testSeekWhileEasingMovesOneStep`: after 22, ticks at 200 then 50 give 1.030 then 1.029.
  - `testEasingIgnoresNextTracksTempo`: the next track is 132 BPM; the step at 22 is still 1.031.
  - `testPlayAgainWhileEasingStaysAtOriginal`: after 22, set `deck.rate = 1`; a tick at 24 sets no rate.
  - `testEasingFinishesWithAutomixOff`: after 22, turn Automix off; a tick at 24 gives 1.030.
  - `testBlendBeforeEasingEndsMatchesPlayingTempo`: start at 321 instead; the prepared plan's kind has rate 1.032 within 1e-9.
  - `testTrackChangeWhileArmedStartsAfresh`: A armed at 329.2; set `deck.currentTrack = b` without the callback, `playlist.currentIndex = 1`, playlist A, B, C; ticks at 1 then 321 prepare C.

  `AudioPlayerTransitionTests.testLiveRateFollowsDeckAtBlendEnd`: rate 1.02; tick 14; `testing_configureDeck(1, rate: 1.03, fade: 1, lowCut: false)`; tick 18; `player.liveRate == 1.03` within 1e-6.

  In the settings and menu tests, delete the glide assertions.
- [ ] **Step 2:** `T TempoPlanTests TempoEaseTests AutomixCoordinatorTests AudioPlayerTransitionTests AutomixSettingsTests AmpXMenuBuilderTests`. Expected: build errors for `TempoEase`.
- [ ] **Step 3: Implement.**
  - **`TempoEase`:** bars = 60 s in bars at `originalBPM`, rounded, at least 1.
  - **Coordinator:** when the live track's rate isn't 1, no blend is running and the phase is idle, start an ease from the current rate. Count bars as they change, not from the position, so a seek is one step. Rate 1 or another live track clears the ease.
  - **Automix off:** `tick()` still eases, but plans nothing.
  - **New live track found by `tick()`:** if a transition is pending and no blend is running, cancel it on the deck; set the phase to idle.
  - **`finishTransitionOnQueue`:** publish the incoming deck's final rate to `liveRate`, only if `deckPreparations[incoming]` is still this transition's token.
- [ ] **Step 4:** `T` as in Step 2. Expected: `TEST SUCCEEDED`.
- [ ] **Step 5: Commit** `feat(dj): ease each track back to its own tempo after a blend`.

### Task 4: One blend method, Bass Swap by default

**Files:**
- Modify: `Sources/DJ/MixPoints.swift`, `Sources/DJ/AutomixSettings.swift`, `Sources/DJ/AutomixCoordinator.swift` (if it names a removed setting), `Sources/Utilities/AmpXMenuBuilder.swift`, `Sources/Utilities/AmpXMenuCatalog.swift`, `Sources/AmpXApplicationController.swift`
- Test: `MixPointsTests`, `AutomixSettingsTests`, `AutomixCoordinatorTests`, `AmpXMenuBuilderTests`, `AutomixRealLibraryTests`

**Interfaces:**
- `AutomixSettings` ends as: `enabled = false`, `blendBars = 16`, `transition = .bassSwap`, `continueWithMixesWell = true`, `pickFrom = .currentView`, `static let blendChoices = [8, 16, 32]`.
- `MixPoints.plan(outgoing:incoming:outgoingRate:outgoingPosition:settings:)` keeps its signature. `MixPlan.switchTime` is both the bass change and the transport switch.
- Removes `MixPointMethod`, `lastPhraseBlendBars`, `longestBlendBars` and their menu items. Renames the action to `chooseAutomixBlend(_:)` and the group to `.blend = "Blend"`.

- [ ] **Step 1: Write the failing tests.** In `MixPointsTests`, delete the Intro / Outro section and drop the `method` parameter from the helper. A has 200 bars. With Bass Swap unless noted:

  | Test | Blend | B's intro | Mix-out bar | Switch bar |
  |---|---|---|---|---|
  | `testDefaultBlend` (default settings) | 16 | no phrases | 176 | 184 |
  | `testBlendLengths` | 8 / 32 | no phrases | 192 / 160 | 196 / 176 |
  | `testBassChangesAtIntroEnd` | 16 | 6 bars (`.other` at beat 25) | 176 | 182 |
  | `testIntroEndLimits` | 16 | 4 / 12 bars | 176 | 180 / 188 |
  | `testIntroEndTooCloseUsesMiddle` | 16 | 3 / 13 bars | 176 | 184 |
  | `testNoLeadingIntroUsesMiddle` | 16 | first phrase `.other` | 176 | 184 |
  | `testCrossfadeSwitchesHalfway` | 16, Crossfade | 6 bars | 176 | 184 |

  - `testOctaveMixUsesMiddle`: A 174 BPM, B 87 BPM with a 6-bar intro; the switch is 8 of A's bars after the mix-out.
  - `AutomixSettingsTests`: the defaults above, and a round trip of all five fields.
  - `AmpXMenuBuilderTests`: headers `Blend`, `Transition`, `Pick From`. Checked by default: `16 Bars`, `Bass Swap`, the continuation toggle, `Current view`. Choosing `32 Bars` and `Crossfade` is saved.
  - `AutomixRealLibraryTests.testPracticeSetsAreBeatmatched` (opt-in): for each `.m3u8` in `~/Music/DJ/Practice Sets`, match lines to `collection.xml` by file name (NFC). Build steady tracks with their grids, no phrases, outgoing rate 1. All 29 transitions are `.beatmatched`.
- [ ] **Step 2:** `T MixPointsTests AutomixSettingsTests AutomixCoordinatorTests AmpXMenuBuilderTests`. Expected: build errors for `blendBars`.
- [ ] **Step 3: Implement.**
  - The mix-out rule is today's `lastPhrase`; B always starts at its bar 0.
  - Switch bar: B's intro end when the transition is Bass Swap, the octave factor is 1 and the intro is from 4 to `blend − 4` bars; else `blend / 2`. An intro is the leading `.intro` phrases, counted in whole bars from B's first downbeat.
  - A short B keeps its rule: a third of its playing time, rounded down to 4 bars; under 4, a plain crossfade.
  - Menu order: Blend, Transition, separator, continuation toggle, Pick From.
- [ ] **Step 4:** `T` as in Step 2, then the opt-in run from Task 2 Step 7. Expected: `TEST SUCCEEDED` for both.
- [ ] **Step 5: Commit** `feat(dj): blend 16 bars with Bass Swap by default`.

### Task 5: Clean up, full check, hand over

**Files:**
- Modify: `Sources/Audio/AudioGraph.swift`, `Sources/AmpXApplicationController.swift`, `Sources/AudioPlayer.swift`, both DJ specs (Status lines)

- [ ] **Step 1: Remove the PR's force unwraps.** `AudioGraph.singleSource` becomes non-optional (two-deck mode passes `decks[0].player`). The settings fallback becomes `UserDefaults(suiteName:) ?? .standard`.
- [ ] **Step 2: Explain each `nonisolated(unsafe)` the PR added** in `AudioPlayer`: `transition`, `blendTimer`, `liveTransitionToken`, `liveTransitionGeneration` and `deckStates` are used only on `audioQueue`; `testing_manualBlendTicks` is set by tests before any transition.
- [ ] **Step 3:** `git grep -nE 'glide|MixPointMethod|longestBlend|lastPhraseBlend|introOutro' -- Sources Tests`. Expected: no output.
- [ ] **Step 4:** `./scripts/run-tests.sh`. Expected: no failures.
- [ ] **Step 5:** Set both specs' Status to "implemented, pending the listening check". Commit `chore(dj): Automix clean-up`.
- [ ] **Step 6: Hand the listening check to the user.** Don't launch the app for them.
  - Back up `~/Library/Containers/com.ampx.macos/Data/Library/Application Support/AmpX/Library`.
  - Run `./build.sh --run` in the worktree, load `03 Night - Techno to Acid.m3u8`, and turn on Playback ▸ Automix.
  - Play the first track, and skip to about a minute before each mix. Listen for: kicks together, one clean bass change with the display switching on it, no audible tempo steps afterwards, no level jump.
  - Repeat one mix with Crossfade, and one with Next pressed mid-blend.
- [ ] **Step 7:** Ask before pushing. The PR description also needs rewriting then: it still describes Intro / Outro, Last Phrase and Glide Back.
