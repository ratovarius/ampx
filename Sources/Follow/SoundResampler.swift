import Accelerate
import AVFoundation
import os

/// Turns sound into mono at 12 kHz, piece by piece. The same for rekordbox's output and for the files it plays.
struct SoundResampler {
    private let converter: AVAudioConverter
    private let from, to: AVAudioFormat

    init?(sampleRate: Double) {
        guard let from = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let to = AVAudioFormat(standardFormatWithSampleRate: SoundFeatures.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: from, to: to)
        else { return nil }
        self.converter = converter
        self.from = from
        self.to = to
    }

    /// The mean of `channels`, which are equally long.
    static func mono(_ channels: [UnsafeBufferPointer<Float>]) -> [Float] {
        guard let first = channels.first else { return [] }
        let sum = channels.dropFirst().reduce(Array(first)) { vDSP.add($0, $1) }
        return vDSP.divide(sum, Float(channels.count))
    }

    /// What is ready after `mono`. Some of it comes with the next piece, or with the end.
    func convert(_ mono: [Float], isLast: Bool = false) -> [Float] {
        let input = AVAudioPCMBuffer(pcmFormat: self.from, frameCapacity: AVAudioFrameCount(max(mono.count, 1)))
        let capacity = Int(Double(mono.count) * self.to.sampleRate / self.from.sampleRate) + 4096
        guard let input, let data = input.floatChannelData,
              let output = AVAudioPCMBuffer(pcmFormat: self.to, frameCapacity: AVAudioFrameCount(capacity))
        else { return [] }
        mono.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress ?? UnsafePointer(data[0]), count: mono.count) }
        input.frameLength = AVAudioFrameCount(mono.count)
        // Taken once. The converter calls the block before `convert` returns.
        let next = OSAllocatedUnfairLock<AVAudioPCMBuffer?>(uncheckedState: mono.isEmpty ? nil : input)
        self.converter.convert(to: output, error: nil) { _, status in
            let buffer = next.withLockUnchecked { waiting in
                defer { waiting = nil }
                return waiting
            }
            status.pointee = buffer != nil ? .haveData : isLast ? .endOfStream : .noDataNow
            return buffer
        }
        guard let result = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: result[0], count: Int(output.frameLength)))
    }
}
