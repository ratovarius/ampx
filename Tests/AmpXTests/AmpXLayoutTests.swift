@testable import AmpX
import XCTest

final class AmpXLayoutTests: XCTestCase {
    private let viewport: CGFloat = 180

    private func size(_ id: AmpXModuleID, state: AmpXModuleState = AmpXModuleState(), playlistWidth: CGFloat = 490) -> CGSize {
        AmpXLayout.moduleSize(id, state: state, playlistViewportHeight: self.viewport, playlistWidth: playlistWidth)
    }

    func testModuleSizeUsesFullHeights() {
        XCTAssertEqual(self.size(.player), CGSize(width: AmpXMetrics.compositionWidth, height: AmpXMetrics.playerHeight.rounded()))
        XCTAssertEqual(self.size(.equalizer).height, AmpXMetrics.equalizerHeight.rounded())
        XCTAssertEqual(
            self.size(.playlist).height,
            (AmpXMetrics.headerHeight + AmpXMetrics.playlistNonRowChrome + self.viewport).rounded()
        )
        XCTAssertEqual(self.size(.enthea).height, AmpXMetrics.entheaHeight.rounded())
    }

    func testAutomixSize() {
        var state = AmpXModuleState()
        XCTAssertEqual(self.size(.automix), CGSize(width: 490, height: 255))
        state.setCollapsed(.automix, true)
        state.setCollapsed(.equalizer, true)
        XCTAssertEqual(self.size(.automix, state: state), self.size(.equalizer, state: state))
    }

    func testRekordboxSize() {
        var state = AmpXModuleState()
        XCTAssertEqual(self.size(.rekordbox), CGSize(width: 490, height: 255))
        state.setCollapsed(.rekordbox, true)
        state.setCollapsed(.automix, true)
        XCTAssertEqual(self.size(.rekordbox, state: state), self.size(.automix, state: state))
    }

    private func defaultFrames(visibleFrame: CGRect, state: AmpXModuleState = AmpXModuleState()) -> [AmpXModuleID: CGRect] {
        AmpXLayout.defaultFrames(
            state: state,
            playlistViewportHeight: self.viewport,
            playlistWidth: AmpXMetrics.defaultPlaylistWidth,
            anchorTopLeft: AmpXLayout.defaultAnchor(visibleFrame: visibleFrame),
            visibleFrame: visibleFrame
        )
    }

