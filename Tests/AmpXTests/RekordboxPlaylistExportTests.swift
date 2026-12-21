@testable import AmpX
import XCTest

final class RekordboxPlaylistExportTests: XCTestCase {
    func testContentHasHeaderExtinfAndAbsoluteNFCPaths() {
        let nfd = "/Users/x/Music/DJ/Cafe\u{301}.mp3"
        let tracks = [
            Track(title: "Khazna", artist: "Bedouin", duration: 412.6, url: URL(fileURLWithPath: nfd)),
            Track(title: "No URL", artist: "Nobody", duration: 10),
        ]
        XCTAssertEqual(
            RekordboxPlaylistExport.content(for: tracks),
            "#EXTM3U\n#EXTINF:413,Bedouin - Khazna\n/Users/x/Music/DJ/Caf\u{E9}.mp3\n"
        )
    }

    func testDefaultFileName() {
        let date = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 21, hour: 12).date ?? Date()
        XCTAssertEqual(RekordboxPlaylistExport.defaultFileName(playlistName: nil, date: date), "AmpX set 2026-12-21.m3u8")
        XCTAssertEqual(RekordboxPlaylistExport.defaultFileName(playlistName: "Sunset", date: date), "Sunset.m3u8")
    }
}
