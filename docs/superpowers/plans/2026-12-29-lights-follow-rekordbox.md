# Lights follow rekordbox — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** While rekordbox plays, AmpX finds the track and place by listening, drives the lights from it, and shows it in a Rekordbox window.

**Architecture:** An XPC service lists rekordbox's open audio files, a process tap gives its master sound, and a pure matcher turns both into a track, a place and a speed. That becomes a `RekordboxFollowStatus`, the one state that both `LightsController` and the window read. `LightsTimeline` only learns to hold a look.

**Tech Stack:** Swift 6, Core Audio process taps, XPC, Accelerate (vDSP), AppKit, XCTest. No new dependency.

**Spec:** `docs/superpowers/specs/2026-12-29-lights-follow-rekordbox-design.md`, with `lights-follow-rekordbox/mockup.png`

**Reference:** `~/ampx-spikes/lights-follow-rekordbox` holds the throwaway version this plan ports: `match.py` and `track2.py` (matcher), `replay2.py` (which track is live, and the truth table), `listen.swift` (tap), `svc/main.swift` (service), `mock.py` (window geometry, colours and texts), and the recordings. Port the behaviour, not the style. Never commit the recordings: they are copyrighted music.

## Decisions for the user

1. **Files over 30 minutes aren't followed** and show NO DATA. A search through a two-hour set would take seconds. 30 minutes is AmpX's existing limit for a set.
2. **"Recording not allowed" can't be told from "nothing is playing":** macOS gives silence for both. The window names both causes until the first sound arrives.
3. **After a pause, the look stays frozen while AmpX searches again**, instead of going to Home. Home comes after 20 s.

## Global Constraints

- Deployment target 26.0. `docs/CODE_STANDARDS.md` and `docs/PROCESS.md` hold. No `Co-Authored-By`. Push only when asked. Never `--no-verify`.
- The MIDI contract and Lightkey don't change. Notes stay 60 to 71.
- rekordbox, its database and its files are only read.
- The tap takes channels 1 and 2 of rekordbox's output. The headphone cue is on 3 and 4 and must stay out. The tap never mutes rekordbox.
- Sound stays in memory and is never written to disk.
- **Playback ▸ Follow rekordbox** is off by default and remembered. **View ▸ Rekordbox** starts closed. Neither changes the other.
- AmpX's own playback wins while it plays.
- Window: 490 × 255 pt, title `REKORDBOX`. Texts exactly as in Task 9.
- Run a suite with the filtered command in `docs/PROCESS.md`. Below, "Run `X`" means that command with `-only-testing:AmpXTests/X`.

## Review Focus

- **A short silent gap inside a track:** the look freezes and the same track is found again near the same place, not a bar off (Task 4).
- **An MP3 with encoder padding:** the grid is shifted as in Automix, so the beat isn't 25 to 50 ms late (Task 2).
- **The same track loaded on both decks:** it counts as one track and is followed (Task 6).
- **The XDJ-RX is unplugged, or rekordbox quits, while following:** the tap is rebuilt on the new output, or the lights are released. No hang (Tasks 5 and 6).
- **rekordbox analyses a folder and opens dozens of files:** only the 4 newest are decoded, and the live track is kept (Task 6).

## Files

| File | Responsibility |
|---|---|
| `Services/RekordboxFiles/main.swift`, `OpenAudioFiles.swift`, `RekordboxFilesProtocol.swift` | The XPC service |
| `Sources/Follow/RekordboxFilesClient.swift` | Asks the service |
| `Sources/Follow/RekordboxTrackLookup.swift` | A file path to a `Deck` with grid and sections |
| `Sources/Follow/SoundFeatures.swift`, `SoundTrack.swift` | Sound to bands; matching against one track |
| `Sources/Follow/TrackFollower.swift` | Which track, where, how fast. Pure |
| `Sources/Follow/RekordboxTap.swift` | rekordbox's sound |
| `Sources/Follow/RekordboxFollowStatus.swift` | The published state, and its `LightsMoment` |
| `Sources/Follow/RekordboxFollower.swift` | The setting and the loop |
| `Sources/Follow/RekordboxReadout.swift` | The window's texts. Pure |
| `Sources/Modules/Rekordbox/*` | The window |

---

# Part 1: following and lights

### Task 1: The service that lists rekordbox's open files

**Files:**
- Create: the three files in `Services/RekordboxFiles/`, `Services/RekordboxFiles/Info.plist`, `Sources/Follow/RekordboxFilesClient.swift`
- Modify: `AmpX.xcodeproj/project.pbxproj`
- Test: `Tests/AmpXTests/RekordboxFilesTests.swift`

**Interfaces — Produces:**

```swift
@objc protocol RekordboxFilesProtocol {
    /// Path to bookmark, for each audio file rekordbox has open. Empty when it isn't running.
    func openFiles(reply: @escaping @Sendable ([String: Data]) -> Void)
}
/// Regular open files of a process with extension mp3, wav, aif, aiff, flac, m4a, mp4 or aac, any case. Sorted, no duplicates.
func openAudioFiles(pid: pid_t) -> [String]

struct RekordboxOpenFile: Sendable, Hashable { let path: String; let bookmark: Data }   // path is NFC
struct RekordboxFilesClient: Sendable { func openFiles() async throws -> [RekordboxOpenFile] }
```