    func testAutomixDefaultsLeftOfPlayer() throws {
        let frames = self.defaultFrames(visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 1200))
        let (automix, player) = try (XCTUnwrap(frames[.automix]), XCTUnwrap(frames[.player]))
        XCTAssertEqual(automix.maxX, player.minX)
        XCTAssertEqual(automix.maxY, player.maxY)
    }

    func testAutomixDefaultsBelowStackWithoutRoom() throws {
        let frames = self.defaultFrames(visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 1200))
        let (automix, playlist) = try (XCTUnwrap(frames[.automix]), XCTUnwrap(frames[.playlist]))
        XCTAssertEqual(automix.maxY, playlist.minY)
        XCTAssertEqual(automix.minX, playlist.minX)
    }

    /// Clusters move onto the screen as one, so an off-screen default would drag the user's windows along.
    func testAutomixDefaultStaysOnASmallScreen() throws {
        let visible = CGRect(x: 0, y: 0, width: 1200, height: 750)
        let automix = try XCTUnwrap(self.defaultFrames(visibleFrame: visible)[.automix])
        XCTAssertTrue(visible.contains(automix), "\(automix)")
    }

    func testRekordboxDefaultsLeftOfPlayer() throws {
        let frames = self.defaultFrames(visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 1200))
        let (rekordbox, player) = try (XCTUnwrap(frames[.rekordbox]), XCTUnwrap(frames[.player]))
        XCTAssertEqual(rekordbox.maxX, player.minX)
        XCTAssertEqual(rekordbox.maxY, player.maxY)
    }

    func testRekordboxDefaultsUnderAnOpenAutomix() throws {
        var state = AmpXModuleState()
        state.reopen(.automix)
        let frames = self.defaultFrames(visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 1200), state: state)
        let (rekordbox, automix) = try (XCTUnwrap(frames[.rekordbox]), XCTUnwrap(frames[.automix]))
        XCTAssertEqual(rekordbox.maxY, automix.minY)
        XCTAssertEqual(rekordbox.minX, automix.minX)
    }

    func testRekordboxDefaultsBelowStackWithoutRoom() throws {
        let frames = self.defaultFrames(visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 1200))
        let (rekordbox, playlist) = try (XCTUnwrap(frames[.rekordbox]), XCTUnwrap(frames[.playlist]))
        XCTAssertEqual(rekordbox.maxY, playlist.minY)
        XCTAssertEqual(rekordbox.minX, playlist.minX)

        let small = CGRect(x: 0, y: 0, width: 1200, height: 750)
        for automixIsOpen in [false, true] {
            var state = AmpXModuleState()
            if automixIsOpen {
                state.reopen(.automix)
            }
            let onSmall = try XCTUnwrap(self.defaultFrames(visibleFrame: small, state: state)[.rekordbox])
            XCTAssertTrue(small.contains(onSmall), "\(onSmall)")
        }
    }

    func testModuleSizesAreWholePoints() {
        var state = AmpXModuleState()
        for id in AmpXModuleID.allCases {
            for collapsed in [false, true] {
                state.setCollapsed(id, collapsed)
                let size = self.size(id, state: state, playlistWidth: 511.3)
                XCTAssertEqual(size.width, size.width.rounded(), "\(id)")
                XCTAssertEqual(size.height, size.height.rounded(), "\(id)")
            }
        }
    }

    func testModuleSizeCollapsedUsesCompactHeights() {
        var state = AmpXModuleState()
        state.setCollapsed(.player, true)
        state.setCollapsed(.playlist, true)
        XCTAssertEqual(self.size(.player, state: state).height, AmpXCompactMetrics.playerHeight.rounded())
        XCTAssertEqual(self.size(.playlist, state: state).height, AmpXCompactMetrics.playlistHeight.rounded())
    }

    func testPlaylistWidthNeverBelowMinimum() {
        XCTAssertEqual(self.size(.playlist, playlistWidth: 10).width, AmpXMetrics.minimumPlaylistWidth)
        XCTAssertEqual(self.size(.playlist, playlistWidth: 700).width, 700)
        XCTAssertEqual(self.size(.equalizer, playlistWidth: 700).width, AmpXMetrics.compositionWidth)
    }

    func testDefaultFramesStackFlushWithEntheaRight() throws {
        let frames = AmpXLayout.defaultFrames(
            state: AmpXModuleState(),
            playlistViewportHeight: self.viewport,
            playlistWidth: AmpXMetrics.defaultPlaylistWidth,
            anchorTopLeft: CGPoint(x: 100, y: 1000)
        )
        let player = try XCTUnwrap(frames[.player])
        let equalizer = try XCTUnwrap(frames[.equalizer])
        let playlist = try XCTUnwrap(frames[.playlist])
        let enthea = try XCTUnwrap(frames[.enthea])

        XCTAssertEqual(player.minX, 100)
        XCTAssertEqual(player.maxY, 1000)
        XCTAssertEqual(equalizer.maxY, player.minY)
        XCTAssertEqual(equalizer.minX, player.minX)
        XCTAssertEqual(playlist.maxY, equalizer.minY)
        XCTAssertEqual(playlist.minX, player.minX)
        XCTAssertEqual(enthea.minX, player.maxX)
        XCTAssertEqual(enthea.maxY, player.maxY)
    }

    func testDefaultAnchorCentresBelowTop() {
        let anchor = AmpXLayout.defaultAnchor(visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055))
        XCTAssertEqual(anchor, CGPoint(x: 960 - AmpXMetrics.compositionWidth / 2, y: 1035))
    }

    func testAdjustedPlaylistViewportHeightNeverBelowMinimum() {
        XCTAssertEqual(AmpXLayout.adjustedPlaylistViewportHeight(preferred: 180, heightDelta: 40), 220)
        XCTAssertEqual(
            AmpXLayout.adjustedPlaylistViewportHeight(preferred: 180, heightDelta: -1000),
            AmpXMetrics.minimumPlaylistViewportHeight
        )
    }
}
