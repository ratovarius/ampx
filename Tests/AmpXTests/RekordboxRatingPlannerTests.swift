@testable import AmpX
import XCTest

/// Which side's stars win, and which tracks match (direct ratings spec § Rules).
final class RekordboxRatingPlannerTests: XCTestCase {
    private let root = RekordboxRootPath(id: UUID(), path: "/Music/DJ", caseSensitive: false)

    private func row(
        _ path: String, _ rating: Int, _ source: RatingSource? = .user, lastSeen: Int? = nil, location: String? = nil,
        root: RekordboxRootPath? = nil
    ) -> RekordboxRatingRow {
        RekordboxRatingRow(
            id: UUID(), rootID: (root ?? self.root).id, relativePath: path, rating: rating, source: source, lastSeen: lastSeen,
            location: location
        )
    }

    private func plan(
        _ tracks: [(id: String, path: String, rating: Int)], _ rows: [RekordboxRatingRow], roots: [RekordboxRootPath]? = nil
    ) -> RekordboxRatingPlan {
        RekordboxRatingPlanner.plan(
            tracks.map { RekordboxDatabaseTrack(id: $0.id, path: $0.path, rating: $0.rating) },
            library: RekordboxRatingLibrary(roots: roots ?? [self.root], rows: rows)
        )
    }

    // MARK: - Who wins

    func testOutcomes() {
        self.assertOutcome(3, .user, lastSeen: 3, rekordbox: 3, .same)
        self.assertOutcome(3, .user, lastSeen: 3, rekordbox: 5, .takeRekordbox)
        self.assertOutcome(4, .user, lastSeen: 3, rekordbox: 3, .keepLibrary(conflict: false))
        self.assertOutcome(4, .user, lastSeen: 3, rekordbox: 5, .keepLibrary(conflict: true))
        self.assertOutcome(5, .user, lastSeen: 3, rekordbox: 5, .same)
        self.assertOutcome(0, .user, lastSeen: 3, rekordbox: 3, .keepLibrary(conflict: false))
        self.assertOutcome(4, .user, lastSeen: nil, rekordbox: 0, .keepLibrary(conflict: false))
        self.assertOutcome(4, .user, lastSeen: nil, rekordbox: 2, .keepLibrary(conflict: true))
        self.assertOutcome(4, .fileTag, lastSeen: nil, rekordbox: 2, .takeRekordbox)
        self.assertOutcome(0, nil, lastSeen: nil, rekordbox: 2, .takeRekordbox)
        // Tag stars aren't a change in AmpX, also once rekordbox is known to have had none.
        self.assertOutcome(4, .fileTag, lastSeen: 0, rekordbox: 3, .takeRekordbox)
        self.assertOutcome(4, .fileTag, lastSeen: 0, rekordbox: 0, .keepLibrary(conflict: false))
        self.assertOutcome(4, .rekordbox, lastSeen: nil, rekordbox: 2, .takeRekordbox)
        self.assertOutcome(5, .rekordbox, lastSeen: nil, rekordbox: 0, .keepLibrary(conflict: false))
    }

    private func assertOutcome(
        _ library: Int, _ source: RatingSource?, lastSeen: Int?, rekordbox: Int, _ expected: RekordboxRatingPlanner.Outcome,
        line: UInt = #line
    ) {
        let outcome = RekordboxRatingPlanner.outcome(library: library, source: source, lastSeen: lastSeen, rekordbox: rekordbox)
        XCTAssertEqual(outcome, expected, line: line)
    }

    func testStarsGivenInAmpXAreWritten() {
        let row = self.row("a.mp3", 4, lastSeen: 3)
        let plan = self.plan([("1", "/Music/DJ/a.mp3", 5)], [row])
        XCTAssertEqual(plan.databaseWrites, [RekordboxDatabaseRating(trackID: "1", rowID: row.id, stars: 4)])
        XCTAssertEqual(plan.waiting, ["/Music/DJ/a.mp3"])
        XCTAssertEqual(plan.conflicts, ["/Music/DJ/a.mp3"])
        XCTAssertEqual(plan.libraryWrites, [
            RekordboxRatingWrite(rowID: row.id, rekordboxRating: 5, rating: nil, seenRating: 4, seenSource: .user),
        ])
    }

