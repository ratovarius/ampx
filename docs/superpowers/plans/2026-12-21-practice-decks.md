# Practice Decks, Rehearse Transitions and Export for rekordbox Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the user a week of DJ practice before a DDJ-FLX4 gig: an on-screen FLX4 with headphone cueing, a way to hear only the transitions of a Playlist, and an export of the Playlist that rekordbox imports.

**Architecture:**
- **Practice Decks** live in `Sources/Decks/`: pure models (transport, tempo, mixer, browse, key map, panel layout) with no audio; a `@MainActor` `DecksAudioEngine` that owns its own `AVAudioEngine`; a `@MainActor @Observable` `DecksController` that joins them; AppKit views in a standalone `DecksWindowController`. The main player and Automix are untouched.
- **Rehearse Transitions** is a `@MainActor` `RehearsalCoordinator` in `Sources/DJ/` that seeks around Automix's own blends, plus pair marks persisted with the Playlist.
- **Export for rekordbox** is a pure formatter plus a save panel in `PlaylistManager`.

**Tech Stack:** Swift 6 (strict concurrency `complete`), macOS 26, AVFoundation (`AVAudioEngine`, `AVAudioPlayerNode`, `AVAudioUnitTimePitch`, `AVAudioUnitEQ`, `AVAudioMixerNode`, `AVAudioUnit` matrix mixer), CoreAudio (device list, private aggregate device), AppKit custom drawing, XCTest.

**Specs:**
- `docs/superpowers/specs/2026-12-21-practice-decks-design.md`
- `docs/superpowers/specs/2026-12-21-rehearse-transitions-design.md`
- `docs/superpowers/specs/2026-12-21-export-for-rekordbox-design.md`

