# Waveforms Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The Player shows the track's waveform with its drops and vocals instead of the position bar, the Automix window shows the same bands and marks, and the large visualizer fires on rekordbox's drops.

**Architecture:** `WaveformPeaks` measures three bands instead of one. `TrackMarks` turns a track's grid, sections and vocals into times; everything that shows marks builds them with it. `PositionBarView` keeps its slider, which already does seeking, keyboard and VoiceOver, and only draws something else. The Player and the visualizer read waveform and marks on their display ticks, so nothing new has to notify them.

**Tech Stack:** Swift 6, AppKit, Accelerate, AVFoundation, XCTest. Nothing new.

**Spec:** `docs/superpowers/specs/2026-12-29-waveforms-design.md`, with `waveforms/mockup.png` as the look.

## Global Constraints

- No new library version. Nothing is written to rekordbox or to audio files.
- Without rekordbox's data there are no marks, never a guess. The visualizer alone keeps its guess for tracks without sections.
- The Player's window and other controls keep their size and place.
- `Resources/Enthea/index.html` isn't changed; `bridge.js` is AmpX's own.
- An 8-minute track is measured in under 2 s. No test limit is raised.
- `docs/CODE_STANDARDS.md`: no `!`, `try!`, `as!` outside tests; no locks; few comments. Never run `swiftformat`.
- The repo is public: no real track names, no personal data. No `Co-Authored-By`. Do not push. `docs/superpowers/` is git-ignored: add its files by name with `git add -f`.
- Never touch the user's rekordbox data. The user's library is only read as a copy (Task 8).

Test command, written below as `T(<Suite>)`:

```bash
xcodebuild test -project AmpX.xcodeproj -scheme AmpX -destination "platform=macOS,arch=$(uname -m)" -only-testing:AmpXTests/<Suite> 2>&1 | grep -E 'error: |failed \(|TEST (SUCCEEDED|FAILED)'
```

Run `./scripts/generate-fixtures.sh` once first. In every task: write the tests, see them fail for the missing feature, implement, see `TEST SUCCEEDED`, commit.

## Review Focus

1. **A hand that moves a little while clicking a triangle:** the click still lands on the drop. Task 5.
2. **Seeking, or opening the visualizer in the middle of a track:** drops that were jumped over don't all fire at once. Task 6.
3. **The library opens after a track is already loaded:** its marks appear without a restart. Task 4.
4. **The next track starts while the last one's lookup or measuring is running:** nothing of the old track shows under the new one. Tasks 4 and 5.
5. **Closing one of the two windows** doesn't throw away or stop the waveform the other one shows. Task 4.

## Files

| File | Change |
|---|---|
| `Sources/DJ/WaveformPeaks.swift` | Mids and highs; columns for drawing |
| Create `Sources/DJ/TrackMarks.swift` | Drops, vocals and energy sections in seconds |
| Create `Sources/DJ/PlayingTrackMarks.swift` | The playing track's marks, looked up by file |
| `Sources/DJ/WaveformStore.swift` | Two windows share it |
| `AutomixStatus.swift`, `AutomixCoordinator.swift`, `AutomixPicture.swift` | Vocals in the deck; where marks go |
| Create `Sources/Modules/Automix/WaveformPaint.swift`; `AutomixWaveformView.swift` | Shades; marks in the lanes |
| Create `Sources/Modules/Player/PlayerWaveform.swift`, `PlayerWaveformPalette.swift` | Drawing and hit test; the color choice |
| `PositionBarView.swift`, `PlayerModuleContent.swift`, `AmpXSlider.swift`, `AmpXMetrics.swift` | The waveform in the bar's place |
| `AmpXHostCoordinator.swift`, `AmpXApplicationController.swift` | One store and one lookup for all windows |
| `EntheaTrackBridge.swift`, `EntheaWebView.swift`, `EntheaModuleContent.swift`, `Resources/Enthea/bridge.js` | rekordbox's drops |
| `HelpSamples.swift`, `HelpPart.swift`, `USAGE.md`, `docs/BRAND.md` | Pictures and texts |

---

### Task 1: Three bands

