# Lights over MIDI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Playback ▸ Lights publishes a virtual MIDI source that keeps Lightkey on the audible beat and changes its look with each track's sections.

**Architecture:** `LightsTimeline`, a pure struct, turns the player's state at a host time into timed messages. `LightsPump`, an actor, runs it every 5 ms away from the main thread and hands the messages to `LightsMIDISource`, which owns CoreMIDI. `LightsController` on the main actor holds the on/off setting and passes on each change of `AutomixStatus` and the player's clock.

**Tech Stack:** Swift 6 (complete strict concurrency), CoreMIDI, AppKit, Combine, XCTest. No new dependency or entitlement.

**Spec:** `docs/superpowers/specs/2026-12-24-lights-midi-design.md`

## Global Constraints

- Work in `.worktrees/lights-midi` on `feature/lights-midi`. New files need no Xcode project edit (synchronized folders).
- The spec's § The MIDI contract is shared with the user's Lightkey project. Never change it without asking.
- With Lights off no MIDI source exists and playback, Automix and its mix points are unchanged. Never edit `AudioPlayerTests`, `PlaybackIntegrationTests` or `AudioGraphTests`.
- Source name `AmpX`. Channel 1 (0 on the wire), velocity 127. Notes: 60 downbeat, 61 home, 62 groove, 63 build, 64 drop, 65 break, 66 mix, 67 bass swap. 24 clocks per beat. A short note lasts 50 ms.
- Look-ahead 20 ms. A virtual source can't take back what it sent, so never send further ahead.
- Outside tests: no `!`, `try!` or `as!`, no GCD or locks, and no `@unchecked Sendable`.
- Swift formatting is automatic. Never run `swiftformat`, never `--no-verify`, never add `Co-Authored-By:`. Push only when the user asks.
- `docs/superpowers` is git-ignored: add new files there with `git add -f`.
- Don't launch the app against the user's library before Task 8.
- Keep edits to `AutomixCoordinator`, `AmpXMenuBuilder`, `AmpXMenuCatalog`, `AmpXApplicationController`, `AmpXAppDelegate` and `README.md` small: `feature/practice-decks` changes them too.
- **Run suites** (called `T <Suite>…` below), one `-only-testing` per suite:
  `xcodebuild test -project AmpX.xcodeproj -scheme AmpX -destination "platform=macOS,arch=$(uname -m)" -only-testing:AmpXTests/<Suite> 2>&1 | grep -E "error: |' failed |TEST (SUCCEEDED|FAILED)"`

## Review Focus

1. **The installed app or the practice-decks build opens the library after this one:** it must get its phrases back, not lose them for good. Task 2.
2. **One track ends and the next loads, without a mix:** playback stops for a moment, and the lights must not go dark. Task 5.
3. **The main thread is busy (menu open, window dragged):** the beat must not stutter. Task 6.
4. **The Mac sleeps, or the clock jumps:** Stop and a new Start, never a burst of late clocks. Task 4.
5. **Lights is turned off and on, or AmpX restarts:** Lightkey must still know the source. Task 6.

---

### Task 1: Section kinds

**Files:**
- Modify: `Sources/Library/Rekordbox/RekordboxAnalysisFile.swift`
- Test: `Tests/AmpXTests/RekordboxAnalysisFileTests.swift`

**Interfaces:**
- Produces: `enum RekordboxPhraseKind: UInt8, CaseIterable, Sendable { case other = 0, intro = 1, outro = 2, up = 3, down = 4, chorus = 5, verse = 6, bridge = 7 }`. 0 to 2 keep their stored values, so version 1 data still decodes. `RekordboxAnalysisFile.packVersion` becomes 2 and internal.

- [ ] **Step 1: Check the baseline.** Run `./scripts/run-tests.sh`. Expected: no failures. If there are any, stop and tell the user.

- [ ] **Step 2: Write the failing tests**

