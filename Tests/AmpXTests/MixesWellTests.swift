@testable import AmpX
import XCTest

/// DJ mode spec Revision 2 § MIXES WELL and § Continue with MIXES WELL.
final class MixesWellTests: XCTestCase {
    private func row(
        _ title: String,
        bpm: Double?,
        camelot: String?,
        genre: String? = "Techno",
        duration: Double = 400,
        available: Bool = true,
        tempoSpread: Double? = 0
    ) -> LibraryRow {
        var row = LibraryRow(
            id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/DJ/\(title).mp3"),
            title: title, artist: "Artist", album: "", albumArtist: "",
            genre: genre, trackNumber: nil, duration: duration, fileSize: 1,
            bpm: bpm, musicalKey: nil, camelotKey: camelot, bitrate: 0, bitrateIsDerived: false,
            codec: "mp3", isAvailable: available, searchKey: title.lowercased()
        )
        row.tempoSpread = tempoSpread
        return row
    }

    func testKeyRelations() {
        XCTAssertEqual(MixesWell.keyRelation("8A", "8A"), .same)
        XCTAssertEqual(MixesWell.keyRelation("8A", "9A"), .plusOne)
        XCTAssertEqual(MixesWell.keyRelation("8A", "7A"), .minusOne)
        XCTAssertEqual(MixesWell.keyRelation("12B", "1B"), .plusOne)
        XCTAssertEqual(MixesWell.keyRelation("1A", "12A"), .minusOne)
        XCTAssertEqual(MixesWell.keyRelation("8A", "8B"), .relative)
        XCTAssertNil(MixesWell.keyRelation("8A", "10A"))
        XCTAssertNil(MixesWell.keyRelation("8A", "9B"))
        XCTAssertNil(MixesWell.keyRelation("8A", "x"))
    }

    func testWindowAndRanking() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let plusOne = self.row("plusOne", bpm: 128, camelot: "9A")
        let same = self.row("same", bpm: 130, camelot: "8A")
        let tooFast = self.row("tooFast", bpm: 136, camelot: "8A")
        let relative = self.row("relative", bpm: 120.4, camelot: "8B")

        let result = MixesWell.matches(reference: reference, tempo: 128, rows: [reference, plusOne, same, tooFast, relative])