The method takes no arguments on purpose. The service has no sandbox, so it must not list another process or bookmark a path the app names. It finds rekordbox itself, by bundle ID `com.pioneerdj.rekordboxdj`.

Checked on 2026-12-29 with rekordbox 6.8.8: from a sandboxed app, opening a listed file directly was refused, and opening it through a bookmark made by the service with `options: []` worked.

- [ ] **Step 1: Write the failing tests**

```swift
func testListsOpenAudioFilesOnly() throws {
    // Copy short.wav to a temporary folder as "a.WAV" and "b.txt", and open both with FileHandle.
    XCTAssertEqual(openAudioFiles(pid: getpid()).filter { $0.hasPrefix(folder) }, [folder + "/a.WAV"])
    // After closing the handles the list has neither.
}
func testTheAppReachesItsService() async throws {
    _ = try await RekordboxFilesClient().openFiles()   // doesn't throw, with or without rekordbox
}
```

Compare real paths: `/var` is a link to `/private/var`.

- [ ] **Step 2: Add the target.** `RekordboxFiles`, product type `com.apple.product-type.xpc-service`, bundle ID `com.ampx.macos.rekordbox-files`, no entitlements file, signing and Swift settings as `AmpX`. `Services/RekordboxFiles` is a synchronized folder of that target. Exception sets add `RekordboxFilesProtocol.swift` to `AmpX` and `OpenAudioFiles.swift` to `AmpXTests`. `AmpX` depends on the target and embeds it with a copy phase to `$(CONTENTS_FOLDER_PATH)/XPCServices` (`dstSubfolderSpec = 16`), code sign on copy. `Info.plist`: `XPCService` ▸ `ServiceType` = `Application`.
- [ ] **Step 3: Run `RekordboxFilesTests`.** Expected: fails to compile, nothing defined.
- [ ] **Step 4: Implement.** Listing: `proc_pidinfo(PROC_PIDLISTFDS)`, then `proc_pidfdinfo(PROC_PIDFDVNODEPATHINFO)`, as in `svc/main.swift`. The client opens a connection per call and invalidates it. An interruption or invalidation before the reply throws, so the call can't hang.
- [ ] **Step 5: Run `RekordboxFilesTests`.** Expected: PASS.
- [ ] **Step 6: Check both builds.** `./build.sh` and `./build.sh --release`, then `codesign --verify --deep --strict` on each app and `ls AmpX.app/Contents/XPCServices`. Expected: no signing error, one `.xpc`.
- [ ] **Step 7: Commit** `feat(lights): list rekordbox's open files from a service`

### Task 2: What a file is

**Files:**
- Create: `Sources/Follow/RekordboxTrackLookup.swift`
- Modify: `Sources/Library/Rekordbox/RekordboxDatabase.swift`
- Test: `Tests/AmpXTests/RekordboxTrackLookupTests.swift`, `RekordboxDatabaseTestSupport.swift`

**Interfaces — Produces:**

```swift
// RekordboxDatabaseDetails gains `var genre: String?`, from djmdGenre.Name by GenreID.
actor RekordboxTrackLookup {
    enum Failure: Error { case noFolder, noDatabase }
    init(folder: @escaping @Sendable () -> URL?, database: @escaping @Sendable (URL) -> RekordboxDatabase?)
    /// Always a deck. `grid` is nil when rekordbox has no beats for the file, or doesn't know it.
    func deck(path: String, url: URL, duration: Double) throws(Failure) -> AutomixStatus.Deck
}
```

Values: `title` is `Artist - Title`, or the title alone without an artist, or the file name for an unknown file. `camelot` comes from `CamelotKey.from(musicalKey:)`. `grid` is `MixGrid(segments: RekordboxAnalysisFile.beatGrid(dat:), duration:, shift: EncoderPadding.seconds(for: url))`. `phrases` come from the `.EXT` next to the `.DAT` under `share`.

- [ ] **Step 1: Add `("djmdGenre", "Name VARCHAR(255)")` to the test database's `detailTables`.** Leave `knownTables` alone: its hash guards what AmpX writes.
- [ ] **Step 2: Write the failing tests**
  - `testReadsATrackByItsPath`: a track with artist, key `Am`, genre `Psy-Trance` and files from `ANLZTestData` gives `title == "Artist - Title"`, `camelot == "8A"`, `genre == "Psy-Trance"`, a grid and the phrases.
  - `testMatchesADecomposedPath`: the database holds an NFD path and the lookup gets NFC. Same deck.
  - `testShiftsTheGridOfAnMP3`: with a LAME fixture, `grid.time(ofBeat: 0)` equals the stored first beat minus `EncoderPadding.seconds(for: url)`, accuracy 0.0001.
  - `testUnknownAndUnanalysedFilesHaveNoGrid`: both give a deck with `grid == nil`; the unknown one's title is its file name.
  - `testReadsTheDatabaseAgainOnlyForAnUnknownPath`: two lookups of known tracks open the database once; a track added later is found.
  - `testNoFolderAndNoKeyThrow`: `.noFolder` and `.noDatabase`.
- [ ] **Step 3: Run `RekordboxTrackLookupTests`.** Expected: fails to compile.
- [ ] **Step 4: Implement.** Keep `readTracks()` as a dictionary by NFC path. Hold the folder's security scope while reading.
- [ ] **Step 5: Run `RekordboxTrackLookupTests` and the existing `RekordboxDatabaseTests` and `RekordboxDirectCollectionTests`**. Expected: PASS.
- [ ] **Step 6: Commit** `feat(lights): read a rekordbox track by its file`

