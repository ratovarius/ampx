@testable import AmpX
import XCTest

final class DecksBrowseTests: XCTestCase {
    func testTakeForLoadAdvancesAndStaysOnLast() {
        var browse = DecksBrowse()
        browse.playlistChanged(count: 5)
        XCTAssertEqual(browse.takeForLoad(count: 5), 0)
        XCTAssertEqual(browse.takeForLoad(count: 5), 1)
        browse.move(10, count: 5)
        XCTAssertEqual(browse.takeForLoad(count: 5), 4)
        XCTAssertEqual(browse.takeForLoad(count: 5), 4)
    }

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
        XCTAssertNil(browse.takeForLoad(count: 0))
    }
}
