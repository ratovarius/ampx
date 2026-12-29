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
    /// Frames each way that `refine` looks.
    private static let reach = 5

    let id: UUID
    let duration: Double
    let power, shape: SoundFeatures
    private let coarse: SoundFeatures
    private let fft: RealFFT
    private let spectra: [RealFFT.Spectrum]
    /// The energy of all coarse frames before each one.
    private let energy: [Double]

    init(id: UUID, samples: [Float]) {
        self.id = id
        self.duration = Double(samples.count) / SoundFeatures.sampleRate
        self.power = SoundFeatures.power(samples)
        self.shape = self.power.shape()
        let coarse = self.shape.coarse(), fft = RealFFT(length: RealFFT.length(atLeast: self.shape.frames))
        self.coarse = coarse
        self.fft = fft
        self.spectra = coarse.bands.map { fft.forward($0) }
        let squares = coarse.bands.map { vDSP.square($0) }
        let frames = squares.dropFirst().reduce(squares[0]) { vDSP.add($0, $1) }
        self.energy = frames.reduce(into: [0]) { $0.append(($0.last ?? 0) + Double($1)) }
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
        let typical = self.typicalEnergy(frames: query.frames)
        return rates.compactMap { rate -> Match? in
            let count = Int(Double(query.frames) * rate), places = self.coarse.frames - count
            guard count > 1, places > 0 else { return nil }
            // The sound on the track's own time.
            let stretched = query.values(at: vDSP.ramp(withInitialValue: 0, increment: Float(1 / rate), count: count))
                .changed { _, values in vDSP.add(-vDSP.mean(values), values) }
            var sum = self.fft.zero
            for (band, spectrum) in zip(stretched.bands, self.spectra) {
                self.fft.addCorrelation(self.fft.forward(band), spectrum, to: &sum)
            }
            let products = self.fft.inverse(sum)[..<places]
            let energies = vDSP.doubleToFloat(vDSP.subtract(self.energy[count ..< count + places], self.energy[..<places]))
            // A quiet part must not win by its small energy.
            let floor = Float(0.1 * typical * rate)
            let norms = vForce.sqrt(vDSP.multiply(
                Float(SoundFeatures.dot(stretched, stretched)), vDSP.threshold(energies, to: floor, with: .clampToThreshold)
            ))
            var scores = vDSP.divide(vDSP.divide(products, Float(4 * self.fft.length)), vDSP.add(1e-6, norms))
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

    /// The best place for `sound` near an expected one, to a fraction of a frame.
    func refine(_ sound: SoundFeatures, near time: Double, rate: Double) -> Match {
        let energy = SoundFeatures.dot(sound, sound), last = time * SoundFeatures.framesPerSecond
        let score = { (rate: Double, lag: Int) -> Double in
            let first = last + Double(lag) - Double(sound.frames - 1) * rate
            let part = self.shape.values(at: vDSP.ramp(withInitialValue: Float(first), increment: Float(rate), count: sound.frames))
            return SoundFeatures.dot(part, sound) / (sqrt(SoundFeatures.dot(part, part) * energy) + 1e-6)
        }
        var best = (score: -Double.infinity, rate: rate, lag: 0)
        for rate in [rate, rate - 0.002, rate + 0.002] {
            for lag in -Self.reach ... Self.reach {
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

    /// The median energy of that many coarse frames in a row.
    private func typicalEnergy(frames: Int) -> Double {
        let places = self.coarse.frames - frames
        guard places > 0 else { return 0 }
        return vDSP.subtract(self.energy[frames ..< frames + places], self.energy[..<places]).sorted()[places / 2]
    }
}