### Task 3: Match sound against one track

**Files:**
- Create: `Sources/Follow/SoundFeatures.swift`, `Sources/Follow/SoundTrack.swift`
- Test: `Tests/AmpXTests/SoundTrackTests.swift`, `SoundTestSongs.swift`

**Interfaces — Produces:**

```swift
struct SoundFeatures: Sendable {
    static let sampleRate = 12000.0, framesPerSecond = 100.0, bands = 32
    let frames: Int
    let values: [Float]                                   // frames × bands
    static func power(_ samples: [Float]) -> SoundFeatures
    func shape() -> SoundFeatures
    func suffix(frames: Int) -> SoundFeatures
}
struct SoundTrack: Sendable, Identifiable {
    struct Match: Sendable { let score, time, rate, margin: Double }   // time: of the query's last frame
    static let maximumDuration = TrackClass.setMinimumDuration         // 1800 s
    let id: UUID
    let duration: Double
    let power, shape: SoundFeatures
    init(id: UUID, samples: [Float])
    static func samples(of url: URL) async throws -> [Float]           // mono, 12 kHz; checks cancellation
    func search(_ sound: SoundFeatures, rates: [Double]) -> Match?     // `sound` is a shape
    func refine(_ sound: SoundFeatures, near time: Double, rate: Double) -> Match
}
```

The numbers, all from `match.py`:

- **Power:** frame *i* is centred on sample 120·*i*, zero padded. Hann window of 1024, squared magnitude, 32 triangular mel bands (`2595·log10(1 + f/700)`) from 40 to 5500 Hz, each divided by its sum.
- **Shape:** `ln(p + 0.001·median(frame means) + 1e-12)` minus its centred 100-frame average, reflected at the ends. The relative floor is what makes a quiet recording match.
- **Search:** on frames and bands averaged in pairs. For each rate, resample the sound to track time, remove each band's mean, cross-correlate by FFT summed over the bands, and divide by `sqrt(max(e, 0.1·median(e))·|q|²)`. `margin` is the best score minus the best one more than 8 coarse frames away.
- **Refine:** full resolution, ±5 frames at rates −0.002, 0 and +0.002 from the given one, then a parabola through the best frame and its neighbours for a place between frames.

`SoundTestSongs` in the tests: `song(seed: UInt64, bpm: Double, seconds: Double) -> [Float]`, a kick on each beat, noise hats, and a chord from a seeded generator that changes every bar, so no two bars are the same. `play(_ song:, from: Double, seconds: Double, rate: Double = 1, gain: Float = 1) -> [Float]` resamples linearly.

- [ ] **Step 1: Write the failing tests**
  - `testFindsThePlaceAtEverySpeed`: 4 s from 60 s of a 180 s song at rates 0.92, 0.97, 1, 1.03 and 1.08, searched over `stride(0.92 ... 1.08, 0.005)`: score > 0.8, time within 0.05 s, rate within 0.005.
  - `testVolumeDoesNotMatter`: the same with gains 1 and 0.01: scores within 0.05.
  - `testAnotherSongScoresLow`: score < 0.5.
  - `testARepeatedSongHasNoMargin`: a song made of one 16 s part played 8 times has margin < 0.04.
  - `testRefineFindsTheFraction`: from 0.03 s off, the time is within 0.004 s.
  - `testReadsAFileAsMono12k`: `short.wav` gives duration × 12000 samples, ±200.
- [ ] **Step 2: Run `SoundTrackTests`.** Expected: fails to compile.
- [ ] **Step 3: Implement** with vDSP. A search does 33 rates × 16 bands: compute the track's spectra once in `init`, and sum over the bands before the one inverse FFT per rate.
- [ ] **Step 4: Run `SoundTrackTests`.** Expected: PASS. Then time one search in a Release build on a 7-minute song. Expected: under 200 ms, because the loop runs every 250 ms.
- [ ] **Step 5: Commit** `feat(lights): find a place in a track by its sound`

### Task 4: Follow, hold, pause and switch

**Files:**
- Create: `Sources/Follow/TrackFollower.swift`
- Test: `Tests/AmpXTests/TrackFollowerTests.swift`

**Interfaces — Consumes:** Task 3. **Produces:**

```swift
struct TrackFollower: Sendable {
    struct Place: Equatable, Sendable { let trackID: UUID; var time, rate, score: Double }
    enum State: Equatable, Sendable {
        case paused(Place?)
        /// The place of the pause it resumes from. Nil after 20 s, or when nothing was followed.
        case searching(from: Place?)
        case following(Place)
        /// Goes on at the last speed.
        case holding(Place)
    }
    static let window = 8.0, holdLimit = 20.0
    /// Keeps the places of tracks that stay.
    mutating func setTracks(_ tracks: [SoundTrack])
    /// `sound`: up to the last 8 s, ending at host time `host`. `Place.time` is the track's time at `host`.
    mutating func update(sound: [Float], host: Double) -> State
}
```

The rules, from `track2.py` with no controls and `replay2.py`. In this order at each update:

