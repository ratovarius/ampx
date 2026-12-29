# Lights: AmpX sends the new looks — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** AmpX sends notes 68 to 71 by itself, so Drop B, Build end, Fill and Psytrance colors follow the music without a hand on Lightkey.

**Architecture:** The stored rekordbox sections also keep each section's fill. A pure `LightsScene` turns a track and a beat into the look, the accent and the colors, and `LightsTimeline` sends what changes from one scene to the next, on the beat, as it does for looks today.

**Tech Stack:** Swift 6, XCTest, CoreMIDI (unchanged). No new dependency.

**Spec:** `docs/superpowers/specs/2026-12-28-lights-looks-design.md`, on top of `docs/superpowers/specs/2026-12-24-lights-midi-design.md`

## Decision for the user

**Pause must also release 69 and 70.** The approved contract says "Pause keeps them". Both cues strobe, and Lightkey's steps stand still without a clock, so a pause in the middle of a strobe could leave it running until playback resumes. That breaks the limit of 4 beats at a time. This plan holds 69 and 70 only while the beat clock runs: Stop, pause and a seek release them at once, and they come back at the next bar line if they still apply. The look and 71 stay on a pause, as today.

## Global Constraints

- Channel 1, velocity 127, all four notes held. Notes 60 to 67 don't change, except that exactly one of 61 to 65 or 68 is held while playing.
- Notes 68 to 71 are never sent before their beat. Each message carries the time of its beat.
- 69 and 70 are never held together. Build end wins.
- A new note goes on before the old one goes off.
- `MixPoints` results don't change.
- Stored sections in versions 1 and 2 stay readable until the tracks are read again.
- Vocals, note 72, is not part of this.
- `docs/CODE_STANDARDS.md` and `docs/PROCESS.md` hold. No `Co-Authored-By`. Push only when asked.
- Never edit the user's original Lightkey project. Tell the user before every strobe test.

## Checked against the user's library

2,376 analysed tracks, read on 2026-12-29:

- Drop sections are 32 beats (8,737) or 64 (4,115) long, and two drops in three have several in a row. Alternating at each section therefore changes the look inside a long drop.
- 5,549 builds lead into a drop, 2.3 a track. All but 18 have the full 8 beats; those have 4.
- Fills last 4 beats (5,505), 2 (1,981), 1 or 3. About 2 a track are in drops and 1.3 in builds, where Build end covers most of them.
- Genres: 179 Trance, 165 Psy-Trance, 1 Psychedelic.

## Review Focus

- **Pause, seek or Stop during a strobe:** 69 and 70 go off at once (Task 3).
- **Seek into the middle of a Build end or a Fill:** nothing until the beat clock starts, then the accent from the bar line (Task 3).
- **A build that rekordbox splits into short pieces before a drop:** Build end still starts 8 beats before the drop (Task 2).
- **A mix that switches tracks during an accent:** the old track's accent goes off, the new track's scene comes on, on the same beat (Task 3).
- **A track with corrupt fill data or sections stored by an older build:** the looks work as before, without fills (Task 1).

---

### Task 1: Keep the fills

**Files:**
- Modify: `Sources/Library/Rekordbox/RekordboxAnalysisFile.swift`
- Test: `Tests/AmpXTests/ANLZTestData.swift`, `RekordboxAnalysisFileTests.swift`, `RekordboxPhraseSyncTests.swift`

**Interfaces:**
- Produces: `RekordboxPhrase.fillBeat: Int?`, a `var` that defaults to nil, counted like `beat`. `RekordboxAnalysisFile.packVersion == 3`. `ANLZTestData.ext(…, fills: [Int: Int] = [:])`, entry index to fill beat.

- [ ] **Step 1: Write the failing tests**

