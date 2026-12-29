import Accelerate
import AVFoundation

/// A track's mono envelope: the largest absolute sample of each 1/150 s bin, whole and in three bands.
struct WaveformPeaks: Equatable, Sendable {
    static let perSecond = 150

    let values: [Float]
    /// Below 150 Hz.
    let bass: [Float]
    let mids: [Float]
    /// Above 2.5 kHz.
    let highs: [Float]
    let duration: Double
    /// The track's usual full height: louder bins are rare peaks.
    let level: Float

    static func compute(url: URL) async throws -> WaveformPeaks {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let framesPerBin = max(Int(format.sampleRate) / Self.perSecond, 1)
        let chunk = 65536
        let channels = Int(format.channelCount)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk)),
              var bassFilter = Self.filter([.low(150)], sampleRate: format.sampleRate),
              var midsFilter = Self.filter([.high(150), .low(2500)], sampleRate: format.sampleRate),
              var highsFilter = Self.filter([.high(2500)], sampleRate: format.sampleRate)
        else { return WaveformPeaks(values: [], bass: [], mids: [], highs: [], duration: 0, level: 0) }

        let bins = Int((Double(file.length) / Double(framesPerBin)).rounded(.up))
        var values = [Float](repeating: 0, count: bins)
        var (bass, mids, highs) = (values, values, values)
        var frameIndex = 0
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: AVAudioFrameCount(chunk))
            let count = Int(buffer.frameLength)
            guard let data = buffer.floatChannelData, count > 0 else { break }
            var mono = [Float](repeating: 0, count: count)
            for channel in 0 ..< channels {
                let samples = UnsafeBufferPointer(start: data[channel], count: count)
                Self.addPeaks(of: samples, from: frameIndex, framesPerBin: framesPerBin, to: &values)
                vDSP.add(mono, samples, result: &mono)
            }
            vDSP.divide(mono, Float(channels), result: &mono)
            func add(_ band: [Float], to bins: inout [Float]) {
                band.withUnsafeBufferPointer { Self.addPeaks(of: $0, from: frameIndex, framesPerBin: framesPerBin, to: &bins) }
            }
            add(bassFilter.apply(input: mono), to: &bass)
            add(midsFilter.apply(input: mono), to: &mids)
            add(highsFilter.apply(input: mono), to: &highs)
            frameIndex += count
        }
        let sorted = values.sorted()
        return WaveformPeaks(
            values: values,
            bass: bass,
            mids: mids,
            highs: highs,
            duration: Double(file.length) / format.sampleRate,
            level: sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count - 1) * 0.995)]
        )
    }

    private static func addPeaks(of samples: UnsafeBufferPointer<Float>, from frame: Int, framesPerBin: Int, to bins: inout [Float]) {
        var offset = 0
        while offset < samples.count {
            let bin = (frame + offset) / framesPerBin
            let count = min(framesPerBin - (frame + offset) % framesPerBin, samples.count - offset)
            guard bin < bins.count else { return }
            bins[bin] = max(bins[bin], vDSP.maximumMagnitude(samples[offset ..< offset + count]))
            offset += count
        }
    }

    private enum Pass {
        case low(Double), high(Double)
    }

    /// Fourth-order Butterworth filters in a row, each as two sections of b0, b1, b2, a1, a2.
    private static func filter(_ passes: [Pass], sampleRate: Double) -> vDSP.Biquad<Float>? {
        let coefficients = passes.flatMap { pass in
            [0.5412, 1.3066].flatMap { q -> [Double] in
                let (frequency, sign) = switch pass {
                case let .low(frequency): (frequency, -1.0)
                case let .high(frequency): (frequency, 1.0)
                }
                let omega = 2 * Double.pi * frequency / sampleRate
                let alpha = sin(omega) / (2 * q)
                let a0 = 1 + alpha
                let b1 = -sign * (1 + sign * cos(omega)) / a0
                return [abs(b1) / 2, b1, abs(b1) / 2, -2 * cos(omega) / a0, (1 - alpha) / a0]
            }
        }
        return vDSP.Biquad(coefficients: coefficients, channelCount: 1, sectionCount: vDSP_Length(passes.count * 2), ofType: Float.self)
    }

    /// The largest peaks in each of `count` equal spans between `from` and `to`.
    func columns(from start: Double, to end: Double, count: Int) -> [WaveformColumn] {
        guard self.level > 0 else { return [] }
        let (whole, bass, mids, highs) = (
            Self.slice(self.values, from: start, to: end, columns: count), Self.slice(self.bass, from: start, to: end, columns: count),
            Self.slice(self.mids, from: start, to: end, columns: count), Self.slice(self.highs, from: start, to: end, columns: count)
        )
        return whole.indices.map {
            WaveformColumn(
                whole: whole[$0] / self.level, bass: bass[$0] / self.level, mids: mids[$0] / self.level, highs: highs[$0] / self.level
            )
        }
    }

    private static func slice(_ bins: [Float], from start: Double, to end: Double, columns: Int) -> [Float] {
        guard columns > 0, end > start else { return [] }
        let span = (end - start) / Double(columns)
        return (0 ..< columns).map { column in
            let first = Int(((start + Double(column) * span) * Double(Self.perSecond)).rounded(.down))
            let last = Int(((start + Double(column + 1) * span) * Double(Self.perSecond)).rounded(.up))
            let lower = min(max(first, 0), bins.count)
            let upper = min(max(last, first + 1, lower), bins.count)
            return lower < upper ? vDSP.maximum(bins[lower ..< upper]) : 0
        }
    }
}

/// One column of a drawn waveform, in parts of the track's usual full height.
struct WaveformColumn: Equatable, Sendable {
    let whole: Float
    let bass: Float
    let mids: Float
    let highs: Float

    /// Half heights from the outside in, 0…1; each is at most the one before.
    func heights(bassIsCut: Bool) -> (edge: Float, shade: Float, core: Float) {
        let mids = self.mids * 0.72
        let edge = min(bassIsCut ? max(mids, self.highs) : self.whole, 1)
        let shade = min(bassIsCut ? mids : max(self.bass * 0.75, mids), edge)
        return (edge, shade, bassIsCut ? 0 : min(self.bass * 0.62, shade))
    }
}
