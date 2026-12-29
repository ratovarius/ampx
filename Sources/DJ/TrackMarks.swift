import Foundation

/// What rekordbox knows about a track that its pictures show, in seconds of the file (waveforms spec § Drops). Pure.
struct TrackMarks: Equatable, Sendable {
    /// A stretch of the track with the same energy, up to the next one.
    struct Section: Equatable, Sendable {
        let start: Double
        let isHigh: Bool
    }

    static let empty = TrackMarks(grid: nil, phrases: nil, vocals: nil, duration: 0)

    /// Where a chorus follows another kind of section.
    let drops: [Double]
    let vocals: [VocalStretch]
    /// Empty without rekordbox's sections.
    let sections: [Section]

    init(_ track: AutomixTrack) {
        self.init(grid: track.grid, phrases: track.phrases, vocals: track.vocals, duration: track.duration)
    }

    init(grid: MixGrid?, phrases: RekordboxPhraseAnalysis?, vocals: [VocalStretch]?, duration: Double) {
        self.vocals = (vocals ?? [])
            .filter { $0.start < duration }
            .map { VocalStretch(start: $0.start, end: min($0.end, duration)) }
        var drops: [Double] = []
        var sections: [Section] = []
        var last: RekordboxPhraseKind?
        if let grid {
            for phrase in phrases?.phrases ?? [] {
                let start = max(grid.phraseBeatTime(phrase.beat), 0)
                guard start < duration else { break }
                if phrase.kind == .chorus, let last, last != .chorus {
                    drops.append(start)
                }
                let isHigh = phrase.kind == .up || phrase.kind == .chorus
                if sections.last?.isHigh != isHigh {
                    sections.append(Section(start: start, isHigh: isHigh))
                }
                last = phrase.kind
            }
        }
        self.drops = drops
        self.sections = sections
    }
}
