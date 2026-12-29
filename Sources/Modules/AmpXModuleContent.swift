import AppKit

/// Draws module body content within its bounds without host chrome or window coupling.
class AmpXModuleContent: AmpXDrawingView {
    func cancelInteractions() {
        func cancel(_ view: NSView) {
            (view as? AmpXControlView)?.cancelInteraction()
            (view as? PlaylistResizeHandleView)?.cancelInteraction()
            for child in view.subviews {
                cancel(child)
            }
        }
        for child in self.subviews {
            cancel(child)
        }
    }

    /// Where keyboard focus goes when the module opens; nil means the module header.
    var preferredFocusView: NSView? {
        nil
    }

    func focusableControls() -> [NSView] {
        subviews
            .filter { view in
                (view is AmpXButton || view is AmpXSlider || view is AmpXScrollbar) && view.acceptsFirstResponder
            }
            .sorted { lhs, rhs in
                if abs(lhs.frame.minY - rhs.frame.minY) > 0.5 {
                    return lhs.frame.minY < rhs.frame.minY
                }
                return lhs.frame.minX < rhs.frame.minX
            }
    }

    func setEffectivelyVisible(_ visible: Bool) {
        for case let continuous as AmpXContinuousView in subviews {
            continuous.setEffectivelyVisible(visible)
        }
    }

    static func make(moduleID: AmpXModuleID, skin _: any AmpXSkin) -> AmpXModuleContent {
        switch moduleID {
        case .player:
            preconditionFailure("Player module content must be constructed by AmpXHostCoordinator")
        case .equalizer:
            preconditionFailure("Equalizer module content must be constructed by AmpXHostCoordinator")
        case .playlist:
            preconditionFailure("Playlist module content must be constructed by AmpXHostCoordinator")
        case .enthea:
            preconditionFailure("Enthea module content must be constructed by AmpXHostCoordinator")
        case .library:
            preconditionFailure("Library module content must be constructed by AmpXHostCoordinator")
        case .automix:
            preconditionFailure("Automix module content must be constructed by AmpXHostCoordinator")
        case .rekordbox:
            preconditionFailure("Rekordbox module content must be constructed by AmpXHostCoordinator")
        }
    }
}

extension AmpXModuleContent {
    /// Keep the grain fixed as metadata and playback state redraw the panel.
    private static let grain: CGImage? = {
        let side = 128
        var seed: UInt32 = 23
        let samples = (0 ..< side * side).map { _ -> UInt8 in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return UInt8(seed >> 24)
        }
        guard let provider = CGDataProvider(data: Data(samples) as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }()

    func drawChassis(in context: CGContext) {
        guard let grain = Self.grain else { return }
        context.saveGState()
        let interior = bounds.insetBy(dx: 10.5, dy: 1.5)
        context.clip(to: CGRect(
            x: interior.minX, y: interior.minY, width: interior.width,
            height: max(0, interior.height - AmpXMetrics.contentFrameInsets.bottom)
        ))
        context.setBlendMode(.overlay)
        context.setAlpha(0.016)
        context.draw(grain, in: CGRect(x: 0, y: 0, width: 64, height: 64), byTiling: true)
        context.restoreGState()
    }
}