**Branch / worktree:** `feature/practice-decks` in `.worktrees/practice-decks`, stacked on `feature/dj-mode-automix` (PR #17, unmerged). Do not merge or rebase PR #17.

## Revision 2 (2026-12-21): follow spec revision 2

The spec was revised after Tasks 1–10, 13 and 14 were committed. Those tasks stay below as the record of what was built; **where they differ from this section or Part 4, Part 4 wins.**

**Order for the remaining work:** Task 12 (as amended) → Tasks 16–20 → Task 11 (practice check) → Task 15.

| Tasks | State on 2026-12-21 |
|---|---|
| 1–10, 13, 14 | Committed |
| 12 | In progress, uncommitted (`DecksOutputDevices.swift`, `DecksAudioEngine.swift` and their tests). Amended below |
| 16–20 | New, Part 4 |
| 11, 15 | Open, amended below |

What changed and where it is built:

| Spec revision 2 | Task |
|---|---|
| A paused hot cue plays; a quantized jump keeps the beat phase; a track loads at its earliest memory or hot cue | 16 |
| BEAT SYNC: works on a paused deck, starts in phase on PLAY, holds the tempo when cancelled | 16 |
| LOAD refused on any playing deck; the highlight and every control stay put | 17 |
| Jog moves a paused track; the bend ends when the wheel stops turning | 18 |
| EQ LOW keys; two held keys work together | 18 |
| Starting the main player pauses both decks; waveform zoom and key-match colouring removed | 19 |
| LOW removes the bass | 20 |
| No automatic Split; `NO HEADPHONES`; fixed delay between outputs measured | 12 |

## Global Constraints

- Swift 6, strict concurrency `complete`; macOS 26; no new dependencies. Follow `docs/CODE_STANDARDS.md` (no `!`/`try!`/`as!` outside tests, `final` classes, `@Observable` for new state, no `@unchecked Sendable` without a comment saying why it is safe).
- The Xcode project uses synchronized folders: new files under `Sources/` and `Tests/AmpXTests/` are picked up without editing `project.pbxproj`.
- Never add `Co-Authored-By:` to commits. Never run `swiftformat` by hand (a hook formats edited Swift). Never `git commit --no-verify`.
- Tests per suite: `xcodebuild test -project AmpX.xcodeproj -scheme AmpX -destination "platform=macOS,arch=$(uname -m)" -only-testing:AmpXTests/<Suite> 2>&1 | grep -E 'error: |failed \(|TEST (SUCCEEDED|FAILED)'`. Run `./scripts/generate-fixtures.sh` once first. Full `./scripts/run-tests.sh` once at the end (Task 15).
- `docs/superpowers` is gitignored but tracked: add files there with `git add -f`.
- The main player, `AudioGraph`, `AudioDeck`, `AutomixCoordinator`'s blend logic and `MixPoints` are not changed except where a task says so. `AudioGraphTests`, `AudioGraphDeckTests`, `AutomixCoordinatorTests`, `MixPointsTests` pass unmodified.
- Copy, verbatim: window title `DECKS`; menu items `Decks` (Window menu, ⌘D), `Export Playlist for rekordbox…` (File), `Rehearse Transitions`, `Rehearse Marked Only` (Playback); Outputs menu `Main Output`, `Headphones Output`, `Split (Same Device)`; banners `HEADPHONES DISCONNECTED` and `NO HEADPHONES`; FLX4 labels exactly as printed (`BEAT SYNC`, `PLAY/PAUSE`, `CUE`, `SHIFT`, `HOT CUE`, `PAD FX1`, `BEAT JUMP`, `SAMPLER`, `TEMPO`, `TRIM`, `HI`, `MID`, `LOW`, `CFX`, `LOAD`, `MASTER LEVEL`, `MIX`, `LEVEL`, `MIC LEVEL`, `SMART CFX`, `SMART FADER`, `BEAT FX`, `IN`, `OUT`, `4 BEAT/EXIT`, `CUE/LOOP CALL`).
- Values, verbatim from the spec: TEMPO ranges ±6% → ±10% → ±16% → ±6%, default ±10%; TRIM −∞…+9 dB; HI/MID/LOW −26…+6 dB at 13 kHz shelf, 1 kHz bell, low shelf tuned in Task 20; keyboard tempo step 0.05%; rehearsal lead-in 30 s, tail 15 s; waveform ~150 peaks per second.
- Failures go to the console only: `Logger(subsystem: "com.ampx.macos", category: "Decks")` (and `"Rehearsal"`).

## Decisions this plan makes (not in the spec)

| Decision | Why |
|---|---|
| DECKS is a **standalone `NSWindow`**, not an `AmpXModuleID` case | A module case touches ~8 switch sites (header, layout, host coordinator, key router) and brings docking and collapse, none of which helps practice. The spec's "module" wording is amended. |
| `DecksAudioEngine` is `@MainActor`, not on a private queue | `CODE_STANDARDS.md` prefers actors over GCD; every call is a parameter set or a schedule, cheap enough for the main thread. The render thread is untouched. |
| Keys are matched by **physical key code** (`kVK_ANSI_*`), not characters | The layout is a controller's: positions matter, not letters. It also works on non-US layouts and ignores what Shift does to characters. |
| Keyboard: BROWSE `↑`/`↓`; crossfader `←`/`→` (hold), `Space` centres it | The spec gave `↓` to both BROWSE and the crossfader centre. Spec amended. |
| Waveforms are **mono peaks** in v1 | First item on the spec's cut list; colours can follow later. |
| Split routing: master and cue each downmixed to mono and panned hard left / right | Plain `AVAudioMixerNode` pan, no custom units, so practice works from the first build. |
| Two-device routing uses an `AVAudioUnit` **matrix mixer** (`kAudioUnitSubType_MatrixMixer`) feeding a 4-channel output on the aggregate | It routes any input channel to any output channel with crosspoint gains: master to 1–2, headphones to 3–4. The spike in Task 12 proves it; the IOProc fallback stands as the spec says. |
| Curves: channel fader `g = p²`; crossfader `g1 = cos(x·π/2)`, `g2 = sin(x·π/2)` (x 0…1, 0 = left); MASTER LEVEL and headphones LEVEL `g = t²`; headphones MIX `cue = min(1, 2(1−m))`, `master = min(1, 2m)` (m 0 = CUE, 1 = MST) | Pinned so tests and feel agree. |
| CFX: centre ±0.02 bypassed; left low-pass `f = 20000·(100/20000)^|c|`; right high-pass `f = 20·(10000/20)^c` (c −1…1) | Log sweep, like rekordbox's FILTER. |
| Keyboard jog (hold `A`/`S`, `K`/`L`) bends ±3% | Enough to nudge a beat back in a second or two. |
| SHIFT + CUE keeps the play state | The manual only says "returns to the beginning". |
| Fader, LOW and crossfader keys move 0.05 per step; paused jog 1.8 s per turn, SHIFT + jog 20 s per turn (Task 18) | One 33⅓ rpm turn is 1.8 s, a slow, fine movement; search has to be clearly faster. Tuned by feel in Task 11. |
| Two decks with SYNC on: the most recently pressed follows; the other's SYNC turns off | The spec has no master assignment. |
| PLAY pressed while CUE is held keeps playing after CUE is released | CDJ/rekordbox behaviour the spec's "held while at the cue point" implies. |

## Review Focus

1. **Loading a track while the other deck is the only one audible, then pressing LOAD on the playing deck:** the load is refused (LOAD lock) and nothing stops. Test in Task 4.
2. **A track not in the library or with no beatgrid:** loads at 0:00, CUE does not snap, BEAT SYNC refuses, no beat lines, no crash. Tests in Tasks 2, 3 and 7.
3. **The headphones device disappears mid-mix:** the mix keeps playing on the main device, cue muted, banner shown; plugging back restores the cue. Test in Task 12.
4. **Closing the DECKS window while both decks play:** the console engine stops, the aggregate device is destroyed, and the main player stays paused (it does not resume by itself). Test in Task 8.
5. **Rehearsal on a pair Automix plays as a plain crossfade, and on the last track:** the lead-in is 30 s before the crossfade; the last track plays 15 s then stops. Tests in Task 14.

---

## Part 1: Export for rekordbox

### Task 1: Export Playlist for rekordbox

**Files:**
- Create: `Sources/Playlist/RekordboxPlaylistExport.swift`
- Modify: `Sources/PlaylistManager.swift` (save panel), `Sources/Utilities/AmpXMenuCatalog.swift`, `Sources/Utilities/AmpXMenuBuilder.swift`, `Sources/AmpXApplicationController.swift`
- Test: `Tests/AmpXTests/RekordboxPlaylistExportTests.swift`, `Tests/AmpXTests/AmpXMenuCatalogTests.swift`

**Interfaces:**
- Produces: `enum RekordboxPlaylistExport { static func content(for tracks: [Track]) -> String; static func defaultFileName(playlistName: String?, date: Date) -> String }`; `PlaylistManager.exportForRekordbox()`; `AmpXMenuCatalog.FileItem.exportForRekordbox = "Export Playlist for rekordbox…"`; `@objc AmpXApplicationController.exportPlaylistForRekordbox(_:)`.

- [ ] **Step 1: Write the failing tests**

```swift
func testContentHasHeaderExtinfAndAbsoluteNFCPaths() {
    let nfd = "/Users/x/Music/DJ/Cafe\u{301}.mp3"
    let tracks = [Track(title: "Khazna", artist: "Bedouin", duration: 412.6, url: URL(fileURLWithPath: nfd)),
                  Track(title: "No URL", artist: "Nobody", duration: 10)]
    XCTAssertEqual(RekordboxPlaylistExport.content(for: tracks),
                   "#EXTM3U\n#EXTINF:413,Bedouin - Khazna\n/Users/x/Music/DJ/Caf\u{E9}.mp3\n")
}
func testDefaultFileName() {
    XCTAssertEqual(RekordboxPlaylistExport.defaultFileName(playlistName: nil, date: date(2026, 12, 21)), "AmpX set 2026-12-21.m3u8")
    XCTAssertEqual(RekordboxPlaylistExport.defaultFileName(playlistName: "Sunset", date: date(2026, 12, 21)), "Sunset.m3u8")
}
```

Add to `AmpXMenuCatalogTests`: `FileItem.allCases` contains `"Export Playlist for rekordbox…"` right after `"Save Playlist…"`.

- [ ] **Step 2: Run `RekordboxPlaylistExportTests` and `AmpXMenuCatalogTests`; expect FAIL (undefined symbols).**
- [ ] **Step 3: Implement `RekordboxPlaylistExport`.** Seconds are rounded to the nearest integer; the path is `url.standardizedFileURL.path.precomposedStringWithCanonicalMapping`; URL-less tracks are skipped.
- [ ] **Step 4: Add `PlaylistManager.exportForRekordbox()`:** an `NSSavePanel` with `allowedContentTypes` `.m3u8` (`UTType(filenameExtension: "m3u8")`), the default name, writing UTF-8 atomically; on failure, the same logger line and `showFileActionError` as `saveM3UPlaylist(to:)`. Wire the File menu item after `Save Playlist…`, enabled when the Playlist is not empty (same validation as `savePlaylist`).
- [ ] **Step 5: Run both suites; expect PASS.**
- [ ] **Step 6: Commit** `feat(playlist): export the Playlist as M3U8 for rekordbox`.

---

## Part 2: Practice Decks

### Task 2: Deck transport (CUE, hot cues, QUANTIZE, Auto Cue)

**Files:**
- Create: `Sources/Decks/DeckTransport.swift`
- Test: `Tests/AmpXTests/DeckTransportTests.swift`

**Interfaces:**
- Consumes: `MixGrid` (`time(ofBeat:)`, `beat(at:)`, `firstDownbeat`), `RekordboxCue`.
- Produces:

```swift
enum DeckCommand: Equatable, Sendable { case play, pause, seek(Double) }

struct DeckTransport: Equatable, Sendable {
    var grid: MixGrid?
    var quantize: Bool              // default true
    private(set) var cuePoint: Double
    private(set) var hotCues: [Int: Double]   // pads 1...8
    init(grid: MixGrid?, duration: Double, cues: [RekordboxCue], quantize: Bool = true)  // sets cuePoint by Auto Cue, hot cues from cues Num 0...7 → pads 1...8
    func snapped(_ time: Double) -> Double     // nearest beat when quantize && grid != nil, else time
    mutating func cueDown(position: Double, isPlaying: Bool) -> [DeckCommand]
    mutating func cueUp() -> [DeckCommand]
    mutating func playPressed(isPlaying: Bool) -> [DeckCommand]
    mutating func shiftCue() -> [DeckCommand]
    mutating func padPressed(_ pad: Int, position: Double, isPlaying: Bool) -> [DeckCommand]
    mutating func shiftPadPressed(_ pad: Int)
    static func autoCue(grid: MixGrid?, cues: [RekordboxCue]) -> Double  // first memory cue (Num −1, Type 0) by start; else grid.time(ofBeat: grid.firstDownbeat); else 0
}
```

- [ ] **Step 1: Write the failing tests.** Fixture grid: `MixGrid(segments: [RekordboxBeat(start: 0.5, bpm: 120, meter: "4/4", beat: 1)], duration: 300)` (a beat every 0.5 s from 0.5).

| Test | Given | Expect |
|---|---|---|
| `testAutoCuePrefersMemoryCue` | memory cue at 12.3, hot cue at 0.5 | `cuePoint == 12.3` |
| `testAutoCueFallsBackToFirstDownbeat` | no cues | `cuePoint == 0.5` |
| `testAutoCueWithoutGrid` | grid nil, no cues | `cuePoint == 0` |
| `testHotCuesFromExport` | hot cue Num 0 at 0.5, Num 3 at 60 | `hotCues == [1: 0.5, 4: 60]` |
| `testCueWhilePausedSetsSnappedCue` | paused at 10.26 | returns `[.seek(10.5)]`, `cuePoint == 10.5` |
| `testCueWhilePausedWithoutQuantize` | quantize false, paused at 10.26 | `[.seek(10.26)]` |
| `testBackCue` | playing at 42, cue 10.5 | `[.pause, .seek(10.5)]` |
| `testCueSamplerPlaysWhileHeld` | paused at the cue point | `cueDown` → `[.play]`; `cueUp` → `[.pause, .seek(cue)]` |
| `testPlayDuringHeldCueLatches` | held at the cue, `playPressed` | `cueUp` returns `[]` |
| `testShiftCue` | — | `[.seek(0)]` |
| `testPadSetsThenJumps` | pad 2 empty, playing at 30.2 | sets `hotCues[2] == 30.0`, returns `[]`; pressing again at 80 → `[.seek(30.0)]` |
| `testPadJumpWhilePausedStaysPaused` | paused | `[.seek(t)]` only |
| `testShiftPadDeletes` | pad 2 set | `shiftPadPressed(2)` → `hotCues[2] == nil` |
| `testNoGridNeverSnaps` | grid nil | `snapped(7.77) == 7.77` |

"At the cue point" means `abs(position − cuePoint) < 0.01`.

- [ ] **Step 2: Run `DeckTransportTests`; expect FAIL.**
- [ ] **Step 3: Implement `DeckTransport`.** `snapped`: `grid.time(ofBeat: Int(grid.beat(at: t).rounded()))`, clamped to `0...duration`.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): deck transport with CUE, hot cues, quantize and auto cue`.

### Task 3: Tempo and BEAT SYNC

**Files:**
- Create: `Sources/Decks/DeckTempo.swift`
- Test: `Tests/AmpXTests/DeckTempoTests.swift`

**Interfaces:**
- Produces:

```swift
enum TempoRange: Double, CaseIterable, Sendable { case six = 0.06, ten = 0.10, sixteen = 0.16; var next: TempoRange }
struct DeckTempo: Equatable, Sendable {
    var range: TempoRange = .ten
    var slider: Double = 0            // −1 (top, minus) … +1 (bottom, plus)
    var bend: Double = 0              // jog, as a fraction: +0.03 = 3% faster
    var syncRate: Double?             // set while BEAT SYNC is on; overrides the slider
    var rate: Double { (syncRate ?? (1 + slider * range.rawValue)) * (1 + bend) }
    var percent: Double               // (rate without bend − 1) × 100, for the screen
    mutating func step(_ percentPoints: Double)   // keyboard: ±0.05 → slider moves by 0.0005 / range, clamped
}
enum BeatSync {
    /// Rate for `follower` so its local BPM matches the leader's effective BPM; nil without both grids.
    static func rate(followerGrid: MixGrid?, followerTime: Double, leaderGrid: MixGrid?, leaderTime: Double, leaderRate: Double) -> Double?
    /// Seconds to add to the follower's position so its beat phase equals the leader's; result in (−half beat, +half beat].
    static func phaseOffset(followerGrid: MixGrid, followerTime: Double, leaderGrid: MixGrid, leaderTime: Double) -> Double
}
```

- [ ] **Step 1: Write the failing tests.**
  - `testRangeCycles`: `.six.next == .ten`, `.ten.next == .sixteen`, `.sixteen.next == .six`.
  - `testSliderTopIsMinus`: range ±10%, slider −1 → `rate == 0.9`; slider +0.5 → `1.05`.
  - `testStep`: range ±6%, `step(+0.05)` from 0 → `percent ≈ 0.05` (accuracy 1e-9).
  - `testBendMultiplies`: slider 0, bend 0.03 → `rate == 1.03`; `percent == 0`.
  - `testSyncRate`: follower 120 BPM grid, leader 124 BPM grid at rate 1.0 → `≈ 1.0333…`; leader rate 0.98 → `≈ 1.0127`.
  - `testSyncNeedsBothGrids`: either nil → `nil`.
  - `testPhaseOffset`: both 120 BPM from 0; leader at 10.0 (on a beat), follower at 20.1 → `≈ −0.1`; follower at 20.4 → `≈ +0.1`.
- [ ] **Step 2: Run `DeckTempoTests`; expect FAIL.**
- [ ] **Step 3: Implement.** Use `MixGrid.localBPM(at:)` for BPMs and the fractional part of `MixGrid.beat(at:)` for phase.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): tempo ranges, slider mapping and beat sync maths`.

