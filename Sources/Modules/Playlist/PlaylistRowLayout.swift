import AppKit
import CoreGraphics

enum PlaylistRowLayout {
    static let rowHeight: CGFloat = AmpXMetrics.playlistRowHeight
    static let durationColumnWidth: CGFloat = AmpXMetrics.playlistDurationColumnWidth

    /// Positioned text for one row: number, clipped title and right-aligned duration.
    struct RowText {
        var numberRect: CGRect
        /// Clip rect for the title; the title is drawn from `minX`.
        var titleRect: CGRect
        var durationRect: CGRect
        var baseline: CGFloat
    }

    static func visibleRange(offset: CGFloat, viewport: CGFloat, count: Int) -> Range<Int> {
        guard count > 0 else { return 0 ..< 0 }
        let first = max(0, Int(floor(offset / self.rowHeight)))
        let last = min(count, Int(ceil((offset + viewport) / self.rowHeight)))
        return first ..< last
    }

    /// Winamp PLEDIT colors: the playing track is white; selection only fills the row behind the text.
    static func textColor(isSelected _: Bool, isCurrent: Bool, skin: any AmpXSkin) -> NSColor {
        isCurrent ? skin.text : skin.green
    }

    /// Offset that centers `row` when it is not fully visible, clamped to the playlist; `nil` when it already is.
    static func revealOffset(forRow row: Int, offset: CGFloat, viewport: CGFloat, count: Int) -> CGFloat? {
        guard row >= 0, row < count, viewport > 0 else { return nil }
        let top = CGFloat(row) * self.rowHeight
        if top >= offset, top + self.rowHeight <= offset + viewport {
            return nil
        }
        return AmpXControlMath.clampedScrollOffset(
            top - (viewport - self.rowHeight) / 2,
            contentLength: CGFloat(count) * self.rowHeight,
            viewportLength: viewport
        )
    }

    /// The gap between rows nearest to `y` (from the top of the first row), as the index of the row below it.
    static func dropIndex(y: CGFloat, count: Int) -> Int {
        min(max(Int((y / self.rowHeight).rounded()), 0), count)
    }

    /// How fast a drag held at `y` scrolls the rows, in points per second: negative toward the top, 0 away from the edges.
    static func dragScrollSpeed(y: CGFloat, viewport: CGFloat) -> CGFloat {
        let zone = min(24, viewport / 4)
        let fromEdge = max(0, min(y, viewport - y))
        guard zone > 0, fromEdge <= zone else { return 0 }
        let speed = 600 - 540 * fromEdge / zone
        return y < viewport / 2 ? -speed : speed
    }

    static func rowRect(index: Int, width: CGFloat) -> CGRect {
        CGRect(
            x: 0,
            y: CGFloat(index) * self.rowHeight,
            width: width,
            height: self.rowHeight
        )
    }

    /// The stars, just left of the duration. Everything else to their left moves over.
    @MainActor
    static func starsRect(in row: CGRect) -> CGRect {
        CGRect(x: self.durationRect(in: row).minX - 6 - AmpXStars.width, y: row.minY, width: AmpXStars.width, height: row.height)
    }

    @MainActor
    private static func trailingEdge(in row: CGRect, hasStars: Bool) -> CGFloat {
        (hasStars ? self.starsRect(in: row) : self.durationRect(in: row)).minX - 4
    }

    @MainActor
    static func titleRect(in row: CGRect, hasStars: Bool = false) -> CGRect {
        let minX = row.minX + AmpXMetrics.playlistRowTitleX
        return CGRect(
            x: minX,
            y: row.minY,
            width: max(0, self.trailingEdge(in: row, hasStars: hasStars) - minX),
            height: row.height
        )
    }

    static func durationRect(in row: CGRect) -> CGRect {
        CGRect(
            x: row.maxX - AmpXMetrics.playlistDurationTrailingInset - self.durationColumnWidth,
            y: row.minY,
            width: self.durationColumnWidth,
            height: row.height
        )
    }

    static let autoTag = "AUTO"
    static let autoTagWidth: CGFloat = 26

    /// Automix's `AUTO` mark, just left of the stars or the duration; the title is clipped before it.
    @MainActor
    static func autoTagRect(in row: CGRect, hasStars: Bool = false) -> CGRect {
        let maxX = self.trailingEdge(in: row, hasStars: hasStars)
        return CGRect(x: maxX - self.autoTagWidth, y: row.minY, width: self.autoTagWidth, height: row.height)
    }

    static let pairMarkWidth: CGFloat = 10

    /// Rehearse Transitions' mark on the incoming track, just left of where `AUTO` sits (which never moves).
    @MainActor
    static func pairMarkRect(in row: CGRect, hasStars: Bool = false) -> CGRect {
        CGRect(
            x: self.autoTagRect(in: row, hasStars: hasStars).minX - 2 - self.pairMarkWidth,
            y: row.minY,
            width: self.pairMarkWidth,
            height: row.height
        )
    }

    static func pairMarkGlyph(_ mark: PairMark?) -> String? {
        switch mark {
        case .good: "✓"
        case .practise: "•"
        case nil: nil
        }
    }

    static func font(skin: any AmpXSkin) -> NSFont {
        skin.font(size: AmpXMetrics.playlistRowFontSize, weight: .regular)
    }

    /// Play or pause symbol between the number and the title.
    static func markerRect(for text: RowText) -> CGRect {
        CGRect(x: text.titleRect.minX - 11, y: text.titleRect.midY - 4, width: 6, height: 8)
    }

    /// Numbers right-align to a fixed column; wide numbers push the title right instead of overlapping it.
    @MainActor
    static func textLayout(
        number: Int,
        title _: String,
        duration: String,
        in row: CGRect,
        hasStars: Bool = false,
        skin: any AmpXSkin = ClassicModernSkin()
    ) -> RowText {
        func width(_ text: String) -> CGFloat {
            AmpXLabel(text: text, color: skin.text, fontSize: AmpXMetrics.playlistRowFontSize, weight: .regular)
                .measuredSize(skin: skin).width
        }
        let font = font(skin: skin)
        let baseline = row.midY + font.capHeight / 2
        let numberWidth = width("\(number).")
        let numberX = max(row.minX, row.minX + AmpXMetrics.playlistRowNumberMaxX - numberWidth)
        let numberRect = CGRect(x: numberX, y: row.minY, width: numberWidth, height: row.height)

        let column = self.durationRect(in: row)
        let durationWidth = min(width(duration), column.width)
        let durationBox = CGRect(x: column.maxX - durationWidth, y: row.minY, width: durationWidth, height: row.height)

        var titleBox = self.titleRect(in: row, hasStars: hasStars)
        let minimumTitleX = numberRect.maxX + 15
        if titleBox.minX < minimumTitleX {
            titleBox = CGRect(
                x: minimumTitleX,
                y: row.minY,
                width: max(0, titleBox.maxX - minimumTitleX),
                height: row.height
            )
        }
        return RowText(numberRect: numberRect, titleRect: titleBox, durationRect: durationBox, baseline: baseline)
    }
}
