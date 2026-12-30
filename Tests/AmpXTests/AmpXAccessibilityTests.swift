@testable import AmpX
import XCTest

@MainActor
final class AmpXAccessibilityTests: XCTestCase {
    func testButtonExposesPressAction() {
        let skin = ClassicModernSkin()
        let button = AmpXButton(skin: skin)
        button.label = "Play"
        XCTAssertEqual(button.accessibilityRole(), .button)
        XCTAssertEqual(button.accessibilityLabel(), "Play")

        var fired = false
        button.action = { fired = true }
        XCTAssertTrue(button.accessibilityPerformPress())
        XCTAssertTrue(fired)
    }

    func testSliderExposesValueRangeAndStepActions() {
        let skin = ClassicModernSkin()
        let slider = AmpXSlider(skin: skin)
        slider.range = -12 ... 12
        slider.step = 1
        slider.setValue(0, sendChange: false)
        slider.accessibilityTitle = "Bass"

        XCTAssertEqual(slider.accessibilityRole(), .slider)
        XCTAssertEqual(slider.accessibilityLabel(), "Bass")
        XCTAssertEqual(slider.accessibilityValue() as? Double, 0)
        XCTAssertEqual(slider.accessibilityMinValue() as? Double, -12)
        XCTAssertEqual(slider.accessibilityMaxValue() as? Double, 12)

        XCTAssertTrue(slider.accessibilityPerformIncrement())
        XCTAssertEqual(slider.value, 1, accuracy: 0.0001)
        XCTAssertTrue(slider.accessibilityPerformDecrement())
        XCTAssertEqual(slider.value, 0, accuracy: 0.0001)
    }

    func testModuleHeaderIsFocusableAndExposesActions() {
        let skin = ClassicModernSkin()
        let header = AmpXModuleHeaderView(moduleID: .playlist, skin: skin)
        XCTAssertTrue(header.acceptsFirstResponder)

        var collapsed = false
        var closed = false
        header.onCollapse = { collapsed = true }
        header.onClose = { closed = true }

        let actions = header.accessibilityCustomActions() ?? []
        let titles = actions.map(\.name)
        XCTAssertTrue(titles.contains("Collapse"))
        XCTAssertTrue(titles.contains("Close"))
        XCTAssertFalse(titles.contains("Detach"))

        XCTAssertTrue(header.accessibilityCollapse())
        XCTAssertTrue(header.accessibilityClose())
        XCTAssertTrue(collapsed)
        XCTAssertTrue(closed)
    }

    func testModuleViewWiresTabTraversalAcrossControls() {
        let skin = ClassicModernSkin()
        let module = AmpXModuleView(
            moduleID: .player,
            content: PlayerModuleContent(
                skin: skin,
                audioPlayer: AudioPlayer(installRemoteCommands: false, startEngine: false),
                playlistManager: PlaylistManager(
                    audioPlayer: MockAudioPlayer(),
                    restoreBookmarks: false,
                    restorePlaylist: false,
                    alertPresenter: SilentPlaylistAlertPresenter()
                ),
                onToggleModule: { _ in }
            ),
            skin: skin
        )
        module.frame = CGRect(x: 0, y: 0, width: 490, height: 400)
        module.wireFocusTraversal()

        let controls = module.focusableViews()
        XCTAssertGreaterThan(controls.count, 2)
        XCTAssertEqual(controls.first?.nextKeyView, controls[1])
        XCTAssertEqual(controls.last?.nextKeyView, controls.first)
    }

    func testCollapseFocusesCompactExpandAndExpansionRestoresContentFocus() throws {
        let coordinator = AmpXHostCoordinator(
            state: AmpXModuleState(),
            skin: ClassicModernSkin(),
            layoutStore: makeIsolatedLayoutStore()
        )
        coordinator.showAll()

        let module = try XCTUnwrap(coordinator.moduleView(for: .equalizer))
        let slider = try XCTUnwrap(module.content.subviews.compactMap { $0 as? AmpXSlider }.first)
        coordinator.window(for: .equalizer)?.makeFirstResponder(slider)

        coordinator.setCollapsed(.equalizer, true)
        XCTAssertTrue(module.content.isHidden)
        XCTAssertEqual(coordinator.window(for: .equalizer)?.firstResponder, module.compactContent?.expandButton)

        coordinator.setCollapsed(.equalizer, false)
        XCTAssertFalse(module.content.isHidden)
        XCTAssertEqual(coordinator.window(for: .equalizer)?.firstResponder, slider)
    }

