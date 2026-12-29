@testable import AmpX
import XCTest

/// Matching and write planning (rekordbox sync spec § `RekordboxImportPlanner`). No file system.
final class RekordboxImportPlannerTests: XCTestCase {
    private let dj = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
    private let other = UUID(uuidString: "00000000-0000-0000-0000-0000000000D2")!

    private func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func roots(caseSensitive: Bool = true) -> [RekordboxRootPath] {
        [
            RekordboxRootPath(id: self.dj, path: "/Music/DJ", caseSensitive: caseSensitive),
            RekordboxRootPath(id: self.other, path: "/Music/Other", caseSensitive: true),
        ]
    }

    private func row(
        _ n: Int,
        root: UUID? = nil,
        _ relativePath: String,
        size: Int64 = 1000,
        duration: Double = 300,
        bpm: Double? = nil,
        key: String? = nil,
        source: AnalysisSource? = nil,
        rating: Int = 0,
        ratingSource: RatingSource? = nil,
        lastSeen: Int? = nil
    ) -> RekordboxRowSnapshot {
        RekordboxRowSnapshot(
            id: self.id(n), rootID: root ?? self.dj, relativePath: relativePath, fileSize: size, duration: duration,
            bpm: bpm, musicalKey: key, analysisSource: source, rating: rating, ratingSource: ratingSource,
            rekordboxPlayCount: 0, label: nil, remixer: nil, composer: nil, grouping: nil, mix: nil, beatGrid: nil,
            rekordboxRating: lastSeen
        )
    }

    private func track(
        _ path: String,
        size: Int64? = 1000,
        duration: Double? = 300,
        bpm: Double? = 124,
        tonality: String? = "Am",
        rating: Int? = 0,
        playCount: Int? = 0,
        label: String? = nil,
        remixer: String? = nil,
        beatGrid: [RekordboxBeat] = []
    ) -> RekordboxTrack {
        RekordboxTrack(
            path: path, size: size, duration: duration, bpm: bpm, tonality: tonality, rating: rating, playCount: playCount,
            label: label, remixer: remixer, composer: nil, grouping: nil, mix: nil, beatGrid: beatGrid
        )
    }

    private func plan(
        _ tracks: [RekordboxTrack],
        rows: [RekordboxRowSnapshot],
        roots: [RekordboxRootPath]? = nil,
        source: UUID? = nil
    ) -> RekordboxImportPlan {
        RekordboxImportPlanner.plan(
            RekordboxCollection(productVersion: "7.2.19", tracks: tracks, droppedWithoutLocation: 0),
            fileName: "collection.xml",
            sourceRootID: source ?? self.dj,
            library: RekordboxLibrarySnapshot(roots: roots ?? self.roots(), rows: rows)
        )
    }

    // MARK: - What rekordbox last said about a track

    func testRemembersTheExportedEntryWithoutReportingAnUpdate() throws {
        let entry = RekordboxEntry(
            location: "file://localhost/Music/DJ/a.mp3", title: "T", artist: "A", trackNumber: 7, discNumber: 2, playCount: 3
        )
        var track = self.track("/Music/DJ/a.mp3", rating: 3)
        track.entry = entry
        var row = self.row(1, "a.mp3", bpm: 124, key: "Am", source: .rekordbox, rating: 3, ratingSource: .rekordbox, lastSeen: 3)
        let plan = self.plan([track], rows: [row])
        XCTAssertEqual(try XCTUnwrap(plan.writes.first).values.rekordboxEntry, entry)
        XCTAssertEqual(plan.report.updated, 0)

        row.rekordboxEntry = entry
        XCTAssertTrue(self.plan([track], rows: [row]).writes.isEmpty)
        let gone = try XCTUnwrap(self.plan([], rows: [row]).writes.first)
        XCTAssertEqual(gone.values.rekordboxEntry, entry, "a track once in rekordbox is never new again")
        XCTAssertNil(gone.values.rekordboxRating)
    }

