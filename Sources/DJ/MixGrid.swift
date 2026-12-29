import Foundation

/// A track's rekordbox beatgrid as Automix counts it (DJ mode spec Revision 2 § Mix points). The export stores tempo
/// segments, not every beat: segment *i* starts at its `start` and has a beat every `60 / bpm` seconds until the next
/// segment. Beats are 0-based from the grid's first beat; bars are counted from the first downbeat. Pure.
struct MixGrid: Equatable, Sendable {
    private struct Segment: Equatable, Sendable {
        let start: Double
        let bpm: Double
        /// Index of the segment's first beat in the whole grid.
        let firstBeat: Int
    }

    private let segments: [Segment]
    let duration: Double
    /// 0-based index of the first beat that starts a bar.
    let firstDownbeat: Int

    /// `shift` moves every beat earlier (see `EncoderPadding`).
    init?(segments: [RekordboxBeat], duration: Double, shift: Double = 0) {
        guard let first = segments.first, duration > 0, segments.allSatisfy({ $0.bpm > 0 && $0.bpm.isFinite }) else {
            return nil
        }
        var built: [Segment] = []
        var beatIndex = 0
        for (index, segment) in segments.enumerated() {
            built.append(Segment(start: segment.start - shift, bpm: segment.bpm, firstBeat: beatIndex))
            if index + 1 < segments.count {
                beatIndex += max(1, Int(((segments[index + 1].start - segment.start) * segment.bpm / 60).rounded()))
            }
        }
        self.segments = built
        self.duration = duration
        self.firstDownbeat = (5 - min(max(first.beat, 1), 4)) % 4
    }

    func time(ofBeat index: Int) -> Double {
        let segment = self.lastSegment { $0.firstBeat <= index }
        return segment.start + Double(index - segment.firstBeat) * 60 / segment.bpm
    }

    /// The time of a fractional beat index.
    func time(ofBeat beat: Double) -> Double {
        let segment = self.lastSegment { Double($0.firstBeat) <= beat }
        return segment.start + (beat - Double(segment.firstBeat)) * 60 / segment.bpm
    }

    /// Fractional beat index at `time`.
    func beat(at time: Double) -> Double {
        let segment = self.segment(at: time)
        return Double(segment.firstBeat) + (time - segment.start) * segment.bpm / 60
    }

    func time(ofBar bar: Int) -> Double {
        self.time(ofBeat: self.firstDownbeat + 4 * bar)
    }

    /// Fractional bar at `time`.
    func bar(at time: Double) -> Double {
        (self.beat(at: time) - Double(self.firstDownbeat)) / 4
    }

    func localBPM(at time: Double) -> Double {
        self.segment(at: time).bpm
    }

    /// rekordbox phrase beats are 1-based: beat 1 is the grid's first beat.
    func phraseBeatTime(_ oneBasedBeat: Int) -> Double {
        self.time(ofBeat: oneBasedBeat - 1)
    }

    /// The last bar that ends at or before the end of the file.
    var lastFullBar: Int {
        Int(floor(self.bar(at: self.duration))) - 1
    }

    private func segment(at time: Double) -> Segment {
        self.lastSegment { $0.start <= time }
    }

    /// The last segment that `isBefore` holds for, or the first one. Binary search: a grid can have hundreds, and the
    /// suggestions plan hundreds of mixes at once.
    private func lastSegment(where isBefore: (Segment) -> Bool) -> Segment {
        var low = 0, high = self.segments.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if isBefore(self.segments[middle]) {
                low = middle
            } else {
                high = middle
            }
        }
        return self.segments[low]
    }
}