```swift
func testReadsFills() throws {
    // Fills: inside, before its section, on the next section's beat, inside the last section.
    let ext = ANLZTestData.ext(
        mood: 1, endBeat: 129, entries: [(1, 1), (33, 2), (65, 5), (97, 5)], masked: true, fills: [0: 29, 1: 20, 2: 97, 3: 127]
    )
    XCTAssertEqual(try XCTUnwrap(RekordboxAnalysisFile.phrases(ext: ext)).phrases.map(\.fillBeat), [29, nil, nil, 127])
}

func testReadsVersionTwo() {
    let stored = Data([2, 1, 0x44, 0x03, 1, 0, 1, 65, 0, 3, 0x11, 0x03, 5])
    let analysis = RekordboxAnalysisFile.unpack(stored)
    XCTAssertEqual(analysis?.phrases.map(\.kind), [.intro, .up, .chorus])
    XCTAssertEqual(analysis?.phrases.map(\.fillBeat), [nil, nil, nil])
}
```

In `testPackRoundTrip`, give every second phrase a fill 28 beats in, and expect version 3 as the first byte. In `testUpgradesVersionOne`, expect 3. Add `testUpgradesVersionTwo`: a row whose stamp is the JSON of the same file stamp with `format` 2 is read again and ends with version 3 and its fill.

- [ ] **Step 2: Run them.** `RekordboxAnalysisFileTests` and `RekordboxPhraseSyncTests`, with the command in `docs/PROCESS.md`. Expected: no `fillBeat` and no `fills:`; once those exist as stubs, the assertions fail.
- [ ] **Step 3: Implement.** In `phrases(ext:)`, byte 21 of an entry equal to 1 means a fill that starts at the beat in bytes 22 and 23. Keep it only from the section's own beat up to the next section's, or `endBeat` for the last. Version 3 packs 5 bytes a phrase: beat, kind, fill beat as UInt16 LE, 0 for none. `unpack` reads 3 bytes a phrase for versions 1 and 2.
- [ ] **Step 4: Run them with `MixPointsTests` and `AutomixLibraryTests`.** Expected: PASS, with no change to `MixPointsTests`.
- [ ] **Step 5: Commit** `feat(rekordbox): keep where a section's fill starts`

### Task 2: The scene at a beat

**Files:**
- Modify: `Sources/Lights/LightsLook.swift`, `Sources/DJ/AutomixStatus.swift`, `Sources/DJ/AutomixCoordinator.swift`
- Test: `Tests/AmpXTests/LightsLookTests.swift`, `LightsTimelineTestCase.swift`, `AutomixCoordinatorTests.swift`

**Interfaces:**
- Consumes: `RekordboxPhrase.fillBeat` (Task 1)
- Produces:
  - `LightsLook.dropB = 68`
  - `enum LightsAccent: UInt8, Sendable { case buildEnd = 69, fill = 70 }`
  - `LightsNote.psytrance: UInt8 = 71`
  - `struct LightsScene: Equatable, Sendable { let look: LightsLook; let accent: LightsAccent?; let isPsytrance: Bool; init(deck: AutomixStatus.Deck, beat: Double) }`. It replaces `LightsLook.init(deck:beat:)`.
  - `AutomixStatus.Deck.genre: String?`, a `var` that defaults to nil, from the library row
  - In the test case: `phrased(_:fills:genre:)`, `fills` from phrase index to beat, both optional

- [ ] **Step 1: Write the failing tests**