**Files:** `WaveformPeaks.swift`, `HelpSamples.swift` (made-up mids and highs), `WaveformPeaksTests`, and the two tests that build `WaveformPeaks`.

**Produces:**

```swift
struct WaveformPeaks: Equatable, Sendable {
    let values, bass, mids, highs: [Float] // largest sample per 1/150 s
    let duration: Double
    let level: Float
    func columns(from: Double, to: Double, count: Int) -> [WaveformColumn] // replaces slice and bassSlice
}
/// Each 0…1 of `level`.
struct WaveformColumn: Equatable, Sendable {
    let whole, bass, mids, highs: Float
    /// Half heights from the outside in; each is at most the one before.
    func heights(bassIsCut: Bool) -> (edge: Float, shade: Float, core: Float)
}
```

- [ ] **Tests** (44.1 kHz stereo tones at 0.8, columns away from the changes between tones):
  - `testEachToneLandsInItsBand`: 60 Hz: bass > 0.7, mids and highs < 0.05. 800 Hz: only mids. 8 kHz: only highs.
  - `testHeights`: `whole 1, bass 0.8, mids 0.5, highs 0.3` gives `edge 1, shade 0.6, core 0.496`; with the bass cut `edge 0.36, shade 0.36, core 0`.
  - `testColumnsOutsideTheTrackAreSilent`, and the existing tests through `columns`.
  - `testLongTrackIsQuick` stays at 2 s.
- [ ] **Implement.** Fourth-order Butterworth filters as today: bass below 150 Hz, mids 150 Hz to 2.5 kHz, highs above. Heights: `shade = max(bass * 0.75, mids * 0.72)`, `core = bass * 0.62`, `edge = whole`; with the bass cut `shade = mids * 0.72`, `core = 0`, `edge = max(shade, highs)`.
- [ ] `T(WaveformPeaksTests)`, `T(WaveformStoreTests)`, `T(AutomixDisplayTests)`. Until Task 3 the lanes keep today's two colors, from `edge` and `core`.
- [ ] Commit `feat(waveforms): measure mids and highs`

### Task 2: Drops, vocals and sections

**Files:** Create `TrackMarks.swift`, `TrackMarksTests.swift`. `AutomixStatus.swift`, `AutomixCoordinator.swift` (`Context.deck`), `AutomixCoordinatorTests`.

**Produces:**

```swift
struct TrackMarks: Equatable, Sendable {
    struct Section: Equatable, Sendable { let start: Double; let isHigh: Bool }
    let drops: [Double]
    let vocals: [VocalStretch]
    let sections: [Section]
    static let none: TrackMarks
    init(grid: MixGrid?, phrases: RekordboxPhraseAnalysis?, vocals: [VocalStretch]?, duration: Double)
}
extension AutomixStatus.Deck { var vocals: [VocalStretch]?; var marks: TrackMarks }
```

- [ ] **Tests** on a 120 BPM grid from 0 s (beat 1 at 0 s, beat 33 at 16 s):
  - `testADropStartsAChorusAfterAnotherSection`: intro 1, up 33, chorus 65, chorus 97, down 129, chorus 161 gives drops `[32, 80]`.
  - `testAChorusAtTheStartIsNoDrop`.
  - `testSectionsJoinWhileTheEnergyStays`: the same track gives `[(0, low), (16, high), (64, low), (80, high)]`.
  - `testWithoutGridOnlyVocals`; `testWithoutDataNothing` equals `.none`.
  - `testMarksPastTheEndAreLeftOut`: with a duration of 70 s the drop at 80 s is gone, and vocals 60 to 90 end at 70.
  - `testADropBeforeTheFileStartsAtZero`: a grid shifted by 0.03 s never gives a negative time.
  - Coordinator: `testStatusCarriesVocals`.
- [ ] **Implement.** Times come from `MixGrid.phraseBeatTime`. High is `.up` and `.chorus`. `marks` is computed from the deck's own fields.
- [ ] `T(TrackMarksTests)`, `T(AutomixCoordinatorTests)`, `T(LightsControllerTests)`
- [ ] Commit `feat(waveforms): find drops, vocals and energy sections`

### Task 3: The Automix window

**Files:** Create `WaveformPaint.swift`. `AutomixPicture.swift`, `AutomixWaveformView.swift`, `AutomixPictureTests`, `AutomixDisplayTests`.

