@testable import AmpX
import AppKit
import XCTest

/// Help plan Task 8: answers to common problems, and what is there for DJs.
@MainActor
final class HelpProblemsTests: XCTestCase {
    private var help: HelpWindowController!
    private var hosts: AmpXHostCoordinator!

    override func setUp() async throws {
        let player = AudioPlayer(installRemoteCommands: false, startEngine: false)
        let playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.hosts = AmpXHostCoordinator(
            state: AmpXModuleState(), skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: player, playlistManager: playlist, entheaEnabled: false, terminate: {}
        )
        self.hosts.showAll()
        self.help = HelpWindowController(hosts: self.hosts, audioPlayer: player, playlistManager: playlist)
    }

    override func tearDown() async throws {
        self.help.close()
        self.hosts.hideAllWindowsForTesting()
    }

    private func openProblems() throws -> HelpProblemsView {
        self.help.show(.problems)
        return try XCTUnwrap(self.help.content.chapterView as? HelpProblemsView)
    }

    private func openCards() throws -> HelpDJsView {
        self.help.show(.djs)
        return try XCTUnwrap(self.help.content.chapterView as? HelpDJsView)
    }

    private func press(_ code: UInt16) throws {
        XCTAssertTrue(try self.help.content.performKeyEquivalent(with: XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
        ))))
    }

    // MARK: - Problems

    func testEveryOrangeMessageIsExplained() {
        XCTAssertEqual(HelpAnswer.problems.count, 8)
        XCTAssertEqual(HelpAnswer.automixMessages.count, 8)
        var reasons: [CrossfadeReason] = [.tempoTooFar(percent: 9.1), .tooLate(bars: 16)]
        for side in [CrossfadeReason.Side.playing, .next] {
            reasons += [.notInLibrary(side), .missing(side), .djSet(side), .noGrid(side), .changesTempo(side), .tooShort(side)]
        }
        var explained = Set<String>()
        for reason in reasons {
            var status = AutomixStatus()
            status.phase = .planned
            status.now = HelpSamples.nightDrive
            status.next = HelpSamples.skyline
            status.plan = MixPlan(
                kind: .crossfade, outgoingStart: 300, incomingStart: 0, length: 6, blendBars: 16, switchTime: 303, reason: reason
            )
            let detail = AutomixReadout(clock: MixClock(status: status, fileTime: 200, rate: 1)).detail
            let answers = HelpAnswer.automixMessages.filter { detail.contains($0.question) }
            XCTAssertEqual(answers.count, 1, detail)
            explained.formUnion(answers.map(\.question))
        }
        XCTAssertEqual(explained.count, 8)
    }

    func testEveryReasonForNoRekordboxTrackIsExplained() throws {
        let answer = try XCTUnwrap(HelpAnswer.problems.first { $0.question == "The Rekordbox window finds no track" }).answer
        let reasons = [
            "Follow rekordbox",
            "analyzed",
            "Streamed",
            "30 minutes",
            "Privacy & Security",
            "Allow Access to rekordbox Analysis…",
        ]
        for reason in reasons {
            XCTAssertTrue(answer.contains(reason), reason)
        }
    }

    func testQuestionsOpenAndClose() throws {
        let view = try self.openProblems()
        XCTAssertEqual(view.questions.count, 16)
        XCTAssertFalse(view.questions.contains(where: \.isOpen))
        let first = view.questions[0]
        XCTAssertEqual(first.accessibilityRole(), .disclosureTriangle)
        XCTAssertEqual(first.accessibilityLabel(), "A file doesn’t play")
        XCTAssertEqual(first.accessibilityValue() as? Bool, false)
        XCTAssertTrue(first.text.isHidden)
        let second = view.questions[1].frame.minY

        self.help.window?.makeFirstResponder(first)
        try self.press(36)
        XCTAssertTrue(first.isOpen)
        XCTAssertEqual(first.accessibilityValue() as? Bool, true)
        XCTAssertFalse(first.text.isHidden)
        XCTAssertGreaterThan(view.questions[1].frame.minY, second)
        XCTAssertGreaterThanOrEqual(view.questions[1].frame.minY, first.text.frame.maxY)

        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: first.convert(CGPoint(x: 30, y: 10), to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        first.mouseDown(with: click)
        XCTAssertFalse(first.isOpen)
        XCTAssertEqual(view.questions[1].frame.minY, second)
    }

    func testTheListScrollsToTheEnd() throws {
        let view = try self.openProblems()
        view.questions.forEach { _ = $0.accessibilityPerformPress() }
        let list = try XCTUnwrap(view.scrollView.documentView)
        XCTAssertGreaterThan(list.frame.height, view.scrollView.contentView.bounds.height)
        XCTAssertEqual(view.scrollbar.contentLength, list.frame.height)
        let last = view.questions[14]
        XCTAssertTrue(view.scrollView.documentVisibleRect.contains(last.text.frame), "opening the last answer shows it")

        view.scrollbar.onScroll?(0)
        XCTAssertEqual(view.scrollView.documentVisibleRect.minY, 0)
        self.help.window?.makeFirstResponder(last)
        XCTAssertTrue(view.scrollView.documentVisibleRect.contains(last.frame), "so does the focus")
        XCTAssertEqual(view.scrollbar.offset, view.scrollView.documentVisibleRect.minY)

        try self.press(115)
        XCTAssertEqual(view.scrollView.documentVisibleRect.minY, 0)
        try self.press(125)
        XCTAssertGreaterThan(view.scrollView.documentVisibleRect.minY, 0)
        try self.press(119)
        XCTAssertEqual(view.scrollView.documentVisibleRect.maxY, list.frame.height, accuracy: 0.5)

        view.questions.forEach { _ = $0.accessibilityPerformPress() }
        XCTAssertLessThanOrEqual(view.scrollView.documentVisibleRect.maxY, max(list.frame.height, view.scrollView.bounds.height) + 0.5)
        XCTAssertEqual(view.scrollbar.offset, view.scrollView.documentVisibleRect.minY)
    }

    func testAnswersFitTheirWidth() throws {
        let view = try self.openProblems()
        view.questions.forEach { _ = $0.accessibilityPerformPress() }
        for question in view.questions {
            XCTAssertLessThan(question.text.frame.maxX, view.scrollbar.frame.minX - view.scrollView.frame.minX)
            XCTAssertGreaterThan(question.text.frame.height, 10)
        }
    }

    // MARK: - For DJs

    func testCardKeysLeadToTheRightPlace() throws {
        func outline(_ id: AmpXModuleID) -> HelpOutlineView? {
            self.hosts.moduleView(for: id)?.subviews.lazy.compactMap { $0 as? HelpOutlineView }.first
        }
        func place(_ id: AmpXModuleID, _ name: String) throws -> CGRect {
            let part = try XCTUnwrap(HelpPart.parts(of: id).first { $0.name == name })
            return try XCTUnwrap(part.locate(XCTUnwrap(self.hosts.moduleView(for: id)))).insetBy(dx: -3, dy: -3)
        }
        let view = try self.openCards()
        view.showFoldersKey.action?()
        XCTAssertEqual(outline(.library)?.outline, try place(.library, "Folders"))
        view.showAutomixKey.action?()
        XCTAssertNil(outline(.library))
        XCTAssertEqual(outline(.automix)?.outline, try place(.automix, "On"))

        view.howKey.action?()
        XCTAssertEqual(self.help.content.chapter, .automix)
        self.help.show(.djs)
        view.rehearsalKeysKey.action?()
        XCTAssertEqual(self.help.content.chapter, .keyboard)
        XCTAssertEqual((self.help.content.chapterView as? HelpKeyboardView)?.scope, .rehearsal)
        XCTAssertEqual(view.focusViews.count, 4)
    }

    func testACardExplainsFollowingRekordbox() throws {
        let text = try self.openCards().subviews.compactMap { ($0 as? HelpText)?.stringValue }.joined(separator: "\n")
        for part in ["Playback ▸ Follow rekordbox", "record", "Playback ▸ Lights", "View ▸ Rekordbox", "mix"] {
            XCTAssertTrue(text.contains(part), part)
        }
    }

    func testCardTextsFit() throws {
        let view = try self.openCards()
        let texts = view.subviews.compactMap { $0 as? HelpText }
        let keys = view.focusViews
        XCTAssertGreaterThan(texts.count, 10)
        for text in texts {
            let card = try XCTUnwrap(HelpDJsView.cards.first { $0.contains(text.frame.origin) })
            XCTAssertTrue(card.insetBy(dx: 10, dy: 10).contains(text.frame), text.stringValue)
            XCTAssertFalse(keys.contains { $0.frame.intersects(text.frame) }, text.stringValue)
        }
    }
}