    func testCloseModuleTransfersFocusToNextModuleWrappingToPlayer() throws {
        let state = AmpXModuleState()
        let coordinator = AmpXHostCoordinator(state: state, skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore())
        coordinator.showAll()

        let equalizer = try XCTUnwrap(coordinator.moduleView(for: .equalizer))
        let playlist = try XCTUnwrap(coordinator.moduleView(for: .playlist))
        coordinator.window(for: .equalizer)?.makeKeyAndOrderFront(nil)
        coordinator.window(for: .equalizer)?.makeFirstResponder(equalizer.header)

        coordinator.closeModule(.equalizer)
        XCTAssertEqual(coordinator.focusedModuleID, .playlist)

        coordinator.closeModule(.playlist)
        XCTAssertEqual(coordinator.focusedModuleID, .player)
    }

    func testExpandedControlsAreReachableByAssistiveTools() throws {
        let coordinator = self.makeCoordinator()
        for id in [AmpXModuleID.player, .equalizer, .playlist] {
            let content = try XCTUnwrap(coordinator.moduleView(for: id)?.content)
            for control in Self.descendants(of: content) where control is AmpXButton || control is AmpXSlider {
                XCTAssertTrue(control.isAccessibilityElement(), "\(id) \(control.accessibilityLabel() ?? "unnamed")")
                XCTAssertFalse(control.accessibilityLabel()?.isEmpty ?? true, "\(id) \(type(of: control)) needs a label")
            }
        }
        let playlist = try XCTUnwrap(coordinator.moduleView(for: .playlist)?.content)
        let scrollbar = try XCTUnwrap(Self.descendants(of: playlist).first { $0 is AmpXScrollbar })
        XCTAssertTrue(scrollbar.isAccessibilityElement())
    }

    func testContinuousSliderStepsByFivePercent() {
        let slider = AmpXSlider(skin: ClassicModernSkin())
        slider.setValue(0.5, sendChange: false)

        XCTAssertTrue(slider.accessibilityPerformIncrement())
        XCTAssertEqual(slider.value, 0.55, accuracy: 0.0001)
        XCTAssertTrue(slider.accessibilityPerformDecrement())
        XCTAssertEqual(slider.value, 0.5, accuracy: 0.0001)
    }

    func testSeekBarReadsPlaybackTimeAndSeeks() throws {
        let bar = PositionBarView(skin: ClassicModernSkin())
        bar.updatePlayback(current: 60, duration: 200)
        let slider = try XCTUnwrap(bar.subviews.compactMap { $0 as? AmpXSlider }.first)
        var sought: TimeInterval?
        bar.onChange = { sought = $0 }

        XCTAssertEqual(slider.accessibilityLabel(), "Position")
        XCTAssertEqual(slider.accessibilityValue() as? String, "1:00")
        XCTAssertTrue(slider.accessibilityPerformIncrement())
        XCTAssertEqual(try XCTUnwrap(sought), 70, accuracy: 0.001)
    }

    func testHeaderKeysAreAccessibilityButtons() throws {
        let header = AmpXModuleHeaderView(moduleID: .player, skin: ClassicModernSkin())
        header.frame = CGRect(x: 0, y: 0, width: AmpXMetrics.compositionWidth, height: AmpXMetrics.headerHeight)
        var pressed: [String] = []
        header.onMinimize = { pressed.append("Minimize") }
        header.onCollapse = { pressed.append("Collapse") }
        header.onClose = { pressed.append("Close") }

        let keys = try XCTUnwrap(header.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(keys.map { $0.accessibilityLabel() }, ["Minimize", "Collapse", "Close"])
        for key in keys {
            XCTAssertEqual(key.accessibilityRole(), .button)
            XCTAssertTrue(key.accessibilityPerformPress())
        }
        XCTAssertEqual(pressed, ["Minimize", "Collapse", "Close"])
    }

    private func makeCoordinator() -> AmpXHostCoordinator {
        let coordinator = AmpXHostCoordinator(
            state: AmpXModuleState(),
            skin: ClassicModernSkin(),
            layoutStore: makeIsolatedLayoutStore()
        )
        coordinator.showAll()
        self.addTeardownBlock { @MainActor in coordinator.hideAllWindowsForTesting() }
        return coordinator
    }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + self.descendants(of: $0) }
    }
}