**Produces:**

```swift
struct WaveformPaint { let edge, shade, core: UInt32 // WaveformBitmap pixels
    static func shades(of color: NSColor, strength: CGFloat) -> WaveformPaint
    static func bands(strength: CGFloat) -> WaveformPaint }
extension WaveformBitmap {
    mutating func draw(_ column: WaveformColumn, at x: Int, middle: CGFloat, half: CGFloat, bassIsCut: Bool, with: WaveformPaint) }
enum WaveformMark { static func drop(x: CGFloat, top: CGFloat, bottom: CGFloat, in: CGContext, alpha: CGFloat)
    static func vocals(from: CGFloat, to: CGFloat, y: CGFloat, in: CGContext, alpha: CGFloat) }
extension AutomixPicture { func marks(_ side: Side) -> (drops: [CGFloat], vocals: [ClosedRange<CGFloat>]) }
```

- [ ] **Tests:**
  - Picture: a drop and a vocal stretch of the playing track land at `x(mixTime:)` of their moment, also at a rate of 1.02; the next track's marks before its start are left out and a stretch across it is cut there; the playing track's end at the end of the mix; nothing left of the lanes.
  - Display, reading pixels at 2x: a drop's triangle is `#FFD21A` at the lane's top; the vocal line is white under its own lane, and the upper track's never reaches the lower lane's wave; the core disappears where the bass is cut; the next track's marks are hidden while the lanes move up.
- [ ] **Implement.** `shades`: edge at 0.35, shade at 0.7, core blended 55% to white, all times the strength (played 0.38, as today). `bands`: edge RGB 28, 92, 150; shade RGB 0, 205, 60; core `#FFB000`. The bitmap replaces pixels, so draw from the outside in. Marks: triangle 7 × 5 pt, line 0.5 pt, both `#FFD21A`; vocal line 1.5 pt, `skin.text`, 19 pt below the lane's middle. In the lanes the triangle has no line, as in the mockup.
- [ ] `T(AutomixPictureTests)`, `T(AutomixDisplayTests)`, `T(HelpAutomixTests)`. Render the window to a PNG and compare it with the mockup.
- [ ] Commit `feat(automix): show three bands, drops and vocals`

### Task 4: One store and one lookup

**Files:** `WaveformStore.swift`, create `PlayingTrackMarks.swift`, `AmpXHostCoordinator.swift`, `AmpXApplicationController.swift`, `AutomixWaveformView.swift`. Tests `WaveformStoreTests`, create `PlayingTrackMarksTests.swift`, `AmpXHostCoordinatorTests`.

**Produces:**

```swift
extension WaveformStore {
    enum Viewer { case player, automix }
    /// Hidden, a viewer starts nothing new but keeps what is ready.
    func keep(_ urls: [URL], for viewer: Viewer, isVisible: Bool) } // replaces keep(_:)
@MainActor final class PlayingTrackMarks {
    init(tracks: AnyPublisher<Track?, Never>, library: @escaping @MainActor () -> AutomixLibrary?)
    func marks(for url: URL) -> TrackMarks? // nil while it is looked up
    func reload() }
extension AmpXHostCoordinator { var playingMarks: PlayingTrackMarks? } // handed to the Player and the visualizer
```

- [ ] **Tests:**
  - Store: `testTwoViewersMeasureAFileOnce`; `testOneViewerLeavingKeepsTheOthersWaveform`; `testOneViewerLeavingDoesNotStopTheOthersMeasuring`; `testHiddenViewersMeasureNothing`; the Player's track is measured before the Automix window's.
  - Marks: a known track gives its marks; one outside the library gives `.none`; without a library `.none` at once, and `reload()` finds them later; during `reload()` the old marks stay; a late answer for the previous track is dropped (gate the library as `WaveformStoreTests` does).
  - Host: the Player's and the Automix window's stores are the same object.
