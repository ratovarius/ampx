@testable import AmpX
import SwiftData
import XCTest

final class LibrarySchemaMigrationTests: XCTestCase {
    private let rootID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    private let trackID = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!

    func testV2OnDiskRoundTrip() throws {
        let storeURL = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("Library.store")
        do {
            let context = try ModelContext(LibraryContainerFactory.make(url: storeURL))
            context.insert(self.makeRoot())
            context.insert(self.makeTrack())
            try context.save()
        }

        let context = try ModelContext(LibraryContainerFactory.make(url: storeURL))
        let root = try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryRoot>()).first)
        XCTAssertEqual(root.id, self.rootID)
        XCTAssertEqual(root.bookmark, Data([1, 2, 3]))
        XCTAssertEqual(root.displayPath, "/Music/DJ")
        XCTAssertFalse(root.isAvailable)
        XCTAssertEqual(root.unreadableFolderCount, 2)
        XCTAssertEqual(root.addedAt, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(root.lastCompletedScanAt, Date(timeIntervalSince1970: 200))

        let track = try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryTrack>()).first)
        self.assertTrackFields(
            id: track.id, rootID: track.rootID, relativePath: track.relativePath,
            schemaVersion: track.schemaVersion, title: track.title, artist: track.artist, album: track.album,
            albumArtist: track.albumArtist, genre: track.genre, year: track.year, trackNumber: track.trackNumber,
            duration: track.duration, fileSize: track.fileSize, contentModifiedAt: track.contentModifiedAt,
            contentFingerprint: track.contentFingerprint, bitrate: track.bitrate, bitrateIsDerived: track.bitrateIsDerived,
            sampleRate: track.sampleRate, channels: track.channels, codec: track.codec, bpm: track.bpm,
            musicalKey: track.musicalKey, comment: track.comment, dateAdded: track.dateAdded,
            lastPlayedAt: track.lastPlayedAt, playCount: track.playCount, rating: track.rating, isMissing: track.isMissing
        )
        XCTAssertEqual(track.schemaVersion, 6)
    }

    func testNewTrackDefaults() {
        let track = LibraryTrack(
            id: UUID(), rootID: UUID(), relativePath: "a.mp3", title: "T", artist: "A",
            fileSize: 1, contentModifiedAt: Date(timeIntervalSince1970: 0), dateAdded: Date(timeIntervalSince1970: 0)
        )
        XCTAssertEqual(track.schemaVersion, 6)
        XCTAssertNil(track.analysisSource)
        XCTAssertNil(track.camelotKey)
        XCTAssertNil(track.beatGrid)
        XCTAssertNil(track.cues)
        XCTAssertNil(track.tempoSpread)
        XCTAssertNil(track.phrases)
        XCTAssertNil(track.phrasesStamp)
        XCTAssertNil(track.mixScan)
        XCTAssertNil(track.vocals)
        XCTAssertNil(track.sound)
        XCTAssertNil(track.rekordboxGain)
        XCTAssertNil(track.tagsWrittenHash)
        XCTAssertNil(track.label)
        XCTAssertNil(track.ratingSource)
        XCTAssertEqual(track.rekordboxPlayCount, 0)
        XCTAssertEqual(track.album, "")
        XCTAssertEqual(track.albumArtist, "")
        XCTAssertNil(track.genre)
        XCTAssertEqual(track.duration, 0)
        XCTAssertNil(track.contentFingerprint)
        XCTAssertEqual(track.bitrate, 0)
        XCTAssertEqual(track.playCount, 0)
        XCTAssertEqual(track.rating, 0)
        XCTAssertNil(track.lastPlayedAt)
        XCTAssertFalse(track.isMissing)
    }

    func testMakeTrackCarriesFileSizeAndURL() {
        let row = LibraryRow(
            id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/DJ/a.mp3"),
            title: "Song", artist: "Artist", album: "", albumArtist: "",
            genre: nil, trackNumber: nil, duration: 120, fileSize: 4096,
            bpm: nil, musicalKey: nil, bitrate: 0, bitrateIsDerived: false,
            codec: "mp3", isAvailable: true, searchKey: "song artist"
        )
        let first = row.makeTrack()
        let second = row.makeTrack()
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.fileSize, 4096)
        XCTAssertEqual(first.url, row.url)
        XCTAssertEqual(first.title, "Song")
        XCTAssertEqual(first.artist, "Artist")
        XCTAssertEqual(first.duration, 120)
    }

    func testV1StoreOpensAsV2KeepingValues() throws {
        let storeURL = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("Library.store")
        do {
            let schema = Schema(versionedSchema: LibrarySchemaV1.self)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: storeURL))
            let context = ModelContext(container)
            context.insert(LibrarySchemaV1.LibraryRoot(
                id: self.rootID, bookmark: Data([1, 2, 3]), displayPath: "/Music/DJ", addedAt: Date(timeIntervalSince1970: 100)
            ))
            let track = LibrarySchemaV1.LibraryTrack(
                id: self.trackID, rootID: self.rootID, relativePath: "Techno/a.mp3", title: "Song", artist: "Artist",
                fileSize: 12345, contentModifiedAt: Date(timeIntervalSince1970: 300), dateAdded: Date(timeIntervalSince1970: 400)
            )
            track.bpm = 124
            track.musicalKey = "Am"
            track.rating = 3
            track.playCount = 2
            let untagged = LibrarySchemaV1.LibraryTrack(
                id: UUID(), rootID: self.rootID, relativePath: "Techno/b.mp3", title: "B", artist: "Artist",
                fileSize: 1, contentModifiedAt: Date(timeIntervalSince1970: 300), dateAdded: Date(timeIntervalSince1970: 400)
            )
            context.insert(track)
            context.insert(untagged)
            try context.save()
        }

        let context = try ModelContext(LibraryContainerFactory.make(url: storeURL))
        let tracks = try context.fetch(FetchDescriptor<LibraryTrack>())
        XCTAssertEqual(tracks.count, 2)
        let track = try XCTUnwrap(tracks.first { $0.id == self.trackID })
        XCTAssertEqual(track.title, "Song")
        XCTAssertEqual(track.fileSize, 12345)
        XCTAssertEqual(track.bpm, 124)
        XCTAssertEqual(track.musicalKey, "Am")
        XCTAssertEqual(track.rating, 3)
        XCTAssertEqual(track.playCount, 2)
        XCTAssertEqual(track.dateAdded, Date(timeIntervalSince1970: 400))
        XCTAssertEqual(track.schemaVersion, 6)
        XCTAssertEqual(track.analysisSource, .fileTag)
        XCTAssertEqual(track.camelotKey, "8A")
        XCTAssertEqual(track.rekordboxPlayCount, 0)
        XCTAssertNil(track.label)
        XCTAssertNil(track.remixer)
        XCTAssertNil(track.composer)
        XCTAssertNil(track.grouping)
        XCTAssertNil(track.mix)
        XCTAssertNil(track.beatGrid)
        XCTAssertNil(track.ratingSource)
        let untagged = try XCTUnwrap(tracks.first { $0.id != self.trackID })
        XCTAssertNil(untagged.analysisSource)
        XCTAssertNil(untagged.camelotKey)
        XCTAssertEqual(untagged.schemaVersion, 6)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RekordboxSource>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LibraryRoot>()), 1)
    }

    func testMigrationToTestV7() throws {
        let storeURL = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("Library.store")
        do {
            let context = try ModelContext(LibraryContainerFactory.make(url: storeURL))
            context.insert(self.makeRoot())
            context.insert(self.makeTrack())
            try context.save()
        }

        for _ in 0 ..< 2 { // second open proves idempotence
            let context = try ModelContext(LibraryTestSchemaV7.makeContainer(url: storeURL))
            let tracks = try context.fetch(FetchDescriptor<LibraryTestSchemaV7.LibraryTrack>())
            XCTAssertEqual(tracks.count, 1)
            let track = try XCTUnwrap(tracks.first)
            XCTAssertEqual(track.schemaVersion, 7)
            XCTAssertNil(track.testOnlyField)
            self.assertTrackFields(
                id: track.id, rootID: track.rootID, relativePath: track.relativePath,
                schemaVersion: 1, title: track.title, artist: track.artist, album: track.album,
                albumArtist: track.albumArtist, genre: track.genre, year: track.year, trackNumber: track.trackNumber,
                duration: track.duration, fileSize: track.fileSize, contentModifiedAt: track.contentModifiedAt,
                contentFingerprint: track.contentFingerprint, bitrate: track.bitrate, bitrateIsDerived: track.bitrateIsDerived,
                sampleRate: track.sampleRate, channels: track.channels, codec: track.codec, bpm: track.bpm,
                musicalKey: track.musicalKey, comment: track.comment, dateAdded: track.dateAdded,
                lastPlayedAt: track.lastPlayedAt, playCount: track.playCount, rating: track.rating, isMissing: track.isMissing
            )
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<LibraryTestSchemaV7.LibraryRoot>()), 1)
        }
    }

    func testNewerStoreRefusesToOpenAndKeepsRows() throws {
        let storeURL = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("Library.store")
        do {
            let context = try ModelContext(LibraryContainerFactory.make(url: storeURL))
            context.insert(self.makeTrack())
            try context.save()
        }
        _ = try LibraryTestSchemaV7.makeContainer(url: storeURL)

        XCTAssertThrowsError(try LibraryContainerFactory.make(url: storeURL)) { error in
            XCTAssertEqual(error as? LibraryContainerError, .newerSchema(found: "7.0.0"))
        }
        let context = try ModelContext(LibraryTestSchemaV7.makeContainer(url: storeURL))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LibraryTestSchemaV7.LibraryTrack>()), 1)
    }

    func testV2StoreMigratesKeepingValues() throws {
        let storeURL = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("Library.store")
        let grid = [128.0, 128, 130].enumerated().map {
            RekordboxBeat(start: Double($0.offset) * 1.875, bpm: $0.element, meter: "4/4", beat: 1)
        }
        do {
            let schema = Schema(versionedSchema: LibrarySchemaV2.self)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: storeURL))
            let context = ModelContext(container)
            context.insert(LibrarySchemaV2.LibraryRoot(
                id: self.rootID, bookmark: Data([1, 2, 3]), displayPath: "/Music/DJ", addedAt: Date(timeIntervalSince1970: 100)
            ))
            let track = LibrarySchemaV2.LibraryTrack(
                id: self.trackID, rootID: self.rootID, relativePath: "Techno/a.mp3", title: "Song", artist: "Artist",
                fileSize: 12345, contentModifiedAt: Date(timeIntervalSince1970: 300), dateAdded: Date(timeIntervalSince1970: 400)
            )
            track.bpm = 128
            track.musicalKey = "Am"
            track.camelotKey = "8A"
            track.analysisSource = .rekordbox
            track.beatGrid = RekordboxBeatGrid.pack(grid)
            track.label = "Label"
            track.rating = 3
            track.ratingSource = .rekordbox
            track.rekordboxPlayCount = 9
            let gridless = LibrarySchemaV2.LibraryTrack(
                id: UUID(), rootID: self.rootID, relativePath: "Techno/b.mp3", title: "B", artist: "Artist",
                fileSize: 1, contentModifiedAt: Date(timeIntervalSince1970: 300), dateAdded: Date(timeIntervalSince1970: 400)
            )
            let source = LibrarySchemaV2.RekordboxSource(rootID: self.rootID, fileName: "collection.xml")
            source.stampSize = 42
            source.stampModifiedAt = Date(timeIntervalSince1970: 500)
            context.insert(track)
            context.insert(gridless)
            context.insert(source)
            try context.save()
        }

        let context = try ModelContext(LibraryContainerFactory.make(url: storeURL))
        let tracks = try context.fetch(FetchDescriptor<LibraryTrack>())
        XCTAssertEqual(tracks.count, 2)
        let track = try XCTUnwrap(tracks.first { $0.id == self.trackID })
        XCTAssertEqual(track.schemaVersion, 6)
        XCTAssertEqual(track.bpm, 128)
        XCTAssertEqual(track.musicalKey, "Am")
        XCTAssertEqual(track.camelotKey, "8A")
        XCTAssertEqual(track.analysisSource, .rekordbox)
        XCTAssertEqual(track.beatGrid, RekordboxBeatGrid.pack(grid))
        XCTAssertEqual(track.label, "Label")
        XCTAssertEqual(track.rating, 3)
        XCTAssertEqual(track.ratingSource, .rekordbox)
        XCTAssertEqual(track.rekordboxPlayCount, 9)
        XCTAssertNil(track.cues)
        XCTAssertNil(track.phrases)
        XCTAssertNil(track.phrasesStamp)
        XCTAssertNil(track.mixScan)
        XCTAssertNil(track.tagsWrittenHash)
        XCTAssertEqual(try XCTUnwrap(track.tempoSpread), 2.0 / 128 * 100, accuracy: 1e-9)
        let gridless = try XCTUnwrap(tracks.first { $0.id != self.trackID })
        XCTAssertNil(gridless.tempoSpread)
        XCTAssertEqual(gridless.schemaVersion, 6)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LibraryRoot>()), 1)
        // V3 imports cues: an unchanged export must be read again to supply them.
        let source = try XCTUnwrap(context.fetch(FetchDescriptor<RekordboxSource>()).first)
        XCTAssertEqual(source.fileName, "collection.xml")
        XCTAssertNil(source.stampSize)
        XCTAssertNil(source.stampModifiedAt)
    }

    func testV3StoreMigratesAndRereadsExports() throws {
        let storeURL = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("Library.store")
        do {
            let schema = Schema(versionedSchema: LibrarySchemaV3.self)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: storeURL))
            let context = ModelContext(container)
            let track = LibrarySchemaV3.LibraryTrack(
                id: self.trackID, rootID: self.rootID, relativePath: "Techno/a.mp3", title: "Song", artist: "Artist",
                fileSize: 12345, contentModifiedAt: Date(timeIntervalSince1970: 300), dateAdded: Date(timeIntervalSince1970: 400)
            )
            track.rating = 3
            track.ratingSource = .rekordbox
            track.cues = Data([1, 2])
            track.tagsWrittenHash = Data([3])
            let source = LibrarySchemaV3.RekordboxSource(rootID: self.rootID, fileName: "collection.xml")
            source.stampSize = 42
            source.stampModifiedAt = Date(timeIntervalSince1970: 500)
            context.insert(track)
            context.insert(source)
            try context.save()
        }

        let context = try ModelContext(LibraryContainerFactory.make(url: storeURL))
        let track = try XCTUnwrap(context.fetch(FetchDescriptor<LibraryTrack>()).first)
        XCTAssertEqual(track.schemaVersion, 6)
        XCTAssertEqual(track.rating, 3)
        XCTAssertEqual(track.ratingSource, .rekordbox)
        XCTAssertNil(track.rekordboxRating)
        XCTAssertEqual(track.cues, Data([1, 2]))
        XCTAssertEqual(track.tagsWrittenHash, Data([3]))
        let source = try XCTUnwrap(context.fetch(FetchDescriptor<RekordboxSource>()).first)
        XCTAssertEqual(source.fileName, "collection.xml")
        XCTAssertNil(source.stampSize)
        XCTAssertNil(source.stampModifiedAt)
    }

    func testV4StoreMigratesAndRereadsExports() throws {
        let storeURL = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("Library.store")
        do {
            let schema = Schema(versionedSchema: LibrarySchemaV4.self)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: storeURL))
            let context = ModelContext(container)
            let track = LibrarySchemaV4.LibraryTrack(
                id: self.trackID, rootID: self.rootID, relativePath: "Techno/a.mp3", title: "Song", artist: "Artist",
                fileSize: 12345, contentModifiedAt: Date(timeIntervalSince1970: 300), dateAdded: Date(timeIntervalSince1970: 400)
            )
            track.rating = 3
            track.ratingSource = .user
            track.rekordboxRating = 2
            let source = LibrarySchemaV4.RekordboxSource(rootID: self.rootID, fileName: "collection.xml")
            source.stampSize = 42
            source.stampModifiedAt = Date(timeIntervalSince1970: 500)
            context.insert(track)
            context.insert(source)
            try context.save()
        }

        let context = try ModelContext(LibraryContainerFactory.make(url: storeURL))
        let track = try XCTUnwrap(context.fetch(FetchDescriptor<LibraryTrack>()).first)
        XCTAssertEqual(track.schemaVersion, 6)
        XCTAssertEqual(track.rating, 3)
        XCTAssertEqual(track.ratingSource, .user)
        XCTAssertEqual(track.rekordboxRating, 2)
        XCTAssertNil(track.rekordboxEntry)
        let source = try XCTUnwrap(context.fetch(FetchDescriptor<RekordboxSource>()).first)
        XCTAssertNil(source.stampSize)
        XCTAssertNil(source.stampModifiedAt)
    }

    func testV5StoreMigratesToV6KeepingValues() throws {
        let storeURL = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("Library.store")
        do {
            let schema = Schema(versionedSchema: LibrarySchemaV5.self)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: storeURL))
            let context = ModelContext(container)
            let track = LibrarySchemaV5.LibraryTrack(
                id: self.trackID, rootID: self.rootID, relativePath: "Techno/a.mp3", title: "Song", artist: "Artist",
                fileSize: 12345, contentModifiedAt: Date(timeIntervalSince1970: 300), dateAdded: Date(timeIntervalSince1970: 400)
            )
            track.rating = 4
            track.ratingSource = .user
            track.rekordboxRating = 4
            track.beatGrid = Data([1])
            track.phrases = Data([2])
            track.phrasesStamp = Data([3])
            track.rekordboxEntry = Data([4])
            let source = LibrarySchemaV5.RekordboxSource(rootID: self.rootID, fileName: "collection.xml")
            source.stampSize = 42
            context.insert(track)
            context.insert(source)
            try context.save()
        }

        let context = try ModelContext(LibraryContainerFactory.make(url: storeURL))
        let track = try XCTUnwrap(context.fetch(FetchDescriptor<LibraryTrack>()).first)
        XCTAssertEqual(track.schemaVersion, 6)
        XCTAssertEqual(track.rating, 4)
        XCTAssertEqual(track.ratingSource, .user)
        XCTAssertEqual(track.rekordboxRating, 4)
        XCTAssertEqual(
            [track.beatGrid, track.phrases, track.phrasesStamp, track.rekordboxEntry],
            [Data([1]), Data([2]), Data([3]), Data([4])]
        )
        XCTAssertEqual([track.vocals, track.vocalsStamp, track.sound, track.soundStamp], [nil, nil, nil, nil])
        XCTAssertNil(track.rekordboxGain)
        XCTAssertNil(track.rekordboxPeak)
        // An unchanged export is not read again.
        XCTAssertEqual(try context.fetch(FetchDescriptor<RekordboxSource>()).first?.stampSize, 42)
    }

    // MARK: - Helpers

    private func makeRoot() -> LibraryRoot {
        let root = LibraryRoot(
            id: self.rootID,
            bookmark: Data([1, 2, 3]),
            displayPath: "/Music/DJ",
            addedAt: Date(timeIntervalSince1970: 100)
        )
        root.isAvailable = false
        root.unreadableFolderCount = 2
        root.lastCompletedScanAt = Date(timeIntervalSince1970: 200)
        return root
    }

    private func makeTrack() -> LibraryTrack {
        let track = LibraryTrack(
            id: self.trackID, rootID: self.rootID, relativePath: "Techno/a.mp3", title: "Song", artist: "Artist",
            fileSize: 12345, contentModifiedAt: Date(timeIntervalSince1970: 300), dateAdded: Date(timeIntervalSince1970: 400)
        )
        track.album = "Album"
        track.albumArtist = "Album Artist"
        track.genre = "Techno"
        track.year = 2024
        track.trackNumber = 3
        track.duration = 200.5
        track.contentFingerprint = Data([9, 9])
        track.bitrate = 320_000
        track.bitrateIsDerived = true
        track.sampleRate = 44100
        track.channels = 2
        track.codec = "mp3"
        track.bpm = 130
        track.musicalKey = "Am"
        track.comment = "Comment"
        track.lastPlayedAt = Date(timeIntervalSince1970: 500)
        track.playCount = 7
        track.rating = 4
        track.isMissing = true
        return track
    }

    private func assertTrackFields(
        id: UUID, rootID: UUID, relativePath: String, schemaVersion _: Int, title: String, artist: String,
        album: String, albumArtist: String, genre: String?, year: Int?, trackNumber: Int?, duration: Double,
        fileSize: Int64, contentModifiedAt: Date, contentFingerprint: Data?, bitrate: Int, bitrateIsDerived: Bool,
        sampleRate: Int, channels: Int, codec: String, bpm: Double?, musicalKey: String?, comment: String?,
        dateAdded: Date, lastPlayedAt: Date?, playCount: Int, rating: Int, isMissing: Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(id, self.trackID, file: file, line: line)
        XCTAssertEqual(rootID, self.rootID, file: file, line: line)
        XCTAssertEqual(relativePath, "Techno/a.mp3", file: file, line: line)
        XCTAssertEqual(title, "Song", file: file, line: line)
        XCTAssertEqual(artist, "Artist", file: file, line: line)
        XCTAssertEqual(album, "Album", file: file, line: line)
        XCTAssertEqual(albumArtist, "Album Artist", file: file, line: line)
        XCTAssertEqual(genre, "Techno", file: file, line: line)
        XCTAssertEqual(year, 2024, file: file, line: line)
        XCTAssertEqual(trackNumber, 3, file: file, line: line)
        XCTAssertEqual(duration, 200.5, file: file, line: line)
        XCTAssertEqual(fileSize, 12345, file: file, line: line)
        XCTAssertEqual(contentModifiedAt, Date(timeIntervalSince1970: 300), file: file, line: line)
        XCTAssertEqual(contentFingerprint, Data([9, 9]), file: file, line: line)
        XCTAssertEqual(bitrate, 320_000, file: file, line: line)
        XCTAssertTrue(bitrateIsDerived, file: file, line: line)
        XCTAssertEqual(sampleRate, 44100, file: file, line: line)
        XCTAssertEqual(channels, 2, file: file, line: line)
        XCTAssertEqual(codec, "mp3", file: file, line: line)
        XCTAssertEqual(bpm, 130, file: file, line: line)
        XCTAssertEqual(musicalKey, "Am", file: file, line: line)
        XCTAssertEqual(comment, "Comment", file: file, line: line)
        XCTAssertEqual(dateAdded, Date(timeIntervalSince1970: 400), file: file, line: line)
        XCTAssertEqual(lastPlayedAt, Date(timeIntervalSince1970: 500), file: file, line: line)
        XCTAssertEqual(playCount, 7, file: file, line: line)
        XCTAssertEqual(rating, 4, file: file, line: line)
        XCTAssertTrue(isMissing, file: file, line: line)
    }
}