```swift
func testEveryKindOfEachMood() throws {
    let high: [RekordboxPhraseKind] = [.intro, .up, .down, .other, .chorus, .outro, .other, .other, .other, .other]
    let others: [RekordboxPhraseKind] = [.intro, .verse, .verse, .verse, .verse, .verse, .verse, .bridge, .chorus, .outro]
    for (mood, kinds) in [(1, high), (2, others), (3, others)] {
        let ext = ANLZTestData.ext(mood: mood, endBeat: 400, entries: (1 ... 10).map { ($0 * 16, $0) }, masked: true)
        XCTAssertEqual(try XCTUnwrap(RekordboxAnalysisFile.phrases(ext: ext)).phrases.map(\.kind), kinds, "mood \(mood)")
    }
}

func testReadsVersionOne() {
    let stored = Data([1, 1, 0x44, 0x03, 1, 0, 1, 65, 0, 0, 0x11, 0x03, 2])
    let analysis = RekordboxAnalysisFile.unpack(stored)
    XCTAssertEqual(analysis?.endBeat, 836)
    XCTAssertEqual(analysis?.phrases.map(\.kind), [.intro, .other, .outro])
}
```

  In `testPackRoundTrip`, also round-trip an analysis with one phrase of every `RekordboxPhraseKind` and assert that its first byte is 2. In `testHighMoodUnmasked` the fixture's `.other` becomes `.up`, and in `testMidAndLowMoodOutroIsKindTen` it becomes `.verse`.

- [ ] **Step 3:** `T RekordboxAnalysisFileTests`. Expected: build error, no member `up`.
- [ ] **Step 4: Implement.** `phrases(ext:)` maps kinds as in the test, and any other number to `.other`. `unpack` accepts versions 1 and 2.
- [ ] **Step 5:** `T RekordboxAnalysisFileTests MixPointsTests AutomixLibraryTests`. Expected: succeeded, with `MixPointsTests` and `MixPoints.swift` unedited.
- [ ] **Step 6: Commit** `feat(library): keep every rekordbox section kind`

### Task 2: Read stored phrases again

**Files:**
- Modify: `Sources/Library/Rekordbox/RekordboxPhraseSync.swift` (`check`)
- Test: `Tests/AmpXTests/RekordboxPhraseSyncTests.swift`

**Interfaces:**
- Consumes: `RekordboxAnalysisFile.packVersion`.
- Produces: `phrasesStamp` is the sorted-keys JSON of `{"file": RekordboxFileStamp, "format": packVersion}`.

The stamp changes with the format, so this build reads old rows again. Older builds compare the stamp with their own form, find it different and write version 1 back. No schema change is needed.