- [ ] **Implement.** Look up with `library.track(url:duration: 0)`: the published track changes before the player's duration does, and 0 means the library's own length. The controller creates `PlayingTrackMarks` beside `AutomixCoordinator`, and `followMixData` also calls `reload()`, at the start and on each update.
- [ ] `T(WaveformStoreTests)`, `T(PlayingTrackMarksTests)`, `T(AmpXHostCoordinatorTests)`, `T(AutomixDisplayTests)`
- [ ] Commit `feat(waveforms): share waveforms and marks between windows`

### Task 5: The Player's waveform

**Files:** Create `PlayerWaveform.swift`, `PlayerWaveformPalette.swift`. `PositionBarView.swift`, `PlayerModuleContent.swift`, `AmpXSlider.swift`, `AmpXMetrics.swift`, `HelpSamples.swift`. Tests: create `PlayerWaveformTests.swift`; `AmpXAccessibilityTests`, `AmpXPlayerBindingTests`, `AmpXCompactHostTests`, `AmpXReferenceRenderingTests`.

**Produces:**

```swift
struct PlayerWaveform {
    var peaks: WaveformPeaks?; var marks: TrackMarks; var duration: Double; var palette: PlayerWaveformPalette
    func draw(in bounds: CGRect, fraction: Double?, skin: any AmpXSkin, context: CGContext, scale: CGFloat) // nil: nothing loaded
    func drop(at point: CGPoint, in bounds: CGRect) -> Double? } // seconds
enum PlayerWaveformPalette: String, CaseIterable { case greens, bands } // "Shades of Green", "Colors"
struct PlayerWaveformPaletteStore { init(defaults: UserDefaults = .standard); func load() -> PlayerWaveformPalette; func save(_:) }
// AmpXSlider
case drawn((CGContext, Double) -> Void) // Artwork: no handle
var clickValue: ((CGPoint) -> Double?)? // where a click goes, when not to the pointer
```

- [ ] **Tests:**
  - Hit test, 400 s track with drops at 100 and 104 s: a click on a triangle returns 100; between two triangles the nearest; 6 pt beside one, or in the lower half of the well, nil.
  - Slider: a click with a `clickValue` sends that value; moving 2 pt afterwards sends nothing, moving 10 pt seeks to the pointer; both ends give 0 and 1.
  - Bar: `testSeekBarReadsPlaybackTimeAndSeeks` unchanged; a click on a triangle calls `onChange` with exactly the drop's time.
  - Bar: a new track shows no wave until its own is ready; hidden, it measures nothing.
  - Bar: 100 ticks within one pixel don't mark it for drawing; a tick one pixel further, new marks, a ready wave or another palette do. With no duration the white line isn't drawn.
  - Palette: `greens` without a saved or with an unknown value; the choice survives a new store; the menu ticks the current one; VoiceOver's custom actions choose both.
  - Pixels at 2x: bright green right of the line and dimmer left of it, amber core with `bands`, white vocal line, `#FFD21A` triangle; an empty black well when nothing is loaded.
  - Reference rendering: `playerPosition` still shares its outer edges with the transport row; the white line sits at the slider's value.
- [ ] **Implement.** The slider gets no thumb width, and its track is the well's inside, so its value maps straight to the picture. Wave 8.5 pt to each side of a middle 10 pt below the well's top, vocal line 20.5 pt below it, white line 1.5 pt wide and 1.5 pt past the well above and below; `playerPosition` grows by that much without touching its neighbors. A triangle takes clicks 5 pt to each side and 8 pt down. On each tick the bar asks the store and the marks for `audioPlayer.currentTrack?.url`. Columns are computed when wave, size or scale change, not on each drawing. The menu sits on the slider (`menu`), and its custom actions name both palettes.
- [ ] **Help's Player** gets a made-up wave of its own: `PlayerReferencePresentation` carries a `PlayerWaveform?` that replaces the live one. Six sections, two drops, one vocal stretch, 388 s, `greens`.
- [ ] `T(PlayerWaveformTests)` and the four suites above, plus `T(HelpSamplesTests)`, `T(HelpExploreTests)`, `T(AmpXPlayerPolishTests)`. Render the Player in both palettes to PNG and compare them with the mockup.
- [ ] Commit `feat(player): show the track's waveform with drops and vocals`

### Task 6: The large visualizer

