import AppKit
import CoreGraphics
import Foundation

struct AmpXSavedLayout: Equatable {
    var state: AmpXModuleState
    /// Window frame of every module, closed ones included, so reopening restores its spot.
    var frames: [AmpXModuleID: CGRect]
    var playlistViewportHeight: CGFloat
    var playlistWidth: CGFloat = AmpXMetrics.defaultPlaylistWidth
    var librarySize: CGSize = AmpXMetrics.defaultLibrarySize
}

@MainActor
final class AmpXLayoutStore {
    static let storageKey = "AmpXModuleLayoutV2"
    /// The single-window stack layout; read once to migrate collapsed/closed state and sizes.
    static let legacyStorageKey = "AmpXModuleLayoutV1"

    private let defaults: UserDefaults
    private let screen: NSScreen

    init(defaults: UserDefaults, screen: NSScreen? = nil) {
        self.defaults = defaults
        self.screen = screen ?? NSScreen.main ?? NSScreen.screens.first!
    }

    func load() -> AmpXSavedLayout {
        self.load(screen: self.screen)
    }

    func load(screen: NSScreen) -> AmpXSavedLayout {
        if let data = defaults.data(forKey: Self.storageKey) {
            guard let dto = try? JSONDecoder().decode(AmpXLayoutV2DTO.self, from: data), dto.version == 2 else {
                return Self.defaultLayout(for: screen)
            }
            return Self.normalizedLayout(from: dto, screen: screen)
        }
        if let data = defaults.data(forKey: Self.legacyStorageKey),
           let legacy = try? JSONDecoder().decode(AmpXLayoutV1DTO.self, from: data),
           legacy.version == 1
        {
            return Self.migratedLayout(from: legacy, screen: screen)
        }
        return Self.defaultLayout(for: screen)
    }

    func save(_ layout: AmpXSavedLayout) {
        guard let data = try? JSONEncoder().encode(AmpXLayoutV2DTO(layout: layout)) else { return }
        self.defaults.set(data, forKey: Self.storageKey)
    }

    static func defaultLayout(for screen: NSScreen) -> AmpXSavedLayout {
        let state = AmpXModuleState()
        let librarySize = self.boundedLibrarySize(AmpXMetrics.defaultLibrarySize, screen: screen)
        return AmpXSavedLayout(
            state: state,
            frames: AmpXLayout.defaultFrames(
                state: state,
                playlistViewportHeight: AmpXMetrics.defaultPlaylistViewportHeight,
                playlistWidth: AmpXMetrics.defaultPlaylistWidth,
                librarySize: librarySize,
                anchorTopLeft: AmpXLayout.defaultAnchor(visibleFrame: screen.visibleFrame),
                visibleFrame: screen.visibleFrame
            ),
            playlistViewportHeight: AmpXMetrics.defaultPlaylistViewportHeight,
            playlistWidth: AmpXMetrics.defaultPlaylistWidth,
            librarySize: librarySize
        )
    }