### Task 4: Mixer, BROWSE and LOAD rules

**Files:**
- Create: `Sources/Decks/DecksMixer.swift`, `Sources/Decks/DecksBrowse.swift`
- Test: `Tests/AmpXTests/DecksMixerTests.swift`, `Tests/AmpXTests/DecksBrowseTests.swift`

**Interfaces:**
- Produces:

```swift
struct ChannelStrip: Equatable, Sendable {
    var trim = 0.5, hi = 0.5, mid = 0.5, low = 0.5   // knob positions 0…1, 0.5 = centre
    var cfx = 0.0                                    // −1…1
    var fader = 0.0                                  // 0…1
    var cue = false
}
struct DecksMixer: Equatable, Sendable {
    var channels = [ChannelStrip(), ChannelStrip()]
    var crossfader = 0.5, masterLevel = 0.8, masterCue = false, headphonesMix = 0.5, headphonesLevel = 0.7
    static func trimGain(_ t: Double) -> Float        // t ≤ 0.5: (t/0.5)²; t > 0.5: dB = 9·(t−0.5)/0.5
    static func eqDecibels(_ t: Double) -> Float      // t < 0.5: −26·(1 − t/0.5); else 6·(t−0.5)/0.5
    static func filter(_ c: Double) -> FilterSetting  // .off | .lowPass(hz) | .highPass(hz), curves in Decisions
    func channelGain(_ index: Int) -> Float           // fader² × crossfader curve
    var headphoneGains: (cue: Float, master: Float)
    /// LOAD is refused while that deck plays and its channel is audible (fader > 0 and crossfader gain > 0.001).
    func loadAllowed(deck: Int, isPlaying: Bool) -> Bool
}
enum FilterSetting: Equatable, Sendable { case off, lowPass(Float), highPass(Float) }

struct DecksBrowse: Equatable, Sendable {
    private(set) var highlighted: Int?    // nil when the Playlist is empty
    mutating func move(_ delta: Int, count: Int)
    /// Returns the row to load and moves the highlight to the next row (stays on the last).
    mutating func takeForLoad(count: Int) -> Int?
    mutating func playlistChanged(count: Int)       // clamps; starts at 0
}
```

- [ ] **Step 1: Write the failing tests.**
  - `trimGain(0) == 0`, `trimGain(0.5) == 1`, `trimGain(1)` = 9 dB (≈ 2.818).
  - `eqDecibels(0) == −26`, `(0.5) == 0`, `(1) == 6`.
  - `filter(0.01) == .off`; `filter(−1) == .lowPass(100)`; `filter(1) == .highPass(10000)`; `filter(−0.5)` ≈ `.lowPass(1414.2)`.
  - `channelGain`: fader 1, crossfader 0 → ch0 1, ch1 0; crossfader 0.5 → both ≈ 0.7071; fader 0.5 → ×0.25.
  - `headphoneGains`: mix 0 → (1, 0); 0.5 → (1, 1); 1 → (0, 1).
  - `loadAllowed`: playing, fader 1, crossfader centre → false; fader 0 → true; paused → true; crossfader hard to the other side → true. (Review Focus 1.)
  - Browse: 5 rows, `takeForLoad` returns 0 then 1; at the last row returns 4 twice; `move(−1)` at 0 stays 0; `playlistChanged(count: 2)` with highlight 4 → 1; count 0 → nil and `takeForLoad` nil.
- [ ] **Step 2: Run both suites; expect FAIL.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): mixer curves, load lock and browse model`.

### Task 5: Console audio engine (Split routing)

**Files:**
- Create: `Sources/Decks/DecksAudioEngine.swift`
- Test: `Tests/AmpXTests/DecksAudioEngineTests.swift`

**Interfaces:**
- Consumes: `DecksMixer`, `ChannelStrip`, `FilterSetting` (Task 4).
- Produces:

```swift
enum DecksRouting: Equatable, Sendable { case split, mainOnly, twoDevices }

@MainActor
final class DecksAudioEngine {
    init(engine: AVAudioEngine = AVAudioEngine())
    func start(routing: DecksRouting) throws
    func stop()
    func load(_ file: AVAudioFile, deck: Int)
    func seek(deck: Int, to time: Double, play: Bool)     // stop, scheduleSegment from the frame, optionally play
    func play(deck: Int)
    func pause(deck: Int)
    func position(deck: Int) -> Double?                    // file seconds: segment start + player sample time / file rate
    func setRate(_ rate: Double, deck: Int)                 // timePitch, pitch kept; bypassed at exactly 1
    func apply(_ mixer: DecksMixer)                         // every gain, EQ band, filter and cue send
    func setRouting(_ routing: DecksRouting)                // rewires only the final stage
    var meterLevels: (Float, Float) { get }                 // pre-fader peak, 0…1, updated by a tap on each trim node
    // Test seams
    var testing_nodes: (decks: [[AVAudioNode]], masterSum: AVAudioMixerNode, cueSum: AVAudioMixerNode) { get }
}
```

Per deck: `player → timePitch → eq (3 bands) → filter (1 band) → trim (mixer)`, `trim` connected to two connection points: `channel` mixer (gain `channelGain`) → `masterSum`, and `cueSend` mixer (gain 1 when `cue`, else 0) → `cueSum`. `masterSum.outputVolume = masterLevel²`.

Final stage:
- `.split`: `masterSum → masterMono` (mono format) → `engine.mainMixerNode` with pan −1; headphones: `cueSum` and `masterSum` feed `phonesMix` (input volumes from `headphoneGains`) → `phonesMono` (mono, `outputVolume = headphonesLevel²`) → main mixer with pan +1. **Master CUE** on adds `masterSum` to the cue side at gain 1 (a third input of `phonesMix` whose volume is `headphoneGains.cue` when master CUE is on, else 0), as the FLX4's master CUE puts the master in the headphones.
- `.mainOnly`: `masterSum → mainMixerNode` in stereo; the headphones branch is disconnected.
- `.twoDevices`: added in Task 12.

- [ ] **Step 1: Write the failing tests** (an engine in manual rendering mode, offline, 44.1 kHz, rendering 1 s of a generated 440 Hz stereo file):
  - `testChainOrder`: `testing_nodes.decks[0]` is `[player, timePitch, eq, filter, trim]` and `trim`'s output connection points are the channel and cue-send mixers.
  - `testCueOffIsSilentInHeadphones`: deck 0 playing, fader 0, CUE off, split → right channel RMS < 1e-4, left < 1e-4.
  - `testSplitPutsMasterLeftAndCueRight`: deck 0 fader 1, CUE off → left RMS > 0.1, right RMS = master × `headphoneGains.master` (MIX 1 → right > 0.1; MIX 0 → right < 1e-4). CUE on, fader 0, MIX 0 → left < 1e-4, right > 0.1. Master CUE on, channel CUE off, fader 1, MIX 0 → right > 0.1.
  - `testRateOneBypassesTimePitch`: `setRate(1)` → `timePitch.bypass == true`; `setRate(1.03)` → false, `rate == 1.03`.
  - `testPositionAfterSeek`: `seek(deck: 0, to: 0.5, play: true)`, render 0.25 s at rate 1 → `position ≈ 0.75` (±0.01).
  - `testEQBands`: after `apply` with `hi = 1`: band 0 is high shelf 13000 Hz gain 6 dB; mid band 1000 Hz; low shelf 70 Hz.
- [ ] **Step 2: Run `DecksAudioEngineTests`; expect FAIL.**
- [ ] **Step 3: Implement `DecksAudioEngine`.** Reuse the `AudioDeck` approach for position (player sample time over the file's sample rate plus the scheduled start). In `stop()`, stop players and the engine and remove taps.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): console audio engine with per-deck EQ, filter and split headphone routing`.

