@testable import AmpX
import AppKit
import XCTest

/// The Rekordbox window (follow rekordbox spec): its keys, what its views say, and when they draw.
@MainActor
final class RekordboxModuleContentTests: XCTestCase {
    private var follower: RekordboxFollower!
    private var lights: LightsController!
    private var content: RekordboxModuleContent!
    private var compact: RekordboxCompactContent!
    private var module: AmpXModuleView!
    private var window: NSWindow!
    private var running: Set<ObjectIdentifier> = []

    private let a = URL(fileURLWithPath: "/Music/A.mp3")
    private let b = URL(fileURLWithPath: "/Music/B.mp3")

    override func setUp() async throws {
        try await super.setUp()
        let skin = ClassicModernSkin()
        self.content = RekordboxModuleContent(skin: skin, waveforms: WaveformStore { _ in Self.peaks() })
        self.compact = RekordboxCompactContent(skin: skin)
        self.module = AmpXModuleView(moduleID: .rekordbox, content: self.content, skin: skin, compactContent: self.compact)
        self.window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        self.window.contentView?.addSubview(self.module)
        self.module.applyLayout(frame: CGRect(x: 0, y: 0, width: 490, height: AmpXMetrics.automixHeight))
        for view in self.views {
            let id = ObjectIdentifier(view)
            view.displayLinkFactory = { view, target, selector in view.displayLink(target: target, selector: selector) }
            view.displayLinkStarter = { [weak self] _ in self?.running.insert(id) }
            view.displayLinkStopper = { [weak self] _ in self?.running.remove(id) }
        }
    }

    override func tearDown() async throws {
        await self.follower?.shutDown()
        await self.lights?.shutDown()
        self.window = nil
        self.module = nil
        self.compact = nil
        self.content = nil
        self.lights = nil
        self.follower = nil
    }

    private var views: [RekordboxDisplayView] {
        [self.content.trackView, self.content.statusView, self.compact.statusView]
    }

