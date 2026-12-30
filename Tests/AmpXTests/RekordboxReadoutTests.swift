@testable import AmpX
import XCTest

/// Follow rekordbox plan, Task 9: the Rekordbox window's texts, one row of its table after the other.
final class RekordboxReadoutTests: XCTestCase {
    private typealias Status = RekordboxFollowStatus

    private static let bpm = 142.9
    private static let bar = 4 * 60 / bpm

    /// Groove 8 bars, build 8, drop 16, a second drop 64, break 16, groove 16.
    private static let phrases = RekordboxPhraseAnalysis(mood: 1, endBeat: 513, phrases: [
        RekordboxPhrase(beat: 1, kind: .intro), RekordboxPhrase(beat: 33, kind: .up), RekordboxPhrase(beat: 65, kind: .chorus),
        RekordboxPhrase(beat: 129, kind: .chorus), RekordboxPhrase(beat: 385, kind: .down), RekordboxPhrase(beat: 449, kind: .outro),
    ])

    private func deck(
        _ title: String = "Astrix, Rising Dust - Universo", bpm: Double? = bpm, camelot: String? = "10A",
        phrases: RekordboxPhraseAnalysis? = phrases, hasGrid: Bool = true
    ) -> AutomixStatus.Deck {
        let beats = [RekordboxBeat(start: 0, bpm: Self.bpm, meter: "4/4", beat: 1)]
        return AutomixStatus.Deck(
            trackID: UUID(), url: nil, title: title, bpm: bpm, camelot: camelot,
            grid: hasGrid ? MixGrid(segments: beats, duration: 130 * Self.bar) : nil, duration: 130 * Self.bar, phrases: phrases
        )
    }

    private var other: AutomixStatus.Deck {
        self.deck("Astrix, Upgrade - Artcore", bpm: 141.8, camelot: "9A")
    }

    /// `bars` counts from the track's first beat.
    private func status(
        _ phase: Status.Phase, _ problem: Status.Problem? = nil, now: AutomixStatus.Deck? = nil, also: AutomixStatus.Deck? = nil,
        bars: Double = 0, rate: Double = 1, look: LightsLook? = nil, loaded: Int = 2
    ) -> Status {
        let isOpen = phase != .off && phase != .closed
        return Status(
            phase: phase, problem: problem, version: isOpen ? "6.8.8" : nil, now: now, also: also, loaded: loaded, frozenLook: look,
            fileTime: bars * Self.bar, rate: rate, host: 100
        )
    }

    private func readout(_ status: Status, host: Double = 100, lightsOn: Bool = true) -> RekordboxReadout {
        RekordboxReadout(status: status, host: host, lightsOn: lightsOn)
    }

    /// Every field, so that a row of the table is one text.
    private func text(_ readout: RekordboxReadout) -> [String] {
        func row(_ row: RekordboxReadout.Row) -> String {
            [row.title, row.bpm, row.key].joined(separator: "|")
        }
        return [
            readout.input, row(readout.now), row(readout.also),
            "\(readout.message)|\(readout.messageDetail)|\(readout.messageTone)",
            "\(readout.countdownLabel)|\(readout.seconds.map(String.init) ?? "")",
            "\(readout.line)|\(readout.lineTone)|\(readout.filled) of \(readout.cells)", readout.detail,
            "\(readout.lampText)|\(readout.lamp)", "\(readout.look)|\(readout.lookIsLit)",
        ]
    }

    // MARK: - The table

    func testFollowing() {
        let status = self.status(.following, now: self.deck(), also: self.other, bars: 12.5, rate: 1.02)
        XCTAssertEqual(self.text(self.readout(status)), [
            "INPUT  REKORDBOX 6.8.8", "Astrix, Rising Dust - Universo|145.8|10A", "Astrix, Upgrade - Artcore|141.8|9A",
            "||off", "DROP IN|6", "BUILD · BAR 5 OF 8|on|5.0 of 8", "PITCH +2.0% · 142.9 → 145.8 BPM",
            "ON THE BEAT|on", "LOOK: BUILD|true",
        ])
    }