    /// Writing tags changes the size, so a moved file no longer matches by size and duration.
    func testMovedFileIsFoundByItsExportedLocation() {
        let entry = RekordboxEntry(
            location: "file://localhost/Music/DJ/Old/a.aiff", title: "T", artist: "A", trackNumber: 0, discNumber: 0, playCount: 0
        )
        var track = self.track("/Music/DJ/Old/a.aiff", size: 1000, rating: 4)
        track.entry = entry
        var moved = self.row(1, "New/a.aiff", size: 1010, rating: 4, ratingSource: .user, lastSeen: 4)
        moved.rekordboxEntry = entry
        let plan = self.plan([track], rows: [moved, self.row(2, "other.aiff", size: 1000)])
        XCTAssertEqual(plan.report.matched, 1)
        XCTAssertEqual(plan.writes.map(\.rowID), [self.id(1)])
        XCTAssertEqual(plan.writes.first?.values.rekordboxRating, 4)
    }

    // MARK: - Matching

    func testMatchesByPath() throws {
        let plan = self.plan([self.track("/Music/DJ/Techno/a.mp3", bpm: 126, tonality: "Fm")], rows: [self.row(1, "Techno/a.mp3")])
        XCTAssertEqual(plan.report.matched, 1)
        XCTAssertEqual(plan.report.fileName, "collection.xml")
        let write = try XCTUnwrap(plan.writes.first)
        XCTAssertEqual(write.rowID, self.id(1))
        XCTAssertEqual(write.rootID, self.dj)
        XCTAssertEqual(write.values.bpm, 126)
        XCTAssertEqual(write.values.musicalKey, "Fm")
        XCTAssertEqual(write.values.analysisSource, .rekordbox)
    }

    func testMatchesThroughSymlinkedRoot() {
        // Both sides arrive resolved: the root's path is its resolved URL, the track's path went through the parser.
        let roots = [RekordboxRootPath(id: self.dj, path: "/Volumes/Data/Music/DJ", caseSensitive: true)]
        let plan = self.plan([self.track("/Volumes/Data/Music/DJ/a.mp3", size: 5)], rows: [self.row(1, "a.mp3")], roots: roots)
        XCTAssertEqual(plan.report.matched, 1)
        XCTAssertEqual(plan.writes.map(\.rowID), [self.id(1)])
    }

    func testMatchesCaseInsensitivelyOnCaseInsensitiveRoot() {
        let plan = self.plan(
            [self.track("/music/dj/TECHNO/A.mp3", size: 5)],
            rows: [self.row(1, "Techno/a.mp3")],
            roots: self.roots(caseSensitive: false)
        )
        XCTAssertEqual(plan.report.matched, 1)
        XCTAssertEqual(plan.writes.map(\.rowID), [self.id(1)])
    }

    func testCaseSensitiveRootDoesNotFoldCase() {
        let plan = self.plan([self.track("/Music/DJ/techno/a.mp3", size: 5)], rows: [self.row(1, "Techno/a.mp3")])
        XCTAssertEqual(plan.report.matched, 0)
        XCTAssertEqual(plan.report.unmatched, ["/Music/DJ/techno/a.mp3"])
    }

    func testFallbackBySizeAndDuration() {
        let rows = [self.row(1, "a.mp3", size: 777, duration: 301.2)]
        let near = self.plan([self.track("/Elsewhere/a.mp3", size: 777, duration: 300.4)], rows: rows)
        XCTAssertEqual(near.writes.map(\.rowID), [self.id(1)])
        let far = self.plan([self.track("/Elsewhere/a.mp3", size: 777, duration: 302.5)], rows: rows)
        XCTAssertTrue(far.writes.isEmpty)
        XCTAssertEqual(far.report.unmatched, ["/Elsewhere/a.mp3"])
    }

    func testFallbackIncludesUnavailableRootRows() {
        // Rows of every root are in the snapshot whatever their availability; the fallback sees them all.
        let plan = self.plan([self.track("/Old/Path/b.mp3", size: 42)], rows: [self.row(2, root: self.other, "b.mp3", size: 42)])
        XCTAssertEqual(plan.writes.map(\.rowID), [self.id(2)])
    }