### Task 6: Waveform peaks

**Files:**
- Create: `Sources/Decks/WaveformPeaks.swift`
- Test: `Tests/AmpXTests/WaveformPeaksTests.swift`

**Interfaces:**
- Produces: `struct WaveformPeaks: Sendable { static let perSecond = 150; let values: [Float]; let duration: Double; static func compute(url: URL) async throws -> WaveformPeaks; func peak(at time: Double) -> Float; func slice(from: Double, to: Double, columns: Int) -> [Float] }`. `values[i]` is the max absolute sample, mono (max of channels), of bin `i`.

- [ ] **Step 1: Write the failing tests** with a generated fixture (1 s silence + 1 s full-scale 1 kHz, 44.1 kHz stereo; write it in the test with `AVAudioFile`): `values.count == 300`; `peak(at: 0.5) < 0.001`; `peak(at: 1.5) > 0.99`; `slice(from: 0, to: 2, columns: 2)` ≈ `[0, 1]`.
- [ ] **Step 2: Run `WaveformPeaksTests`; expect FAIL.**
- [ ] **Step 3: Implement.** Read with `AVAudioFile` in 64k-frame chunks off the main actor (`Task.detached` is not needed: `compute` is `nonisolated async`).
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): mono waveform peaks`.

### Task 7: Decks controller (load, transport, sync, clock)

**Files:**
- Create: `Sources/Decks/DecksController.swift`, `Sources/Decks/DecksTrackSource.swift`
- Modify: `Sources/Library/LibraryStore+Rekordbox.swift` (add `func cues(rowID: UUID) throws -> Data?`)
- Test: `Tests/AmpXTests/DecksControllerTests.swift`

**Interfaces:**
- Consumes: Tasks 2–6; `AutomixLibrary.track(url:duration:)` for row and grid; `LibraryStore.cues(rowID:)`; `RekordboxCues.unpack`; `PlaylistManager.tracks`.
- Produces:

```swift
/// What a deck needs from the library; a seam for tests.
protocol DecksTrackSource: Sendable {
    func info(for track: Track) async -> DeckTrackInfo
}
struct DeckTrackInfo: Equatable, Sendable {
    let bpm: Double?; let camelotKey: String?; let grid: MixGrid?; let cues: [RekordboxCue]
}
struct LibraryDecksTrackSource: DecksTrackSource   // over LibraryEngine; tags' BPM when the row is missing

@MainActor @Observable
final class DecksController {
    struct DeckState { var track: Track?; var info: DeckTrackInfo?; var transport: DeckTransport?; var tempo = DeckTempo()
                       var position: Double = 0; var isPlaying = false; var peaks: WaveformPeaks?; var sync = false }
    private(set) var decks: [DeckState]           // two
    var mixer = DecksMixer()                       // didSet → engine.apply
    var browse = DecksBrowse()
    var shiftHeld = false
    var quantize = true                            // applied to both transports
    private(set) var headphonesDisconnected = false
    init(playlist: PlaylistManager, source: DecksTrackSource, engine: DecksAudioEngine)
    func load(deck: Int)                           // LOAD: uses browse.takeForLoad and mixer.loadAllowed
    func loadHighlightedIntoIdleDeck()             // Return key: the deck that isn't playing (deck 0 if both idle)
    func cueDown(deck: Int); func cueUp(deck: Int); func playPressed(deck: Int)
    func pad(_ pad: Int, deck: Int)                // SHIFT → delete
    func syncPressed(deck: Int)                    // SHIFT → tempo range cycle
    func setTempoSlider(_ value: Double, deck: Int); func stepTempo(_ points: Double, deck: Int)
    func setBend(_ bend: Double, deck: Int)        // jog; 0 on release
    func search(deck: Int, by seconds: Double)     // SHIFT + jog
    func seek(deck: Int, to time: Double)          // overview click
    func tick()                                    // ~30 Hz: positions, sync rate, meters
    func shutDown()                                // stop engine
}
```

Effective BPM shown on screen: `info.grid?.localBPM(at: position) ?? info.bpm`, × `tempo.rate` without bend.

- [ ] **Step 1: Write the failing tests** with a `MockDecksTrackSource`, a real `DecksAudioEngine` in offline manual rendering, a `PlaylistManager` holding two generated 120 BPM fixture files, and `tick()` called by the test:
  - `testLoadAutoCuesToFirstDownbeat`: deck 0 `position == 0.5`, `transport.cuePoint == 0.5`, browse highlight moved to 1.
  - `testLoadLockRefuses`: deck 0 playing, fader 1, crossfader centre → `load(deck: 0)` leaves the track unchanged.
  - `testUnknownTrackLoadsAtZeroWithoutSync`: source returns no grid → `position == 0`; `syncPressed(deck: 0)` leaves `sync == false`. (Review Focus 2.)
  - `testCueCommandsReachEngine`: playing, `cueDown` → paused at the cue point.
  - `testSyncFollowsMostRecent`: both playing; `syncPressed(1)` → deck 1 sync; then `syncPressed(0)` → deck 0 sync, deck 1 off.
  - `testSyncRateTracksLeaderTempo`: deck 0 at slider +0.5 (±10%), deck 1 synced → deck 1 rate ≈ 1.05 after one `tick()`; deck 1 phase offset applied as a seek once at sync-on.
  - `testShiftSyncCyclesRange`: `shiftHeld = true; syncPressed(0)` → `.sixteen`.
  - `testPeaksArriveAfterLoad`: `peaks != nil` after awaiting the load task.
- [ ] **Step 2: Run `DecksControllerTests`; expect FAIL.**
- [ ] **Step 3: Implement.** `LibraryDecksTrackSource.info`: `AutomixLibrary.track(url:duration:)` for row and grid; `row.bpm`, `row.camelotKey`; cues via the new `LibraryStore.cues(rowID:)` (`LibraryTrack.cues`), unpacked with `RekordboxCues.unpack`. Outside the library: BPM from `TrackMetadataParser` tags, the rest nil/empty. Rate pushed to the engine on every tempo/bend/sync change.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): decks controller with loading, transport, sync and clock`.

### Task 8: DECKS window and the FLX4 panel (mouse)