    func testStarsGivenInRekordboxAreTaken() {
        let row = self.row("a.mp3", 3, lastSeen: 3)
        let plan = self.plan([("1", "/Music/DJ/a.mp3", 5)], [row])
        XCTAssertEqual(plan.libraryWrites, [
            RekordboxRatingWrite(rowID: row.id, rekordboxRating: 5, rating: 5, seenRating: 3, seenSource: .user),
        ])
        XCTAssertEqual(plan.databaseWrites, [])
        XCTAssertEqual(plan.waiting, [])
    }

    func testTagStarsAreNeverWritten() {
        let plan = self.plan([("1", "/Music/DJ/a.mp3", 0)], [self.row("a.mp3", 4, .fileTag)])
        XCTAssertEqual(plan.databaseWrites, [])
        XCTAssertEqual(plan.waiting, [])
    }

    func testRekordboxStarsReplaceTagStars() {
        let plan = self.plan([("1", "/Music/DJ/a.mp3", 3)], [self.row("a.mp3", 4, .fileTag, lastSeen: 0)])
        XCTAssertEqual(plan.libraryWrites.map(\.rating), [3])
        XCTAssertEqual(plan.databaseWrites, [])
    }

    /// Taken out of rekordbox and added again without stars: AmpX has the only copy.
    func testStarsGoBackToATrackAddedAgain() {
        let gone = self.plan([], [self.row("a.flac", 5, .rekordbox, lastSeen: 5)])
        XCTAssertEqual(gone.libraryWrites.map(\.rekordboxRating), [nil])
        XCTAssertEqual(gone.libraryWrites.map(\.rating), [nil])
        let back = self.plan([("2", "/Music/DJ/a.flac", 0)], [self.row("a.flac", 5, .rekordbox)])
        XCTAssertEqual(back.databaseWrites.map(\.stars), [5])
        XCTAssertEqual(back.libraryWrites.map(\.rating), [nil])
    }

    func testNothingChangedPlansNothing() {
        let rows = [self.row("a.mp3", 4, lastSeen: 4), self.row("c.mp3", 5)]
        XCTAssertEqual(self.plan([("1", "/Music/DJ/a.mp3", 4), ("2", "/Elsewhere/b.mp3", 5)], rows), RekordboxRatingPlan())
    }

    // MARK: - Matching

    func testMatchesByPathThenLastLocation() {
        let moved = self.row("New/x.mp3", 4, lastSeen: 1, location: "file://localhost/Music/Old/%C3%91and%C3%BA%20%231.mp3")
        let still = self.row("a.mp3", 2, lastSeen: 1, location: "file://localhost/Music/Old/other.mp3")
        let plan = self.plan(
            [("1", "/Music/Old/Ñandú #1.mp3", 1), ("2", "/Music/DJ/a.mp3", 1), ("3", "/Music/Old/other.mp3", 5)], [moved, still]
        )
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: plan.databaseWrites.map { ($0.trackID, $0.stars) }), ["1": 4, "2": 2])
        XCTAssertEqual(plan.duplicates, [])
    }

    func testMatchesAccentsAndCase() {
        let strict = RekordboxRootPath(id: UUID(), path: "/Volumes/Strict", caseSensitive: true)
        let rows = [
            self.row("Ñandú.mp3".decomposedStringWithCanonicalMapping, 4, lastSeen: 1), self.row("Track.MP3", 4, lastSeen: 1),
            self.row("Track.MP3", 4, lastSeen: 1, root: strict),
        ]
        let plan = self.plan(
            [("1", "/Music/DJ/Ñandú.mp3", 1), ("2", "/Music/DJ/track.mp3", 1), ("3", "/Volumes/Strict/track.mp3", 1)], rows,
            roots: [self.root, strict]
        )
        XCTAssertEqual(Set(plan.databaseWrites.map(\.trackID)), ["1", "2"])
    }

    func testTwoEntriesForOneRowAreSkipped() {
        let plan = self.plan([("1", "/Music/DJ/a.mp3", 1), ("2", "/Music/DJ/A.mp3", 2)], [self.row("a.mp3", 4, lastSeen: 3)])
        XCTAssertEqual(plan, RekordboxRatingPlan(duplicates: ["/Music/DJ/a.mp3"]))
    }

    func testRemovedFromRekordboxForgetsLastSeen() {
        let row = self.row("a.mp3", 4, lastSeen: 4)
        XCTAssertEqual(self.plan([], [row]), RekordboxRatingPlan(libraryWrites: [
            RekordboxRatingWrite(rowID: row.id, rekordboxRating: nil, rating: nil, seenRating: 4, seenSource: .user),
        ]))
    }
}