    func testAmbiguousFallbackNotWritten() {
        let rows = [self.row(1, "a.mp3", size: 42), self.row(2, root: self.other, "b.mp3", size: 42)]
        let plan = self.plan([self.track("/Elsewhere/x.mp3", size: 42)], rows: rows)
        XCTAssertTrue(plan.writes.isEmpty)
        XCTAssertEqual(plan.report.ambiguous.map(\.path), ["/Elsewhere/x.mp3"])
        XCTAssertEqual(Set(plan.report.ambiguous.first?.candidates ?? []), ["/Music/DJ/a.mp3", "/Music/Other/b.mp3"])
    }

    func testDuplicateEntriesForOneFileAreAmbiguous() {
        let plan = self.plan(
            [self.track("/Music/DJ/a.mp3", bpm: 120), self.track("/Music/DJ/a.mp3", bpm: 121)],
            rows: [self.row(1, "a.mp3")]
        )
        XCTAssertTrue(plan.writes.isEmpty)
        XCTAssertEqual(plan.report.matched, 0)
        XCTAssertEqual(plan.report.ambiguous.count, 2)
    }

    func testFallbackCopyBeforePathMatchDoesNotStealRow() {
        let copy = self.track("/Music/MUSICA/a.mp3", size: 1000, duration: 300, bpm: 99)
        let own = self.track("/Music/DJ/a.mp3", size: 1000, duration: 300, bpm: 126)
        let plan = self.plan([copy, own], rows: [self.row(1, "a.mp3")])
        XCTAssertEqual(plan.writes.map(\.values.bpm), [126])
        XCTAssertEqual(plan.report.matched, 1)
        XCTAssertEqual(plan.report.unmatched, ["/Music/MUSICA/a.mp3"])
    }

    func testOutsideRootsIsUnmatched() {
        let plan = self.plan([self.track("/Elsewhere/z.mp3", size: 1)], rows: [self.row(1, "a.mp3", size: 2)])
        XCTAssertEqual(plan.report.unmatched, ["/Elsewhere/z.mp3"])
    }

    func testZeroMatchesIsEmptyPlan() {
        let plan = self.plan([self.track("/Elsewhere/z.mp3", size: 1)], rows: [])
        XCTAssertTrue(plan.writes.isEmpty)
        XCTAssertEqual(plan.report.matched, 0)
        XCTAssertEqual(plan.report.updated, 0)
    }

    // MARK: - Values

    func testRekordboxWinsOverFileTag() throws {
        let rows = [self.row(1, "a.mp3", bpm: 120, key: "Am", source: .fileTag)]
        let write = try XCTUnwrap(self.plan([self.track("/Music/DJ/a.mp3", bpm: 124, tonality: "Gm")], rows: rows).writes.first)
        XCTAssertEqual(write.values.bpm, 124)
        XCTAssertEqual(write.values.musicalKey, "Gm")
        XCTAssertEqual(write.values.analysisSource, .rekordbox)
    }

    func testMissingRekordboxValueKeepsExisting() throws {
        let rows = [self.row(1, "a.mp3", bpm: 120, key: "Am", source: .fileTag)]
        let write = try XCTUnwrap(self.plan([self.track("/Music/DJ/a.mp3", bpm: nil, tonality: "Gm")], rows: rows).writes.first)
        XCTAssertEqual(write.values.bpm, 120)
        XCTAssertEqual(write.values.musicalKey, "Gm")
    }

    func testRatingFromRekordbox() throws {
        let write = try XCTUnwrap(self.plan([self.track("/Music/DJ/a.mp3", rating: 4)], rows: [self.row(1, "a.mp3")]).writes.first)
        XCTAssertEqual(write.values.rating, 4)
        XCTAssertEqual(write.values.ratingSource, .rekordbox)
    }

    // MARK: - Ratings changed on either side (track ratings spec § Who wins)

    private struct RatingCase {
        let lastSeen: Int?, rating: Int, source: RatingSource?, export: Int?
        let expected: Int, expectedSource: RatingSource?, expectedLastSeen: Int, conflict: Bool
    }