    fileprivate static func normalizedLayout(from dto: AmpXLayoutV2DTO, screen: NSScreen) -> AmpXSavedLayout {
        let opened = [(AmpXModuleID.library, dto.libraryOpen), (.automix, dto.automixOpen), (.rekordbox, dto.rekordboxOpen)]
            .filter { $0.1 == true }.map(\.0)
        let state = self.normalizedState(collapsed: dto.collapsed, closed: dto.closed, opened: opened)
        let (viewport, width) = self.boundedPlaylistSize(
            viewportHeight: self.validatedPlaylistViewportHeight(dto.playlistViewportHeight),
            width: self.validatedPlaylistWidth(dto.playlistWidth),
            screen: screen
        )
        let librarySize = self.boundedLibrarySize(
            self.validatedLibrarySize(width: dto.libraryWidth, height: dto.libraryHeight), screen: screen
        )

        var saved: [AmpXModuleID: CGRect] = [:]
        for (rawID, frameDTO) in dto.frames ?? [:] {
            guard let id = AmpXModuleID(rawValue: rawID), let frame = frameDTO.cgRect, self.isValidFrame(frame) else { continue }
            saved[id] = frame
        }
        // Older expanded stacks can retain the former 226 pt EQ spacing after a resize.
        if dto.stackGeometryVersion == nil, state.collapsed.isDisjoint(with: [.player, .equalizer, .playlist]),
           !state.closed.contains(.equalizer), !state.closed.contains(.playlist),
           let player = saved[.player], let eq = saved[.equalizer], let playlist = saved[.playlist],
           player.minX == eq.minX, eq.minX == playlist.minX, player.minY == eq.maxY,
           eq.maxY - playlist.maxY == 226, eq.height == 226 || eq.height == AmpXMetrics.equalizerHeight.rounded()
        {
            let height = AmpXMetrics.equalizerHeight.rounded()
            saved[.equalizer] = CGRect(x: eq.minX, y: eq.maxY - height, width: eq.width, height: height)
            saved[.playlist] = playlist.offsetBy(dx: 0, dy: eq.maxY - height - playlist.maxY)
        }
        // Modules without a saved frame fall back to the default arrangement around the Player.
        let anchor = saved[.player].map { CGPoint(x: $0.minX, y: $0.maxY) }
            ?? AmpXLayout.defaultAnchor(visibleFrame: screen.visibleFrame)
        let fallback = AmpXLayout.defaultFrames(
            state: state,
            playlistViewportHeight: viewport,
            playlistWidth: width,
            librarySize: librarySize,
            anchorTopLeft: anchor,
            visibleFrame: screen.visibleFrame
        )
        let frames = self.clampedClustersToVisibleFrame(
            fallback.merging(saved) { _, stored in stored }, closed: state.closed, screen: screen
        )

        return AmpXSavedLayout(
            state: state, frames: frames, playlistViewportHeight: viewport, playlistWidth: width, librarySize: librarySize
        )
    }

    /// V1 kept one stack window; its frames can't map onto separate windows, so the default
    /// arrangement is anchored at the old stack's top-left instead.
    fileprivate static func migratedLayout(from dto: AmpXLayoutV1DTO, screen: NSScreen) -> AmpXSavedLayout {
        let state = self.normalizedState(collapsed: dto.collapsed, closed: dto.closed, opened: [])
        let (viewport, width) = self.boundedPlaylistSize(
            viewportHeight: self.validatedPlaylistViewportHeight(dto.playlistViewportHeight),
            width: self.validatedPlaylistWidth(dto.playlistWidth),
            screen: screen
        )
        let anchor = dto.stackFrame?.cgRect.flatMap { self.isValidFrame($0) ? CGPoint(x: $0.minX, y: $0.maxY) : nil }
            ?? AmpXLayout.defaultAnchor(visibleFrame: screen.visibleFrame)
        let librarySize = self.boundedLibrarySize(AmpXMetrics.defaultLibrarySize, screen: screen)
        let frames = AmpXLayout.defaultFrames(
            state: state,
            playlistViewportHeight: viewport,
            playlistWidth: width,
            librarySize: librarySize,
            anchorTopLeft: anchor,
            visibleFrame: screen.visibleFrame
        ).mapValues { self.clampedToVisibleFrame($0, screen: screen) }
        return AmpXSavedLayout(
            state: state, frames: frames, playlistViewportHeight: viewport, playlistWidth: width, librarySize: librarySize
        )
    }

    /// Payloads written before these windows existed don't say they were open: they stay closed.
    private static func normalizedState(collapsed: [String], closed: [String], opened: [AmpXModuleID]) -> AmpXModuleState {
        var state = AmpXModuleState()
        state.collapsed = self.normalizedIDSet(collapsed)
        state.closed = self.normalizedIDSet(closed)
        state.closed.remove(.player)
        for id in [AmpXModuleID.library, .automix, .rekordbox] {
            if opened.contains(id) {
                state.closed.remove(id)
            } else {
                state.closed.insert(id)
            }
        }
        return state
    }

