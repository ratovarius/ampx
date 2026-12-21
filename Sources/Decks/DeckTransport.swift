import Foundation

/// What a deck control asks the audio to do.
enum DeckCommand: Equatable, Sendable {
    case play, pause, seek(Double)
}

/// One deck's CUE, PLAY/PAUSE and hot cue behaviour, as the DDJ-FLX4 manual gives it for rekordbox (Practice Decks
/// spec § Controls). Pure: it returns commands and never plays anything.
struct DeckTransport: Equatable, Sendable {
    var grid: MixGrid?
    var quantize: Bool
    private(set) var cuePoint: Double
    private(set) var hotCues: [Int: Double]
    private let duration: Double
    private var cueHeld = false
    private var playLatched = false

    init(grid: MixGrid?, duration: Double, cues: [RekordboxCue], quantize: Bool = true) {
        self.grid = grid
        self.duration = duration
        self.quantize = quantize
        self.cuePoint = Self.autoCue(grid: grid, cues: cues)
        var hotCues: [Int: Double] = [:]
        for cue in cues where (0 ... 7).contains(cue.number) {
            hotCues[cue.number + 1] = cue.start
        }
        self.hotCues = hotCues
    }

    /// rekordbox's Auto Cue: the first memory cue, else the first downbeat, else the start.
    static func autoCue(grid: MixGrid?, cues: [RekordboxCue]) -> Double {
        if let memory = cues.filter({ $0.number == -1 && $0.type == 0 }).map(\.start).min() {
            return memory
        }
        guard let grid else { return 0 }
        return grid.time(ofBeat: grid.firstDownbeat)
    }

    func snapped(_ time: Double) -> Double {
        guard self.quantize, let grid = self.grid else { return time }
        let beat = max(0, Int(grid.beat(at: time).rounded()))
        return min(max(grid.time(ofBeat: beat), 0), self.duration)
    }

    mutating func cueDown(position: Double, isPlaying: Bool) -> [DeckCommand] {
        if isPlaying {
            return [.pause, .seek(self.cuePoint)]
        }
        if abs(position - self.cuePoint) < 0.01 {
            self.cueHeld = true
            return [.play]
        }
        self.cuePoint = self.snapped(position)
        return [.seek(self.cuePoint)]
    }

    mutating func cueUp() -> [DeckCommand] {
        guard self.cueHeld else { return [] }
        self.cueHeld = false
        if self.playLatched {
            self.playLatched = false
            return []
        }
        return [.pause, .seek(self.cuePoint)]
    }

    mutating func playPressed(isPlaying: Bool) -> [DeckCommand] {
        if self.cueHeld {
            self.playLatched = true
            return []
        }
        return isPlaying ? [.pause] : [.play]
    }

    func shiftCue() -> [DeckCommand] {
        [.seek(0)]
    }

    mutating func padPressed(_ pad: Int, position: Double, isPlaying _: Bool) -> [DeckCommand] {
        if let time = self.hotCues[pad] {
            return [.seek(time)]
        }
        self.hotCues[pad] = self.snapped(position)
        return []
    }

    mutating func shiftPadPressed(_ pad: Int) {
        self.hotCues[pad] = nil
    }
}
