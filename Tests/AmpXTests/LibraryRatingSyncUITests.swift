@testable import AmpX
import XCTest

/// The Library window's side of direct ratings (direct ratings spec § What the user sees).
@MainActor
final class LibraryRatingSyncUITests: XCTestCase {
    private final class FakePanels: LibraryPanelPresenting {
        var folder: URL?
        private(set) var errors: [String] = []
        private(set) var directories: [URL?] = []

        func chooseFolder(title _: String) async -> URL? {
            self.folder
        }

        func chooseFolder(title _: String, directory: URL?) async -> URL? {
            self.directories.append(directory)
            return self.folder
        }

        func confirmRemove(message _: String, info _: String) async -> Bool {
            true
        }

        func showError(_ message: String) {
            self.errors.append(message)
        }
    }

    private let panels = FakePanels()

    private func content(access: RekordboxAnalysisAccess? = nil, ratingSync: RekordboxRatingSync? = nil) -> LibraryModuleContent {
        LibraryModuleContent(
            skin: ClassicModernSkin(), controller: nil, playlist: nil, audioPlayer: nil, panels: self.panels,
            defaults: LibraryTestSupport.isolatedDefaults(self), analysisAccess: access, ratingSync: ratingSync
        )
    }

    func testReportListsRatings() {
        let view = LibraryRekordboxReportView(skin: ClassicModernSkin())
        var report = RekordboxSyncReport(fileName: "collection.xml")
        report.matched = 1
        view.show(
            report, toImport: ["/new.mp3"],
            ratings: RekordboxRatingSyncState(isOn: true, waiting: ["/w.mp3"], duplicates: ["/d.mp3"], conflicts: ["/c.mp3"])
        )
        XCTAssertEqual(view.entryLines, [
            "WRITTEN WHEN REKORDBOX QUITS", "/w.mp3", "CHANGED IN BOTH: AMPX'S STARS KEPT", "/c.mp3",
            "TWICE IN REKORDBOX: STARS NOT SYNCED", "/d.mp3", "TO IMPORT IN REKORDBOX", "/new.mp3",
        ])
        XCTAssertTrue(LibraryRekordboxReportView.headings.isSuperset(of: view.entryLines.filter { !$0.hasPrefix("/") }))
        XCTAssertEqual(view.summaryLines.count, 3)
        view.show(report, ratings: RekordboxRatingSyncState(isOn: true, problem: .unknownDatabase))
        XCTAssertEqual(
            view.summaryLines.last, "AmpX doesn't know this version of rekordbox's collection. Export your collection to update AmpX."
        )
        view.show(nil, ratings: RekordboxRatingSyncState(isOn: true, waiting: ["/w.mp3"]))
        XCTAssertEqual(view.summaryLines, ["rekordbox"])
        view.show(nil, ratings: RekordboxRatingSyncState(isOn: true, problem: .noAccess))
        XCTAssertEqual(view.summaryLines, ["rekordbox", "AmpX can't open rekordbox's collection. Export your collection to update AmpX."])
    }

    func testRatingTextsFitTheNarrowestLibrary() {
        let footer = LibraryFooterView(skin: ClassicModernSkin())
        footer.frame = LibraryModuleLayout.frames(size: CGSize(width: 910, height: 470)).footer
        for ratings in [
            RekordboxRatingSyncState(isOn: true, lastRead: Date(), waiting: Array(repeating: "/w.mp3", count: 123)),
            RekordboxRatingSyncState(isOn: true, problem: .undone, lastRead: Date()),
        ] {
            footer.update(
                trackCount: 11204, totalDuration: 3_912_345, progress: nil, missing: 42, showingMissing: false, ratings: ratings,
                toImport: 123
            )
            footer.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(footer.summaryRect.maxX, footer.missingButton.frame.minX, footer.rekordboxButton.label ?? "")
        }
    }

