import Accelerate
import AVFoundation

/// One audio file, ready to compare sound with (follow rekordbox spec § How it works, 4).
struct SoundTrack: Identifiable, Sendable {
    struct Match: Equatable, Sendable {
        /// 1 is the same sound.
        let score: Double
        /// The track's time at the last frame of the sound.
        let time: Double
        let rate: Double
        /// How much better this place is than the best other one.
        let margin: Double
    }

    /// Longer files, recorded sets, take too long to search.
    static let maximumDuration = TrackClass.setMinimumDuration
    private static let fft = RealFFT(length: 2048)
    /// Places each block gives. The rest of its length is the longest sound, 8 s at the highest rate.
    private static let blockPlaces = 1600

    let id: UUID
    let duration: Double
    let power, shape: SoundFeatures
    /// The coarse track's spectra in overlapping blocks: for each block, one for each band. Short transforms make the
    /// search several times faster than one as long as the track.
    private let blocks: [[RealFFT.Spectrum]]
    private let coarseFrames: Int
    /// The energy of all coarse frames before each one.
    private let energy: [Double]
    /// Of one coarse frame.
    private let typicalEnergy: Double

    init(id: UUID, samples: [Float]) {
        self.id = id
        self.duration = Double(samples.count) / SoundFeatures.sampleRate
        self.power = SoundFeatures.power(samples)
        self.shape = self.power.shape()
        let coarse = self.shape.coarse()
        self.coarseFrames = coarse.frames
        self.blocks = stride(from: 0, to: coarse.frames, by: Self.blockPlaces).map { start in
            coarse.bands.map { Self.fft.forward(Array($0[start ..< min(start + Self.fft.length, $0.count)])) }
        }
        let squares = coarse.bands.map { vDSP.square($0) }
        let frames = squares.dropFirst().reduce(squares[0]) { vDSP.add($0, $1) }
        self.energy = frames.reduce(into: [0]) { $0.append(($0.last ?? 0) + Double($1)) }
        self.typicalEnergy = Double(SoundFeatures.quantile(0.5, frames))
    }

    /// The whole file, mono at 12 kHz.
    static func samples(of url: URL) async throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard let resampler = SoundResampler(sampleRate: format.sampleRate),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536)
        else { return [] }
        var samples: [Float] = []
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { break }
            let channels = (0 ..< Int(format.channelCount)).map { UnsafeBufferPointer(start: data[$0], count: Int(buffer.frameLength)) }
            samples += resampler.convert(SoundResampler.mono(channels))
        }
        return samples + resampler.convert([], isLast: true)
    }

    /// The best place for `sound`, a shape, in the whole track. Nil when the sound is longer than the track.
    func search(_ sound: SoundFeatures, rates: [Double]) -> Match? {
        let query = sound.coarse()
        return rates.compactMap { rate -> Match? in
            let count = Int(Double(query.frames) * rate), places = self.coarseFrames - count
            guard count > 1, places > 0, count <= Self.fft.length - Self.blockPlaces else { return nil }
            // The sound on the track's own time.
            let stretched = query.values(at: vDSP.ramp(withInitialValue: 0, increment: Float(1 / rate), count: count))
                .changed { _, values in vDSP.add(-vDSP.mean(values), values) }
            let products = self.products(stretched.bands.map { Self.fft.forward($0) }, places: places)
            let energies = vDSP.doubleToFloat(vDSP.subtract(self.energy[count ..< count + places], self.energy[..<places]))
            // A quiet part must not win by its small energy.
            let floor = Float(0.1 * self.typicalEnergy * Double(count))
            let norms = vForce.sqrt(vDSP.multiply(
                Float(SoundFeatures.dot(stretched, stretched)), vDSP.threshold(energies, to: floor, with: .clampToThreshold)
            ))
            var scores = vDSP.divide(vDSP.divide(products, Float(4 * Self.fft.length)), vDSP.add(1e-6, norms))
            let (index, score) = vDSP.indexOfMaximum(scores)
            let place = Int(index)
            for other in max(0, place - 8) ... min(places - 1, place + 8) {
                scores[other] = -1
            }
            // A coarse frame is the middle of two frames.
            let end = 2 * Double(place) + rate * (Double(sound.frames) - 1.5) + 0.5
            return Match(
                score: Double(score), time: end / SoundFeatures.framesPerSecond, rate: rate, margin: Double(score - vDSP.maximum(scores))
            )
        }.max { $0.score < $1.score }
    }

    /// The best place for `sound` within `reach` frames of an expected one, to a fraction of a frame.
    func refine(_ sound: SoundFeatures, near time: Double, rate: Double, reach: Int = 5) -> Match {
        let energy = SoundFeatures.dot(sound, sound), last = time * SoundFeatures.framesPerSecond
        let score = { (rate: Double, lag: Int) -> Double in
            let first = last + Double(lag) - Double(sound.frames - 1) * rate
            let part = self.shape.values(at: vDSP.ramp(withInitialValue: Float(first), increment: Float(rate), count: sound.frames))
            return SoundFeatures.dot(part, sound) / (sqrt(SoundFeatures.dot(part, part) * energy) + 1e-6)
        }
        var best = (score: -Double.infinity, rate: rate, lag: 0)
        for rate in [rate, rate - 0.002, rate + 0.002] {
            for lag in -reach ... reach {
                let score = score(rate, lag)
                if score > best.score {
                    best = (score, rate, lag)
                }
            }
        }
        // The top of the parabola through the best frame and its neighbours.
        let before = score(best.rate, best.lag - 1), after = score(best.rate, best.lag + 1)
        let bend = before - 2 * best.score + after
        let fraction = bend < 0 ? min(max(0.5 * (before - after) / bend, -1), 1) : 0
        return Match(
            score: best.score, time: (last + Double(best.lag) + fraction) / SoundFeatures.framesPerSecond, rate: best.rate, margin: 0
        )
    }

    /// How well the sound with these spectra fits at each place.
    private func products(_ sound: [RealFFT.Spectrum], places: Int) -> [Float] {
        var products: [Float] = []
        for block in self.blocks where products.count < places {
            var sum = Self.fft.zero
            for (band, spectrum) in zip(sound, block) {
                Self.fft.addCorrelation(band, spectrum, to: &sum)
            }
            products += Self.fft.inverse(sum)[..<min(Self.blockPlaces, places - products.count)]
        }
        return products
    }
}
