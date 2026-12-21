import AppKit
import CoreGraphics

enum AmpXCompactSliderDrawing {
    static func draw(
        track: CGRect, thumb: CGRect, fill: AmpXTrackFill, value: Double, thumbStyle: AmpXFaceStyle,
        skin: any AmpXSkin, context: CGContext, backingScale: CGFloat
    ) {
        skin.sliderTrack(track, fill: fill, fraction: value, in: context, backingScale: backingScale)
        if fill == .balance {
            let x = AmpXPixelGrid.align(track.midX - 0.5, backingScale: backingScale)
            context.setFillColor(skin.faceInk.withAlphaComponent(0.8).cgColor)
            for y in [track.minY - 4, track.maxY + 1] {
                context.fill(CGRect(x: x, y: y, width: 1, height: 3))
            }
        }
        skin.metallicThumb(thumb, material: .engraved, style: thumbStyle, in: context, backingScale: backingScale)
    }
}