1. **Quiet** (peak of the last 0.25 s under 0.0001): the live track's place is kept as the pause, all places are dropped, state `.paused`.
2. **Window:** from 0.2 s before the first sound after a quiet spell, at most 8 s. Under 1.5 s, nothing is matched. Drop the last 5 frames of features, which are half padding, and add their length back to the place.
3. **Placed tracks** advance by elapsed time × rate and are refined. Score above 0.3 is accepted. 12 misses in a row drop the place.
4. **Full search:** each unplaced track at every update, over rates 0.92 to 1.08. A placed one at every 8th update when its score is above 0.85, else every 3rd, at its own rate. Search the whole window and also its last 3 s when it is longer than 4 s. When another track is placed with a score above 0.45, also search the sound without that track: its power times the 25th percentile per band of the sound-to-track ratio, subtracted, never under 3% of the sound.
5. **A result counts** when score > 0.8 and margin > 0.04. Or when it is within 0.1 s of where the last search of that track predicts, and score > 0.65 with a window over 3 s, or > 0.5 with one over 6 s, or > 0.3 while another track is placed. Or *(new)* when score > 0.8 and it is within 0.5 s of the pause it resumes from: that settles which of several equal bars it is.
6. **A placed track moves** only to a result more than 0.08 s away whose score is higher by 0.05. While one track scores above 0.93, places that score under 0.3 are dropped.
7. **Which is live:** the live track stays while it scores 0.5 or more. Otherwise the best track above 0.6 takes over. With neither, the state is `.holding` at the last speed, and after 20 s `.searching(from: nil)`.

- [ ] **Step 1: Write the failing tests**, feeding 250 ms at a time from `SoundTestSongs`:
  - `testFollowsWithinFourSeconds`: `.following` within 4 s, then to the end of 60 s within 0.02 s at every update.
  - `testFollowsASlowPitchChange`: rate from 1 to 1.03 over 30 s: never more than 0.05 s off.
  - `testSilenceIsPauseAndResumeContinues`: `.paused` within 0.5 s; then `.searching(from:)` with the pause's place; `.following` within 2.5 s.
  - `testAShortGapKeepsThePlace`: on the repeated song from Task 3, once followed, 1 s of silence: found again within 0.05 s of the true place, not a part away.
  - `testHoldsThroughASecondTrackAndSwitches`: song B fades in over 8 s on song A, then A stops. The state is never `.searching`, the live track changes once, from A to B, and B is right within 6 s of A's end.
  - `testNeverMovesOnAWeakMatch`: an unknown song at the same volume over A for 10 s: no place jump over 0.08 s that is wrong.
  - `testHoldEndsAfterTwentySeconds`: an unknown song alone after A: `.holding` for 20 s with the place advancing at the last rate, then `.searching(from: nil)`.
  - `testUnknownSoundIsNeverFollowed`: 30 s of noise: only `.searching`.
- [ ] **Step 2: Run `TrackFollowerTests`.** Expected: fails to compile.
- [ ] **Step 3: Implement.** If a test fails on a threshold, compare with `track2.py` on the same sound before changing a number.
- [ ] **Step 4: Run `TrackFollowerTests`.** Expected: PASS.
- [ ] **Step 5: Add the replay gate** `RekordboxReplayGateTests`, skipped unless `TEST_RUNNER_AMPX_REPLAY_FOLDER` is set. The folder holds `rec-first/audio.raw`, `rec-blend/audio.raw` (Int16, stereo, 44.1 kHz) and the three tracks as `0.flac`, `1.flac` and `2.flac`, in the order of `files.txt`. Put the copy in `~/Library/Containers/com.ampx.macos/Data/tmp/replay`, which the sandboxed test can read. Tracks and truth table as in `replay2.py`.

  The Python version gave this on 2026-12-29, counted from the first sound. The Swift one must be no worse:

  | Recording | Truth from | Found by | Wrong places |
  |---|---|---|---|
  | rec-first | 21.6 s | 25.5 s | 0 |
  | rec-first | 38.4 s, a resume | 40.0 s | 0 |
  | rec-first | 74.6 s, pitch sweeps in a quiet intro | not found | 0 |
  | rec-first | 88.6 s, a resume | 91.0 s | 0 |
  | rec-first | 93.8 s, a resume | 95.5 s | 0 |
  | rec-blend | 16.1 s | 17.75 s | 0 before 40 s |
  | rec-blend | 47.4 s, right after the mix | 52.25 s | at most 6 updates |

- [ ] **Step 6: Run the gate.** Expected: PASS. Delete the copy in the container afterwards.
- [ ] **Step 7: Commit** `feat(lights): follow the playing track through pauses and mixes`

### Task 5: Hear rekordbox

**Files:**
- Create: `Sources/Follow/RekordboxTap.swift`
- Modify: `Resources/Info.plist`, `Resources/AmpX.entitlements`, `docs/TECH_STACK.md`
- Test: `Tests/AmpXTests/SoundRingTests.swift`

**Interfaces — Produces:**

```swift
/// The last 8 s, mono at 12 kHz.
struct SoundRing: Sendable {
    /// Interleaved or not, takes channels 1 and 2. `host`: seconds, of the first frame.
    mutating func append(_ buffers: UnsafeMutableAudioBufferListPointer, format: AVAudioFormat, host: Double)
    /// `host` is the time just after the last sample. Nil before the first sound buffer.
    var latest: (samples: [Float], host: Double)? { get }
}
final class RekordboxTap: Sendable {
    init(pid: pid_t) throws                 // creates and starts
    var latest: (samples: [Float], host: Double)? { get }
    /// False when rekordbox's output device changed or went away: make a new tap.
    var isCurrent: Bool { get }
    func stop()
}
```

