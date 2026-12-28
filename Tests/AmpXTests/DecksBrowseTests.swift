@testable import AmpX
import XCTest

final class DecksBrowseTests: XCTestCase {
    func testMoveClamps() {
        var browse = DecksBrowse()
        browse.playlistChanged(count: 5)
        browse.move(-1, count: 5)
        XCTAssertEqual(browse.highlighted, 0)
    }

    func testPlaylistChangedClamps() {
        var browse = DecksBrowse()
        browse.playlistChanged(count: 5)
        browse.move(4, count: 5)
        browse.playlistChanged(count: 2)
        XCTAssertEqual(browse.highlighted, 1)
        browse.playlistChanged(count: 0)
        XCTAssertNil(browse.highlighted)
    }
}