**Files:** `EntheaTrackBridge.swift`, `EntheaTrackAnalyzer.swift`, `EntheaWebView.swift`, `EntheaModuleContent.swift`, `AmpXHostCoordinator.swift`, `Resources/Enthea/bridge.js`. Tests `EntheaTrackAnalyzerTests` (bridge), `EntheaBridgeJSTests`.

**Produces:**

```swift
extension EntheaTimeline { init?(marks: TrackMarks, duration: Double) } // nil without sections
// EntheaTrackBridge
func trackDidChange(url: URL?, marks: TrackMarks? = .none, duration: Double = 0) // marks nil: still being looked up
// EntheaWKHostView.updatePlayback gets the same `marks` and `duration`
```

- [ ] **Tests:**
  - Timeline: sections as `energy` 1 and 0, and the drops; sections without a drop give a timeline with no drops; no sections give nil.
  - Bridge: with sections it sends exactly those drops and never opens the file (use a URL that doesn't exist); without sections it analyzes the file as today; while marks are looked up it clears the old timeline and sends nothing; new marks for the same track replace the timeline and drop a running analysis; the same call twice sends nothing; `hostDidBecomeReady` sends the last timeline again.
  - `bridge.js`: a jump from 10 s to 200 s skips the drops in between; a jump back to 100 s skips those before it and keeps the later ones; a jump to 0.1 s after a drop still leaves that drop to fire; a timeline that arrives at 200 s skips the earlier drops; a new track after one that ended at 300 s keeps all its drops; normal playback skips nothing.
- [ ] **Implement.** In `bridge.js` one function moves the page's `_di` and `_si` to a position: drops more than 0.5 s before it are done, and the current section is next. `setPosition` calls it for a step of over 1 s forward or 0.3 s back, `setTimeline` for the current position; both set `_lastCt`. The display tick passes `playingMarks.marks(for:)`; without `playingMarks` it passes `.none`.
- [ ] `T(EntheaTrackAnalyzerTests)`, `T(EntheaTrackBridgeTests)`, `T(EntheaBridgeJSTests)`, `T(EntheaHostLifecycleTests)`
- [ ] Commit `feat(visualizer): fire on rekordbox's drops`

### Task 7: Texts

**Files:** `USAGE.md`, `HelpPart.swift`, `docs/BRAND.md`, `HelpExploreTests`.

- [ ] **`USAGE.md`, Player:** replace "seek bar" with "waveform", and add: "**Waveform:** the whole track; the white line is now. Click or drag to move. Bass is the bright core, mids and highs lie around it. With rekordbox's analysis, a yellow triangle marks each drop: click it to jump there. A white line below marks vocals. Right-click to choose **Shades of Green** or **Colors** (bass amber, mids green, highs blue)." **Automix, The window:** the bright core is the bass, triangles are drops, white lines are vocals.
- [ ] **Help:** a Player part "Waveform" on the control labelled `Position`, with the same facts in two or three sentences; "The two tracks" also names triangles and white lines. Extend the test that every part is found in its window.
- [ ] **`docs/BRAND.md`, Controls:** three grooves only on scrollbar handles; gold also marks drops; a line for the waveforms: shades of the track's color, bass brightest, and the Player's optional colors.
- [ ] `T(HelpExploreTests)`; commit `docs(waveforms): explain the waveform and its marks`

### Task 8: Check it all

- [ ] **Library copy:** an opt-in test like `AutomixRealLibraryTests`, on a copy. Expected: 2,189 tracks with sections, 2,172 with a drop, 1,634 with vocals, or the current counts from the database if the library has grown since. No time negative or past the end. Delete the copy.
- [ ] **Speed:** measure 10 real files of 5 to 10 minutes, read only: each under 2 s. Compare AmpX's CPU use over 30 s against `develop` with the same track: paused, playing with only the Player, and with the Automix window in a mix. More than 10% above `develop` is a finding.
- [ ] **By eye,** in the built app, both palettes: an analyzed track, one that isn't, a pause, the collapsed Player and Help.
- [ ] `./scripts/run-tests.sh`: no failures. Report `./scripts/lint-swift.sh` for the files changed here.
- [ ] **With the user:** ask before closing their AmpX. They click the triangles of three tracks and watch the large visualizer on one: each drop starts right there.
