import AVFoundation

/// A track's mono peak envelope for the DECKS screen: the largest absolute sample of each 1/150 s bin.
struct WaveformPeaks: Sendable {
    static let perSecond = 150

    let values: [Float]
    let duration: Double

    nonisolated static func compute(url: URL) async throws -> WaveformPeaks {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let framesPerBin = max(Int(format.sampleRate) / Self.perSecond, 1)
        let chunk: AVAudioFrameCount = 65536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            return WaveformPeaks(values: [], duration: 0)
        }
        var values = [Float](repeating: 0, count: Int((Double(file.length) / Double(framesPerBin)).rounded(.up)))
        var frameIndex = 0
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: chunk)
            guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { break }
            for frame in 0 ..< Int(buffer.frameLength) {
                var peak: Float = 0
                for channel in 0 ..< Int(format.channelCount) {
                    peak = max(peak, abs(data[channel][frame]))
                }
                let bin = (frameIndex + frame) / framesPerBin
                if bin < values.count, peak > values[bin] {
                    values[bin] = peak
                }
            }
            frameIndex += Int(buffer.frameLength)
        }
        return WaveformPeaks(values: values, duration: Double(file.length) / format.sampleRate)
    }

    func peak(at time: Double) -> Float {
        let bin = Int(time * Double(Self.perSecond))
        return self.values.indices.contains(bin) ? self.values[bin] : 0
    }

    /// The largest peak in each of `columns` equal spans between `from` and `to`.
    func slice(from start: Double, to end: Double, columns: Int) -> [Float] {
        guard columns > 0, end > start else { return [] }
        let span = (end - start) / Double(columns)
        return (0 ..< columns).map { column in
            let first = Int(((start + Double(column) * span) * Double(Self.perSecond)).rounded(.down))
            let last = Int(((start + Double(column + 1) * span) * Double(Self.perSecond)).rounded(.up))
            let lower = min(max(first, 0), self.values.count)
            let upper = min(max(last, first + 1, lower), self.values.count)
            return lower < upper ? self.values[lower ..< upper].max() ?? 0 : 0
        }
    }
}