    func testToggleRatingSync() async throws {
        let directory = try LibraryTestSupport.temporaryDirectory(self)
        let wrong = directory.appendingPathComponent("NotRekordbox"), rekordbox = directory.appendingPathComponent("rekordbox")
        for folder in [wrong, RekordboxAnalysisAccess.analysisFolder(in: rekordbox)] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let database = try RekordboxDatabaseTestSupport.make(in: rekordbox)
        let access = RekordboxAnalysisAccess(
            defaults: LibraryTestSupport.isolatedDefaults(self), bookmarks: LibraryTestSupport.plainBookmarks
        )
        let settings = RekordboxRatingSyncSettings(defaults: LibraryTestSupport.isolatedDefaults(self))
        let sync = try RekordboxRatingSync(
            store: LibraryTestSupport.makeStore(self, container: LibraryContainerFactory.make(url: nil)),
            fileSystem: FakeLibraryFileSystem(root: directory),
            configuration: RekordboxRatingSyncConfiguration(
                settings: settings, folder: { access.resolve() }, database: { _ in database }, isRekordboxRunning: { false },
                triggers: { AsyncStream { _ in } }
            )
        )
        await sync.start()
        let content = self.content(access: access, ratingSync: sync)

        await content.toggleRatingSync()
        self.panels.folder = wrong
        await content.toggleRatingSync()
        XCTAssertEqual(self.panels.errors, ["That folder has no rekordbox collection (master.db)."])
        XCTAssertFalse(settings.isOn)
        XCTAssertEqual(self.panels.directories, [RekordboxAnalysisAccess.suggestedFolder, RekordboxAnalysisAccess.suggestedFolder])

        self.panels.folder = rekordbox
        await content.toggleRatingSync()
        XCTAssertTrue(settings.isOn)
        await content.toggleRatingSync()
        XCTAssertFalse(settings.isOn)
        XCTAssertEqual(self.panels.directories.count, 3, "turning it off asks nothing")

        try RekordboxDatabaseTestSupport.open(database).execute("update djmdProperty set DBVersion = '6001'")
        await content.toggleRatingSync()
        XCTAssertFalse(settings.isOn)
        XCTAssertEqual(
            self.panels.errors.last, "AmpX doesn't know this version of rekordbox's collection. Export your collection to update AmpX."
        )
        await sync.stop()
    }

    func testReportPrefersTheDirectImport() async throws {
        let content = self.content(), dj = UUID()
        func report(_ name: String, matched: Int) -> RekordboxSyncReport {
            var report = RekordboxSyncReport(fileName: name)
            report.matched = matched
            return report
        }
        let source = RekordboxSourceSnapshot(
            rootID: dj, fileName: "collection.xml", isPresent: true, stamp: nil, lastImportAt: nil,
            lastReport: report("collection.xml", matched: 1)
        )
        let (states, continuation) = AsyncStream.makeStream(of: RekordboxSyncState.self)
        content.attachRekordbox(states)
        for (direct, expected) in [(nil, "collection.xml"), (report("rekordbox", matched: 2), "rekordbox")] {
            continuation.yield(RekordboxSyncState(status: .idle(lastSync: nil), sources: [source], direct: direct))
            for _ in 0 ..< 200 where content.reportView.summaryLines.first != expected {
                try await Task.sleep(for: .milliseconds(10))
                content.footer.onRekordboxClick?()
            }
            XCTAssertEqual(content.reportView.summaryLines.first, expected)
            content.showRekordboxReport(rootID: dj)
            XCTAssertEqual(content.reportView.summaryLines.first, expected)
        }
        content.windowDidClose()
    }

    func testFooterAndReportFollowTheRatingSync() async throws {
        let content = self.content()
        let (states, continuation) = AsyncStream.makeStream(of: RekordboxRatingSyncState.self)
        content.attachRatingSync(states)
        continuation.yield(RekordboxRatingSyncState(isOn: true, waiting: ["/Music/DJ/a.mp3"]))
        for _ in 0 ..< 200 where content.footer.rekordboxButton.isHidden {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(content.footer.rekordboxButton.label, "REKORDBOX · 1 WAITING")
        content.footer.onRekordboxClick?()
        XCTAssertFalse(content.reportView.isHidden)
        XCTAssertEqual(content.reportView.entryLines, ["WRITTEN WHEN REKORDBOX QUITS", "/Music/DJ/a.mp3"])
        content.windowDidClose()
    }
}