    func testFollowingTheLastSection() {
        let status = self.status(.following, now: self.deck(), bars: 113, rate: 1.02)
        let readout = self.text(self.readout(status))
        XCTAssertEqual(readout[2], "—||")
        XCTAssertEqual(readout[4], "TRACK ENDS IN|28", "17 bars")
        XCTAssertEqual(readout[5], "GROOVE · BAR 2 OF 16|on|2.0 of 16")
        XCTAssertEqual(readout[8], "LOOK: GROOVE|true")
    }

    func testSearchingAnUnknownTrack() {
        XCTAssertEqual(self.text(self.readout(self.status(.searching))), [
            "INPUT  REKORDBOX 6.8.8", "Finding the track…||", "—||", "LISTENING TO REKORDBOX|2 TRACKS ARE LOADED|on", "|",
            "SEARCHING|on|0.0 of 8", "USUALLY 2 TO 4 SECONDS", "SEARCHING|warning", "LOOK: HOME|true",
        ])
        XCTAssertEqual(self.readout(self.status(.searching, loaded: 1)).messageDetail, "1 TRACK IS LOADED")
        XCTAssertEqual(self.readout(self.status(.searching, loaded: 0)).messageDetail, "NO TRACKS ARE LOADED")
    }

    func testSearchingAfterAPause() {
        let status = self.status(.searching, now: self.deck(), bars: 12.5, look: .build)
        XCTAssertEqual(self.text(self.readout(status)), [
            "INPUT  REKORDBOX 6.8.8", "Astrix, Rising Dust - Universo|142.9|10A", "—||", "||off", "|",
            "SEARCHING|on|0.0 of 8", "USUALLY 2 TO 4 SECONDS", "SEARCHING|warning", "LOOK: BUILD|true",
        ])
    }

    func testHolding() {
        let status = self.status(.holding, now: self.deck(), also: self.other, bars: 20, look: .drop)
        XCTAssertEqual(self.text(self.readout(status)), [
            "INPUT  REKORDBOX 6.8.8", "Astrix, Rising Dust - Universo|142.9|10A", "Astrix, Upgrade - Artcore|141.8|9A", "||off", "|",
            "HOLDING THE LOOK|on|0.0 of 8", "TWO TRACKS ARE PLAYING", "HOLDING|warning", "LOOK: DROP|true",
        ])
        let alone = self.status(.holding, now: self.deck(), bars: 20, look: .drop)
        XCTAssertEqual(self.readout(alone).detail, "THE MATCH IS WEAK")
    }

    func testPaused() {
        let status = self.status(.paused, now: self.deck(), bars: 16.5, look: .drop)
        let expected = [
            "INPUT  REKORDBOX 6.8.8", "Astrix, Rising Dust - Universo|142.9|10A", "—||", "||off", "BREAK IN|134",
            "PAUSED IN DROP|on|1.0 of 16", "THE LIGHTS ARE FROZEN", "PAUSED|off", "LOOK: DROP|true",
        ]
        XCTAssertEqual(self.text(self.readout(status)), expected)
        XCTAssertEqual(self.text(self.readout(status, host: 160)), expected, "the countdown stands still")
    }

    func testPausedWithoutATrack() {
        XCTAssertEqual(self.text(self.readout(self.status(.paused))), [
            "INPUT  REKORDBOX 6.8.8", "—||", "—||", "REKORDBOX IS NOT PLAYING||off", "|", "WAITING FOR A TRACK|on|0.0 of 8", "",
            "PAUSED|off", "LOOK: NONE|false",
        ])
    }

    func testNoData() {
        XCTAssertEqual(self.text(self.readout(self.status(.searching, .noData))), [
            "INPUT  REKORDBOX 6.8.8", "Unknown track||", "—||",
            "THIS TRACK CAN’T BE FOLLOWED|STREAMED, OVER 30 MINUTES OR NOT ANALYZED|warning", "|", "NO TRACK DATA|warning|0.0 of 8",
            "ANALYZE IT, THEN LOAD IT AGAIN", "NO DATA|warning", "LOOK: HOME|true",
        ])
        let status = self.status(.following, .noData, now: self.deck("New", bpm: nil, camelot: nil, phrases: nil, hasGrid: false))
        XCTAssertEqual(self.text(self.readout(status))[1], "New||")
    }

