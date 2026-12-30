@testable import AmpX
import XCTest

/// Toolbar, footer and MIXES WELL sidebar (Library Module spec § Layout, Behaviour).
@MainActor
final class LibraryChromeTests: XCTestCase {
    private let skin = ClassicModernSkin()

    private func type(_ text: String, into input: AmpXTextInput) {
        input.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func testToolbarReportsSearchBpmAndClear() {
        let toolbar = LibraryToolbarView(skin: self.skin)
        var searches: [String] = []
        var bpms: [(Double?, Double?)] = []
        var clears = 0
        toolbar.onSearch = { searches.append($0) }
        toolbar.onBpm = { bpms.append(($0, $1)) }
        toolbar.onClear = { clears += 1 }

        self.type("house", into: toolbar.search)
        self.type("120", into: toolbar.bpmMin)
        toolbar.bpmMin.insertNewline(nil)
        self.type("126", into: toolbar.bpmMax)
        toolbar.bpmMax.insertNewline(nil)
        XCTAssertEqual(searches, ["house"])
        XCTAssertEqual(bpms.map(\.0), [120, 120])
        XCTAssertEqual(bpms.map(\.1), [nil, 126])

        toolbar.clearBpmButton.action?()
        XCTAssertEqual(toolbar.bpmMin.committedText, "")
        XCTAssertEqual(toolbar.bpmMax.committedText, "")
        XCTAssertEqual(bpms.last?.0, nil)
        toolbar.clearButton.action?()
        XCTAssertEqual(clears, 1)
    }

    func testToolbarApplyReflectsState() {
        let toolbar = LibraryToolbarView(skin: self.skin)
        var state = LibraryFilterState()
        state.search = "acid"
        state.bpmMin = 124
        toolbar.apply(state)
        XCTAssertEqual(toolbar.search.committedText, "acid")
        XCTAssertEqual(toolbar.bpmMin.committedText, "124")
        XCTAssertEqual(toolbar.bpmMax.committedText, "")
        toolbar.apply(LibraryFilterState())
        XCTAssertEqual(toolbar.search.committedText, "")
    }

    func testFooterStatusTexts() {
        let footer = LibraryFooterView(skin: self.skin)
        footer.update(trackCount: 360, totalDuration: 41 * 3600 + 12 * 60 + 8, progress: nil, missing: 0, showingMissing: false)
        XCTAssertEqual(footer.summaryText, "360 TRACKS · 41:12:08")
        XCTAssertEqual(footer.statusText, "UP TO DATE")
        let rootID = UUID()
        footer.update(
            trackCount: 1,
            totalDuration: 59,
            progress: ScanProgress(rootID: rootID, phase: .parsing, done: 1204, total: 2232),
            missing: 0,
            showingMissing: false
        )
        XCTAssertEqual(footer.summaryText, "1 TRACK · 0:00:59")
        XCTAssertEqual(footer.statusText, "SCANNING 1,204 / 2,232")
        footer.update(
            trackCount: 0,
            totalDuration: 0,
            progress: ScanProgress(rootID: rootID, phase: .walking, done: 0, total: 0),
            missing: 0,
            showingMissing: false
        )
        XCTAssertEqual(footer.statusText, "SCANNING…")
    }

    func testMissingButtonHiddenAtZero() {
        let footer = LibraryFooterView(skin: self.skin)
        var toggles = 0
        footer.onToggleMissing = { toggles += 1 }
        footer.update(trackCount: 1, totalDuration: 1, progress: nil, missing: 0, showingMissing: false)
        XCTAssertTrue(footer.missingButton.isHidden)
        footer.update(trackCount: 1, totalDuration: 1, progress: nil, missing: 3, showingMissing: true)
        XCTAssertFalse(footer.missingButton.isHidden)
        XCTAssertEqual(footer.missingButton.label, "3 MISSING")
        XCTAssertTrue(footer.missingButton.isActive)
        footer.missingButton.action?()
        XCTAssertEqual(toggles, 1)
    }

    func testFooterShowsTheWholeScanStatusBesideItsKeys() {
        let footer = LibraryFooterView(skin: self.skin)
        footer.frame = LibraryModuleLayout.frames(size: CGSize(width: 1000, height: 470)).footer
        footer.update(
            trackCount: 11204, totalDuration: 3_912_345,
            progress: ScanProgress(rootID: UUID(), phase: .parsing, done: 1204, total: 11204),
            missing: 42, showingMissing: false, rekordbox: .idle(lastSync: Date())
        )
        footer.layoutSubtreeIfNeeded()
        XCTAssertEqual(footer.displayedStatus, "SCANNING 1,204 / 11,204")
    }

    func testEnqueueKeepsClearOfTheResizeGrip() {
        let size = CGSize(width: 1000, height: 470)
        let footer = LibraryFooterView(skin: self.skin)
        footer.frame = LibraryModuleLayout.frames(size: size).footer
        footer.layoutSubtreeIfNeeded()
        let gripX = size.width + AmpXMetrics.playlistResizeGrip.minX
        XCTAssertLessThanOrEqual(footer.frame.minX + footer.enqueueButton.frame.maxX, gripX)
    }

    func testRootsIsANavyMenuKey() {
        let footer = LibraryFooterView(skin: self.skin)
        XCTAssertEqual(footer.rootsButton.style, .bevel)
        XCTAssertEqual(footer.rootsButton.icon, .dropdown)
    }

    func testFooterEnqueue() {
        let footer = LibraryFooterView(skin: self.skin)
        var enqueued = 0
        footer.onEnqueue = { enqueued += 1 }
        footer.enqueueButton.action?()
        XCTAssertEqual(enqueued, 1)
    }

    func testLibraryKeysAreInPlainWords() {
        let footer = LibraryFooterView(skin: self.skin)
        XCTAssertEqual(footer.rootsButton.label, "FOLDERS")
        XCTAssertEqual(footer.enqueueButton.label, "ADD TO PLAYLIST")
        XCTAssertEqual(LibraryMixesSidebarView(skin: self.skin).queueButton.label, "ADD TO PLAYLIST")
    }

    func testFooterKeysFitTheNarrowestLibrary() {
        let footer = LibraryFooterView(skin: self.skin)
        footer.frame = LibraryModuleLayout.frames(size: CGSize(width: 910, height: 470)).footer
        footer.update(
            trackCount: 11204, totalDuration: 3_912_345, progress: nil, missing: 42, showingMissing: false,
            rekordbox: .idle(lastSync: Date()), toImport: 1234
        )
        footer.layoutSubtreeIfNeeded()
        let keys = [footer.missingButton, footer.rekordboxButton, footer.rootsButton, footer.enqueueButton]
        for (left, right) in zip(keys, keys.dropFirst()) {
            XCTAssertGreaterThanOrEqual(right.frame.minX - left.frame.maxX, 6)
        }
        for key in [footer.rootsButton, footer.enqueueButton] {
            XCTAssertTrue(key.bounds.insetBy(dx: 6, dy: 0).contains(key.labelRect), key.label ?? "")
        }
        XCTAssertGreaterThanOrEqual(footer.rootsButton.resolvedIconRect.minX - footer.rootsButton.labelRect.maxX, 4)
        XCTAssertLessThanOrEqual(footer.summaryRect.maxX, footer.missingButton.frame.minX)
    }

    private func mixRow(_ title: String, bpm: Double? = 128, camelot: String? = "8A") -> LibraryRow {
        LibraryRow(
            id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/\(title).mp3"), title: title, artist: "Artist",
            album: "", albumArtist: "", genre: "Techno", trackNumber: nil, duration: 300, fileSize: 1, bpm: bpm,
            musicalKey: "Am", camelotKey: camelot, bitrate: 0, bitrateIsDerived: false, codec: "mp3", isAvailable: true,
            searchKey: "", tempoSpread: 0
        )
    }

    func testSidebarPlaceholdersAndDisabledQueue() {
        let sidebar = LibraryMixesSidebarView(skin: self.skin)
        XCTAssertEqual(sidebar.placeholderText, "Matches appear here")
        XCTAssertFalse(sidebar.queueButton.isEnabled)
        XCTAssertEqual(sidebar.referenceLines, ["Nothing playing"])
        sidebar.followsSelection = true
        XCTAssertEqual(sidebar.referenceLines, ["Nothing selected"])
        let row = LibraryRow(
            id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/a.mp3"), title: "The Finishing", artist: "Stavroz",
            album: "", albumArtist: "", genre: nil, trackNumber: nil, duration: 1, fileSize: 1, bpm: 124, musicalKey: "8A",
            bitrate: 0, bitrateIsDerived: false, codec: "mp3", isAvailable: true, searchKey: ""
        )
        sidebar.updateReference(row)
        XCTAssertEqual(sidebar.referenceLines, ["Stavroz – The Finishing", "124 BPM · 8A"])
        XCTAssertEqual(sidebar.placeholderText, "This track has no BPM or key.", "no Camelot key")
        sidebar.updateReference(self.mixRow("ref"))
        sidebar.updateMatches(MixesWellResult(matches: [], chapter: []))
        XCTAssertEqual(sidebar.placeholderText, "No matches.")
    }

    func testSidebarListsMatchesThenChapterHeader() {
        let sidebar = LibraryMixesSidebarView(skin: self.skin)
        sidebar.frame = CGRect(x: 0, y: 0, width: LibraryMixesSidebarView.width, height: 400)
        let reference = self.mixRow("ref")
        sidebar.updateReference(reference)
        let rows = [self.mixRow("same", bpm: 129), self.mixRow("plus", camelot: "9A"), self.mixRow("half", bpm: 64)]
        sidebar.updateMatches(MixesWell.matches(reference: reference, tempo: 128, rows: rows))
        XCTAssertNil(sidebar.placeholderText)
        XCTAssertEqual(sidebar.lines, [
            "Artist – same", "SAME KEY  +1%",
            "Artist – plus", "+1  ±0%",
            "CHANGE CHAPTER",
            "Artist – half", "SAME KEY  ±0%  ½×",
        ])
    }

    /// Better mixes spec § Clashes in the list.
    func testVocalsTagIsOrange() throws {
        func sidebar(clashing: Bool) -> LibraryMixesSidebarView {
            let sidebar = LibraryMixesSidebarView(skin: self.skin)
            sidebar.frame = CGRect(x: 0, y: 0, width: LibraryMixesSidebarView.width, height: 400)
            sidebar.updateReference(self.mixRow("ref"))
            let match = MixesWellMatch(row: self.mixRow("a"), key: .same, octave: .normal, bpmDeltaPercent: 0, vocalsClash: clashing)
            sidebar.updateMatches(MixesWellResult(matches: [match], chapter: []))
            return sidebar
        }
        func orangePixels(_ view: NSView) throws -> Int {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: AmpXCompactCaptureSupport.capture(view, scale: 2)))
            return (0 ..< bitmap.pixelsHigh).reduce(0) { count, y in
                count + (0 ..< bitmap.pixelsWide).count { x in
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return color.redComponent > 0.6 && color.blueComponent < 0.35 && color.redComponent > color.greenComponent + 0.2
                }
            }
        }
        XCTAssertEqual(try orangePixels(sidebar(clashing: false)), 0)
        XCTAssertGreaterThan(try orangePixels(sidebar(clashing: true)), 20)
        XCTAssertEqual(sidebar(clashing: true).lines, ["Artist – a", "SAME KEY  ±0%  VOCALS"])
        let texts = sidebar(clashing: true).accessibilityChildren()?
            .compactMap { ($0 as? NSAccessibilityElement)?.accessibilityValue() as? String }
        XCTAssertEqual(texts, ["Artist – a, SAME KEY, ±0%, VOCALS"])
    }

    func testSidebarQueueNeedsSelection() {
        let sidebar = LibraryMixesSidebarView(skin: self.skin)
        sidebar.frame = CGRect(x: 0, y: 0, width: LibraryMixesSidebarView.width, height: 400)
        let reference = self.mixRow("ref")
        let match = self.mixRow("same")
        sidebar.updateReference(reference)
        sidebar.updateMatches(MixesWell.matches(reference: reference, tempo: 128, rows: [match]))
        var queued: [String] = []
        sidebar.onQueue = { queued.append($0.title) }
        XCTAssertFalse(sidebar.queueButton.isEnabled)
        sidebar.selectedMatchID = match.id
        XCTAssertTrue(sidebar.queueButton.isEnabled)
        sidebar.queueButton.action?()
        XCTAssertEqual(queued, ["same"])
        sidebar.updateMatches(MixesWellResult(matches: [], chapter: []))
        XCTAssertNil(sidebar.selectedMatchID, "a selection that left the list is dropped")
        XCTAssertFalse(sidebar.queueButton.isEnabled)
    }

    /// A sidebar with one match and one chapter match, and the middle of the entry whose text starts with `text`.
    private func dragSidebar() -> LibraryMixesSidebarView {
        let sidebar = LibraryMixesSidebarView(skin: self.skin)
        sidebar.frame = CGRect(x: 0, y: 0, width: LibraryMixesSidebarView.width, height: 400)
        let reference = self.mixRow("ref")
        sidebar.updateReference(reference)
        let rows = [self.mixRow("same"), self.mixRow("half", bpm: 64)]
        sidebar.updateMatches(MixesWell.matches(reference: reference, tempo: 128, rows: rows))
        return sidebar
    }

    private func point(on text: String, in sidebar: LibraryMixesSidebarView) throws -> CGPoint {
        let element = try XCTUnwrap(sidebar.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first {
            ($0.accessibilityValue() as? String)?.hasPrefix(text) == true
        })
        let frame = element.accessibilityFrameInParentSpace()
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1, in view: NSView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
        ))
    }

    /// Between the Playlist and the Library spec § Drag from MIXES WELL.
    func testDraggingAMatchCarriesItsFile() throws {
        let sidebar = self.dragSidebar()
        var began: [String] = [], dragged: [String] = []
        sidebar.onDragBegan = { began.append($0.title) }
        sidebar.startDrag = { row, _, _ in dragged.append(row.title) }
        let match = try self.point(on: "Artist – same", in: sidebar)
        func move(from start: CGPoint, by distances: CGFloat...) throws {
            try sidebar.mouseDown(with: self.mouse(.leftMouseDown, start, in: sidebar))
            for distance in distances {
                let point = CGPoint(x: start.x + distance, y: start.y)
                try sidebar.mouseDragged(with: self.mouse(.leftMouseDragged, point, in: sidebar))
            }
            try sidebar.mouseUp(with: self.mouse(.leftMouseUp, start, in: sidebar))
        }

        try move(from: match, by: 2)
        try move(from: self.point(on: "CHANGE CHAPTER", in: sidebar), by: 10)
        XCTAssertEqual(dragged, [])
        try sidebar.mouseDragged(with: self.mouse(.leftMouseDragged, match, in: sidebar))
        XCTAssertEqual(dragged, [], "no press before it")

        try move(from: match, by: 10, 20)
        XCTAssertEqual(dragged, ["same"])
        XCTAssertEqual(began, ["same"])
        try move(from: self.point(on: "Artist – half", in: sidebar), by: 10)
        XCTAssertEqual(dragged, ["same", "half"])
    }

    func testADoubleClickThatMovesAddsOnce() throws {
        let sidebar = self.dragSidebar()
        var queued: [String] = [], drags = 0
        sidebar.onQueue = { queued.append($0.title) }
        sidebar.startDrag = { _, _, _ in drags += 1 }
        let match = try self.point(on: "Artist – same", in: sidebar)
        for clicks in [1, 2] {
            try sidebar.mouseDown(with: self.mouse(.leftMouseDown, match, clicks: clicks, in: sidebar))
            if clicks == 1 {
                try sidebar.mouseUp(with: self.mouse(.leftMouseUp, match, clicks: clicks, in: sidebar))
            }
        }
        let away = CGPoint(x: match.x + 10, y: match.y)
        try sidebar.mouseDragged(with: self.mouse(.leftMouseDragged, away, clicks: 2, in: sidebar))
        XCTAssertEqual(queued, ["same"])
        XCTAssertEqual(drags, 0)
    }

    func testSidebarModeToggleReports() {
        let sidebar = LibraryMixesSidebarView(skin: self.skin)
        var modes: [Bool] = []
        sidebar.onModeChange = { modes.append($0) }
        XCTAssertTrue(sidebar.playingButton.isActive)
        for button in [sidebar.playingButton, sidebar.selectedButton] {
            XCTAssertTrue(button.showsActiveIndicator && button.isToggle, "a lamp shows which one is on")
        }
        sidebar.selectedButton.action?()
        XCTAssertTrue(sidebar.followsSelection)
        XCTAssertTrue(sidebar.selectedButton.isActive)
        XCTAssertFalse(sidebar.playingButton.isActive)
        sidebar.selectedButton.action?()
        sidebar.playingButton.action?()
        XCTAssertEqual(modes, [true, false], "re-selecting the active mode reports nothing")
    }

    // MARK: - rekordbox

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private var report: RekordboxSyncReport {
        var report = RekordboxSyncReport(fileName: "collection.xml")
        report.matched = 2232
        report.updated = 12
        report.unmatched = ["/Music/MUSICA/a.mp3", "/Music/MUSICA/b.mp3"]
        report.ambiguous = [.init(path: "/Music/x.mp3", candidates: ["/Music/DJ/x.mp3", "/Music/DJ/y.mp3"])]
        report.noLongerInRekordbox = ["/Music/DJ/gone.mp3"]
        return report
    }

    func testRekordboxIndicatorText() {
        let now = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09-21 14:13 UTC
        let today = now.addingTimeInterval(-3600)
        let earlier = Date(timeIntervalSince1970: 1_788_400_000) // 2026-09-03
        XCTAssertNil(LibraryFooterView.rekordboxText(.hidden, now: now, calendar: self.utc))
        XCTAssertEqual(LibraryFooterView.rekordboxText(.idle(lastSync: today), now: now, calendar: self.utc), "REKORDBOX 13:13")
        XCTAssertEqual(LibraryFooterView.rekordboxText(.idle(lastSync: earlier), now: now, calendar: self.utc), "REKORDBOX 3 SEP")
        XCTAssertEqual(LibraryFooterView.rekordboxText(.idle(lastSync: nil), now: now, calendar: self.utc), "REKORDBOX")
        XCTAssertEqual(LibraryFooterView.rekordboxText(.syncing, now: now, calendar: self.utc), "REKORDBOX SYNCING")
    }

    /// Direct ratings spec § What the user sees.
    func testRekordboxIndicatorWithRatingSync() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let imported = RekordboxSyncStatus.idle(lastSync: now.addingTimeInterval(-3600))
        func text(_ status: RekordboxSyncStatus, _ ratings: RekordboxRatingSyncState, toImport: Int = 0) -> String? {
            LibraryFooterView.rekordboxText(status, ratings: ratings, toImport: toImport, now: now, calendar: self.utc)
        }
        let read = now.addingTimeInterval(-60)
        XCTAssertEqual(text(imported, .init(isOn: true, lastRead: read)), "REKORDBOX 14:12", "the later of the two")
        XCTAssertEqual(text(imported, .init(lastRead: read)), "REKORDBOX 13:13", "off")
        let waiting = RekordboxRatingSyncState(isOn: true, lastRead: read, waiting: ["/a", "/b", "/c"])
        XCTAssertEqual(text(imported, waiting), "REKORDBOX 14:12 · 3 WAITING")
        XCTAssertEqual(text(imported, waiting, toImport: 7), "REKORDBOX 14:12 · 3 WAITING · 7 TO IMPORT")
        XCTAssertEqual(text(.hidden, waiting), "REKORDBOX 14:12 · 3 WAITING", "with no export")
        XCTAssertEqual(text(.hidden, .init(isOn: true)), "REKORDBOX")
        let stopped = RekordboxRatingSyncState(isOn: true, problem: .noAccess, lastRead: read)
        XCTAssertEqual(text(imported, stopped), "REKORDBOX 14:12 · NOT SYNCED")
        XCTAssertEqual(text(imported, stopped, toImport: 7), "REKORDBOX 14:12 · NOT SYNCED · 7 TO IMPORT")
        XCTAssertNil(text(.hidden, .init(lastRead: read)))
    }

    func testIndicatorHiddenWithoutSources() {
        let footer = LibraryFooterView(skin: self.skin)
        footer.update(trackCount: 1, totalDuration: 60, progress: nil, missing: 0, showingMissing: false)
        XCTAssertTrue(footer.rekordboxButton.isHidden)
        footer.update(trackCount: 1, totalDuration: 60, progress: nil, missing: 0, showingMissing: false, rekordbox: .syncing)
        XCTAssertFalse(footer.rekordboxButton.isHidden)
        XCTAssertEqual(footer.rekordboxButton.label, "REKORDBOX SYNCING")
        var clicks = 0
        footer.onRekordboxClick = { clicks += 1 }
        footer.rekordboxButton.action?()
        XCTAssertEqual(clicks, 1)
    }

    func testReportSummaryLines() {
        XCTAssertEqual(LibraryRekordboxReportView.summary(self.report), [
            "collection.xml",
            "2,232 of 2,235 tracks matched",
            "12 updated",
            "2 not in any library folder",
            "1 ambiguous",
            "1 no longer in rekordbox",
        ])
        var quiet = RekordboxSyncReport(fileName: "x.xml")
        quiet.matched = 1
        XCTAssertEqual(LibraryRekordboxReportView.summary(quiet), ["x.xml", "1 of 1 tracks matched", "0 updated"])
    }

    func testReportListsEntriesUnderHeadings() {
        let view = LibraryRekordboxReportView(skin: self.skin)
        view.show(self.report)
        XCTAssertEqual(view.entryLines, [
            "NOT IN ANY LIBRARY FOLDER", "/Music/MUSICA/a.mp3", "/Music/MUSICA/b.mp3",
            "AMBIGUOUS", "/Music/x.mp3",
            "NO LONGER IN REKORDBOX", "/Music/DJ/gone.mp3",
        ])
    }

    func testReportCloseOnEscape() throws {
        let view = LibraryRekordboxReportView(skin: self.skin)
        var closes = 0
        view.onClose = { closes += 1 }
        view.show(self.report)
        view.closeButton.action?()
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        XCTAssertTrue(view.handleKey(escape))
        XCTAssertEqual(closes, 2)
    }
}