Host times are `AVAudioTime.seconds(forHostTime:)`, the same clock as `CACurrentMediaTime()`.

- [ ] **Step 1: Add to `Info.plist`** `NSAudioCaptureUsageDescription`: `AmpX listens to rekordbox to find the playing track and move the lights with it. Nothing is recorded.` Add to the entitlements `com.apple.security.device.audio-input`.
- [ ] **Step 2: Write the failing tests** for `SoundRing`: 4 channels at 44.1 kHz with a 440 Hz tone on 1 and 2 and noise on 3 and 4 give only the tone; `host` is the first buffer's host plus the duration given, within 1 ms, after 100 buffers; after 10 s it holds 8 s; a gap in host time over 0.1 s clears it.
- [ ] **Step 3: Run `SoundRingTests`.** Expected: fails to compile.
- [ ] **Step 4: Implement both.** The tap follows `listen.swift`: `CATapDescription(processes:deviceUID:stream:)` with stream 0, private and unmuted, in a private aggregate device with drift compensation and auto start. The device is the one of rekordbox's output devices with the most output channels, the first if equal. The IO block runs on its own dispatch queue, not on the audio thread, so an `OSAllocatedUnfairLock` round the ring is safe; say so in a comment. `stop()` destroys the IO proc, the aggregate device and the tap, in that order, also when `init` fails half way.
- [ ] **Step 5: Run `SoundRingTests`.** Expected: PASS.
- [ ] **Step 6: Record in `docs/TECH_STACK.md`**, under Lights: the process tap with its permission and entitlement, and the unsandboxed XPC service with the one thing it does and why.
- [ ] **Step 7: Commit** `feat(lights): listen to rekordbox's master output`

### Task 6: One state, and the lights that follow it

**Files:**
- Create: `Sources/Follow/RekordboxFollowStatus.swift`, `Sources/Follow/RekordboxFollower.swift`
- Modify: `Sources/Lights/LightsTimeline.swift`, `Sources/Lights/LightsController.swift`, `Sources/AmpXApplicationController.swift`, `Sources/AmpXAppDelegate.swift`, `Sources/Utilities/AmpXMenuCatalog.swift`, `Sources/Utilities/AmpXMenuBuilder.swift`
- Test: `Tests/AmpXTests/RekordboxFollowerTests.swift`, `LightsHoldTests.swift` (a `LightsTimelineTestCase`), `LightsControllerTests.swift`, `AmpXMenuCatalogTests.swift`, `AmpXMenuBuilderTests.swift`

**Interfaces — Consumes:** Tasks 1, 2, 4 and 5. **Produces:**

```swift
// LightsMoment gains `var holds = false`.

struct RekordboxFollowStatus: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case off, closed, paused, searching, following, holding }
    enum Problem: Equatable, Sendable { case noFolder, noDatabase, noSound, noData }
    var phase = Phase.off
    var problem: Problem?
    /// "6.8.8"
    var version: String?
    /// The live track. While searching after a pause, the paused one.
    var now: AutomixStatus.Deck?
    /// The other track, the one loaded last.
    var also: AutomixStatus.Deck?
    var loaded = 0
    /// The look when `now` was last followed, for a hold or a pause. Nil while following.
    var frozenLook: LightsLook?
    /// `now`'s time and rate at `host`.
    var fileTime = 0.0, rate = 1.0, host = 0.0
    /// Goes on at `rate` while following or holding, else stands still.
    func time(at host: Double) -> Double
    /// Nil when there is nothing to follow: the player decides.
    func moment(at host: Double) -> LightsMoment?
}

protocol RekordboxInput: Sendable {
    func version() async -> String?                       // nil: not running
    func openFiles() async throws -> [RekordboxOpenFile]
    /// Starts listening if needed, and again when the output changed.
    func latest() async throws -> (samples: [Float], host: Double)?
    func stop() async
}

@MainActor @Observable final class RekordboxFollower {
    static let settingsKey = "AmpX.followRekordbox"
    private(set) var isOn: Bool
    private(set) var status: RekordboxFollowStatus
    init(defaults: UserDefaults, input: any RekordboxInput, lookup: RekordboxTrackLookup)
    func toggle()
    func shutDown() async
}
// LightsController becomes @Observable (its `isOn` is read by the window) and gains
// `rekordbox: RekordboxFollower? = nil` in its init.
```

`moment(at:)`:

| Phase | Moment |
|---|---|
| off, closed | nil |
| paused | `.paused`, no clock |
| searching with `now` | `.paused`: the look stays frozen |
| searching without `now` | `.playing` with a deck without a grid, which `LightsTimeline` shows as Home |
| following | `.playing`, `now` at `time(at:)` |
| holding | the same with `holds = true` |

A followed track without a grid gives Home by itself, and `problem = .noData`.

- [ ] **Step 1: Write the failing timeline tests**, `LightsHoldTests`:
  - `testAHoldKeepsTheClockAndTheLook`: holding from the middle of a build into the drop: clocks every 1/24 beat with no Start, Stop, 61 to 65 or 68.
  - `testAHoldReleasesTheStrobes`: a hold that starts in a Build end or a Fill sends the note off for 69 or 70 at the next tick, and neither comes on during it.
  - `testAfterAHoldTheSceneIsRight`: following again at the same place in the drop: Drop comes on at the next tick, with no Stop.