    private func check(_ item: RatingCase, file: StaticString = #filePath, line: UInt = #line) {
        // BPM and key equal the row's, so a write can only come from the rating.
        let row = self.row(
            1, "a.mp3", bpm: 124, key: "Am", source: .rekordbox, rating: item.rating, ratingSource: item.source, lastSeen: item.lastSeen
        )
        let plan = self.plan([self.track("/Music/DJ/a.mp3", rating: item.export)], rows: [row])
        let values = plan.writes.first?.values
        XCTAssertEqual(values?.rating ?? row.rating, item.expected, file: file, line: line)
        XCTAssertEqual(values.map(\.ratingSource) ?? row.ratingSource, item.expectedSource, file: file, line: line)
        XCTAssertEqual(values.map(\.rekordboxRating) ?? row.rekordboxRating, item.expectedLastSeen, file: file, line: line)
        let conflicts = item.conflict
            ? [RekordboxSyncReport.RatingConflict(path: "/Music/DJ/a.mp3", library: item.rating, rekordbox: item.export ?? 0)] : []
        XCTAssertEqual(plan.report.ratingConflicts, conflicts, file: file, line: line)
    }

    func testOnlyAmpXChangedKeepsAmpX() {
        self.check(.init(
            lastSeen: 3,
            rating: 5,
            source: .user,
            export: 3,
            expected: 5,
            expectedSource: .user,
            expectedLastSeen: 3,
            conflict: false
        ))
    }

    func testOnlyRekordboxChangedTakesRekordbox() {
        self.check(.init(
            lastSeen: 3,
            rating: 3,
            source: .user,
            export: 4,
            expected: 4,
            expectedSource: .rekordbox,
            expectedLastSeen: 4,
            conflict: false
        ))
    }

    func testBothChangedAmpXWinsAndIsReported() {
        self.check(.init(
            lastSeen: 3,
            rating: 5,
            source: .user,
            export: 2,
            expected: 5,
            expectedSource: .user,
            expectedLastSeen: 2,
            conflict: true
        ))
    }

    func testConflictIsReportedOnce() {
        self.check(.init(
            lastSeen: 2,
            rating: 5,
            source: .user,
            export: 2,
            expected: 5,
            expectedSource: .user,
            expectedLastSeen: 2,
            conflict: false
        ))
    }

    func testBothChangedToTheSame() {
        self.check(.init(
            lastSeen: 3,
            rating: 5,
            source: .user,
            export: 5,
            expected: 5,
            expectedSource: .user,
            expectedLastSeen: 5,
            conflict: false
        ))
    }

    func testClearedInAmpXStaysCleared() {
        self.check(.init(
            lastSeen: 4,
            rating: 0,
            source: .user,
            export: 4,
            expected: 0,
            expectedSource: .user,
            expectedLastSeen: 4,
            conflict: false
        ))
    }

    func testClearedInRekordboxClearsAmpX() {
        self.check(.init(
            lastSeen: 4,
            rating: 4,
            source: .rekordbox,
            export: 0,
            expected: 0,
            expectedSource: .rekordbox,
            expectedLastSeen: 0,
            conflict: false
        ))
    }

    func testFirstSightKeepsAmpXRating() {
        self.check(.init(
            lastSeen: nil,
            rating: 4,
            source: .user,
            export: 0,
            expected: 4,
            expectedSource: .user,
            expectedLastSeen: 0,
            conflict: false
        ))
    }

    func testFirstSightTagGivesWayToRekordbox() {
        self.check(.init(
            lastSeen: nil,
            rating: 4,
            source: .fileTag,
            export: 3,
            expected: 3,
            expectedSource: .rekordbox,
            expectedLastSeen: 3,
            conflict: false
        ))
    }

    func testFirstSightTagStaysWhenRekordboxHasNone() {
        self.check(.init(
            lastSeen: nil,
            rating: 4,
            source: .fileTag,
            export: 0,
            expected: 4,
            expectedSource: .fileTag,
            expectedLastSeen: 0,
            conflict: false
        ))
    }

