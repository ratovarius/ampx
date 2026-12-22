import Accelerate
import AVFoundation

/// A track's mono envelope: the largest absolute sample of each 1/150 s bin, whole and below 150 Hz.
struct WaveformPeaks: Sendable {
    static let perSecond = 150

    let values: [Float]
    let bass: [Float]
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
              var lowPass = vDSP.Biquad(
                  coefficients: Self.lowPass(sampleRate: format.sampleRate), channelCount: 1, sectionCount: 2, ofType: Float.self
              )
        else { return WaveformPeaks(values: [], bass: [], duration: 0, level: 0) }

        let bins = Int((Double(file.length) / Double(framesPerBin)).rounded(.up))
        var values = [Float](repeating: 0, count: bins)
        var bass = values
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
            let low = lowPass.apply(input: mono)
            low.withUnsafeBufferPointer { Self.addPeaks(of: $0, from: frameIndex, framesPerBin: framesPerBin, to: &bass) }
            frameIndex += count
        }
        let sorted = values.sorted()
        return WaveformPeaks(
            values: values,
            bass: bass,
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

    /// A fourth-order Butterworth low-pass at 150 Hz, as two sections of b0, b1, b2, a1, a2.
    private static func lowPass(sampleRate: Double) -> [Double] {
        let omega = 2 * Double.pi * 150 / sampleRate
        return [0.5412, 1.3066].flatMap { q -> [Double] in
            let alpha = sin(omega) / (2 * q)
            let a0 = 1 + alpha
            let b1 = (1 - cos(omega)) / a0
            return [b1 / 2, b1, b1 / 2, -2 * cos(omega) / a0, (1 - alpha) / a0]
        }
    }

    func peak(at time: Double) -> Float {
        let bin = Int(time * Double(Self.perSecond))
        return self.values.indices.contains(bin) ? self.values[bin] : 0
    }

    /// The largest peak in each of `columns` equal spans between `from` and `to`.
    func slice(from start: Double, to end: Double, columns: Int) -> [Float] {
        Self.slice(self.values, from: start, to: end, columns: columns)
    }

    func bassSlice(from start: Double, to end: Double, columns: Int) -> [Float] {
        Self.slice(self.bass, from: start, to: end, columns: columns)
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
