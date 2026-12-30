@testable import AmpX
import AppKit
import XCTest

@MainActor
final class AmpXStarsTests: XCTestCase {
    func testEachStarOwnsItsWidth() {
        let rect = CGRect(x: 100, y: 0, width: AmpXStars.width, height: 22)
        for star in 1 ... 5 {
            let center = 100 + CGFloat(star - 1) * AmpXStars.pitch + AmpXStars.size / 2
            XCTAssertEqual(AmpXStars.star(at: center, in: rect), star)
            XCTAssertEqual(AmpXStars.star(at: center + 6, in: rect), star)
            XCTAssertEqual(AmpXStars.star(at: center - 6, in: rect), star)
        }
        XCTAssertNil(AmpXStars.star(at: 98, in: rect))
        XCTAssertNil(AmpXStars.star(at: 100 + AmpXStars.width + 2, in: rect))
    }

    func testClickingCurrentRatingClears() {
        XCTAssertEqual(AmpXStars.result(clicking: 4, current: 4), 0)
        XCTAssertEqual(AmpXStars.result(clicking: 2, current: 4), 2)
        XCTAssertEqual(AmpXStars.result(clicking: 3, current: 0), 3)
    }

    func testMenuMarksTheCurrentRatingAndRates() throws {
        var rated: [Int] = []
        let item = AmpXStars.menuItem(current: 2) { rated.append($0) }
        let items = try XCTUnwrap(item.submenu?.items.filter { !$0.isSeparatorItem })
        XCTAssertEqual(item.title, "Rating")
        XCTAssertEqual(items.map(\.title), ["★", "★★", "★★★", "★★★★", "★★★★★", "None"])
        XCTAssertEqual(items.map { $0.state == .on }, [false, true, false, false, false, false])
        for index in [3, 5] {
            let menuItem = items[index]
            _ = try (menuItem.target as? NSObject)?.perform(XCTUnwrap(menuItem.action))
        }
        XCTAssertEqual(rated, [4, 0])
        let mixed = AmpXStars.menuItem(current: nil) { _ in }
        XCTAssertFalse(try XCTUnwrap(mixed.submenu).items.contains { $0.state == .on })
    }

    func testAccessibilityText() {
        XCTAssertEqual(AmpXStars.spoken(4), "rated 4 of 5")
        XCTAssertEqual(AmpXStars.spoken(0), "not rated")
    }
}