    func testAfterMigrationTakesRekordboxChange() {
        self.check(.init(
            lastSeen: nil,
            rating: 3,
            source: .rekordbox,
            export: 5,
            expected: 5,
            expectedSource: .rekordbox,
            expectedLastSeen: 5,
            conflict: false
        ))
    }

    func testExportWithoutRatingAttributeKeepsRating() {
        self.check(.init(
            lastSeen: 3,
            rating: 3,
            source: .rekordbox,
            export: nil,
            expected: 3,
            expectedSource: .rekordbox,
            expectedLastSeen: 3,
            conflict: false
        ))
    }

    func testLearningTheLastSeenRatingIsNotAnUpdate() {
        let row = self.row(1, "a.mp3", bpm: 124, key: "Am", source: .rekordbox, rating: 3, ratingSource: .rekordbox)
        let plan = self.plan([self.track("/Music/DJ/a.mp3", rating: 3)], rows: [row])
        XCTAssertEqual(plan.writes.first?.values.rekordboxRating, 3)
        XCTAssertEqual(plan.report.updated, 0)
    }

    func testRowMissingFromExportForgetsLastSeen() {
        let rows = [
            self.row(1, "gone.mp3", source: .rekordbox, rating: 4, ratingSource: .rekordbox, lastSeen: 4),
            self.row(2, root: self.other, "elsewhere.mp3", source: .rekordbox, rating: 4, ratingSource: .rekordbox, lastSeen: 4),
        ]
        let plan = self.plan([], rows: rows)
        XCTAssertEqual(plan.writes.map(\.rowID), [self.id(1)])
        XCTAssertNil(plan.writes.first?.values.rekordboxRating)
        XCTAssertEqual(plan.writes.first?.values.rating, 4)
        XCTAssertEqual(plan.writes.first?.seenRating, 4)
        XCTAssertEqual(plan.report.updated, 0)
    }

    func testAmbiguousRowKeepsLastSeen() {
        let row = self.row(1, "a.mp3", rating: 4, ratingSource: .rekordbox, lastSeen: 4)
        let plan = self.plan([self.track("/Music/DJ/a.mp3"), self.track("/Music/DJ/a.mp3")], rows: [row])
        XCTAssertTrue(plan.writes.isEmpty)
    }

    func testUserRatingIsConflictNotOverwritten() throws {
        let rows = [self.row(1, "a.mp3", rating: 2, ratingSource: .user)]
        let plan = self.plan([self.track("/Music/DJ/a.mp3", rating: 5)], rows: rows)
        let write = try XCTUnwrap(plan.writes.first)
        XCTAssertEqual(write.values.rating, 2)
        XCTAssertEqual(write.values.ratingSource, .user)
        XCTAssertEqual(plan.report.ratingConflicts, [.init(path: "/Music/DJ/a.mp3", library: 2, rekordbox: 5)])
    }

    func testTextFieldsAndPlayCountMirror() throws {
        let track = self.track("/Music/DJ/a.mp3", playCount: 7, label: "Denature Records", remixer: "Âme")
        let write = try XCTUnwrap(self.plan([track], rows: [self.row(1, "a.mp3")]).writes.first)
        XCTAssertEqual(write.values.rekordboxPlayCount, 7)
        XCTAssertEqual(write.values.label, "Denature Records")
        XCTAssertEqual(write.values.remixer, "Âme")
        XCTAssertNil(write.values.composer)
    }

    func testBeatGridEncodedDeterministically() throws {
        let grid = [RekordboxBeat(start: 0.38, bpm: 117, meter: "4/4", beat: 1)]
        let first = try XCTUnwrap(self.plan([self.track("/Music/DJ/a.mp3", beatGrid: grid)], rows: [self.row(1, "a.mp3")]).writes.first)
        let second = try XCTUnwrap(self.plan([self.track("/Music/DJ/a.mp3", beatGrid: grid)], rows: [self.row(1, "a.mp3")]).writes.first)
        XCTAssertEqual(first.values.beatGrid, second.values.beatGrid)
        XCTAssertEqual(try RekordboxBeatGrid.unpack(XCTUnwrap(first.values.beatGrid)), grid)
        let empty = try XCTUnwrap(self.plan([self.track("/Music/DJ/a.mp3")], rows: [self.row(1, "a.mp3")]).writes.first)
        XCTAssertNil(empty.values.beatGrid)
    }