```swift
private func scene(_ deck: Deck, _ beat: Double) -> LightsScene { LightsScene(deck: deck, beat: beat) }

func testDropsAlternate() {
    let deck = self.phrased([(1, .chorus), (33, .chorus), (65, .down), (97, .chorus), (129, .chorus)])
    XCTAssertEqual([0, 31.9, 32, 64, 96, 128].map { self.scene(deck, $0).look }, [.drop, .drop, .dropB, .breakdown, .drop, .dropB])
}

func testBuildEndIsTheLastEightBeatsBeforeADrop() {
    let deck = self.phrased([(1, .up), (33, .chorus), (65, .up), (97, .down), (129, .up), (133, .chorus)])
    XCTAssertEqual([23.9, 24, 31.9, 32].map { self.scene(deck, $0).accent }, [nil, .buildEnd, .buildEnd, nil])
    XCTAssertNil(self.scene(deck, 95).accent, "leads into a break")
    XCTAssertEqual([127.9, 128, 131.9, 132].map { self.scene(deck, $0).accent }, [nil, .buildEnd, .buildEnd, nil], "a short build")
    let split = self.phrased([(1, .up), (29, .up), (33, .chorus)])
    XCTAssertEqual([23.9, 24, 28].map { self.scene(split, $0).accent }, [nil, .buildEnd, .buildEnd])
}

func testFillLastsUntilTheSectionEnds() {
    let deck = self.phrased([(1, .chorus), (33, .up), (65, .chorus)], fills: [0: 29, 1: 53])
    XCTAssertEqual([27.9, 28, 31.9, 32].map { self.scene(deck, $0).accent }, [nil, .fill, .fill, nil])
    XCTAssertEqual([52, 55.9, 56, 63.9].map { self.scene(deck, $0).accent }, [.fill, .fill, .buildEnd, .buildEnd])
}

func testPsytranceGenres() {
    for genre in ["Psy-Trance", "Psychedelic", "trance"] {
        XCTAssertTrue(self.scene(self.phrased([(1, .intro)], genre: genre), 0).isPsytrance, genre)
    }
    for genre in [nil, "", "Techno", "Hard Trance"] as [String?] {
        XCTAssertFalse(self.scene(self.phrased([(1, .intro)], genre: genre), 0).isPsytrance)
    }
}
```

Move the assertions in `testNoPhrasesIsGrooveAndNoGridIsHome` to `scene(…).look`, and expect no accent without sections or a grid. In `AutomixCoordinatorTests`, beside the test that checks `now?.phrases`, assert `now?.genre == "Techno"`.

- [ ] **Step 2: Run `LightsLookTests` and `AutomixCoordinatorTests`.** Expected: they don't compile without `LightsScene`.
- [ ] **Step 3: Implement.** Drop A or B comes from how many `.chorus` sections start at or before the beat: odd is A, even is B. Build end needs the next section that isn't a build to be a drop; it starts 8 beats before that drop, but not before the first of the builds in a row. Genres compare without case.
- [ ] **Step 4: Run both suites.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(lights): work out drops, accents and colors from the sections`

### Task 3: Send the notes

**Files:**
- Modify: `Sources/Lights/LightsTimeline.swift`
- Test: `Tests/AmpXTests/LightsLookTests.swift`, `LightsControllerTests.swift`

**Interfaces:**
- Consumes: `LightsScene` (Task 2)
- Produces: nothing new. `advance(to:_:)` and `release(at:)` keep their signatures.

- [ ] **Step 1: Write the failing tests**

`looks` in the test case gains 68. In 120 BPM, beat *n* (0-based) is at *n* / 2 s.

```swift
func testBuildEndLeadsIntoTheDrop() {
    let deck = self.phrased([(1, .up), (33, .chorus), (65, .chorus)])
    let messages = self.run(0.1 ..< 34) { self.playing(deck, at: $0, host: $0) }
    XCTAssertEqual(self.hosts(.noteOn(69), messages).map { ($0 * 1000).rounded() }, [12000])
    let drop = messages.filter { abs($0.host - 16) < 1e-6 }.map(\.kind)
    XCTAssertEqual(drop, [.clock, .noteOn(64), .noteOff(63), .noteOff(69), .noteOn(60)])
    let second = messages.filter { abs($0.host - 32) < 1e-6 }.map(\.kind)
    XCTAssertEqual(second, [.clock, .noteOn(68), .noteOff(64), .noteOn(60)])
}

func testPauseAndSeekReleaseTheAccentAtOnce() {
    let deck = self.phrased([(1, .up), (33, .chorus)], genre: "Trance")
    let moments: [(Double) -> LightsMoment] = [
        { self.still(.paused, host: $0) }, { self.still(.stopped, host: $0) }, { self.playing(deck, at: $0 - 12, host: $0) },
    ]
    for after in moments {
        self.timeline = LightsTimeline()
        var messages = self.run(0.1 ..< 14.4) { self.playing(deck, at: $0, host: $0) }
        XCTAssertEqual(self.held(messages).last?.notes, [63, 69, 71])
        messages += self.run(14.4 ..< 14.5, after)
        XCTAssertEqual(self.held(messages).last?.notes, [63, 71])
        XCTAssertEqual(self.hosts(.noteOff(69), messages).first ?? 0, 14.4, accuracy: 0.0201)
    }
}