    func testNoAccessToTheTracks() {
        let folder = [
            "INPUT  REKORDBOX 6.8.8", "—||", "—||",
            "AMPX CAN’T READ REKORDBOX’S TRACKS|LIBRARY ▸ FOLDERS ▸ ALLOW ACCESS TO REKORDBOX ANALYSIS|warning", "|",
            "NO TRACK DATA|warning|0.0 of 8", "", "NO DATA|warning", "LOOK: HOME|true",
        ]
        XCTAssertEqual(self.text(self.readout(self.status(.searching, .noFolder))), folder)
        var database = folder
        database[3] = "AMPX CAN’T READ REKORDBOX’S TRACKS|THIS BUILD HAS NO KEY, OR REKORDBOX CHANGED|warning"
        XCTAssertEqual(self.text(self.readout(self.status(.searching, .noDatabase))), database)
    }

    func testNoInput() {
        let messages: [(Status, String, String)] = [
            (
                self.status(.paused, .noSound),
                "NO SOUND FROM REKORDBOX YET|PLAY A TRACK, OR ALLOW AMPX IN PRIVACY & SECURITY|off", "WAITING FOR SOUND"
            ),
            (self.status(.closed), "REKORDBOX ISN’T OPEN|AMPX STARTS LISTENING WHEN IT OPENS|off", "WAITING FOR REKORDBOX"),
            (self.status(.closed, .noFolder), "REKORDBOX ISN’T OPEN|AMPX STARTS LISTENING WHEN IT OPENS|off", "WAITING FOR REKORDBOX"),
            (self.status(.off, .noData), "FOLLOW IS OFF|TURN IT ON TO LISTEN TO REKORDBOX|off", "NOT FOLLOWING"),
        ]
        for (status, message, line) in messages {
            XCTAssertEqual(self.text(self.readout(status)), [
                "NO INPUT", "—||", "—||", message, "|", "\(line)|on|0.0 of 8", "", "NO INPUT|off", "LOOK: NONE|false",
            ])
        }
    }

    // MARK: - Details

    func testASecondDropDoesNotEndTheCountdown() {
        let first = self.readout(self.status(.following, now: self.deck(), bars: 31.5))
        XCTAssertEqual(first.line, "DROP · BAR 16 OF 16")
        XCTAssertEqual(first.countdownLabel, "BREAK IN")
        XCTAssertEqual(first.look, "LOOK: DROP")

        let second = self.readout(self.status(.following, now: self.deck(), bars: 64))
        XCTAssertEqual(second.line, "DROP · BAR 33 OF 64")
        XCTAssertEqual(second.countdownLabel, "BREAK IN")
        XCTAssertEqual(second.seconds, 54, "32 bars")
        XCTAssertEqual(second.look, "LOOK: DROP B")
        XCTAssertEqual(second.cells, 32)
        XCTAssertEqual(second.filled, 16.5)
    }

    func testTheCountdownRunsInRealTime() {
        let status = self.status(.following, now: self.deck(), bars: 8, rate: 1.02)
        XCTAssertEqual(self.readout(status).seconds, 14, "8 bars at 145.8 BPM are 13.2 s")
        XCTAssertEqual(self.readout(status, host: 104).seconds, 10)
    }

    func testPitchTexts() {
        let texts = [1: "PITCH 0.0% · 142.9 BPM", 1.0002: "PITCH 0.0% · 142.9 BPM", 0.97: "PITCH −3.0% · 142.9 → 138.6 BPM"]
        for (rate, text) in texts {
            XCTAssertEqual(self.readout(self.status(.following, now: self.deck(), rate: rate)).detail, text)
        }
    }

    func testATrackWithoutSectionsIsOneGroove() {
        let readout = self.readout(self.status(.following, now: self.deck(phrases: nil), bars: 65))
        XCTAssertEqual(readout.line, "GROOVE · BAR 66 OF 130")
        XCTAssertEqual(readout.countdownLabel, "TRACK ENDS IN")
        XCTAssertEqual(readout.look, "LOOK: GROOVE")
    }

    func testLightsOffDarkensTheLook() {
        let readout = self.readout(self.status(.following, now: self.deck(), bars: 12), lightsOn: false)
        XCTAssertEqual(readout.look, "LOOK: BUILD")
        XCTAssertFalse(readout.lookIsLit)
    }

    func testAHoldKeepsItsLook() {
        let status = self.status(.holding, now: self.deck(), bars: 15.5, look: .build)
        XCTAssertEqual(self.readout(status, host: 110).look, "LOOK: BUILD", "the drop has begun meanwhile")
    }
}
