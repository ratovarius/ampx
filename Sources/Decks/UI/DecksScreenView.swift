import AppKit

/// What a deck's readout line shows; blank strings when the deck is empty.
struct DeckReadout: Equatable {
    let title: String
    let bpm: String
    let tempo: String
    let key: String
    let remaining: String
}

/// The zoomed waveforms' visible span: 8 s by default, ⌘+ halves it down to 2 s, ⌘− doubles it up to 32 s.
struct DecksZoom: Equatable {
    private(set) var span: Double = 8

    mutating func zoomIn() {
        self.span = max(self.span / 2, 2)
    }

    mutating func zoomOut() {
        self.span = min(self.span * 2, 32)
    }
}

/// The FLX4's laptop screen, reduced to a strip above the panel (Practice Decks spec § Screen; plan Task 9):
/// both decks' readouts and waveforms, the BROWSE list, QUANTIZE and the headphones banner.
@MainActor
final class DecksScreenView: NSView {
    private let controller: DecksController
    private let outputs: DecksOutputSession?
    var zoom = DecksZoom()
    private static let visibleRows = 6
    private static let sideColumn: CGFloat = 92

    init(controller: DecksController, outputs: DecksOutputSession?) {
        self.controller = controller
        self.outputs = outputs
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool {
        true
    }

    // MARK: - Pure parts

    static func readout(_ deck: DecksController.DeckState) -> DeckReadout {
        guard let track = deck.track else { return DeckReadout(title: "", bpm: "", tempo: "", key: "", remaining: "") }
        let title = track.artist.isEmpty ? track.title : "\(track.artist) – \(track.title)"
        let base = deck.info?.grid?.localBPM(at: deck.position) ?? deck.info?.bpm
        let percent = deck.tempo.percent
        let bpm = base.map { String(format: "%.1f", $0 * (1 + percent / 100)) } ?? ""
        let tempo = abs(percent) < 0.05 ? "0.0%" : String(format: "%+.1f%%", percent)
        let left = max(Int((deck.duration - deck.position).rounded()), 0)
        let remaining = String(format: "-%d:%02d", left / 60, left % 60)
        return DeckReadout(title: title, bpm: bpm, tempo: tempo, key: deck.info?.camelotKey ?? "", remaining: remaining)
    }

    /// Beats between `from` and `to`, skipping any before the grid's first beat.
    static func beatLines(grid: MixGrid, from: Double, to: Double) -> [(time: Double, isBar: Bool)] {
        let first = max(Int(grid.beat(at: from).rounded(.up)), 0)
        let last = Int(grid.beat(at: to).rounded(.down))
        guard last >= first else { return [] }
        return (first ... last).map { beat in
            let fromDownbeat = beat - grid.firstDownbeat
            return (grid.time(ofBeat: beat), ((fromDownbeat % 4) + 4) % 4 == 0)
        }
    }

    // MARK: - Layout

    private struct Lanes {
        var readouts: [CGRect] = []
        var overviews: [CGRect] = []
        var zoomed: [CGRect] = []
        var browse = CGRect.zero
        var quantize = CGRect.zero
        var outputs = CGRect.zero
    }

    private var lanes: Lanes {
        let width = self.bounds.width - Self.sideColumn
        let unit = self.bounds.height / 15.5
        var lanes = Lanes()
        var y: CGFloat = 0
        func take(_ height: CGFloat) -> CGRect {
            defer { y += height }
            return CGRect(x: 0, y: y, width: width, height: height)
        }
        let readout1 = take(unit * 1.2)
        let overview1 = take(unit * 0.9).insetBy(dx: 6, dy: 1)
        let zoomed1 = take(unit * 2.6).insetBy(dx: 0, dy: 1)
        let zoomed2 = take(unit * 2.6).insetBy(dx: 0, dy: 1)
        let overview2 = take(unit * 0.9).insetBy(dx: 6, dy: 1)
        let readout2 = take(unit * 1.2)
        lanes.readouts = [readout1, readout2]
        lanes.overviews = [overview1, overview2]
        lanes.zoomed = [zoomed1, zoomed2]
        lanes.browse = CGRect(x: 0, y: y + 2, width: width, height: self.bounds.height - y - 2)
        lanes.quantize = CGRect(x: width + 10, y: 10, width: Self.sideColumn - 20, height: 22)
        lanes.outputs = lanes.quantize.offsetBy(dx: 0, dy: 30)
        return lanes
    }

    // MARK: - Drawing

    override func draw(_: NSRect) {
        NSColor(white: 0.03, alpha: 1).setFill()
        self.bounds.fill()
        let lanes = self.lanes
        for deck in 0 ..< 2 {
            let state = self.controller.decks[deck]
            self.drawReadout(Self.readout(state), deck: deck, sync: state.sync, in: lanes.readouts[deck])
            WaveformDrawing.overview(state, in: lanes.overviews[deck])
            WaveformDrawing.zoomed(state, span: self.zoom.span, in: lanes.zoomed[deck])
        }
        self.drawBrowse(in: lanes.browse)
        self.drawButton("QUANTIZE", on: self.controller.quantize, in: lanes.quantize)
        self.drawButton("OUTPUTS", on: false, in: lanes.outputs)
        switch self.outputs?.notice {
        case .disconnected: self.drawBanner("HEADPHONES DISCONNECTED")
        case .notFound: self.drawBanner("NO HEADPHONES")
        case nil: break
        }
    }

    private func drawReadout(_ readout: DeckReadout, deck: Int, sync: Bool, in rect: CGRect) {
        let size = min(max(rect.height * 0.62, 10), 15)
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        self.text("\(deck + 1)", at: CGPoint(x: 8, y: rect.midY), font: font, color: WaveformDrawing.cue)
        var x = rect.maxX - 8
        let fields: [(String, NSColor)] = [
            (readout.remaining, .white), (readout.key, .white), (readout.tempo, NSColor(white: 0.7, alpha: 1)),
            (readout.bpm, .white), (sync && !readout.title.isEmpty ? "SYNC" : "", WaveformDrawing.cue),
        ]
        for (string, color) in fields where !string.isEmpty {
            let width = self.text(string, rightEdge: x, y: rect.midY, font: font, color: color)
            x -= width + 18
        }
        let titleRect = CGRect(x: 30, y: rect.minY, width: max(x - 30, 0), height: rect.height)
        self.text(readout.title, in: titleRect, font: NSFont.systemFont(ofSize: size, weight: .medium), color: .white)
    }

    private func drawBrowse(in rect: CGRect) {
        let tracks = self.controller.playlistTracks
        NSColor(white: 0.09, alpha: 1).setFill()
        rect.fill()
        guard !tracks.isEmpty else {
            self.text("Add tracks to the Playlist to load them here", at: CGPoint(x: 12, y: rect.midY),
                      font: .systemFont(ofSize: 12), color: NSColor(white: 0.5, alpha: 1))
            return
        }
        let highlighted = self.controller.browse.highlighted ?? 0
        let first = min(max(highlighted - 2, 0), max(tracks.count - Self.visibleRows, 0))
        let visible = Array(tracks[first ..< min(first + Self.visibleRows, tracks.count)])
        self.controller.requestRowInfo(visible)
        let rowHeight = rect.height / CGFloat(Self.visibleRows)
        let font = NSFont.monospacedDigitSystemFont(ofSize: min(max(rowHeight * 0.6, 9), 14), weight: .regular)
        let loaded = self.controller.decks.map { $0.track?.id }
        let otherKeys = self.controller.decks.map { $0.info?.camelotKey }
        for (offset, track) in visible.enumerated() {
            let index = first + offset
            let row = CGRect(x: rect.minX, y: rect.minY + CGFloat(offset) * rowHeight, width: rect.width, height: rowHeight)
            let inverted = index == highlighted
            if inverted {
                NSColor(white: 0.85, alpha: 1).setFill()
                row.fill()
            }
            let color: NSColor = inverted ? .black : NSColor(white: 0.85, alpha: 1)
            let info = self.controller.rowInfo[track.id]
            let tag = loaded.enumerated().filter { $0.element == track.id }.map { "\($0.offset + 1)" }.joined(separator: " ")
            self.text(tag, at: CGPoint(x: row.minX + 6, y: row.midY), font: font, color: inverted ? .black : WaveformDrawing.cue)
            self.text("\(index + 1)", rightEdge: row.minX + 54, y: row.midY, font: font, color: color)
            let length = Int(track.duration.rounded())
            var x = row.maxX - 8
            x -= self.text(String(format: "%d:%02d", length / 60, length % 60), rightEdge: x, y: row.midY, font: font, color: color) + 18
            let key = info?.camelotKey ?? ""
            x -= self.text(key.isEmpty ? "—" : key, rightEdge: x, y: row.midY, font: font, color: self.keyColor(key, others: otherKeys, inverted: inverted)) + 18
            x -= self.text(info?.bpm.map { String(format: "%.1f", $0) } ?? "—", rightEdge: x, y: row.midY, font: font, color: color) + 18
            let name = track.artist.isEmpty ? track.title : "\(track.artist) – \(track.title)"
            self.text(name, in: CGRect(x: row.minX + 66, y: row.minY, width: max(x - row.minX - 66, 0), height: row.height), font: font, color: color)
        }
    }

    /// Green when the row's key mixes well with a loaded deck's key.
    private func keyColor(_ key: String, others: [String?], inverted: Bool) -> NSColor {
        let compatible = !key.isEmpty && others.contains { other in other.flatMap { MixesWell.keyRelation($0, key) } != nil }
        if compatible {
            return inverted ? NSColor(srgbRed: 0, green: 0.45, blue: 0.15, alpha: 1) : .systemGreen
        }
        return inverted ? .black : NSColor(white: 0.85, alpha: 1)
    }

    private func drawButton(_ title: String, on: Bool, in rect: CGRect) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        (on ? WaveformDrawing.cue : NSColor(white: 0.2, alpha: 1)).setFill()
        path.fill()
        let font = NSFont.systemFont(ofSize: 10, weight: .bold)
        let attributed = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: on ? NSColor.black : NSColor(white: 0.6, alpha: 1)])
        let size = attributed.size()
        attributed.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    private func drawBanner(_ title: String) {
        let rect = CGRect(x: self.bounds.midX - 160, y: 6, width: 320, height: 28)
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        let attributed = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: NSColor.white,
        ])
        let size = attributed.size()
        attributed.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    // MARK: - Text

    private func text(_ string: String, at point: CGPoint, font: NSFont, color: NSColor) {
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        attributed.draw(at: CGPoint(x: point.x, y: point.y - attributed.size().height / 2))
    }

    @discardableResult
    private func text(_ string: String, rightEdge: CGFloat, y: CGFloat, font: NSFont, color: NSColor) -> CGFloat {
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        let size = attributed.size()
        attributed.draw(at: CGPoint(x: rightEdge - size.width, y: y - size.height / 2))
        return size.width
    }

    private func text(_ string: String, in rect: CGRect, font: NSFont, color: NSColor) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        let height = attributed.size().height
        attributed.draw(with: CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // MARK: - Mouse and keys

    override func mouseDown(with event: NSEvent) {
        let point = self.convert(event.locationInWindow, from: nil)
        let lanes = self.lanes
        if lanes.quantize.contains(point) {
            self.controller.quantize.toggle()
        } else if lanes.outputs.contains(point), let outputs = self.outputs {
            let menu = DecksOutputsMenu(session: outputs)
            menu.makeMenu().popUp(positioning: nil, at: CGPoint(x: lanes.outputs.minX, y: lanes.outputs.maxY + 4), in: self)
        } else if let deck = lanes.overviews.firstIndex(where: { $0.insetBy(dx: 0, dy: -3).contains(point) }) {
            let rect = lanes.overviews[deck]
            let duration = self.controller.decks[deck].duration
            self.controller.seek(deck: deck, to: Double((point.x - rect.minX) / rect.width) * duration)
        } else if lanes.browse.contains(point) {
            let tracks = self.controller.playlistTracks.count
            let highlighted = self.controller.browse.highlighted ?? 0
            let first = min(max(highlighted - 2, 0), max(tracks - Self.visibleRows, 0))
            let row = first + Int((point.y - lanes.browse.minY) / (lanes.browse.height / CGFloat(Self.visibleRows)))
            if row < tracks {
                self.controller.browse.move(row - highlighted, count: tracks)
            }
        }
        self.needsDisplay = true
    }
}