    func testBeatGridPackRoundTrip() {
        let grid = [
            RekordboxBeat(start: 0.38, bpm: 117, meter: "4/4", beat: 1),
            RekordboxBeat(start: 1.2345678, bpm: 127.99, meter: "3/4", beat: 4),
            RekordboxBeat(start: 600.5, bpm: 140.25, meter: "", beat: 0),
        ]
        let packed = RekordboxBeatGrid.pack(grid)
        XCTAssertEqual(RekordboxBeatGrid.unpack(packed), grid)
        XCTAssertEqual(RekordboxBeatGrid.pack(grid), packed)
        XCTAssertNil(RekordboxBeatGrid.unpack(Data([9, 9, 9])))
        XCTAssertNil(RekordboxBeatGrid.unpack(packed.dropLast()))
    }

    func testSecondPlanOfSameCollectionHasNoWrites() throws {
        let tracks = [
            self.track(
                "/Music/DJ/a.mp3",
                bpm: 126,
                tonality: "Fm",
                rating: 3,
                playCount: 2,
                label: "L",
                beatGrid: [RekordboxBeat(start: 0.1, bpm: 126, meter: "4/4", beat: 1)]
            ),
        ]
        let row = self.row(1, "a.mp3")
        let first = self.plan(tracks, rows: [row])
        let values = try XCTUnwrap(first.writes.first?.values)
        let applied = RekordboxRowSnapshot(
            id: row.id, rootID: row.rootID, relativePath: row.relativePath, fileSize: row.fileSize, duration: row.duration,
            bpm: values.bpm, musicalKey: values.musicalKey, analysisSource: values.analysisSource,
            rating: values.rating, ratingSource: values.ratingSource, rekordboxPlayCount: values.rekordboxPlayCount,
            label: values.label, remixer: values.remixer, composer: values.composer, grouping: values.grouping, mix: values.mix,
            beatGrid: values.beatGrid, rekordboxRating: values.rekordboxRating
        )
        let second = self.plan(tracks, rows: [applied])
        XCTAssertTrue(second.writes.isEmpty)
        XCTAssertEqual(second.report.matched, 1)
        XCTAssertEqual(second.report.updated, 0)
    }

    func testNoLongerInRekordboxScopedToSourceRoot() {
        let rows = [
            self.row(1, "gone.mp3", source: .rekordbox),
            self.row(2, root: self.other, "elsewhere.mp3", source: .rekordbox),
            self.row(3, "tagged.mp3", source: .fileTag),
        ]
        let plan = self.plan([], rows: rows)
        XCTAssertEqual(plan.report.noLongerInRekordbox, ["/Music/DJ/gone.mp3"])
    }

    // MARK: - From rekordbox's database (direct sync spec)

    private func directPlan(_ tracks: [RekordboxTrack], rows: [RekordboxRowSnapshot]) -> RekordboxImportPlan {
        RekordboxImportPlanner.plan(
            RekordboxCollection(productVersion: nil, tracks: tracks, droppedWithoutLocation: 0),
            fileName: "rekordbox", sourceRootID: nil,
            library: RekordboxLibrarySnapshot(roots: self.roots(), rows: rows), readsRatings: false
        )
    }

    func testUnknownGridKeepsTheLibrarys() throws {
        var known = self.track("/Music/DJ/a.mp3", bpm: 120, beatGrid: [RekordboxBeat(start: 1, bpm: 120, meter: "4/4", beat: 1)])
        let first = try XCTUnwrap(self.directPlan([known], rows: [self.row(1, "a.mp3")]).writes.first)
        var row = self.row(1, "a.mp3")
        row.beatGrid = try XCTUnwrap(first.values.beatGrid)

        known = self.track("/Music/DJ/a.mp3", bpm: 125)
        known.keepsBeatGrid = true
        let kept = try XCTUnwrap(self.directPlan([known], rows: [row]).writes.first)
        XCTAssertEqual(kept.values.beatGrid, row.beatGrid)
        XCTAssertEqual(kept.values.bpm, 125)

        known.keepsBeatGrid = false
        XCTAssertNil(try XCTUnwrap(self.directPlan([known], rows: [row]).writes.first).values.beatGrid)
    }