    private static func validatedLibrarySize(width: Double?, height: Double?) -> CGSize {
        func valid(_ value: Double?, fallback: CGFloat, minimum: CGFloat) -> CGFloat {
            guard let value, value.isFinite, value > 0 else { return fallback }
            return max(value, minimum)
        }
        return CGSize(
            width: valid(width, fallback: AmpXMetrics.defaultLibrarySize.width, minimum: AmpXMetrics.minimumLibrarySize.width),
            height: valid(height, fallback: AmpXMetrics.defaultLibrarySize.height, minimum: AmpXMetrics.minimumLibrarySize.height)
        )
    }

    private static func normalizedIDSet(_ rawIDs: [String]) -> Set<AmpXModuleID> {
        Set(rawIDs.compactMap(AmpXModuleID.init(rawValue:)))
    }

    private static func validatedPlaylistViewportHeight(_ rawValue: Double?) -> CGFloat {
        guard let rawValue, rawValue.isFinite, rawValue > 0 else {
            return AmpXMetrics.defaultPlaylistViewportHeight
        }
        return max(rawValue, AmpXMetrics.minimumPlaylistViewportHeight)
    }

    /// Missing or too-small stored widths fall back to the minimum (spec Revision 9).
    private static func validatedPlaylistWidth(_ rawValue: Double?) -> CGFloat {
        guard let rawValue, rawValue.isFinite else {
            return AmpXMetrics.defaultPlaylistWidth
        }
        return max(rawValue, AmpXMetrics.minimumPlaylistWidth)
    }

    static func isValidFrame(_ frame: CGRect) -> Bool {
        frame.origin.x.isFinite
            && frame.origin.y.isFinite
            && frame.size.width.isFinite
            && frame.size.height.isFinite
            && frame.size.width > 0
            && frame.size.height > 0
    }

    /// Moves each docked cluster onto the visible frame with one translation, so windows saved on
    /// a larger or disconnected display reopen still docked. A cluster bigger than the visible
    /// frame falls back to clamping each window on its own.
    /// A closed Library, Automix or Rekordbox window, often still where it was first placed, must not make its cluster too big for the
    /// screen: it follows the cluster and is clamped alone.
    static func clampedClustersToVisibleFrame(
        _ frames: [AmpXModuleID: CGRect], closed: Set<AmpXModuleID>, screen: NSScreen
    ) -> [AmpXModuleID: CGRect] {
        let visible = screen.visibleFrame
        let followers = closed.intersection([.library, .automix, .rekordbox])
        var remaining = frames.filter { !followers.contains($0.key) }
        var clamped: [AmpXModuleID: CGRect] = [:]
        for id in AmpXModuleID.allCases where remaining[id] != nil {
            let members = AmpXSnapGeometry.connected(from: id, frames: remaining)
                .compactMap { member in remaining.removeValue(forKey: member).map { (member, $0) } }
            let bounds = members.reduce(CGRect.null) { $0.union($1.1) }
            guard bounds.width <= visible.width, bounds.height <= visible.height else {
                for (member, frame) in members {
                    clamped[member] = self.clampedToVisibleFrame(frame, screen: screen)
                }
                continue
            }
            let dx = min(max(bounds.minX, visible.minX), visible.maxX - bounds.width) - bounds.minX
            let dy = min(max(bounds.minY, visible.minY), visible.maxY - bounds.height) - bounds.minY
            for (member, frame) in members {
                clamped[member] = frame.offsetBy(dx: dx, dy: dy)
            }
        }
        for id in followers {
            guard var frame = frames[id] else { continue }
            let neighbours = AmpXSnapGeometry.connected(from: id, frames: frames).subtracting(followers)
            if let leader = AmpXModuleID.allCases.first(where: neighbours.contains), let old = frames[leader], let new = clamped[leader] {
                frame = frame.offsetBy(dx: new.minX - old.minX, dy: new.minY - old.minY)
            }
            clamped[id] = self.clampedToVisibleFrame(frame, screen: screen)
        }
        return clamped
    }

