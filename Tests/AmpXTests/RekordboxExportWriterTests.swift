@testable import AmpX
import XCTest

/// The From AmpX playlist's XML (track ratings spec § The XML).
final class RekordboxExportWriterTests: XCTestCase {
    private func newTrack(_ path: String = "/Music/a.mp3", title: String = "Title", rating: Int = 4) -> RekordboxExportTrack {
        RekordboxExportTrack(
            path: path, title: title, artist: "Artist", album: "Album", genre: "House", trackNumber: 9,
            duration: 186.4, size: 1234, rating: rating, entry: nil
        )
    }

    private func attributes(_ tracks: [RekordboxExportTrack]) throws -> [[String: String]] {
        let document = try XMLDocument(data: RekordboxExportWriter.xml(tracks))
        return try document.nodes(forXPath: "/DJ_PLAYLISTS/COLLECTION/TRACK").map { node in
            let attributes = (node as? XMLElement)?.attributes ?? []
            return Dictionary(uniqueKeysWithValues: attributes.map { ($0.name ?? "", $0.stringValue ?? "") })
        }
    }

    func testParsesBackWithTheSameRatings() throws {
        let tracks = (0 ... 5).map { self.newTrack("/Music/\($0).mp3", rating: $0) }
        let parsed = try RekordboxCollectionParser.parse(RekordboxExportWriter.xml(tracks)).tracks
        XCTAssertEqual(parsed.map(\.rating), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(parsed.map(\.path), tracks.map(\.path))
    }

    func testAccentsHashAndAmpersandSurvive() throws {
        let path = "/Music/Ñandú #1 & más 100%.mp3"
        let data = RekordboxExportWriter.xml([self.newTrack(path.decomposedStringWithCanonicalMapping, title: "A & B <\"C\">")])
        XCTAssertEqual(try RekordboxCollectionParser.parse(data).tracks.first?.path, path)
        XCTAssertEqual(
            RekordboxExportWriter.location(path), "file://localhost/Music/%C3%91and%C3%BA%20%231%20%26%20m%C3%A1s%20100%25.mp3"
        )
        XCTAssertEqual(try self.attributes([self.newTrack(title: "A & B <\"C\">")]).first?["Name"], "A & B <\"C\">")
    }

    func testNewTrackCarriesItsTags() throws {
        XCTAssertEqual(try self.attributes([self.newTrack()]), [[
            "TrackID": "1", "Name": "Title", "Artist": "Artist", "Album": "Album", "Genre": "House", "TrackNumber": "9",
            "TotalTime": "186", "Size": "1234", "Rating": "204", "Location": "file://localhost/Music/a.mp3",
        ]])
    }

    /// rekordbox takes the title from the XML and resets the three numbers when they are missing.
    func testChangedTrackRepeatsWhatRekordboxHasAndChangesOnlyTheRating() throws {
        var track = self.newTrack(rating: 0)
        track.entry = RekordboxEntry(
            location: "file://localhost/Old/b.mp3", title: "Its title", artist: "Its artist", trackNumber: 7, discNumber: 2, playCount: 3
        )
        XCTAssertEqual(try self.attributes([track]), [[
            "TrackID": "1", "Name": "Its title", "Artist": "Its artist", "TrackNumber": "7", "DiscNumber": "2", "PlayCount": "3",
            "Rating": "0", "Location": "file://localhost/Old/b.mp3",
        ]])
    }

    func testPlaylistListsEveryTrack() throws {
        let document = try XMLDocument(data: RekordboxExportWriter.xml([self.newTrack("/a.mp3"), self.newTrack("/b.mp3")]))
        XCTAssertEqual(try document.nodes(forXPath: "/DJ_PLAYLISTS/COLLECTION/@Entries").first?.stringValue, "2")
        let playlist = "/DJ_PLAYLISTS/PLAYLISTS/NODE[@Name='ROOT'][@Type='0'][@Count='1']/NODE[@Name='From AmpX'][@Type='1'][@KeyType='0']"
        XCTAssertEqual(try document.nodes(forXPath: playlist + "/@Entries").first?.stringValue, "2")
        XCTAssertEqual(try document.nodes(forXPath: playlist + "/TRACK/@Key").map(\.stringValue), ["1", "2"])
    }

    func testEmptyPlaylistIsValid() throws {
        let data = RekordboxExportWriter.xml([])
        XCTAssertTrue(try RekordboxCollectionParser.parse(data).tracks.isEmpty)
        let entries = try XMLDocument(data: data).nodes(forXPath: "//NODE[@Name='From AmpX']/@Entries")
        XCTAssertEqual(entries.first?.stringValue, "0")
    }

    func testControlCharactersInATagNeverBreakTheFile() throws {
        XCTAssertEqual(try self.attributes([self.newTrack(title: "Ti\u{0}t\u{1}le")]).first?["Name"], "Title")
    }

    func testIsNotTakenForARekordboxExport() {
        XCTAssertFalse(RekordboxCollectionParser.isCollectionExport(prefix: RekordboxExportWriter.xml([self.newTrack()])))
    }
}
