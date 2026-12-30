import Accelerate
import CoreAudio

/// The last 8 s of the first two channels, mono at 12 kHz.
struct SoundRing {
    private static let capacity = Int(TrackFollower.window * SoundFeatures.sampleRate)

    private var samples: [Float] = []
    private var resampler: SoundResampler?
    private var sampleRate = 0.0
    /// The host time after the last buffer.
    private var end = 0.0
    /// Seconds in the resampler that didn't come out yet.
    private var waiting = 0.0

    /// The host time is the one just after the last sample. Nil before the first sound.
    var latest: (samples: [Float], host: Double)? {
        self.samples.isEmpty ? nil : (self.samples.suffix(Self.capacity), self.end - self.waiting)
    }

    /// Takes Float32, interleaved or not. `host`: seconds, of the first frame.
    mutating func append(_ buffers: UnsafeMutableAudioBufferListPointer, sampleRate: Double, host: Double) {
        let channels = buffers.flatMap { buffer -> [(start: UnsafePointer<Float>, stride: Int, frames: Int)] in
            let stride = Int(buffer.mNumberChannels)
            guard stride > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return [] }
            let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / stride
            return (0 ..< stride).map { (UnsafePointer(data + $0), stride, frames) }
        }
        guard let left = channels.first, left.frames > 0 else { return }
        let right = channels.dropFirst().first ?? left
        if self.resampler == nil || sampleRate != self.sampleRate || abs(host - self.end) > 0.1 {
            self.samples = []
            self.waiting = 0
            self.sampleRate = sampleRate
            self.resampler = SoundResampler(sampleRate: sampleRate)
        }
        var mono = [Float](repeating: 0, count: left.frames)
        var half: Float = 0.5
        vDSP_vasm(left.start, left.stride, right.start, right.stride, &half, &mono, 1, vDSP_Length(left.frames))
        let new = self.resampler?.convert(mono) ?? []
        let duration = Double(left.frames) / sampleRate
        self.samples += new
        self.waiting += duration - Double(new.count) / SoundFeatures.sampleRate
        self.end = host + duration
        // Not at every buffer: it moves all that stays.
        if self.samples.count > 2 * Self.capacity {
            self.samples.removeFirst(self.samples.count - Self.capacity)
        }
    }
}