- [ ] **Step 1: Write the failing tests.** Seed a row with version 1 `phrases` (Task 1's bytes) and, as its stamp, the sorted-keys JSON of the plain `RekordboxFileStamp` of the fake EXT.
  - `testUpgradesVersionOne`: after a run, `phrases?.first == 2`, the kinds are the EXT's and `extReadCount == 1`. After a second run `extReadCount` is still 1.
  - `testKeepsVersionOneUntilReadAgain`: with `access.source = nil`, `phrases` keeps the seeded bytes after a run. With the source back but `read` of the EXT throwing (add `failsReading: Bool` to `FakeAnalysis`), `phrases` and `phrasesStamp` keep the seeded bytes.
  - `testStampDiffersFromOlderBuilds`: after a run, `phrasesStamp` is not the plain stamp's JSON.
- [ ] **Step 2:** `T RekordboxPhraseSyncTests`. Expected: the three fail.
- [ ] **Step 3: Implement.** Encode the new stamp. When the EXT can't be read, return nil instead of writing nil phrases. A file that is read but doesn't decode still stores nil with its stamp.
- [ ] **Step 4:** `T RekordboxPhraseSyncTests LibraryStoreRekordboxTests`. Expected: succeeded.
- [ ] **Step 5: Commit** `feat(library): read stored phrases again when their format changes`

### Task 3: Automix tells the lights what plays

**Files:**
- Modify: `Sources/DJ/AutomixStatus.swift`, `Sources/DJ/AutomixCoordinator.swift`, `Sources/AudioPlayer.swift`, `Sources/Modules/Automix/AutomixDisplayView.swift`
- Test: `Tests/AmpXTests/AutomixCoordinatorTests.swift`

**Interfaces:**
- Produces:
  - `AutomixStatus.Deck.phrases: RekordboxPhraseAnalysis?` (a `var`, so existing initialisers still compile)
  - `AutomixCoordinator.feedsLights: Bool`, default false
  - `extension AudioPlayer { func mixClock(_ status: AutomixStatus, at time: TimeInterval) -> MixClock? }` in `AutomixDisplayView.swift`: the body of `readClock(at:)`, which now calls it
  - `AudioPlayer.hasClock: Bool`, true once `clockAnchor` is set

- [ ] **Step 1: Write the failing tests**
  - `testLightsLoadTheTrackWithAutomixOffAndNoWindow`: like `testStatusOffWithWindow`, with `feedsLights = true` and `isShown` false. Phase is `.off`, `now?.trackID == a.id`, `now?.grid` is not nil, and nothing is prepared.
  - `testStatusCarriesThePhrases`: give A an analysis in the mock library; `status.now?.phrases` equals it.
- [ ] **Step 2:** `T AutomixCoordinatorTests`. Expected: build error, no member `feedsLights`.
- [ ] **Step 3: Implement.** `Context.deck` passes on `track.phrases`; `tick()` tests `self.isShown || self.feedsLights`.
- [ ] **Step 4:** `T AutomixCoordinatorTests AutomixDisplayTests AutomixReadoutTests AutomixPictureTests AudioPlayerTransitionTests`. Expected: succeeded.
- [ ] **Step 5: Commit** `feat(automix): share the playing track's sections and clock`

### Task 4: The beat

**Files:**
- Create: `Sources/Lights/LightsTimeline.swift`
- Test: `Tests/AmpXTests/LightsTimelineTests.swift`

**Interfaces:**
- Consumes: `MixClock`, `MixGrid`, `DeckSync`, `TempoPlan`.
- Produces:

```swift
struct LightsMessage: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case clock, start, stop, noteOn(UInt8), noteOff(UInt8) }
    let kind: Kind
    /// Host time in seconds.
    let host: Double
}

/// The player's state at one host time.
struct LightsMoment: Equatable, Sendable {
    enum Transport: Equatable, Sendable { case stopped, paused, playing }
    let transport: Transport
    /// Nil while a new track is looked up or the player's clock is not known yet.
    let clock: MixClock?
    let host: Double
}

struct LightsTimeline: Sendable {
    static let lookahead = 0.02
    static let jump = 0.1
    /// Everything due up to `host + lookahead` and not sent yet, in time order.
    mutating func advance(to host: Double, _ moment: LightsMoment) -> [LightsMessage]
    /// Stop if running, then every held note off, now.
    mutating func release(at host: Double) -> [LightsMessage]
    /// Nothing more to send until another moment comes: stopped and released, or paused.
    var isIdle: Bool { get }
}
```

**Rules:**
- A tick is 1/24 beat, numbered from the live grid's beat 0. While running, ticks go out in order and none is skipped, because Lightkey counts them. A tick's host time is `moment.host + (grid.time(ofBeat: tick / 24) - clock.fileTime) / clock.rate`, never earlier than the last message.
- The live deck is `now`, or `next` once `hasSwitched`.
- Not running, playing and with a grid: wait for the next bar line. Send Start 1 ms before its clock, so the two can't swap places.
- Running, and the next tick is more than `jump` before `host` or more than `jump` after its expected time: a seek, a new track or a sleep. Stop, then wait for a bar line. Smaller differences are absorbed.
- Running, and not playing, no clock or no grid: Stop at once.
- `hasSwitched` turned true with a beat-matched plan: keep running. Map the last tick of A to B by beats, not by time, since a reading can be a tick off: `beatB = gridB.beat(at: incomingStart) + (tickA / 24 - gridA.beat(at: outgoingStart)) / octave`, with `TempoPlan.octaveFactor` as in `DeckSync.incomingTime`. The next tick is `floor(beatB * 24 + 1e-6) + 1`.
- Running, at a bar line of the live grid that is not a multiple of 96 clocks after the last Start: send Start again 1 ms before its clock, without a Stop. Lightkey takes the bar only from Start.
- After a half- or double-tempo mix the clock follows the new track's own grid tempo (spec § Behaviour, Tempo).

- [ ] **Step 1: Write the failing tests.** A helper advances in 5 ms steps over a host range with a closure `(Double) -> LightsMoment` and collects the messages. Unless noted: 120 BPM from 0 s, beat 1, rate 1, so a clock every 1/48 s.
  - `testTwentyFourClocksPerBeat`: from file time 0.1 s for 10 s: one Start, at 1.999 s, first clock at 2.0 s, and every interval 1/48 s ± 1e-6.
  - `testFollowsATempoChangeInTheGrid`: segments of 120 BPM at 0 s and 130 BPM at 8 s: intervals 1/48 s before and 60/130/24 s after, 24 clocks in each beat, one Start.
  - `testFollowsEasing`: the rate goes 1.04, 1.02, 1.0 on successive bars: each clock's file time is its tick's time ± 1 ms; no Stop.
  - `testNeverSendsFurtherAheadThanTheLookahead`: every message has `host <= now + 0.02`.
  - `testJitterKeepsEveryClock`: moments off by ±10 ms alternately: no Stop, host times never go back, and the count after 60 s is within 1 of exact.
  - `testBeatmatchedSwitchHasNoGap`: A at 120, B at 124 played at 120/124, `hasSwitched` arriving 30 ms after the switch and B's first reading 12 ms off: no Stop or second Start, all intervals under 2/48 s, and counting clocks from the Start, B's bar lines fall on multiples of 96.
  - `testHalfTempoSwitch`: B at 60: clocks go on without a Stop, every 1/24 s after the switch.
  - `testStartsAgainWhenTheBarShifts`: B at half of A's tempo, `hasSwitched` one A beat into a bar: no Stop, no gap, one more Start 1 ms before B's next bar line, and none after it. In `testHalfTempoSwitch`, which switches where both have a bar line, there is no second Start.
  - `testPlainCrossfadeRestartsOnABarLine`: one Stop at the switch, then Start 1 ms before a bar line of B.
  - `testSeekPauseAndResume`: each gives one Stop, and the next clock after it follows a Start on a bar line.
  - `testNoGridSendsNoClock`: neither clock nor Start; going from a grid to none gives one Stop.
  - `testSleepSendsNoBurst`: advance to 10 s, then to 40 s with a fresh moment: Stop, and no clock before the next bar line.
- [ ] **Step 2:** `T LightsTimelineTests`. Expected: build error, no `LightsTimeline`.
- [ ] **Step 3: Implement** the rules above.
- [ ] **Step 4:** `T LightsTimelineTests`. Expected: succeeded.
- [ ] **Step 5: Commit** `feat(lights): turn the playing track's beat into MIDI clock`

### Task 5: Looks and mixes

**Files:**
- Create: `Sources/Lights/LightsLook.swift`
- Modify: `Sources/Lights/LightsTimeline.swift`
- Test: `Tests/AmpXTests/LightsTimelineTests.swift`

**Interfaces:**
- Consumes: Task 1's kinds, Task 3's `Deck.phrases`, Task 4's timeline.
- Produces: `enum LightsLook: UInt8, Sendable { case home = 61, groove, build, drop, breakdown }` with `init(_ kind: RekordboxPhraseKind)` and `init(deck: AutomixStatus.Deck, beat: Double)`; `enum LightsNote { static let downbeat: UInt8 = 60, mix: UInt8 = 66, bassSwap: UInt8 = 67 }`; `LightsTimeline.stopGrace = 0.5`.

**Rules:**
- up → build, chorus → drop, down and bridge → break, everything else → groove. With a grid but no phrases, or before the first phrase: groove. Without a grid: home. rekordbox beats are 1-based: a phrase starts at grid beat `beat - 1`.
- While running, the look is worked out at each tick's own beat, so it changes on the phrase's beat. While playing but not running it follows the position at `host`. With no clock it stays as it is.
- A change sends the new Note On, then the old Note Off, at the same host time. If the tick is a bar line, note 60 follows.
- During a beat-matched mix the look belongs to B from the first tick at or after `plan.switchTime`, before `hasSwitched` arrives: B's beat comes from Task 4's mapping.
- Note 60 also goes with the first clock after each Start. At one host time the order is clock, look, 60.
- Note 66 is held while `status.phase == .mixing`. Note 67 is sent once per mix, only for `.beatmatched(_, .bassSwap)`: at the switch tick, or when `hasSwitched` arrives early because the user pressed Next.
- Paused: every held note stays. Stopped: Stop at once, and notes off after `stopGrace`, so a track change without a mix doesn't go dark. Playing again within that time keeps them held.

- [ ] **Step 1: Write the failing tests**
  - `testLookForEveryKind`: all eight kinds, as above.
  - `testLookChangesOnThePhraseBeat`: up at beat 33 and chorus at beat 65 (120 BPM): note 63 on at 16.0 s and note 64 on at 32.0 s, each ± 1e-6, new On before old Off, and note 60 with both.
  - `testDownbeatOnlyOnABarLine`: chorus at beat 35: note 64 on at 17.0 s and no note 60 there.
  - `testSameLookSendsNothing`: chorus at 33 and again at 65: nothing at beat 65.
  - `testExactlyOneLookIsHeld`: replay the messages over a whole mix with a seek and a track without a grid: from the first look on, one of 61 to 65 is held, or two only between messages with the same host time.
  - `testNoPhrasesIsGrooveAndNoGridIsHome`.
  - `testPauseKeepsTheLook`: Stop and no Note Off for 60 s.
  - `testStopReleasesEverythingAfterTheGrace`: Stop at once, all held notes off 0.5 s later, and `isIdle` only then.
  - `testNextTrackWithinTheGraceStaysLit`: stopped for 0.3 s, then a new track: some look is held throughout.
  - `testMixNotes`: 66 is on for exactly the `.mixing` moments, 67 is on at `switchTime` ± 1e-6 and off 50 ms later, and B's look starts on that same tick although `hasSwitched` comes 30 ms later. No 67 for a crossfade style or a plain crossfade. One 67 when the switch comes early.
  - `testReleaseLeavesNothingHeld`: in the middle of a mix: Stop, every held note off, `isIdle`.
- [ ] **Step 2:** `T LightsTimelineTests`. Expected: build error, no `LightsLook`.
- [ ] **Step 3: Implement** the rules above.
- [ ] **Step 4:** `T LightsTimelineTests`. Expected: succeeded.
- [ ] **Step 5: Commit** `feat(lights): send each section, mix and bass swap as notes`

### Task 6: The MIDI source and its pump

**Files:**
- Create: `Sources/Lights/LightsMIDISource.swift`, `Sources/Lights/LightsPump.swift`
- Test: `Tests/AmpXTests/LightsMIDITests.swift`

**Interfaces:**
- Consumes: `LightsTimeline`, `LightsMoment`, `LightsMessage`.
- Produces:

```swift
protocol LightsOutput: Sendable {
    func send(_ messages: [LightsMessage])
    func close()
}

struct LightsMIDISource: LightsOutput {
    struct Failure: Error { let status: OSStatus }
    init(name: String = "AmpX", uniqueID: MIDIUniqueID = 0x416D_7058) throws
}

actor LightsPump {
    init(makeOutput: @escaping @Sendable () throws -> any LightsOutput)
    /// Creates the source, or releases every note and removes it. False when it can't be created.
    func setOn(_ on: Bool) -> Bool
    /// Ignored when older than the last one.
    func update(_ moment: LightsMoment)
}
```

- [ ] **Step 1: Write the failing tests**
  - `testMessagesArriveWithTheirTimes`: create the source as `AmpX Test` with another unique ID, connect a `MIDIInputPortCreateWithProtocol(… ._1_0 …)` port to it and send one of each kind. The words received are `0x10FA0000`, `0x10F80000`, `0x20903C7F`, `0x20803C00`, `0x10FC0000`, each with its own host time as the timestamp.
  - `testSourceExistsOnlyWhileOpen`: found by name with the given `kMIDIPropertyUniqueID`, gone after `close()`, and back with the same ID when created again.
  - `testPumpRunsWithoutTheMainThread`: with a fake output and a playing moment just before a bar line at 120 BPM, block the main thread for 0.5 s: at least 20 clocks were sent, each no later than its host time.
  - `testTurningOffReleasesThenCloses`: the last messages are Stop and the Note Offs, then `close()`; later moments send nothing.
- [ ] **Step 2:** `T LightsMIDITests`. Expected: build error, no `LightsMIDISource`.
- [ ] **Step 3: Implement.** Source: `MIDIClientCreateWithBlock`, `MIDISourceCreateWithProtocol(… ._1_0 …)`, then set the unique ID and carry on if it is taken. Send with `MIDIEventListAdd` and `MIDIReceivedEventList`, timestamps from `AVAudioTime.hostTime(forSeconds:)`, several lists if one is full. Pump: a task that advances the timeline every 5 ms (`Task.sleep` with zero tolerance), started by an update and ended when the timeline `isIdle`.
- [ ] **Step 4:** `T LightsMIDITests`. Expected: succeeded.
- [ ] **Step 5: Commit** `feat(lights): publish the AmpX MIDI source`

### Task 7: Playback ▸ Lights

**Files:**
- Create: `Sources/Lights/LightsController.swift`
- Modify: `Sources/Utilities/AmpXMenuCatalog.swift`, `Sources/Utilities/AmpXMenuBuilder.swift`, `Sources/AmpXApplicationController.swift`, `Sources/AmpXAppDelegate.swift`
- Test: `Tests/AmpXTests/LightsControllerTests.swift`, `AmpXMenuCatalogTests.swift`, `AmpXMenuBuilderTests.swift`

**Interfaces:**
- Consumes: `LightsPump`, `AudioPlayer.mixClock(_:at:)`, `AudioPlayer.hasClock`, `AutomixCoordinator.feedsLights`.
- Produces:

```swift
@MainActor
final class LightsController {
    static let settingsKey = "AmpX.lightsEnabled"
    private(set) var isOn: Bool
    init(
        defaults: UserDefaults, player: AudioPlayer, automix: AutomixCoordinator,
        makeOutput: @escaping @Sendable () throws -> any LightsOutput = { try LightsMIDISource() }
    )
    func toggle()
    /// Releases every note before AmpX quits; the setting stays.
    func shutDown() async
}
```

  `AmpXMenuCatalog.PlaybackItem.lights = "Lights"` after `mixNow`; `AmpXApplicationController.toggleLights(_:)`, `private(set) var lights: LightsController?` and an init parameter `lightsDefaults: UserDefaults? = nil` (a throwaway suite when nil, as for `automixSettings`). The app delegate passes `.standard`.

- [ ] **Step 1: Write the failing tests**
  - `testOffByDefaultAndRemembered`: off at first, with `makeOutput` never called; after `toggle()` a second controller on the same defaults starts on.
  - `testFollowsTheSetting`: `automix.feedsLights` equals `isOn` after init and after each toggle.
  - `testFailureTurnsItOff`: `makeOutput` throws: `isOn` becomes false.
  - `testShutDownReleasesAndKeepsTheSetting`.
  - Menu: `"Lights"` follows `"Mix Now"` in the catalog. The item toggles, and its tick matches `lights?.isOn`.
- [ ] **Step 2:** `T LightsControllerTests AmpXMenuCatalogTests AmpXMenuBuilderTests`. Expected: build error, no `LightsController`.
- [ ] **Step 3: Implement.** While on, merge `automix.$status`, `player.$isPlaying`, `player.$isPaused`, `player.$currentTrack` and `player.playbackClock.$currentTime`, `.receive(on: DispatchQueue.main)` (as in `AutomixDisplayView.follow`), and send the pump a moment stamped with the current host time. Its `clock` is nil when `hasClock` is false or `status.now` is nil. Log a failed source with `Logger`. Create the controller next to `automix` in `bindPlaybackCoordinationIfNeeded`, and await `shutDown()` in `applicationShouldTerminate` before the library.
- [ ] **Step 4:** `T LightsControllerTests AmpXMenuCatalogTests AmpXMenuBuilderTests AmpXApplicationControllerTests`. Expected: succeeded.
- [ ] **Step 5: Commit** `feat(lights): add Playback ▸ Lights`

### Task 8: Documents and the check with Lightkey

**Files:**
- Modify: `docs/TECH_STACK.md`, `USAGE.md`, `README.md`, `docs/superpowers/specs/2026-09-11-dj-mode-design.md` (line 45), the Lights spec's status

- [ ] **Step 1: Documents.** TECH_STACK: a `Lights` section naming CoreMIDI and the virtual source. USAGE: a short `Lights` section after Automix with how to turn it on, choosing AmpX as Lightkey's beat source, and the note table. README: one feature line. DJ mode spec: "no MIDI input", linking the Lights spec for output.
- [ ] **Step 2:** `./scripts/run-tests.sh` and `./scripts/lint-swift.sh`. Expected: no failures or warnings.
- [ ] **Step 3: Commit** `docs(lights): describe Lights`
- [ ] **Step 4: Check with the user.** Ask before launching: it opens their library, and the installed AmpX must be closed first. Then `./build.sh --run`, and together in Lightkey:
  - the source is listed, and still chosen after turning Lights off and on and after a restart
  - tempo and beat hold over a full Automix mix, and Lightkey's downbeat is right after a Start
  - looks change with build, drop and break, freeze on pause, and don't go dark between tracks
  - rekordbox's own phrase display matches the looks for a few tracks of high, mid and low mood
  - by eye, the light lands on the beat. If it is always early or late by the same amount, add one fixed offset with the measured value.
- [ ] **Step 5:** Set the spec's status to checked, with what was found, and commit.