    /// Better mixes spec § Data: a level nobody sees isn't an update, and an export doesn't know it.
    func testLevelIsStoredAndKept() throws {
        var track = self.track("/Music/DJ/a.mp3")
        track.level = RekordboxLevel(gain: 1.5, peak: 0.5)
        var row = self.row(1, "a.mp3", bpm: 124, key: "Am", source: .rekordbox, ratingSource: .rekordbox, lastSeen: 0)
        let plan = self.directPlan([track], rows: [row])
        XCTAssertEqual(plan.writes.first?.values.level, track.level)
        XCTAssertEqual(plan.report.updated, 0)

        row.level = track.level
        XCTAssertTrue(self.directPlan([track], rows: [row]).writes.isEmpty)
        let export = try XCTUnwrap(self.plan([self.track("/Music/DJ/a.mp3", bpm: 125)], rows: [row]).writes.first)
        XCTAssertEqual(export.values.level, track.level)
    }

    func testNoSourceRootReportsEveryFolder() {
        let rows = [
            self.row(1, "a.mp3", source: .rekordbox, lastSeen: 3),
            self.row(2, root: self.other, "b.mp3", source: .rekordbox, lastSeen: 4),
        ]
        let plan = self.directPlan([], rows: rows)
        XCTAssertEqual(plan.report.noLongerInRekordbox, ["/Music/DJ/a.mp3", "/Music/Other/b.mp3"])
        XCTAssertTrue(plan.writes.isEmpty, "ratings belong to the ratings sync")
    }

    func testCuesWrittenPackedAndStable() throws {
        let cues = [RekordboxCue(number: 0, type: 0, start: 0.165, end: nil, name: "")]
        var withCues = self.track("/Music/DJ/a.mp3")
        withCues.cues = cues
        let write = try XCTUnwrap(self.plan([withCues], rows: [self.row(1, "a.mp3")]).writes.first)
        XCTAssertEqual(write.values.cues, RekordboxCues.pack(cues))

        var applied = self.row(1, "a.mp3", bpm: 124, key: "Am", source: .rekordbox, ratingSource: .rekordbox, lastSeen: 0)
        applied.cues = write.values.cues
        XCTAssertTrue(self.plan([withCues], rows: [applied]).writes.isEmpty)

        let without = try XCTUnwrap(self.plan([self.track("/Music/DJ/a.mp3")], rows: [self.row(1, "a.mp3")]).writes.first)
        XCTAssertNil(without.values.cues)
    }

    /// Direct ratings spec § Who wins: the database is newer than any export.
    func testExportRatingsAreIgnoredWhileTheDatabaseIsRead() throws {
        let rows = [
            self.row(1, "a.mp3", rating: 4, ratingSource: .user, lastSeen: 4),
            self.row(2, "gone.mp3", rating: 3, ratingSource: .user, lastSeen: 3),
        ]
        let plan = RekordboxImportPlanner.plan(
            RekordboxCollection(productVersion: "7.3.0", tracks: [self.track("/Music/DJ/a.mp3", rating: 1)], droppedWithoutLocation: 0),
            fileName: "collection.xml", sourceRootID: self.dj,
            library: RekordboxLibrarySnapshot(roots: self.roots(), rows: rows), readsRatings: false
        )
        XCTAssertEqual(plan.writes.map(\.rowID), [self.id(1)])
        let write = try XCTUnwrap(plan.writes.first)
        XCTAssertFalse(write.writesRatings)
        XCTAssertEqual(write.values.bpm, 124)
        XCTAssertEqual(write.values.rating, 4)
        XCTAssertEqual(write.values.rekordboxRating, 4)
        XCTAssertEqual(plan.report.ratingConflicts, [])
    }
}