    /// A Library size saved on a larger display, bounded so the window fits this one (never below the minimum).
    private static func boundedLibrarySize(_ size: CGSize, screen: NSScreen) -> CGSize {
        let visible = screen.visibleFrame
        return CGSize(
            width: max(min(size.width, visible.width), AmpXMetrics.minimumLibrarySize.width),
            height: max(min(size.height, visible.height), AmpXMetrics.minimumLibrarySize.height)
        )
    }

    /// Playlist preferences saved on a larger display, bounded so the window fits this one.
    private static func boundedPlaylistSize(viewportHeight: CGFloat, width: CGFloat, screen: NSScreen) -> (CGFloat, CGFloat) {
        let visible = screen.visibleFrame
        let size = AmpXLayout.moduleSize(.playlist, state: AmpXModuleState(), playlistViewportHeight: viewportHeight, playlistWidth: width)
        let chromeHeight = size.height - viewportHeight
        let chromeWidth = size.width - width
        return (
            max(min(viewportHeight, visible.height - chromeHeight), AmpXMetrics.minimumPlaylistViewportHeight),
            max(min(width, visible.width - chromeWidth), AmpXMetrics.minimumPlaylistWidth)
        )
    }

    static func clampedToVisibleFrame(_ frame: CGRect, screen: NSScreen) -> CGRect {
        let visible = screen.visibleFrame
        var clamped = frame

        if clamped.width > visible.width {
            clamped.size.width = visible.width
        }
        if clamped.height > visible.height {
            clamped.size.height = visible.height
        }

        if clamped.maxX > visible.maxX {
            clamped.origin.x = visible.maxX - clamped.width
        }
        if clamped.minX < visible.minX {
            clamped.origin.x = visible.minX
        }
        if clamped.maxY > visible.maxY {
            clamped.origin.y = visible.maxY - clamped.height
        }
        if clamped.minY < visible.minY {
            clamped.origin.y = visible.minY
        }

        return clamped
    }
}

private struct AmpXLayoutV2DTO: Codable {
    let version: Int
    let stackGeometryVersion: Int?
    let collapsed: [String]
    let closed: [String]
    let frames: [String: AmpXFrameDTO]?
    let playlistViewportHeight: Double?
    let playlistWidth: Double?
    /// Absent in payloads written before the Library existed.
    let libraryOpen: Bool?
    let libraryWidth: Double?
    let libraryHeight: Double?
    /// Absent in payloads written before the Automix window existed.
    let automixOpen: Bool?
    /// Absent in payloads written before the Rekordbox window existed.
    let rekordboxOpen: Bool?

    init(layout: AmpXSavedLayout) {
        self.version = 2
        self.stackGeometryVersion = 1
        self.collapsed = layout.state.collapsed.map(\.rawValue).sorted()
        self.closed = layout.state.closed.map(\.rawValue).sorted()
        self.frames = Dictionary(uniqueKeysWithValues: layout.frames.map { ($0.key.rawValue, AmpXFrameDTO($0.value)) })
        self.playlistViewportHeight = Double(layout.playlistViewportHeight)
        self.playlistWidth = Double(layout.playlistWidth)
        self.libraryOpen = !layout.state.closed.contains(.library)
        self.libraryWidth = Double(layout.librarySize.width)
        self.libraryHeight = Double(layout.librarySize.height)
        self.automixOpen = !layout.state.closed.contains(.automix)
        self.rekordboxOpen = !layout.state.closed.contains(.rekordbox)
    }
}

/// Decode-only view of the retired single-stack layout, kept for migration.
private struct AmpXLayoutV1DTO: Decodable {
    let version: Int
    let collapsed: [String]
    let closed: [String]
    let stackFrame: AmpXFrameDTO?
    let playlistViewportHeight: Double?
    let playlistWidth: Double?
}

private struct AmpXFrameDTO: Codable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    init(_ rect: CGRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.size.width
        self.height = rect.size.height
    }

    var cgRect: CGRect? {
        guard self.x.isFinite, self.y.isFinite, self.width.isFinite, self.height.isFinite, self.width > 0, self.height > 0 else {
            return nil
        }
        return CGRect(x: self.x, y: self.y, width: self.width, height: self.height)
    }
}