- [ ] **Step 2: Run `LightsHoldTests`,** expect a compile failure, then implement in `LightsTimeline`: while `moment.holds`, the scene to show is the one already shown, without its accent. Run it with all `LightsTimeline…` suites. Expected: PASS.
- [ ] **Step 3: Write the failing follower tests** with a fake input that plays `SoundTestSongs` from real files, and a test database:
  - `testOffByDefaultAndRemembered`.
  - `testFollowsATrackOutsideTheLibrary`: `.following`, with the title, grid and right time.
  - `testAProblemIsNamed`: no folder, no database, and 5 s of sound with no open file (`.noData`). With silence only for 10 s since listening began: `.noSound`, which goes at the first sound.
  - `testATrackOverThirtyMinutesHasNoData`: it isn't decoded; `.noData`.
  - `testTheSameTrackTwiceIsOneTrack`: one path, `loaded == 1`, followed.
  - `testKeepsTheLiveTrackAndTheFourNewest`: 20 files open at once: at most 4 are decoded and the live one stays.
  - `testRekordboxQuits`: `version()` turns nil: `.closed`, `input.stop()` called, `moment` nil.
  - `testTheInputFailsAndComesBack`: `latest()` throws for 3 s, then works: following again without a toggle.
  - `testKeepsTheLookOfAHold`: `frozenLook` is the look at the last followed place, through `.holding`, `.paused` and `.searching` with `now`, and nil once following again.
  - `testTurningOffStopsListening`: `input.stop()` was called before `shutDown()` returns.
- [ ] **Step 4: Run `RekordboxFollowerTests`,** expect a compile failure, then implement. An actor runs the loop and does the matching off the main actor. Sound every 250 ms; files and rekordbox's version every second. If matching takes longer than 250 ms, skip to the newest sound. A file keeps its track ID while it stays open; its bookmark's scope is held only while it is decoded and while `now` or `also` shows it, because the window reads its waveform. Run again. Expected: PASS.
- [ ] **Step 5: Write the failing controller and menu tests**
  - `testTheLightsFollowRekordbox`: AmpX stopped, status following in a drop: notes 64 and clocks come out.
  - `testAmpXsOwnTrackWins`: AmpX plays while the status follows: AmpX's look. After its pause: rekordbox's.
  - `testRekordboxQuittingReleasesEverything`: status `.closed`: every held note goes off.
  - Menu: `Follow rekordbox` stands right after `Lights` in Playback, toggles, and shows its state.
- [ ] **Step 6: Implement.** `report()` uses the player's moment while it plays, else `rekordbox?.status.moment(at: now)`, else the player's. Follow the status with `Observations`. The live input joins `RekordboxFilesClient`, `RekordboxTap` and `NSRunningApplication`; the folder and database come from `RekordboxAnalysisAccess` and the same key as `RekordboxRatingSyncConfiguration.live`. Under test the app gets no live input. `applicationShouldTerminate` also awaits `shutDown()`.
- [ ] **Step 7: Run `LightsControllerTests`, `AmpXMenuCatalogTests` and `AmpXMenuBuilderTests`.** Expected: PASS.
- [ ] **Step 8: Commit** `feat(lights): follow rekordbox`

### Task 7: Check with the user, with real lights

No code until something fails. The user is at the decks. Lights strobe: tell them before starting.

- [ ] **Step 1: `./build.sh --run`,** turn on Follow rekordbox and Lights, and let the user allow recording when macOS asks. An ad-hoc signed debug build can be asked again after each rebuild.
- [ ] **Step 2: The user plays three whole tracks from rekordbox 6.8.8 on the XDJ-RX,** one techno, one psytrance and one with key lock off and the pitch at +4%. Record per track: seconds until found, drops and builds on the beat by eye, any wrong look.
- [ ] **Step 3: Also check** a pause and resume, a mix, unplugging the XDJ-RX for 10 s, and quitting rekordbox. Listen for crackles. Read AmpX's CPU in Activity Monitor.
- [ ] **Step 4: If the lights are always early or late by the same amount,** add one constant `RekordboxFollower.lightsOffset` in seconds, used in `moment(at:)`, with the measured value and a test.
- [ ] **Step 5: Write the results into the spec** as "What was measured in AmpX", and commit. Don't start Part 2 before the user is happy with the lights.

---

# Part 2: the window

### Task 8: An empty Rekordbox window

**Files:**
- Modify: `Sources/Modules/AmpXModuleID.swift`, `AmpXModuleState.swift`, `AmpXLayout.swift`, `AmpXLayoutStore.swift`, `Sources/Windows/AmpXHostCoordinator.swift`, `Sources/Components/AmpXModuleHeaderView.swift`, `Sources/AmpXApplicationController.swift`, `Sources/Utilities/AmpXMenuCatalog.swift`, `AmpXMenuBuilder.swift`
- Create: `Sources/Modules/Rekordbox/RekordboxModuleContent.swift`, `RekordboxCompactContent.swift`
- Test: `AmpXLayoutTests`, `AmpXLayoutStoreTests`, `AmpXModuleStateTests`, `AmpXMenuBuilderTests`, `AmpXMenuCatalogTests`, `AmpXHostCoordinatorTests`

