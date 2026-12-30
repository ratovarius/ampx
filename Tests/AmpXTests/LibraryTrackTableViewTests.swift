@testable import AmpX
import XCTest

/// Library track table (Library Module spec § Layout, Behaviour).
@MainActor
final class LibraryTrackTableViewTests: XCTestCase {
    private let skin = ClassicModernSkin()
    private let rootID = UUID()

    private func row(
        _ id: Int,
        title: String = "Song",
        bpm: Double? = 128,
        key: String? = "Am",
        bitrate: Int = 320_000,
        derived: Bool = false,
        available: Bool = true,
        camelot: String? = nil,
        label: String? = nil
    ) -> LibraryRow {
        LibraryRow(
            id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", id))!,
            rootID: self.rootID, url: URL(fileURLWithPath: "/Music/DJ/\(id).mp3"),
            title: title, artist: "Artist \(id)", album: "", albumArtist: "",
            genre: "Techno", trackNumber: nil, duration: 402, fileSize: 1000,
            bpm: bpm, musicalKey: key, camelotKey: camelot, label: label,
            bitrate: bitrate, bitrateIsDerived: derived, codec: "mp3",
            isAvailable: available, searchKey: ""
        )
    }

    private func makeTable(rows count: Int = 100) -> LibraryTrackTableView {
        let table = LibraryTrackTableView(skin: self.skin)
        table.frame = CGRect(x: 0, y: 0, width: 800, height: LibraryTrackTableView.headerHeight + 22 * 10)
        table.rows = (1 ... max(1, count)).prefix(count).map { self.row($0) }
        return table
    }

    func testVisibleRowRangeOnly() {
        let table = self.makeTable(rows: 11000)
        XCTAssertEqual(table.visibleRowRange, 0 ..< 10)
        table.scroll(to: 22 * 500)
        XCTAssertEqual(table.visibleRowRange, 500 ..< 510)
        table.scroll(to: .greatestFiniteMagnitude)
        XCTAssertEqual(table.visibleRowRange.upperBound, 11000, "scrolling clamps to the last row")
    }

    func testHeaderSortsOnReleaseNotOnPress() throws {
        let table = self.makeTable()
        var sorted: [LibrarySortColumn] = []
        table.onSortClick = { sorted.append($0) }
        let bpm = try self.headerClick(.bpm, in: table)
        table.mouseDown(with: bpm)
        XCTAssertEqual(sorted, [])
        XCTAssertEqual(table.pressedColumn, .bpm)
        table.mouseUp(with: bpm)
        XCTAssertEqual(sorted, [.bpm])
        XCTAssertNil(table.pressedColumn)

        let format = try self.headerClick(.format, in: table)
        table.mouseDown(with: format)
        table.mouseUp(with: format)
        XCTAssertEqual(sorted, [.bpm], "FORMAT is not sortable")
    }

    func testDraggingOffAHeaderKeyCancelsTheSort() throws {
        let table = self.makeTable()
        var sorted: [LibrarySortColumn] = []
        table.onSortClick = { sorted.append($0) }
        let bpm = try self.headerClick(.bpm, in: table)
        let title = try self.headerClick(.title, in: table)
        table.mouseDown(with: bpm)
        table.mouseDragged(with: title)
        XCTAssertNil(table.pressedColumn, "the key lifts while the pointer is off it")
        table.mouseDragged(with: bpm)
        XCTAssertEqual(table.pressedColumn, .bpm)
        table.mouseDragged(with: title)
        table.mouseUp(with: title)
        XCTAssertEqual(sorted, [])

        table.mouseDown(with: bpm)
        table.cancelInteraction()
        table.mouseUp(with: bpm)
        XCTAssertEqual(sorted, [], "a cancelled press does not sort")
    }

    private func headerClick(_ column: LibraryColumn, in table: LibraryTrackTableView) throws -> NSEvent {
        let frame = try XCTUnwrap(table.columnFrames().first { $0.0 == column }?.1)
        return try self.click(CGPoint(x: frame.midX, y: 8), in: table)
    }

    // MARK: - Stars (track ratings spec)