**Files:**
- Create: `Sources/Decks/UI/DecksWindowController.swift`, `Sources/Decks/UI/DecksPanelLayout.swift`, `Sources/Decks/UI/DecksPanelView.swift`, `Sources/Decks/UI/DecksControlDrawing.swift`
- Modify: `Sources/Utilities/AmpXMenuCatalog.swift`, `Sources/Utilities/AmpXMenuBuilder.swift` (Window ▸ `Decks`, ⌘D), `Sources/AmpXApplicationController.swift` (`@objc showDecks(_:)`; owns the window controller; builds `DecksController` with `LibraryDecksTrackSource` from `libraryController`'s engine)
- Test: `Tests/AmpXTests/DecksPanelLayoutTests.swift`, `Tests/AmpXTests/DecksWindowTests.swift`, `Tests/AmpXTests/AmpXMenuCatalogTests.swift`

**Interfaces:**
- Consumes: `DecksController` (Task 7).
- Produces: `enum DecksControl: Hashable { case deck(Int, DeckControl), mixer(MixerControl), inactive(String) }` with `DeckControl` = `play, cue, shift, sync, tempo, jog, pad(Int), padMode(String), loopButton(String)` and `MixerControl` = `load(Int), browse, trim(Int), hi(Int), mid(Int), low(Int), cfx(Int), meter(Int), cue(Int), fader(Int), crossfader, masterLevel, masterCue, headphonesMix, headphonesLevel`; `DecksPanelLayout.controls: [(DecksControl, CGRect)]` in panel units; `func hit(_ point: CGPoint) -> DecksControl?`.

**Panel geometry** (traced from the manual's *Top panel*, p. 11, rendered at 1624 px wide). Panel origin (208, 380), size 1207 × 668 px, y down. Centres in that pixel space; deck 2 is deck 1 shifted by **+790 px** in x (identical, not mirrored). Sizes are diameters for round controls.

| Control | Deck 1 centre | Size |
|---|---|---|
| IN, OUT, 4 BEAT/EXIT | (265, 449), (329, 449), (393, 449) | 38, 38, 26 |
| CUE/LOOP CALL ◄ / ► | (456, 449) / (510, 449) | 20 |
| BEAT SYNC | (570, 449) | 34 |
| Jog wheel | (417, 662) | 356 |
| SHIFT | (265, 835) | 26 |
| CUE, PLAY/PAUSE | (265, 904), (265, 975) | 64 |
| Pad mode buttons HOT CUE, PAD FX1, BEAT JUMP, SAMPLER | y 874; x 333, 389, 445, 500 | 46 × 18 |
| Pads 1–4 / 5–8 | y 932 / 988; x 333, 389, 445, 500 | 50 × 50 |
| TEMPO slider | x 570, y 830 … 1000 | 40 wide |

| Mixer control | Centre (left channel / right channel) | Size |
|---|---|---|
| LOAD | (731, 424) / (894, 424) | 40 × 16 |
| Rotary selector | (812, 414) | 40 |
| TRIM, HI, MID, LOW, CFX | x 762 / 862; y 472, 535, 598, 658, 720 | 40 |
| Level meters | x 802 / 822, y 545 … 650 | 8 wide |
| Headphones CUE 1 / 2 | (762, 784) / (862, 784) | 38 × 18 |
| Channel faders | x 762 / 862, y 830 … 945 | 30 wide |
| Crossfader | x 760 … 870, y 1005 | 30 high |
| MIC LEVEL, SMART CFX, MIX, LEVEL, SMART FADER (left column) | x 669; y 600, 719, 795, 862, 933 | 34 |
| MASTER LEVEL, master CUE | (955, 475), (955, 537) | 36, 38 × 18 |
| BEAT FX: channel switch, FX SELECT, BEAT ◄►, LEVEL/DEPTH, ON/OFF | x 955; y 660, 720, 784, 860, 933 | as drawn |

Inactive (drawn at 40% opacity, no action): IN, OUT, 4 BEAT/EXIT, CUE/LOOP CALL, PAD FX1, BEAT JUMP, SAMPLER, MIC LEVEL, SMART CFX, SMART FADER, all of BEAT FX.

- [ ] **Step 1: Write the failing tests.**
  - `DecksPanelLayoutTests`: deck 2's PLAY/PAUSE centre minus deck 1's equals (790, 0) in pixel space; `hit` at deck 1's CUE centre → `.deck(0, .cue)`; at MIC LEVEL → `.inactive("MIC LEVEL")`; every control rect lies inside the panel; no two active rects overlap.
  - `DecksWindowTests`: showing the window pauses a playing `AudioPlayer` (use the existing test player setup); closing it calls `DecksController.shutDown()` and leaves the main player paused (Review Focus 4); window title is `DECKS`.
  - `AmpXMenuCatalogTests`: Window menu contains `Decks` with ⌘D.
- [ ] **Step 2: Run the three suites; expect FAIL.**
- [ ] **Step 3: Implement the layout table and hit-testing.**
- [ ] **Step 4: Implement `DecksPanelView`** (one custom-drawn `NSView`; scales the 1207 × 668 panel to its bounds keeping the ratio): light grey panel `#D9DADB`, dark pads `#1E1E1E`, labels in the system font at 9 pt scaled. Mouse: knobs drag vertically (150 pt = full travel) and scroll; ⌥-click resets (TRIM 0.5, EQ 0.5, CFX 0, MIX 0.5); faders drag; jog: angular velocity → `setBend` (`bend = clamp(ω / (2π) × 0.1, −0.2, 0.2)`, ω in rad/s), 0 on mouse-up; SHIFT + jog drag → `search(by: angle / (2π) × 4 s)`; rotary selector: scroll or vertical drag moves the BROWSE highlight one row per notch / 20 pt; buttons on mouse-down (CUE also on mouse-up for the sampler); SHIFT latches on click until the next on-screen button press. The controls show live state from `DecksController` (play/cue lit when playing / at cue, pads lit when set, SYNC lit when on, meters, slider and knob positions).
- [ ] **Step 5: Implement `DecksWindowController`** (`NSWindow`, title `DECKS`, content min 1100 × 860, aspect locked): screen strip on top (Task 9 fills it; a placeholder view now), panel below. `showWindow` pauses the main `AudioPlayer` and starts the engine in `.split` (Task 12 switches to the chosen outputs); `windowWillClose` calls `shutDown()`.
- [ ] **Step 6: Run the three suites; expect PASS.**
- [ ] **Step 7: Check it by eye:** `./build.sh --run`, open Window ▸ Decks, `./scripts/shoot.sh --no-build`; compare with p. 11 of the DDJ-FLX4 Operating Instructions (DRI1804A; a copy is at https://djcenter.ee/images/kasutusjuhendid/Pioneer-DDJ-FLX4.pdf). Do not commit the manual or its images.
- [ ] **Step 8: Commit** `feat(decks): DECKS window with the FLX4 panel and mouse control`.

### Task 9: The screen strip

**Files:**
- Create: `Sources/Decks/UI/DecksScreenView.swift`, `Sources/Decks/UI/WaveformDrawing.swift`
- Modify: `Sources/Decks/UI/DecksWindowController.swift`
- Test: `Tests/AmpXTests/DecksScreenTests.swift`

**Interfaces:**
- Consumes: `DecksController.decks`, `browse`, `quantize`, `headphonesDisconnected`; `PlaylistManager.tracks`; `MixesWell.keyRelation(_:_:) -> KeyRelation?` (non-nil = compatible).
- Produces: `struct DeckReadout: Equatable { let title: String; let bpm: String; let tempo: String; let key: String; let remaining: String }` and `static func readout(_ deck: DecksController.DeckState) -> DeckReadout` on `DecksScreenView`; `static func beatLines(grid: MixGrid, from: Double, to: Double) -> [(time: Double, isBar: Bool)]`.

Layout top to bottom: deck 1 readout; deck 1 overview; deck 1 zoomed; deck 2 zoomed; deck 2 overview; deck 2 readout; BROWSE list (6 visible rows: index, artist – title, BPM, key, length; loaded rows tagged `1`/`2`; key green when compatible with the other deck's track; highlighted row inverted). A `QUANTIZE` toggle at the strip's right edge; `HEADPHONES DISCONNECTED` banner over the strip when set.

- [ ] **Step 1: Write the failing tests.**
  - `readout`: 124 BPM grid at slider +0.1 (±10%) → `bpm == "125.2"`, `tempo == "+1.0%"`, key `"8A"`, remaining `"-3:41"` for 221 s left; no track → all `""`.
  - `beatLines` from 0.5 to 2.6 on a 120 BPM grid from 0.5 → 5 lines, the first `isBar == true`.
  - Zoom: default visible span 8 s; ⌘+ halves it (min 2 s), ⌘− doubles (max 32 s).
- [ ] **Step 2: Run `DecksScreenTests`; expect FAIL.**
- [ ] **Step 3: Implement.** Overview: whole-track peaks, played part at 50% alpha, cue point and hot cues as ticks, playhead; click → `DecksController.seek`. Zoomed: centred playhead, peaks for the visible span, beat lines (bars brighter). Redraw at the controller's tick.
- [ ] **Step 4: Run; expect PASS. Check by eye with `shoot.sh`.**
- [ ] **Step 5: Commit** `feat(decks): screen strip with waveforms, readouts and browse`.

### Task 10: Keyboard

**Files:**
- Create: `Sources/Decks/DecksKeyMap.swift`
- Modify: `Sources/Decks/UI/DecksPanelView.swift` (first responder: `keyDown`, `keyUp`, `flagsChanged`; ⌥ shows key labels)
- Test: `Tests/AmpXTests/DecksKeyMapTests.swift`

**Interfaces:**
- Produces: `enum DecksKeyAction: Equatable { case cue(Int), play(Int), jog(Int, Double), tempoStep(Int, Double), sync(Int), hotCue(Int, Int), faderStep(Int, Double), headphonesCue(Int), load(Int), crossfader(Double), crossfaderCentre, browse(Int), loadIdle }`; `enum DecksKeyMap { static func action(keyCode: UInt16) -> DecksKeyAction? ; static func label(for control: DecksControl) -> String? }`.

Map (physical ANSI key codes; Shift = SHIFT):

| Action | Deck 1 | Deck 2 |
|---|---|---|
| CUE (down/up) | Z | M |
| PLAY/PAUSE | X | , |
| Jog −3% / +3% (hold) | A / S | K / L |
| TEMPO −0.05 / +0.05 points (repeats) | Q / W | O / P |
| BEAT SYNC | E | I |
| Hot cues 1–4 | 1 2 3 4 | 7 8 9 0 |
| Fader −0.1 / +0.1 (repeats) | D / F | H / J |
| Headphones CUE | C | N |
| LOAD | Tab | \ |

Crossfader ← / → (−0.05 / +0.05 per repeat), Space centres it; BROWSE ↑ / ↓; Return loads into the idle deck.

- [ ] **Step 1: Write the failing tests:** `action(kVK_ANSI_Z) == .cue(0)`, `action(kVK_ANSI_Comma) == .play(1)`, `action(kVK_ANSI_0) == .hotCue(1, 4)`, `action(kVK_Tab) == .load(0)`, `action(kVK_Space) == .crossfaderCentre`, `action(kVK_ANSI_G) == nil`; no key code maps to two actions; `label(for: .deck(0, .cue)) == "Z"`.
- [ ] **Step 2: Run `DecksKeyMapTests`; expect FAIL.**
- [ ] **Step 3: Implement the map and the view's key handling:** `keyDown` (ignoring `isARepeat` for buttons, honouring it for steps), `keyUp` for CUE and jog (bend back to 0), `flagsChanged` sets `shiftHeld` from `.shift`.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): keyboard control by physical key`.

### Task 11: Practice check (user; after Tasks 12 and 16–20)

- [ ] **Step 1:** `./build.sh --run`. Open a practice set from `~/Music/DJ/Practice Sets` into the Playlist, open Window ▸ Decks.
- [ ] **Step 2:** Hand to the user with the USB-C adapter: mix on the speakers, cue in the headphones. They check: both LOADs, finding a first beat with the paused jog and CUE, matching tempo by ear with TEMPO and the jog, headphone CUE and MIX, a bass swap with LOW, a full transition with keys only. Then the same transition in Split (headphones as main output). Record findings and fix blockers before Task 15.

### Task 12: Two outputs (aggregate device)

**Files:**
- Create: `Sources/Decks/DecksOutputDevices.swift`
- Modify: `Sources/Decks/DecksAudioEngine.swift` (`.twoDevices`, matrix mixer, device binding), `Sources/Decks/DecksController.swift` (device changes, `headphonesDisconnected`), `Sources/Decks/UI/DecksWindowController.swift` (Outputs menu)
- Test: `Tests/AmpXTests/DecksOutputDevicesTests.swift`

**Interfaces:**
- Produces:

```swift
struct OutputDevice: Equatable, Sendable { let id: AudioDeviceID; let uid: String; let name: String; let kind: Kind
    enum Kind: Sendable { case builtInSpeakers, builtInHeadphones, usb, bluetooth, other } }
enum OutputChoice: Equatable, Sendable { case device(String), split, none }   // device by UID; none is never saved
enum DecksOutputDefaults {
    /// Spec § Outputs: main = built-in speakers; headphones = USB, else built-in headphones, else none.
    static func choose(devices: [OutputDevice], savedMain: String?, savedHeadphones: OutputChoice?) -> (main: String?, headphones: OutputChoice)
    static func routing(main: String?, headphones: OutputChoice, devices: [OutputDevice]) -> DecksRouting
}
@MainActor final class DecksOutputDevices {
    var devices: [OutputDevice] { get }
    var onChange: (@MainActor () -> Void)?        // kAudioHardwarePropertyDevices listener
    func makeAggregate(main: String, headphones: String) throws -> AudioDeviceID   // private, main = clock, drift correction on headphones
    func destroyAggregate()
}
```

Kinds: transport type `kAudioDeviceTransportTypeBuiltIn` with data source `'ispk'` → speakers, `'hdpn'` → headphones (fallback: name contains "Headphones"); `USB` → `.usb`; `Bluetooth`/`BluetoothLE` → `.bluetooth`.

`routing`: headphones device present and ≠ main → `.twoDevices`; headphones `.split` and main is not speakers → `.split`; everything else (`.none`, device missing, device = main, `.split` with main = speakers) → `.mainOnly`. Split is only ever the user's own choice (spec § Outputs).

- [ ] **Step 1: Spike (throwaway, not committed):** a test-target scratch test, skipped unless `TEST_RUNNER_AMPX_DECKS_SPIKE=1`, that builds a private aggregate of the speakers and the headphones device, binds an engine's output unit to it (`kAudioOutputUnitProperty_CurrentDevice`), and routes a 440 Hz tone to channels 1–2 and a 660 Hz tone to 3–4 through a matrix mixer (`AVAudioUnit` with `kAudioUnitType_Mixer` / `kAudioUnitSubType_MatrixMixer`; set master, input, output and crosspoint volumes, all default to 0). Run 10 minutes with the user listening. **Then measure the fixed delay:** play the same click on both outputs, log each device's reported latency (`kAudioDevicePropertyLatency`, `kAudioDevicePropertySafetyOffset`, `kAudioStreamPropertyLatency`), and let the user, with one ear on the headphones, step a delay on one output until the clicks coincide. Record both numbers here. **Pass:** each tone only on its device, no glitch or drift. **Fail:** switch the two-device path to manual realtime rendering driven by an `AudioDeviceIOProc` on the aggregate (spec § Outputs) and re-run the spike before Step 2.
- [ ] **Step 2: Write the failing tests** for `DecksOutputDefaults` (pure):
  - speakers + USB → main speakers, headphones USB, routing `.twoDevices`;
  - speakers + built-in headphones → headphones built-in;
  - speakers only → headphones `.none`, routing `.mainOnly`;
  - built-in headphones only → main headphones, `.none`, routing `.mainOnly`; with a saved `.split` → `.split`;
  - saved `.split` with speakers as main → the defaults apply;
  - headphones = main device → `.mainOnly`;
  - saved headphones UID present → it wins; saved UID absent → defaults;
  - headphones device unplugged (saved UID missing) → `.mainOnly` (Review Focus 3).
- [ ] **Step 3: Run `DecksOutputDevicesTests`; expect FAIL.**
- [ ] **Step 4: Implement** `DecksOutputDevices`, the `.twoDevices` final stage (master stereo → matrix inputs 1–2 → outputs 1–2; headphones stereo → inputs 3–4 → outputs 3–4; output format 4 channels, discrete layout), and in `DecksController`: on `onChange`, recompute routing; going to `.mainOnly` because the headphones vanished sets `headphonesDisconnected = true` without pausing; their return clears it and restores `.twoDevices`. A short gap in the mix is fine. With no headphones device since the window opened, the banner reads `NO HEADPHONES` (replace the `headphonesDisconnected` flag with an optional notice enum: `.notFound`, `.disconnected`). `DecksWindowController.showWindow` starts with the chosen routing, never a hard-coded `.split`. If Step 1 found an audible offset, put an `AVAudioUnitDelay` (`wetDryMix` 100, `feedback` 0) with the measured delay on the earlier output in `.twoDevices`; otherwise add nothing. Destroy the aggregate on window close and in `applicationWillTerminate`.
- [ ] **Step 5: Add the Outputs menu** to the DECKS window (a pop-up in the screen strip's corner, as the window has no menu bar of its own): `Main Output` ▸ devices; `Headphones Output` ▸ devices except the main one + `Split (Same Device)`, which is disabled while the main output is the built-in speakers. Choices saved in `UserDefaults` under `AmpXDecksMainOutput` / `AmpXDecksHeadphonesOutput`.
- [ ] **Step 6: Run; expect PASS.** Manual check with the user: speakers + headphones (USB-C adapter or the jack), a 10-minute mix with no drift; unplug the headphones mid-mix → mix continues, banner; plug back → cue returns.
- [ ] **Step 7: Commit** `feat(decks): two-device output through a private aggregate device`.

---

## Part 4: Spec revision 2

### Task 16: Hot cues, load point and BEAT SYNC like rekordbox

**Files:**
- Modify: `Sources/Decks/DeckTransport.swift`, `Sources/Decks/DeckTempo.swift`, `Sources/Decks/DecksController.swift`
- Test: `Tests/AmpXTests/DeckTransportTests.swift`, `Tests/AmpXTests/DeckTempoTests.swift`, `Tests/AmpXTests/DecksControllerTests.swift`

**Interfaces:**
- `DeckTransport.autoCue(grid:cues:)` becomes `loadPoint(grid:cues:)`: the earliest `start` among cues with `type == 0` and `number` in `-1 ... 7`; else the first downbeat; else 0.
- `DeckTransport.padPressed` on a set pad: paused → `[.seek(cue), .play]`; playing → `[.seek(target)]`. With `quantize` and a grid, `target = cue + BeatSync.phaseOffset(followerGrid: grid, followerTime: cue, leaderGrid: grid, leaderTime: position)`, clamped to `0...duration`; otherwise `target = cue`.
- `DeckTempo` gains `private(set) var heldRate: Double?` and `mutating func cancelSync()` (`heldRate = syncRate; syncRate = nil`). `baseRate = syncRate ?? heldRate ?? slider rate`. A new `mutating func moveSlider(to:)` clamps to −1…1 and clears `heldRate`. `step(_:)` starts from the held tempo when there is one, then clears it, so a key press never jumps the tempo.
- `DecksController`: `setSync(false, …)` calls `cancelSync()`; `setTempoSlider` calls `moveSlider(to:)`; both leave the slider alone while `sync` is on.

- [ ] **Step 1: Write the failing tests.**
  - `DeckTransportTests`: rename the `autoCue` tests; memory cue 12.3 + hot cue 0.5 → `cuePoint == 0.5`; memory cue 12.3 alone → 12.3; a loop (`type 4`) at 0.2 is ignored. Replace `testPadJumpWhilePausedStaysPaused` with `testPadJumpWhilePausedPlays`: `[.seek(0.5), .play]`. Add `testQuantizedJumpKeepsBeatPhase`: pad at 30.0, playing at 80.1 → seek ≈ 30.1; at 80.4 → ≈ 29.9; `quantize == false` → exactly 30.0.
  - `DeckTempoTests`: `syncRate = 1.04`, `cancelSync()` → `rate == 1.04`; then `moveSlider(to: 0)` → `rate == 1`; held 1.04 at ±10%, `step(0.05)` → `percent ≈ 4.05`.
  - `DecksControllerTests`: `testSyncOnPausedDeckStartsInPhase`: deck 0 playing and rendered 0.3 s, deck 1 paused, `syncPressed(1)` → `sync == true`; `playPressed(1)` → the two decks' beat fractions differ by < 0.02. `testCancelSyncHoldsTempo`: rate unchanged after the second `syncPressed(1)`. `testSyncIgnoresSlider`: `setTempoSlider(0.5, deck: 1)` while synced leaves slider and rate unchanged.
- [ ] **Step 2: Run the three suites; expect FAIL.**
- [ ] **Step 3: Implement.** In `syncPressed`, drop the `isPlaying` requirement on the leader (both grids still required) and apply the phase seek only when both decks play. In `playPressed`, when the result is `[.play]`, `sync` is on and the leader plays, seek by `phaseOffset` before playing. Holding CUE (Cue Point Sampler) doesn't align.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): hot cues, load point and beat sync like rekordbox`.

### Task 17: LOAD moves nothing else

**Files:**
- Modify: `Sources/Decks/DecksMixer.swift`, `Sources/Decks/DecksBrowse.swift`, `Sources/Decks/DecksController.swift`
- Test: `Tests/AmpXTests/DecksMixerTests.swift`, `Tests/AmpXTests/DecksBrowseTests.swift`, `Tests/AmpXTests/DecksControllerTests.swift`

**Interfaces:**
- Remove `DecksMixer.loadAllowed` and `DecksBrowse.takeForLoad`. `DecksController.load(deck:)` is refused while `decks[deck].isPlaying`, and loads `browse.highlighted` without moving it.
- The new `DeckState` keeps the old `tempo` (slider, range, held rate) with `bend = 0`. `sync` stays on only if the new track and the other deck both have a grid; otherwise it is cancelled.

- [ ] **Step 1: Write the failing tests.** Remove `testLoadLock` and `testTakeForLoadAdvancesAndStaysOnLast`. In `DecksControllerTests`: the highlight is still 0 after a load (update `testLoadAutoCuesToFirstDownbeat`, and move the highlight explicitly in tests that relied on it advancing); `testLoadLockRefuses` also with fader 0; `testLoadKeepsTempo`: slider 0.5 at ±10%, load → slider 0.5 and the engine's rate 1.05; `testLoadWithoutGridCancelsSync`.
- [ ] **Step 2: Run the three suites; expect FAIL.**
- [ ] **Step 3: Implement.** Replace `engine.setRate(1, …)` in `load` with `pushRate(deck)`.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): LOAD leaves the highlight and controls alone`.

### Task 18: Jog while paused, LOW keys, held keys

**Files:**
- Modify: `Sources/Decks/DecksController.swift`, `Sources/Decks/DecksKeyMap.swift`, `Sources/Decks/UI/DecksPanelView.swift`, `Sources/Decks/UI/DecksWindowController.swift`
- Test: `Tests/AmpXTests/DecksControllerTests.swift`, `Tests/AmpXTests/DecksKeyMapTests.swift`, `Tests/AmpXTests/DecksWindowTests.swift`

**Interfaces:**

```swift
// DecksController
/// The mouse on the jog wheel. SHIFT: search 20 s per turn. Paused: move 1.8 s per turn. Playing: bend.
func jogTurn(deck: Int, turns: Double, elapsed: Double)   // bend = clamp(turns / elapsed × 0.1, −0.2…0.2)
// DecksKeyAction
case lowStep(Int, Double)   // R/T deck 1, Y/U deck 2: ∓0.05 of the knob
// DecksPanelView
func repeatHeldKeys()       // called by the window's tick
```

- A mouse bend returns to 0 after 3 ticks (0.1 s) without `jogTurn`, so holding the wheel still stops the bend. A key bend lasts until key-up.
- A jog key held on a paused deck moves it 0.25 s of track per second, in `tick()`. Paused movement is silent; the zoomed waveform shows where the beat is.
- macOS only auto-repeats the last key pressed, so the panel ignores `isARepeat` and repeats by itself: a set of held key codes, each acting once on key-down, then every 2nd tick from the 12th (0.4 s). Cleared on key-up and when the window resigns key.
- `faderStep` becomes ±0.05, so a held fader takes about 1.3 s for its full travel.

- [ ] **Step 1: Write the failing tests.**
  - Controller: paused at 0.5, `jogTurn(turns: 0.5, elapsed: 0.1)` → position 1.4, still paused, `bend == 0`; playing, `turns 0.05, elapsed 0.1` → bend 0.05, and 0 after 3 ticks; with SHIFT, `turns 0.1` moves 2 s; paused with `setBend(0.03)`, 30 ticks → position +0.25 (±0.01).
  - Key map: `R` → `.lowStep(0, -0.05)`, `T` → `.lowStep(0, 0.05)`, `Y`/`U` for deck 2; `label(for: .mixer(.low(0))) == "R T"`; no key maps twice.
  - Window: hold `D` and `J` together, call `repeatHeldKeys()` 14 times → fader 1 fell and fader 2 rose by the same number of steps; key-up of `D` stops only fader 1; resigning key stops both. Update `testKeysDriveTheMixer` for the new step and repeat.
- [ ] **Step 2: Run the three suites; expect FAIL.**
- [ ] **Step 3: Implement.** The view passes `delta / (2π)` and the elapsed time to `jogTurn`; the bend and search maths move out of the view.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(decks): paused jog, LOW keys and simultaneous held keys`.

### Task 19: Main player guard and screen simplification

**Files:**
- Modify: `Sources/Decks/DecksController.swift`, `Sources/Decks/UI/DecksWindowController.swift`, `Sources/Decks/UI/DecksScreenView.swift`
- Test: `Tests/AmpXTests/DecksWindowTests.swift`, `Tests/AmpXTests/DecksScreenTests.swift`

- [ ] **Step 1: Write the failing test:** with DECKS open and a deck playing, `player.isPlaying = true` then the window's `tick()` → both decks paused at their positions, and the main player is left alone. Remove `testZoom`.
- [ ] **Step 2: Run both suites; expect FAIL.**
- [ ] **Step 3: Implement.** `DecksController.pauseAll()`; the window's `tick()` (made internal) calls it when `mainPlayer.isPlaying` goes from false to true. Delete `DecksZoom` and its ⌘+/⌘− handling (a constant 8 s span; keep the part of `performKeyEquivalent` that claims console keys) and `keyColor` (keys use the row's colour).
- [ ] **Step 4: Run; expect PASS.** Check with `shoot.sh` that the whole window fits this Mac's screen.
- [ ] **Step 5: Commit** `feat(decks): pause decks when the main player starts, simplify the screen`.

### Task 20: LOW that removes the bass

A 70 Hz shelf at −26 dB takes only about 8 dB off at 100 Hz (computed for a standard second-order shelf), so a bass swap would leave both basslines playing.

**Files:**
- Modify: `Sources/Decks/DecksAudioEngine.swift` (after Task 12 is committed)
- Test: `Tests/AmpXTests/DecksAudioEngineTests.swift`

- [ ] **Step 1: Write the failing test** `testLowKillRemovesBass`: render sine files with `low = 0` and compare with `low = 0.5`: 60 Hz and 100 Hz at least 20 dB down, 1 kHz within 1 dB. In `testEQBands`, drop the 70 Hz assertion.
- [ ] **Step 2: Run `DecksAudioEngineTests`; expect FAIL.**
- [ ] **Step 3: Implement:** raise the low shelf's frequency, starting at 200 Hz, until the test passes.
- [ ] **Step 4: Run; expect PASS.** The user judges it by ear in Task 11; keep the test's limits if the frequency is tuned.
- [ ] **Step 5: Commit** `fix(decks): LOW removes the bass for a bass swap`.

---

## Part 3: Rehearse Transitions

### Task 13: Pair marks

**Files:**
- Modify: `Sources/Playlist/PlaylistStateStore.swift` (`var pairMarks: [String: PairMark]?`, keyed by the incoming track's path), `Sources/PlaylistManager.swift`, `Sources/Modules/Playlist/PlaylistRowsView.swift`
- Create: `Sources/Playlist/PairMark.swift`
- Test: `Tests/AmpXTests/PlaylistStateStoreTests.swift`, `Tests/AmpXTests/PlaylistManagerTests.swift`

**Interfaces:**
- Produces: `enum PairMark: String, Codable, Sendable { case good, practise }`; `PlaylistManager.pairMark(forIncoming track: Track) -> PairMark?`, `setPairMark(_ mark: PairMark?, forIncoming track: Track)`; `PlaylistManager.rehearseMarkedOnly: Bool` (not persisted).

- [ ] **Step 1: Write the failing tests:** an old state JSON without `pairMarks` decodes with `nil`; marks round-trip through `persistState` and restore; removing a track drops its mark; the row for a `.good` incoming track draws `✓`, `.practise` draws `•` (check via the row model the existing row tests use).
- [ ] **Step 2: Run both suites; expect FAIL.**
- [ ] **Step 3: Implement.** The mark sits in the row's right gutter, where the `AUTO` tag sits, without moving it.
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** `feat(playlist): pair marks for rehearsed transitions`.

### Task 14: Rehearsal coordinator

**Files:**
- Create: `Sources/DJ/RehearsalCoordinator.swift`, `Sources/DJ/RehearsalPlan.swift`
- Modify: `Sources/DJ/AutomixCoordinator.swift` (publish blend switches: `let blendSwitched = PassthroughSubject<Track, Never>()`, sent in `trackChanged`), `Sources/Utilities/AmpXMenuCatalog.swift` + `AmpXMenuBuilder.swift` (Playback ▸ `Rehearse Transitions`, `Rehearse Marked Only`), `Sources/AmpXApplicationController.swift`, `Sources/Modules/Player/PlayerModuleContent.swift` (marquee shows `caption` when non-nil)
- Test: `Tests/AmpXTests/RehearsalPlanTests.swift`, `Tests/AmpXTests/RehearsalCoordinatorTests.swift`

**Interfaces:**
- Consumes: `MixPoints.plan(outgoing:incoming:outgoingRate:outgoingPosition:settings:)`, `MixPlan`, `AutomixLibrary.track(url:duration:)`, `AutomixDeckControlling.liveEffectiveState()`, `AudioPlayer.seek(to:)`, `PlaylistManager.nextTrackIndex()`, `pairMark(forIncoming:)`, `rehearseMarkedOnly`.
- Produces:

```swift
enum RehearsalPlan {
    static let leadIn = 30.0, tail = 15.0
    /// Where A starts playing: 30 s of playback before the mix-out, at A's rate.
    static func leadInStart(_ plan: MixPlan, outgoingRate: Double) -> Double        // max(0, outgoingStart − 30·rate)
    /// B's file time 15 s of playback after the blend ends.
    static func resumeJump(_ plan: MixPlan, outgoingRate: Double, incomingRate: Double) -> Double
        // incomingStart + (length / outgoingRate) · incomingRate + 15 · incomingRate
    static func caption(index: Int, count: Int, a: Track, b: Track, plan: MixPlan, aGrid: MixGrid?, aKey: String?, bKey: String?, aBPM: Double?, bBPM: Double?) -> String
}
@MainActor final class RehearsalCoordinator: ObservableObject {
    @Published private(set) var caption: String?
    var isOn: Bool { get }
    init(settings: AutomixSettingsStore, playlist: PlaylistManager, player: AudioPlayer, automix: AutomixCoordinator, library: @escaping @MainActor () -> AutomixLibrary?)
    func start(); func stop()
    func tick() async        // driven by the same clock as Automix
    func mark(_ mark: PairMark)   // G / R, applied to the current pair's incoming track
}
```

Behaviour (spec § Design): `start` turns Automix on and seeks the live track to `leadInStart` for (live → next). On `blendSwitched`, wait until the new live track's file time ≥ `resumeJump`, then plan (live → next) and seek to its `leadInStart`; with no next track, stop playback at `resumeJump` and turn rehearsal off. A track started any other way (Next, Previous, double-click) is seeked to its own `leadInStart`. With `rehearseMarkedOnly`, pairs whose incoming mark is not `.practise` are skipped: play the next marked pair's outgoing track from its `leadInStart`. `stop` leaves Automix and playback as they are and clears `caption`. `G` / `R` are handled in the Player and Playlist key routing while rehearsal is on (`AmpXKeyRouter`), calling `mark`.

Caption format: `3/19  A → B  out bar 113 · 8A → 9A (+1) · 124.0 → 125.5 (+1.2%) · Intro/Outro 32 bars` (bar from `aGrid.bar(at: plan.outgoingStart)` + 1; key relation from `MixesWell.keyRelation(_:_:)`, tagged as MIXES WELL tags it; method `Crossfade 6 s` for `.crossfade`).

- [ ] **Step 1: Write the failing tests.**
  - `RehearsalPlanTests`: plan with `outgoingStart 200, incomingStart 10, length 32` → `leadInStart(rate 1) == 170`, `(rate 1.05) == 168.5`, outgoingStart 20 → 0; `resumeJump(rate A 1, B 1.02) == 10 + 32·1.02 + 15.3`; caption string exactly as above for a fixture pair; crossfade caption ends `Crossfade 6 s`.
  - `RehearsalCoordinatorTests` (with `MockAutomixDeck`-style fakes): `start` seeks to the lead-in; after a blend switch, seeks at the resume point to the next lead-in; last track stops at the resume point (Review Focus 5); a crossfade pair's lead-in is 30 s before the crossfade (Review Focus 5); marked-only skips unmarked pairs; `stop` clears the caption and leaves Automix on.
- [ ] **Step 2: Run both suites and `AutomixCoordinatorTests`; expect FAIL for the new ones, PASS for Automix's.**
- [ ] **Step 3: Implement.** Menus: `Rehearse Transitions` (toggle, checked when on), `Rehearse Marked Only` (toggle on `rehearseMarkedOnly`).
- [ ] **Step 4: Run; expect PASS (Automix suites unchanged).**
- [ ] **Step 5: Commit** `feat(dj): Rehearse Transitions`.

### Task 15: Full check and docs

- [ ] **Step 1:** `./scripts/run-tests.sh`; expect no failures. Fix any before going on.
- [ ] **Step 2:** Update the specs: the Practice Decks spec is already at revision 2, so only record what the build changed (the LOW frequency, the measured output delay); DJ mode spec *Non-goals* gets the one-line pointer to the Practice Decks spec; `docs/TECH_STACK.md` gains a line for CoreAudio aggregate devices and the matrix mixer (the file is on `develop`, not yet on this branch: add the line when the branch has it). `git add -f` the specs.
- [ ] **Step 3: Commit** `docs: practice decks as built`.
- [ ] **Step 4:** Tell the user how to run it (`./build.sh --run`), and list the manual checks still open from Tasks 11 and 12, plus the spec's *Gig setup* list for the user to set in rekordbox on this Mac and try with the FLX4 connected. Do not push or open a PR until asked.