/// Lightkey's sequences only fall on the beat when their note does.
func testAccentWaitsForTheBeatAfterASeek() {
    let deck = self.phrased([(1, .up), (33, .chorus)])
    let messages = self.run(12.7 ..< 16.5) { self.playing(deck, at: $0, host: $0) }
    XCTAssertEqual(self.hosts(.noteOn(63), messages), [12.7])
    XCTAssertEqual(self.hosts(.noteOn(69), messages).map { ($0 * 1000).rounded() }, [14000])
}
```

Also add:

- `testMixSwitchesTheWholeScene`: a `Mix` from a Trance track with a fill at the switch to a techno track in a break. At 16 s, 65 goes on and 70, 71 and the old look go off, and nothing of the old track comes back.
- `testNotesNeverComeEarly`: Build end, Drop B and Fill while the tempo eases. Every Note On from 68 to 70 has the same time as a clock whose tick is the start of its section or accent.
- `testReleaseLeavesNothingHeld` and `testStopReleasesEverythingAfterTheGrace`: with a Trance track, so 71 is held too.

Change `testSameLookSendsNothing` to two sections with the same look (`.verse`, `.intro`), because two drops now alternate. `testExactlyOneLookIsHeld` also asserts that 69 and 70 are never held together. In `LightsControllerTests.testFollowsThePlayer`, give the row the genre Psy-Trance and expect 71.

- [ ] **Step 2: Run the four `Lights…Tests` suites.** Expected: the new tests fail because 68 to 71 are never sent.
- [ ] **Step 3: Implement.** `show` takes a `LightsScene` and compares look, accent and colors with what is held: all Note Ons first, then the Note Offs, each in the order look, accent, colors. It still returns whether the look changed, so an accent alone sends no note 60. Before the clock runs, show the scene without its accent. `stop(at:)` releases the accent before it sends Stop. `goDark` and `isDark` cover the new notes.
- [ ] **Step 4: Run the four suites, `AutomixCoordinatorTests` and `RehearsalCoordinatorTests`.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(lights): send Drop B, Build end, Fill and Psytrance`

### Task 4: Documents

**Files:**
- Modify: `USAGE.md`, both specs

- [ ] **Step 1:** In `USAGE.md` § Lights, add notes 68 to 71 to the table, and say that 69 and 70 are off while paused. Warn that a look for 69 or 70 that strobes can harm people with photosensitive epilepsy, and that without a look for 68 every second drop is dark.
- [ ] **Step 2:** In both specs, record the new notes and the pause rule in the contract.
- [ ] **Step 3: Run the full suite once.** `./scripts/run-tests.sh`. Expected: `✅ tests passed`.
- [ ] **Step 4: Commit** `docs(lights): describe the new notes`

### Task 5: On the real lights

- [ ] **Step 1:** Build AmpX in this worktree with the user's git-ignored `Config/Local.xcconfig`, as the other worktrees do, so it reads rekordbox the way the user's own AmpX does. Ask the user to quit their AmpX.
- [ ] **Step 2: In the dark.** With the dimmers held at 0, record MIDI and DMX over *Jinki* and *Orbit Motion*. Expected: 68 to 71 on the beats the sections give, never before their clock; strobe values only inside Build end and Fill, for at most 4 beats; none within 0.1 s of a pause during Build end; laser 0; tilt within 195 and 219.
- [ ] **Step 3:** Tell the user when the strobe comes, ask for their go, and play both tracks with the beams on and nobody pressing buttons in Lightkey.
- [ ] **Step 4:** Ask the user what to change. Then the whole-branch review and superpowers:finishing-a-development-branch.