    private func ratedTable(available: Bool = true) -> (LibraryTrackTableView, TrackRatings) {
        let table = self.makeTable(rows: 20)
        table.rows = table.rows.enumerated().map { self.row($0.offset + 1, available: available) }
        let ratings = TrackRatings(
            controller: nil, outside: OutsideRatingStore(fileURL: nil, writer: TagFileWriter(files: .live), ratingDelay: .seconds(60))
        )
        table.ratings = ratings
        return (table, ratings)
    }

    private func starPoint(_ star: Int, row: Int, in table: LibraryTrackTableView) throws -> CGPoint {
        let frame = try XCTUnwrap(table.columnFrames().first { $0.0 == .rating }?.1)
        return CGPoint(
            x: frame.minX + LibraryTrackTableView.cellInset + CGFloat(star - 1) * AmpXStars.pitch + AmpXStars.size / 2,
            y: table.rowsViewport.minY + (CGFloat(row) + 0.5) * LibraryTrackTableView.rowHeight
        )
    }

    private func event(
        _ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = [], in table: LibraryTrackTableView
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: table.convert(point, to: nil), modifierFlags: flags, timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
        ))
    }

    private func clickStar(_ star: Int, row: Int, clicks: Int = 1, in table: LibraryTrackTableView) throws {
        let point = try self.starPoint(star, row: row, in: table)
        try table.mouseDown(with: self.event(.leftMouseDown, point, clicks: clicks, in: table))
        try table.mouseUp(with: self.event(.leftMouseUp, point, clicks: clicks, in: table))
    }

    func testStarClickRatesOnlyThatRow() throws {
        let (table, ratings) = self.ratedTable()
        table.selection.selectAll(order: table.rows.map(\.id))
        let selection = table.selection
        try self.clickStar(4, row: 2, in: table)
        XCTAssertEqual(table.rows.map { ratings.stars(for: $0.url) }.filter { $0 > 0 }, [4])
        XCTAssertEqual(ratings.stars(for: table.rows[2].url), 4)
        XCTAssertEqual(table.selection, selection)
    }

    func testStarClickFollowsTheScrollPosition() throws {
        let (table, ratings) = self.ratedTable()
        table.scroll(to: LibraryTrackTableView.rowHeight * 3)
        try self.clickStar(2, row: 1, in: table)
        XCTAssertEqual(ratings.stars(for: table.rows[4].url), 2)
    }

    func testDoubleClickOnStarNeverEnqueues() throws {
        let (table, ratings) = self.ratedTable()
        var activated = 0
        table.onActivate = { _ in activated += 1 }
        try self.clickStar(4, row: 2, in: table)
        try self.clickStar(4, row: 2, clicks: 2, in: table)
        XCTAssertEqual(activated, 0)
        XCTAssertEqual(ratings.stars(for: table.rows[2].url), 0)
    }

    func testSecondClickNeverRatesARowThatMovedUnderThePointer() throws {
        let (table, ratings) = self.ratedTable()
        let clicked = table.rows[2].url
        try self.clickStar(4, row: 2, in: table)
        table.rows.reverse()
        try self.clickStar(4, row: 2, clicks: 2, in: table)
        XCTAssertEqual(table.rows.filter { ratings.stars(for: $0.url) > 0 }.map(\.url), [clicked])
        XCTAssertEqual(ratings.stars(for: clicked), 4)
    }

    func testRowsMovingDuringAClickRateNothing() throws {
        let (table, ratings) = self.ratedTable()
        let point = try self.starPoint(4, row: 2, in: table)
        try table.mouseDown(with: self.event(.leftMouseDown, point, in: table))
        table.rows.reverse()
        try table.mouseUp(with: self.event(.leftMouseUp, point, in: table))
        XCTAssertTrue(table.rows.allSatisfy { ratings.stars(for: $0.url) == 0 })
    }

    func testDoubleClickThatSlipsOffTheStarsNeverActivates() throws {
        let (table, ratings) = self.ratedTable()
        var activated = 0
        table.onActivate = { _ in activated += 1 }
        try self.clickStar(5, row: 2, in: table)
        var beside = try self.starPoint(5, row: 2, in: table)
        beside.x += AmpXStars.pitch
        try table.mouseDown(with: self.event(.leftMouseDown, beside, clicks: 2, in: table))
        try table.mouseUp(with: self.event(.leftMouseUp, beside, clicks: 2, in: table))
        XCTAssertEqual(activated, 0)
        XCTAssertTrue(table.selection.ids.isEmpty)
        XCTAssertEqual(ratings.stars(for: table.rows[2].url), 5)
        try table.mouseDown(with: self.event(.leftMouseDown, beside, clicks: 1, in: table))
        try table.mouseDown(with: self.event(.leftMouseDown, beside, clicks: 2, in: table))
        XCTAssertEqual(activated, 1, "a later double-click beside the stars still plays")
    }

    func testAClickShowsItsResultUntilThePointerLeavesTheStar() throws {
        let (table, _) = self.ratedTable()
        let move = try self.event(.mouseMoved, self.starPoint(3, row: 1, in: table), in: table)
        table.mouseMoved(with: move)
        try self.clickStar(3, row: 1, in: table)
        table.mouseMoved(with: move)
        XCTAssertNil(table.hoveredStar)
        try table.mouseMoved(with: self.event(.mouseMoved, self.starPoint(4, row: 1, in: table), in: table))
        XCTAssertEqual(table.hoveredStar?.star, 4)
        table.mouseMoved(with: move)
        XCTAssertEqual(table.hoveredStar?.star, 3)
    }

    func testStarPressNeverStartsAFileDrag() throws {
        let (table, ratings) = self.ratedTable()
        var drags = 0
        table.onDragBegan = { _ in drags += 1 }
        try table.mouseDown(with: self.event(.leftMouseDown, self.starPoint(4, row: 2, in: table), in: table))
        try table.mouseDragged(with: self.event(.leftMouseDragged, self.starPoint(1, row: 6, in: table), in: table))
        try table.mouseUp(with: self.event(.leftMouseUp, self.starPoint(1, row: 6, in: table), in: table))
        XCTAssertEqual(drags, 0)
        XCTAssertEqual(table.rows.filter { ratings.stars(for: $0.url) > 0 }.count, 0)
    }

    func testMissingFileCanStillBeRated() throws {
        let (table, ratings) = self.ratedTable(available: false)
        try self.clickStar(3, row: 0, in: table)
        XCTAssertEqual(ratings.stars(for: table.rows[0].url), 3)
    }

    func testStarHoverFollowsThePointer() throws {
        let (table, _) = self.ratedTable()
        try table.mouseMoved(with: self.event(.mouseMoved, self.starPoint(3, row: 1, in: table), in: table))
        XCTAssertEqual(table.hoveredStar?.star, 3)
        table.scroll(to: 30)
        XCTAssertNil(table.hoveredStar)
        try table.mouseMoved(with: self.event(.mouseMoved, self.starPoint(3, row: 1, in: table), in: table))
        try table.mouseMoved(with: self.event(.mouseMoved, CGPoint(x: 20, y: 60), in: table))
        XCTAssertNil(table.hoveredStar)
    }

    func testRatingHeaderSorts() throws {
        let (table, _) = self.ratedTable()
        var sorted: [LibrarySortColumn] = []
        table.onSortClick = { sorted.append($0) }
        let header = try self.headerClick(.rating, in: table)
        table.mouseDown(with: header)
        table.mouseUp(with: header)
        XCTAssertEqual(sorted, [.rating])
    }

    func testAccessibilityReadsTheRating() throws {
        let (table, _) = self.ratedTable()
        try self.clickStar(4, row: 0, in: table)
        let labels = (table.accessibilityChildren() as? [NSAccessibilityElement])?.compactMap { $0.accessibilityLabel() } ?? []
        XCTAssertTrue(labels[0].hasSuffix(", rated 4 of 5"), labels[0])
        XCTAssertTrue(labels[1].hasSuffix(", not rated"), labels[1])
    }

    func testHeaderMenuListsHideableColumnsWithState() {
        let table = self.makeTable()
        var changed: LibraryColumnSet?
        table.onColumnsChange = { changed = $0 }
        let menu = table.headerMenu()
        XCTAssertEqual(
            menu.items.map(\.title),
            [
                "#", "ARTIST", "RATING", "GENRE", "TIME", "BPM", "KEY", "CAMELOT", "KBPS", "FORMAT", "LABEL", "REMIXER", "COMPOSER",
                "GROUPING", "MIX",
            ]
        )
        XCTAssertEqual(menu.items.first?.state, .off)
        XCTAssertEqual(menu.items[1].state, .on)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(changed?.visible.first, .number)
    }

    func testHeaderMenuMarksColumnsWithoutRoom() throws {
        let table = self.makeTable()
        table.frame.size.width = 520
        let format = try XCTUnwrap(table.headerMenu().items.first { $0.title == "FORMAT" })
        XCTAssertEqual(format.state, .mixed)
        XCTAssertEqual(format.toolTip, "Shown when the window is wider")
    }

    func testRowsStartInsideTheWell() throws {
        let table = self.makeTable()
        let rows = table.rowsViewport
        XCTAssertGreaterThan(rows.minY, LibraryTrackTableView.headerHeight)
        XCTAssertGreaterThan(rows.minX, 0)
        XCTAssertEqual(table.columnFrames().first?.1.minX, rows.minX)
        let first = try XCTUnwrap(table.accessibilityChildren()?.first as? NSAccessibilityElement)
        XCTAssertEqual(first.accessibilityFrameInParentSpace(), CGRect(x: rows.minX, y: rows.minY, width: rows.width, height: 22))

        // The last point of row 1, which would be row 2 without the lip.
        try table.mouseDown(with: self.click(CGPoint(x: 40, y: rows.minY + 21.5), in: table))
        XCTAssertEqual(table.selection.ids, [table.rows[0].id])
    }

    private func click(_ point: CGPoint, in view: NSView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    func testCellTextTruncatesWithinColumn() {
        let long = "Sébastien Léger – Mirage (Extended Mix) [Remastered 2024 Edition]"
        let fitted = LibraryTrackTableView.fittedText(long, width: 120, skin: self.skin)
        XCTAssertTrue(fitted.hasSuffix("…"))
        XCTAssertTrue(long.hasPrefix(String(fitted.dropLast())))
        XCTAssertLessThanOrEqual(LibraryTrackTableView.textWidth(fitted, skin: self.skin), 120)
        XCTAssertEqual(LibraryTrackTableView.fittedText("Short", width: 120, skin: self.skin), "Short")
        XCTAssertEqual(LibraryTrackTableView.fittedText(long, width: 4, skin: self.skin), "")
    }

    func testCellFormatting() {
        let table = self.makeTable(rows: 0)
        XCTAssertEqual(table.cellText(.bpm, row: self.row(1, bpm: nil), index: 0), "—")
        XCTAssertEqual(table.cellText(.key, row: self.row(1, key: nil), index: 0), "—")
        XCTAssertEqual(table.cellText(.bpm, row: self.row(1, bpm: 127.5), index: 0), "127.5")
        XCTAssertEqual(table.cellText(.bpm, row: self.row(1, bpm: 128), index: 0), "128")
        XCTAssertEqual(table.cellText(.kbps, row: self.row(1, bitrate: 243_400, derived: true), index: 0), "~243")
        XCTAssertEqual(table.cellText(.kbps, row: self.row(1, bitrate: 0), index: 0), "—")
        XCTAssertEqual(table.cellText(.time, row: self.row(1), index: 0), "6:42")
        XCTAssertEqual(table.cellText(.format, row: self.row(1), index: 0), "MP3")
        XCTAssertEqual(table.cellText(.number, row: self.row(1), index: 41), "42")
    }

    func testClickShiftCommandSelection() {
        let table = self.makeTable()
        var reported: LibrarySelection?
        table.onSelectionChange = { reported = $0 }
        table.handleRowClick(atY: 22 * 2 + 5, modifiers: [], clickCount: 1)
        table.handleRowClick(atY: 22 * 4 + 5, modifiers: .shift, clickCount: 1)
        XCTAssertEqual(reported?.ids.count, 3)
        table.handleRowClick(atY: 22 * 3 + 5, modifiers: .command, clickCount: 1)
        XCTAssertEqual(reported?.ids.count, 2)
        XCTAssertEqual(table.selection, reported ?? LibrarySelection())
    }

    func testDoubleClickActivates() {
        let table = self.makeTable(rows: 3)
        var activated: UUID?
        table.onActivate = { activated = $0 }
        table.handleRowClick(atY: 22 * 1 + 5, modifiers: [], clickCount: 2)
        XCTAssertEqual(activated, table.rows[1].id)
        table.handleRowClick(atY: 22 * 50, modifiers: [], clickCount: 2)
        XCTAssertEqual(activated, table.rows[1].id, "a click below the last row does nothing")
    }

    func testDraggingASelectedRowCarriesTheWholeSelection() throws {
        let table = self.makeTable(rows: 5)
        var dragged: [[LibraryRow]] = []
        table.startDrag = { rows, _, _ in dragged.append(rows) }
        func mouse(_ type: NSEvent.EventType, row: Int, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            let y = LibraryTrackTableView.headerHeight + 22 * (CGFloat(row) + 0.5)
            return try self.event(type, CGPoint(x: 20, y: y), flags: flags, in: table)
        }
        func click(row: Int, _ flags: NSEvent.ModifierFlags = []) throws {
            try table.mouseDown(with: mouse(.leftMouseDown, row: row, flags))
            try table.mouseUp(with: mouse(.leftMouseUp, row: row, flags))
        }
        let ids = table.rows.map(\.id)
        try click(row: 0)
        try click(row: 1, .command)
        try click(row: 3, .command)
        let selected: Set = [ids[0], ids[1], ids[3]]

        for flags in [NSEvent.ModifierFlags(), .command] {
            try table.mouseDown(with: mouse(.leftMouseDown, row: 1, flags))
            try table.mouseDragged(with: mouse(.leftMouseDragged, row: 2, flags))
            XCTAssertEqual(dragged.popLast()?.map(\.id), [ids[0], ids[1], ids[3]])
            try table.mouseUp(with: mouse(.leftMouseUp, row: 2, flags))
            XCTAssertEqual(table.selection.ids, selected, "a drag keeps the selection")
        }

        try click(row: 1, .command)
        XCTAssertEqual(table.selection.ids, [ids[0], ids[3]])
        try click(row: 3)
        XCTAssertEqual(table.selection.ids, [ids[3]], "a click without a drag selects one row")

        try table.mouseDown(with: mouse(.leftMouseDown, row: 4))
        try table.mouseDragged(with: mouse(.leftMouseDragged, row: 2))
        XCTAssertEqual(dragged.popLast()?.map(\.id), [ids[4]])
    }

    func testDragPasteboardHasAvailableURLsOnly() {
        let table = LibraryTrackTableView(skin: self.skin)
        table.rows = [self.row(1), self.row(2, available: false), self.row(3)]
        var selection = LibrarySelection()
        selection.selectAll(order: table.rows.map(\.id))
        table.selection = selection
        XCTAssertEqual(table.draggedRows(fromRowAt: 0).map(\.url.lastPathComponent), ["1.mp3", "3.mp3"])
        var single = LibrarySelection()
        single.click(table.rows[0].id, order: table.rows.map(\.id))
        table.selection = single
        XCTAssertEqual(table.draggedRows(fromRowAt: 2).map(\.url.lastPathComponent), ["3.mp3"], "a row outside the selection drags alone")
        XCTAssertTrue(table.draggedRows(fromRowAt: 1).isEmpty, "an unavailable row does not drag")
    }

    func testAccessibilityRowsAndSelection() throws {
        let table = self.makeTable(rows: 30)
        var reported: LibrarySelection?
        table.onSelectionChange = { reported = $0 }
        XCTAssertEqual(table.accessibilityRole(), .table)
        let children = try XCTUnwrap(table.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.count, 10, "visible rows only")
        XCTAssertEqual(children[0].accessibilityLabel(), "Artist 1, Song, 6:42, 128 BPM, not rated")
        children[2].setAccessibilitySelected(true)
        XCTAssertEqual(reported?.ids, [table.rows[2].id])
        XCTAssertEqual(children[2].isAccessibilitySelected(), true)
    }

    func testCamelotAndLabelCellsDrawValues() {
        let table = self.makeTable(rows: 0)
        let row = self.row(1, camelot: "8A", label: "Denature Records")
        XCTAssertEqual(table.cellText(.camelot, row: row, index: 0), "8A")
        XCTAssertEqual(table.cellText(.label, row: row, index: 0), "Denature Records")
    }

    func testEmptyCamelotDrawsBlank() {
        let table = self.makeTable(rows: 0)
        XCTAssertEqual(table.cellText(.camelot, row: self.row(1), index: 0), "—")
        XCTAssertEqual(table.cellText(.remixer, row: self.row(1), index: 0), "")
    }
}
