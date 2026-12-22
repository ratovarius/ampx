import AVFoundation

/// A short click on every beat from 0 s, so a test can hear where a deck's beats land.
enum ClickTrack {
    static func write(_ url: URL, bpm: Double, seconds: Double) throws -> URL {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: self.buffer(bpm: bpm, seconds: seconds))
        return url
    }

    static func buffer(bpm: Double, seconds: Double) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let frames = Int(44100 * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0 ..< 2 {
            let samples = buffer.floatChannelData![channel]
            samples.update(repeating: 0, count: frames)
            for start in stride(from: 0, to: Double(frames - 60), by: 60 / bpm * 44100) {
                for offset in 0 ..< 60 {
                    samples[Int(start.rounded()) + offset] = Float(0.9 * sin(Double(offset) * 0.4))
                }
            }
        }
        return buffer
    }
}

/// The clicks two decks play, in output frames.
final class ClickRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var clicks: [[Int64]] = [[], []]
    private var sampleRate = 44100.0

    func add(deck: Int, _ buffer: AVAudioPCMBuffer, channel: Int = 0, at start: Int64) {
        guard let samples = buffer.floatChannelData?[channel] else { return }
        self.lock.withLock {
            self.sampleRate = buffer.format.sampleRate
            for index in 0 ..< Int(buffer.frameLength) where abs(samples[index]) > 0.15 {
                let frame = start + Int64(index)
                if frame - (self.clicks[deck].last ?? .min / 2) > 8000 {
                    self.clicks[deck].append(frame)
                }
            }
        }
    }

    /// Seconds from each of deck 0's clicks to deck 1's nearest, where one is within 100 ms.
    func gaps() -> [Double] {
        self.lock.withLock {
            self.clicks[0].compactMap { click in
                self.clicks[1].map { Double($0 - click) / self.sampleRate }.min { abs($0) < abs($1) }
            }.filter { abs($0) < 0.1 }
        }
    }
}