        XCTAssertEqual(result.matches.map(\.row.title), ["same", "plusOne", "relative"])
        XCTAssertEqual(result.matches.map(\.tags), [["SAME KEY", "+2%"], ["+1", "±0%"], ["REL", "−6%"]])
        XCTAssertEqual(result.chapter, [])
    }

    func testPlusAndMinusOneTieOnTempo() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let minusOne = self.row("minusOne", bpm: 128.5, camelot: "7A")
        let plusOne = self.row("plusOne", bpm: 131, camelot: "9A")
        let result = MixesWell.matches(reference: reference, tempo: 128, rows: [plusOne, minusOne])
        XCTAssertEqual(result.matches.map(\.row.title), ["minusOne", "plusOne"])
        XCTAssertEqual(result.matches.first?.tags, ["−1", "±0%"])
    }

    func testHalfAndDoubleGoToChapter() {
        let reference = self.row("ref", bpm: 140, camelot: "8A")
        let half = self.row("half", bpm: 70, camelot: "8A")
        let double = self.row("double", bpm: 280, camelot: "8A")

        let result = MixesWell.matches(reference: reference, tempo: 140, rows: [half, double])

        XCTAssertEqual(result.matches, [])
        XCTAssertEqual(result.chapter.map(\.row.title), ["double", "half"])
        XCTAssertEqual(result.chapter.first { $0.row.title == "half" }?.tags, ["SAME KEY", "±0%", "½×"])
        XCTAssertEqual(result.chapter.first { $0.row.title == "half" }?.octave, .half)
        XCTAssertEqual(result.chapter.first { $0.row.title == "double" }?.tags, ["SAME KEY", "±0%", "2×"])
    }

    func testOtherVersionsOfTheReferenceAreLeftOut() {
        let reference = self.row("Song", bpm: 128, camelot: "8A")
        let rows = [
            self.row("Song (Remix)", bpm: 128, camelot: "8A"),
            self.row("Other", bpm: 128, camelot: "8A"),
            self.row("Song (Dub)", bpm: 64, camelot: "8A"),
        ]
        let result = MixesWell.matches(reference: reference, tempo: 128, rows: rows)
        XCTAssertEqual(result.matches.map(\.row.title), ["Other"])
        XCTAssertEqual(result.chapter, [])
    }

    func testThePickIsNotAnotherVersionOfTheReference() {
        let reference = self.row("Song", bpm: 128, camelot: "8A")
        let remix = self.row("Song (Remix)", bpm: 128, camelot: "8A")
        let other = self.row("Other", bpm: 131, camelot: "8A")
        XCTAssertEqual(MixesWell.nextPick(reference: reference, tempo: 128, pool: [remix, other], excluded: [])?.title, "Other")
        XCTAssertNil(MixesWell.nextPick(reference: reference, tempo: 128, pool: [remix], excluded: []))
    }

    func testExclusions() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let rows = [
            reference,
            self.row("set", bpm: 128, camelot: "8A", genre: "Sets & Mixes"),
            self.row("long", bpm: 128, camelot: "8A", duration: 3600),
            self.row("offline", bpm: 128, camelot: "8A", available: false),
            self.row("noKey", bpm: 128, camelot: nil),
            self.row("noBPM", bpm: nil, camelot: "8A"),
        ]
        let result = MixesWell.matches(reference: reference, tempo: 128, rows: rows)
        XCTAssertEqual(result.matches, [])
        XCTAssertEqual(result.chapter, [])
    }

    func testChangingTrackListedWithVarTag() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let changing = self.row("changing", bpm: 128, camelot: "8A", tempoSpread: 12)
        let result = MixesWell.matches(reference: reference, tempo: 128, rows: [changing])
        XCTAssertEqual(result.matches.first?.tags, ["SAME KEY", "±0%", "VAR"])
    }

    func testUsesGivenTempoNotReferenceBPM() {
        let reference = self.row("ref", bpm: 122, camelot: "8A")
        let candidate = self.row("candidate", bpm: 130, camelot: "8A") // 6.6% from 122, 1.6% from 128
        XCTAssertEqual(MixesWell.matches(reference: reference, tempo: 128, rows: [candidate]).matches.count, 1)
        XCTAssertEqual(MixesWell.matches(reference: reference, tempo: 122, rows: [candidate]).matches.count, 0)
    }

    func testNextPickSkipsChapterChangingAndExcluded() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let top = self.row("top", bpm: 128, camelot: "8A")
        let changing = self.row("changing", bpm: 128.2, camelot: "8A", tempoSpread: 20)
        let noGrid = self.row("noGrid", bpm: 128.3, camelot: "8A", tempoSpread: nil)
        let second = self.row("second", bpm: 129, camelot: "9A")
        let half = self.row("half", bpm: 64, camelot: "8A")
        let pool = [reference, top, changing, noGrid, second, half]

        XCTAssertEqual(MixesWell.nextPick(reference: reference, tempo: 128, pool: pool, excluded: [])?.title, "top")
        XCTAssertEqual(MixesWell.nextPick(reference: reference, tempo: 128, pool: pool, excluded: [top.id])?.title, "second")
    }

    func testNextPickFallsBackToClosestTempoIgnoringKey() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let near = self.row("near", bpm: 126, camelot: "3B")
        let far = self.row("far", bpm: 140, camelot: "3B")
        let set = self.row("set", bpm: 128, camelot: "3B", genre: "Sets & Mixes")
        XCTAssertEqual(MixesWell.nextPick(reference: reference, tempo: 128, pool: [far, near, set], excluded: [])?.title, "near")
    }

    func testNextPickEmptyPool() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let only = self.row("only", bpm: 128, camelot: "8A")
        XCTAssertNil(MixesWell.nextPick(reference: reference, tempo: 128, pool: [reference, only], excluded: [only.id]))
        XCTAssertNil(MixesWell.nextPick(reference: reference, tempo: 128, pool: [], excluded: []))
    }

    /// Automix window spec § AUTO-ADD picks.
    func testPickPrefersGenreThenKeyThenTempo() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let sameGenre = self.row("sameGenre", bpm: 131, camelot: "9A", genre: "techno")
        let otherGenre = self.row("otherGenre", bpm: 128, camelot: "8A", genre: "House")
        let closest = self.row("closest", bpm: 128, camelot: "3B")
        let pool = [closest, otherGenre, sameGenre]
        func pick(_ excluded: Set<UUID>) -> String? {
            MixesWell.nextPick(reference: reference, tempo: 128, pool: pool, excluded: excluded)?.title
        }
        XCTAssertEqual(pick([]), "sameGenre")
        XCTAssertEqual(pick([sameGenre.id]), "otherGenre")
        XCTAssertEqual(pick([sameGenre.id, otherGenre.id]), "closest")
    }

    func testPickClosestTempoInsideGroup() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let pool = [self.row("far", bpm: 126, camelot: "8A"), self.row("near", bpm: 128.5, camelot: "9A")]
        XCTAssertEqual(MixesWell.nextPick(reference: reference, tempo: 128, pool: pool, excluded: [])?.title, "near")
    }

    func testPickWithoutReferenceGenre() {
        let reference = self.row("ref", bpm: 128, camelot: "8A", genre: nil)
        let pool = [self.row("a", bpm: 130, camelot: "8A", genre: nil), self.row("b", bpm: 128, camelot: "8A", genre: "House")]
        XCTAssertEqual(MixesWell.nextPick(reference: reference, tempo: 128, pool: pool, excluded: [])?.title, "b")
    }

    func testPickOutsideWindowIsLastResort() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let pool = [self.row("x", bpm: 150, camelot: "8A")]
        XCTAssertEqual(MixesWell.nextPick(reference: reference, tempo: 128, pool: pool, excluded: [])?.title, "x")
    }

    // MARK: - Order by sound (better mixes spec)

    /// Closeness to `reference` as given; tracks without a number have no sound.
    private func features(_ reference: LibraryRow, _ closeness: [(LibraryRow, Float)]) -> MixFeatureSet {
        /// Each one gets its opposite too, so the mean of both numbers is 0 and their spread the same.
        func pair(_ angle: Float) -> [[Float]] {
            [[cos(angle), sin(angle)], [-cos(angle), -sin(angle)], [-sin(angle), cos(angle)], [sin(angle), -cos(angle)]]
        }
        var tracks: [UUID: MixFeatures] = [:]
        for (row, closeness) in [(reference, 1)] + closeness {
            for (index, sound) in pair(acos(closeness)).enumerated() {
                tracks[index == 0 ? row.id : UUID()] = MixFeatures(sound: sound, grid: nil, phrases: nil, vocals: nil)
            }
        }
        return MixFeatureSet(tracks: tracks)
    }

    func testMatchesAreOrderedBySound() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let far = self.row("far", bpm: 128, camelot: "8A")
        let close = self.row("close", bpm: 131, camelot: "9A")
        let silentSame = self.row("silentSame", bpm: 130, camelot: "8A")
        let silentPlus = self.row("silentPlus", bpm: 128, camelot: "9A")
        let halfFar = self.row("halfFar", bpm: 64, camelot: "8A")
        let halfClose = self.row("halfClose", bpm: 65, camelot: "9A")
        let result = MixesWell.matches(
            reference: reference, tempo: 128, rows: [silentPlus, far, halfFar, silentSame, close, halfClose],
            features: self.features(reference, [(far, 0.1), (close, 0.9), (halfFar, -0.5), (halfClose, 0.5)])
        )
        XCTAssertEqual(result.matches.map(\.row.title), ["close", "far", "silentSame", "silentPlus"])
        XCTAssertEqual(result.chapter.map(\.row.title), ["halfClose", "halfFar"])
    }

    func testReferenceWithoutSoundKeepsTodaysOrder() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let same = self.row("same", bpm: 130, camelot: "8A")
        let plusOne = self.row("plusOne", bpm: 128, camelot: "9A")
        let other = self.row("other", bpm: 128, camelot: "1A")
        let result = MixesWell.matches(
            reference: reference, tempo: 128, rows: [plusOne, same],
            features: self.features(other, [(plusOne, 0.9), (same, 0.1)])
        )
        XCTAssertEqual(result.matches.map(\.row.title), ["same", "plusOne"])
    }

    func testPickTakesTheClosestSoundInItsGroup() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let near = self.row("near", bpm: 128, camelot: "8A")
        let alike = self.row("alike", bpm: 132, camelot: "9A")
        let otherGenre = self.row("otherGenre", bpm: 128, camelot: "8A", genre: "House")
        let otherKey = self.row("otherKey", bpm: 128, camelot: "2A")
        let features = self.features(reference, [(near, 0.2), (alike, 0.6), (otherGenre, 0.8), (otherKey, 0.9)])
        func pick(_ pool: [LibraryRow]) -> String? {
            MixesWell.nextPick(reference: reference, tempo: 128, pool: pool, excluded: [], features: features)?.title
        }
        XCTAssertEqual(pick([near, otherKey, otherGenre, alike]), "alike")
        XCTAssertEqual(pick([otherKey, otherGenre]), "otherGenre")
        XCTAssertEqual(pick([otherKey]), "otherKey")
    }

    func testPickSkipsClashes() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let first = self.row("first", bpm: 128, camelot: "8A")
        let second = self.row("second", bpm: 129, camelot: "8A")
        let otherGenre = self.row("otherGenre", bpm: 128, camelot: "8A", genre: "House")
        let pool = [otherGenre, second, first]
        func pick(clashing: Set<UUID>) -> (String?, asked: [String]) {
            var asked: [String] = []
            let pick = MixesWell.nextPick(reference: reference, tempo: 128, pool: pool, excluded: []) { row in
                asked.append(row.title)
                return clashing.contains(row.id)
            }
            return (pick?.title, asked)
        }
        XCTAssertEqual(pick(clashing: []).0, "first")
        XCTAssertEqual(pick(clashing: []).asked, ["first"])
        XCTAssertEqual(pick(clashing: [first.id]).0, "second")
        XCTAssertEqual(pick(clashing: [first.id, second.id]).0, "otherGenre")
        XCTAssertEqual(pick(clashing: [first.id, second.id]).asked, ["first", "second", "otherGenre"])
    }

    func testPickWithOnlyClashes() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let near = self.row("near", bpm: 128, camelot: "8A", genre: "House")
        let alike = self.row("alike", bpm: 131, camelot: "8A", genre: "House")
        let otherKey = self.row("otherKey", bpm: 128, camelot: "2A")
        let pick = MixesWell.nextPick(
            reference: reference, tempo: 128, pool: [otherKey, near, alike], excluded: [],
            features: self.features(reference, [(near, 0.2), (alike, 0.6), (otherKey, 0.9)])
        ) { _ in true }
        XCTAssertEqual(pick?.title, "alike")
    }

    func testPickNeverLeavesTheTempoLimitForSound() {
        let reference = self.row("ref", bpm: 128, camelot: "8A")
        let within = self.row("within", bpm: 135, camelot: "2A")
        let beyond = self.row("beyond", bpm: 140, camelot: "2A")
        let farther = self.row("farther", bpm: 150, camelot: "8A")
        let features = self.features(reference, [(within, -0.9), (beyond, 0.1), (farther, 0.9)])
        func pick(_ pool: [LibraryRow]) -> String? {
            MixesWell.nextPick(reference: reference, tempo: 128, pool: pool, excluded: [], features: features)?.title
        }
        XCTAssertEqual(pick([farther, beyond, within]), "within")
        XCTAssertEqual(pick([farther, beyond]), "beyond")
    }
}