    private func connect() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)), player = AudioPlayer(installRemoteCommands: false)
        let playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false, alertPresenter: SilentPlaylistAlertPresenter()
        )
        let automix = AutomixCoordinator(
            settings: AutomixSettingsStore(defaults: defaults), playlist: playlist, deck: MockAutomixDeck(), library: { nil },
            clock: .manual
        )
        let follower = RekordboxFollower(
            defaults: defaults, input: FakeRekordboxInput(time: { 0 }),
            lookup: RekordboxTrackLookup(folder: { nil }, database: { _ in nil })
        )
        let lights = LightsController(
            defaults: defaults, player: player, automix: automix, rekordbox: follower, settling: 0, makeOutput: { FakeLightsOutput() }
        )
        (self.follower, self.lights) = (follower, lights)
        self.content.source = (follower, lights)
        self.compact.source = (follower, lights)
    }

    private func wait(_ message: String, until isDone: () -> Bool) async throws {
        for _ in 0 ..< 400 where !isDone() {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(isDone(), message)
    }

    // MARK: - A track

    private static let bpm = 142.9

    /// Kicks, with a quiet intro and break.
    private nonisolated static func peaks() -> WaveformPeaks {
        let perSecond = Double(WaveformPeaks.perSecond), beat = 60 / 142.9
        var (whole, bass, highs): ([Float], [Float], [Float]) = ([], [], [])
        for index in 0 ..< Int(430 * perSecond) {
            let time = Double(index) / perSecond, phase = (time / beat).truncatingRemainder(dividingBy: 1)
            let isQuiet = time < 60 || (210 ..< 270).contains(time)
            let kick = Float(isQuiet ? 0.15 + time.truncatingRemainder(dividingBy: 60) / 200 : 0.55 + 0.45 * exp(-phase * 5))
            bass.append(kick * (isQuiet ? 0.3 : 0.9))
            highs.append(kick * 0.4)
            whole.append(kick)
        }
        return WaveformPeaks(values: whole, bass: bass, mids: highs, highs: highs, duration: 430, level: 1)
    }

    private func deck(_ title: String, url: URL, bpm: Double = bpm, camelot: String = "10A") -> AutomixStatus.Deck {
        let phrases: [(Int, RekordboxPhraseKind)] = [
            (1, .intro), (65, .down), (129, .up), (161, .chorus), (289, .chorus), (481, .down), (641, .up), (673, .chorus), (929, .outro),
        ]
        return AutomixStatus.Deck(
            trackID: UUID(), url: url, title: title, bpm: bpm, camelot: camelot,
            grid: MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: 430), duration: 430,
            phrases: RekordboxPhraseAnalysis(mood: 1, endBeat: 1025, phrases: phrases.map { RekordboxPhrase(beat: $0.0, kind: $0.1) })
        )
    }

    private func status(_ phase: RekordboxFollowStatus.Phase, bars: Double = 36.5, rate: Double = 1.02) -> RekordboxFollowStatus {
        RekordboxFollowStatus(
            phase: phase, version: "6.8.8", now: self.deck("Astrix, Rising Dust - Universo", url: self.a),
            also: self.deck("Astrix, Upgrade - Artcore (Upgrade Remix) With A Long Name", url: self.b, bpm: 141.8, camelot: "9A"),
            loaded: 2, frozenLook: phase == .following ? nil : .drop, fileTime: bars * 240 / Self.bpm, rate: rate, host: 100
        )
    }

    private func show(_ status: RekordboxFollowStatus, lightsOn: Bool = true, at host: Double = 100) {
        for view in self.views {
            view.show(status, lightsOn: lightsOn, at: host)
        }
    }

    // MARK: - Keys

    func testKeysAndMenuChangeTheSameSettings() async throws {
        try self.connect()
        let (follow, lights) = (self.content.followKey, self.content.lightsKey)
        XCTAssertFalse(follow.isActive || lights.isActive || self.compact.followKey.isActive)
        follow.performKeyboardPress()
        XCTAssertTrue(self.follower.isOn)
        lights.performKeyboardPress()
        XCTAssertTrue(self.lights.isOn)
        try await self.wait("lit") { follow.isActive && lights.isActive && self.compact.followKey.isActive }

        // As the menu does.
        self.follower.toggle()
        self.lights.toggle()
        try await self.wait("dark") { !follow.isActive && !lights.isActive && !self.compact.followKey.isActive }
        self.compact.followKey.performKeyboardPress()
        XCTAssertTrue(self.follower.isOn)
    }

    func testEveryKeyIsNamedAndFitsTheWindow() {
        self.compact.frame = CGRect(x: 0, y: 0, width: 490, height: AmpXCompactMetrics.equalizerHeight)
        self.compact.layoutSubtreeIfNeeded()
        for key in [self.content.followKey, self.content.lightsKey, self.compact.followKey] {
            XCTAssertFalse(key.accessibilityTitle?.isEmpty ?? true)
            XCTAssertFalse(key.toolTip?.isEmpty ?? true)
            XCTAssertTrue(key.superview?.bounds.contains(key.frame) == true)
            XCTAssertTrue(key.bounds.insetBy(dx: 3, dy: 0).contains(key.labelRect), "\(key.labelRect) in \(key.bounds)")
        }
    }

    func testTheViewsFollowTheFollower() async throws {
        try self.connect()
        XCTAssertEqual(self.content.statusView.readout?.line, "NOT FOLLOWING")
        self.follower.toggle()
        try await self.wait("hears silence") { self.content.statusView.readout?.input == "INPUT  REKORDBOX 6.8.8" }
        XCTAssertEqual(self.compact.statusView.readout, self.content.statusView.readout)
    }

    // MARK: - What they say

    func testTheViewsSpeakTheReadout() {
        self.show(self.status(.following))
        XCTAssertEqual(
            self.content.trackView.accessibilityValue() as? String,
            "Now Astrix, Rising Dust - Universo, 145.8, 10A, Also Astrix, Upgrade - Artcore (Upgrade Remix) With A Long Name, 141.8, 9A"
        )
        let status = "DROP IN, 0:06, BUILD · BAR 5 OF 8, PITCH +2.0% · 142.9 → 145.8 BPM, ON THE BEAT, LOOK: BUILD"
        XCTAssertEqual(self.content.statusView.accessibilityValue() as? String, status)
        XCTAssertEqual(self.compact.statusView.accessibilityValue() as? String, status)

        self.show(RekordboxFollowStatus())
        XCTAssertEqual(
            self.content.trackView.accessibilityValue() as? String, "Now —, Also —, FOLLOW IS OFF, TURN IT ON TO LISTEN TO REKORDBOX"
        )
    }

    func testALongTitleEndsBeforeTheBPM() throws {
        self.show(self.status(.following))
        let titles = try XCTUnwrap(self.content.trackView.titles)
        XCTAssertEqual(titles.now, "Astrix, Rising Dust - Universo")
        XCTAssertTrue(titles.also.hasPrefix("Astrix, Upgrade - Artcore") && titles.also.hasSuffix("…"), titles.also)
        let width = AmpXLabel(text: titles.also, color: .white, fontSize: 11.5).measuredSize(skin: ClassicModernSkin()).width
        XCTAssertLessThanOrEqual(width, RekordboxTrackView.titleWidth)
    }

    func testANewTrackGetsItsWaveform() async throws {
        let view = self.content.trackView
        self.show(self.status(.following))
        XCTAssertNil(view.waveforms.peaks(for: self.a))
        view.setEffectivelyVisible(true)
        try await self.wait("both tracks") { view.waveforms.peaks(for: self.a) != nil && view.waveforms.peaks(for: self.b) != nil }

        var next = self.status(.following)
        next.now = self.deck("C", url: URL(fileURLWithPath: "/Music/C.mp3"))
        self.show(next)
        try await self.wait("the new one") { view.waveforms.peaks(for: URL(fileURLWithPath: "/Music/C.mp3")) != nil }
        XCTAssertNil(view.waveforms.peaks(for: self.a))
    }

    // MARK: - When they draw

    func testTicksOnlyWhileSomethingMoves() {
        self.module.applyPresentationVisibility(.init(expanded: true, compact: false))
        XCTAssertTrue(self.running.isEmpty)
        for phase in [RekordboxFollowStatus.Phase.following, .holding] {
            self.show(self.status(phase))
            XCTAssertEqual(self.running, [ObjectIdentifier(self.content.trackView), ObjectIdentifier(self.content.statusView)], "\(phase)")
            self.show(self.status(.paused))
            XCTAssertTrue(self.running.isEmpty, "paused after \(phase)")
        }
        for status in [RekordboxFollowStatus(), RekordboxFollowStatus(phase: .closed)] {
            self.show(self.status(.following))
            self.show(status)
            XCTAssertTrue(self.running.isEmpty)
        }

        self.show(self.status(.following))
        self.module.applyPresentationVisibility(.init(expanded: false, compact: true))
        XCTAssertEqual(self.running, [ObjectIdentifier(self.compact.statusView)])
        self.module.applyPresentationVisibility(.init(expanded: false, compact: false))
        XCTAssertTrue(self.running.isEmpty)
    }

    func testATickMovesThePlace() {
        self.show(self.status(.following))
        let view = self.content.statusView
        XCTAssertEqual(view.readout?.seconds, 6)
        view.tick(at: 102)
        XCTAssertEqual(view.readout?.seconds, 4)
    }

    /// Writes each state to `$TMPDIR/rekordbox-render/`, to compare with the approved mockup.
    func testRendersEveryState() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rekordbox-render")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var noData = RekordboxFollowStatus(phase: .searching, problem: .noData, version: "6.8.8", loaded: 2)
        noData.host = 100
        let states: [(name: String, status: RekordboxFollowStatus)] = [
            ("1-following", self.status(.following)),
            ("2-searching", RekordboxFollowStatus(phase: .searching, version: "6.8.8", loaded: 2)),
            ("3-holding", self.status(.holding, bars: 200)), ("4-paused", self.status(.paused, bars: 40.5)),
            ("5-no-data", noData), ("6-closed", RekordboxFollowStatus(phase: .closed)),
            ("7-no-folder", RekordboxFollowStatus(phase: .searching, problem: .noFolder, version: "6.8.8")),
            ("8-ending", self.status(.following, bars: 240)),
        ]
        self.content.followKey.isActive = true
        self.content.lightsKey.isActive = true
        self.compact.followKey.isActive = true
        self.content.trackView.setEffectivelyVisible(true)
        var images: [Data] = []
        for collapsed in [false, true] {
            self.module.setContentCollapsed(collapsed)
            let height = collapsed ? AmpXCompactMetrics.equalizerHeight.rounded() : AmpXMetrics.automixHeight
            self.module.applyLayout(frame: CGRect(x: 0, y: 0, width: 490, height: height))
            for state in states where !collapsed || ["1-following", "4-paused", "8-ending"].contains(state.name) {
                self.show(state.status)
                try await self.wait("a waveform") {
                    state.status.now == nil || self.content.trackView.waveforms.peaks(for: self.a) != nil
                }
                let png = try AmpXCompactCaptureSupport.capture(self.module, scale: 2)
                try png.write(to: folder.appendingPathComponent("\(collapsed ? "collapsed-" : "")\(state.name).png"))
                images.append(png)
            }
        }
        XCTAssertEqual(Set(images).count, 11, "every state looks different")
    }
}