**Interfaces — Produces:** `AmpXModuleID.rekordbox`, last case, title `Rekordbox`. `AmpXHostCoordinator.rekordbox: (follower: RekordboxFollower, lights: LightsController)?`, handed to both contents. `RekordboxModuleContent` and `RekordboxCompactContent`, `init(skin:)`, with `var source` of that same type.

- [ ] **Step 1: Write the failing tests**
  - Full size 490 × 255, collapsed as Automix.
  - Closed by default; a layout saved before this window existed loads with it closed; open and closed both survive a save (`rekordboxOpen` in the V2 payload, like `automixOpen`).
  - The default frame is flush left of the Player, under Automix's frame when Automix is open; with no room there, flush below the stack and on the screen.
  - A closed Rekordbox window doesn't make its cluster too big for the screen: it joins `followers`.
  - View ▸ `Rekordbox` stands after `Automix`, toggles the window, and leaves Follow as it was.
  - Existing expectations of `closed` now include `.rekordbox`.
- [ ] **Step 2: Run the six suites.** Expected: fail.
- [ ] **Step 3: Implement.** The compiler lists every `switch` over the module. Header: `AmpX` at x 174 and `REKORDBOX` at x 238, as in `mock.py`.
- [ ] **Step 4: Run the six suites.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(rekordbox): add the window`

### Task 9: What the window says

**Files:**
- Create: `Sources/Follow/RekordboxReadout.swift`
- Test: `Tests/AmpXTests/RekordboxReadoutTests.swift`

**Interfaces — Produces:**

```swift
struct RekordboxReadout: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case off, on, warning }
    struct Row: Equatable, Sendable { let title, bpm, key: String }
    let input: String                                  // "INPUT  REKORDBOX 6.8.8" or "NO INPUT"
    let now, also: Row
    let message, messageDetail: String; let messageTone: Tone   // instead of the waveform; empty with one
    let countdownLabel: String; let seconds: Int?
    let line: String; let lineTone: Tone
    let cells: Int; let filled: Double
    let detail: String
    let lamp: Tone; let lampText: String
    let look: String; let lookIsLit: Bool
    init(status: RekordboxFollowStatus, host: Double, lightsOn: Bool)
}
```

Section names: chorus `DROP`, up `BUILD`, down and bridge `BREAK`, the rest `GROOVE`. The countdown runs to the next section with **another** name, so a second drop doesn't end it. Seconds are real time: track time ÷ rate, rounded up. Cells: one per bar of the section, at most 32; a longer section fills 32 in proportion.

| Status | NOW, message | Countdown | Line, cells | Detail | Lamp | Look |
|---|---|---|---|---|---|---|
| following | track, heard BPM, key | `DROP IN` 0:06 | `BUILD · BAR 5 OF 8`, 5 of 8 | `PITCH +2.0% · 142.9 → 145.8 BPM` | on, `ON THE BEAT` | `LOOK: BUILD` |
| following, last section | the same | `TRACK ENDS IN` | the same | the same | the same | the same |
| searching, no `now` | `Finding the track…`; `LISTENING TO REKORDBOX`, `2 TRACKS ARE LOADED` (`1 TRACK IS LOADED`, `NO TRACKS ARE LOADED`) | empty | `SEARCHING`, 0 of 8 | `USUALLY 2 TO 4 SECONDS` | warning, `SEARCHING` | `LOOK: HOME` |
| searching with `now` | track, dimmed waveform | empty | `SEARCHING`, 0 of 8 | `USUALLY 2 TO 4 SECONDS` | warning, `SEARCHING` | the frozen look |
| holding | track, dimmed waveform | empty | `HOLDING THE LOOK`, 0 of 8 | `TWO TRACKS ARE PLAYING` with an `also`, else `THE MATCH IS WEAK` | warning, `HOLDING` | the held look |
| paused | track | stands still | `PAUSED IN DROP`, bar cells | `THE LIGHTS ARE FROZEN` | off, `PAUSED` | the frozen look |
| paused, no `now` | `—`; `REKORDBOX IS NOT PLAYING` | empty | `WAITING FOR A TRACK` | | off, `PAUSED` | `LOOK: NONE` |
| `.noData` | track, or `Unknown track`; `THIS TRACK CAN’T BE FOLLOWED`, `STREAMED, OVER 30 MINUTES OR NOT ANALYZED` | empty | warning `NO TRACK DATA` | `ANALYZE IT, THEN LOAD IT AGAIN` | warning, `NO DATA` | `LOOK: HOME` |
| `.noFolder` | `—`; `AMPX CAN’T READ REKORDBOX’S TRACKS`, `LIBRARY ▸ FOLDERS ▸ ALLOW ACCESS TO REKORDBOX ANALYSIS` | empty | warning `NO TRACK DATA` | | warning, `NO DATA` | `LOOK: HOME` |
| `.noDatabase` | `—`; `AMPX CAN’T READ REKORDBOX’S TRACKS`, `THIS BUILD HAS NO KEY, OR REKORDBOX CHANGED` | empty | warning `NO TRACK DATA` | | warning, `NO DATA` | `LOOK: HOME` |
| `.noSound` | `—`; `NO SOUND FROM REKORDBOX YET`, `PLAY A TRACK, OR ALLOW AMPX IN PRIVACY & SECURITY` | empty | `WAITING FOR SOUND` | | off, `NO INPUT` | `LOOK: NONE` |
| closed | `—`; `REKORDBOX ISN’T OPEN`, `AMPX STARTS LISTENING WHEN IT OPENS` | empty | `WAITING FOR REKORDBOX` | | off, `NO INPUT` | `LOOK: NONE` |
| off | `—`; `FOLLOW IS OFF`, `TURN IT ON TO LISTEN TO REKORDBOX` | empty | `NOT FOLLOWING` | | off, `NO INPUT` | `LOOK: NONE` |

A problem wins over its phase, except that closed and off win over every problem. The look comes from `LightsScene(deck:beat:)`: `HOME`, `GROOVE`, `BUILD`, `DROP`, `DROP B`, `BREAK`. While holding or frozen it is the look at the place where that began, the status's `frozenLook`. With Lights off, `lookIsLit` is false.

ALSO shows its own BPM without pitch, or `—`.

- [ ] **Step 1: Write the failing tests:** one per table row, comparing every field, with the mockup's numbers (grid 142.9 BPM, rate 1.02). Plus: the second of two drops shows `DROP` in the line and the countdown of the section after it; a 64-bar section has 32 cells; a rate of 1 gives `PITCH 0.0% · 142.9 BPM`; Lights off unlights the look; holding from a build into a drop still says `LOOK: BUILD`.
- [ ] **Step 2: Run `RekordboxReadoutTests`,** expect a compile failure, implement, and run again with `RekordboxFollowerTests`. Expected: PASS.
- [ ] **Step 3: Commit** `feat(rekordbox): say what AmpX hears and does`

### Task 10: Draw it

**Files:**
- Create: `Sources/Modules/Rekordbox/RekordboxDisplayView.swift` (base: ticks, reads the status), `RekordboxTrackView.swift` (rows, waveform, strip, messages), `RekordboxStatusView.swift` (countdown, middle, lamps; full and compact)
- Modify: the two contents from Task 8, `Sources/Theme/AmpXMetrics.swift`, `Sources/Modules/Automix/AutomixStatusView.swift` (move its digit and cell drawing to where both views can call it)
- Test: `Tests/AmpXTests/RekordboxModuleContentTests.swift`

**Interfaces — Consumes:** `RekordboxReadout`, `WaveformStore`, `WaveformBitmap`, `AmpXButton.configureAutomixKey`, `AmpXLamp`, `AmpXSegmentDigits`.

Geometry from `mock.py`, in window coordinates; content coordinates are 32 pt less (`headerHeight`). Keys FOLLOW (21, 39, 76 × 22) and LIGHTS (103, 39, 76 × 22). Input text right aligned at 469. Track well (21, 71, 448 × 117), waveform centred on y 121 and 60 high, strip at y 155 and 6 high. Wells (21, 199, 105 × 43) and (135, 199, 234 × 43). Lamps at x 379. Colours: the skin's green, `AutomixDisplayView.nextColor` for ALSO, strip `00FF32` drop, `00A424` build, `0A5C1A` groove, `2563A8` break. Dimmed is 35%.

- [ ] **Step 1: Write the failing tests:** FOLLOW and LIGHTS change the same settings as the menu, and their lamps follow a change made in the menu; the views' accessibility values are the readout's texts; a new `now` asks the `WaveformStore` for its URL; a title too long for its row ends in `…` before the BPM; the compact view shows FOLLOW, the countdown and the cells; ticking stops while the status is off, closed or paused and when the window is closed.
- [ ] **Step 2: Run `RekordboxModuleContentTests`.** Expected: fail.
- [ ] **Step 3: Implement.** Draw the whole-track waveform into a `WaveformBitmap` once per track, size and dimming; per tick draw only the playhead, the countdown and the cells.
- [ ] **Step 4: Run it, with `AutomixDisplayTests` and `AutomixModuleContentTests`.** Expected: PASS.
- [ ] **Step 5: Compare with the mockup.** `./scripts/shoot.sh --index <n>` on the Rekordbox window for following, searching, paused and closed; put each beside the mockup's state. Fix differences in place, size and text.
- [ ] **Step 6: Commit** `feat(rekordbox): show the track, the place and the lights`

### Task 11: Help, and the last checks

**Files:** Modify `Sources/Help/HelpDJsView.swift`, `Sources/Help/HelpProblemsView.swift`, their tests, and the spec's status line.

- [ ] **Step 1: Add to Help for DJs** how to follow rekordbox: Playback ▸ Follow rekordbox, allow recording, Playback ▸ Lights, View ▸ Rekordbox, and that the lights hold during a mix. **To Problems:** "The Rekordbox window finds no track", with the causes in Task 9's table. Extend `HelpProblemsTests`.
- [ ] **Step 2: Run `./scripts/run-tests.sh` and `./scripts/lint-swift.sh`.** Expected: both clean.
- [ ] **Step 3: Run the replay gate from Task 4 again.** Expected: PASS.
- [ ] **Step 4: The user plays for ten minutes with the window open,** including one mix. The window and the lights agree, rekordbox doesn't crackle, and Automix still works.
- [ ] **Step 5: Set the spec's status to built, with the date, and commit** `docs(rekordbox): explain how to follow rekordbox`. Then ask the user about the pull request into `develop`.
