import Accelerate
import Foundation

/// A made-up song: a kick on each beat and two random notes on each sixteenth, so no two bars are the same unless
/// `repeats` says so. It can play at another speed with its pitch kept, as a deck with key lock does.
struct SoundTestSong {
    static let sampleRate = 12000.0
    private static let noteLength = 0.25

    let seed: UInt64
    var bpm = 140.0
    var seconds = 180.0
    /// The song is this many bars, over and over.
    var repeats: Int?

    private var step: Double {
        15 / self.bpm
    }

    /// The song from `start` seconds in, for `length` seconds of playback.
    func play(from start: Double = 0, seconds length: Double, rate: Double = 1, gain: Float = 1, keyLock: Bool = true) -> [Float] {
        var sound = [Float](repeating: 0, count: Int(length * Self.sampleRate))
        let first = max(0, Int(((start - Self.noteLength * rate) / self.step).rounded(.down)))
        let last = Int((min(start + length * rate, self.seconds) / self.step).rounded(.up))
        for index in first ..< max(first, last) {
            let time = (Double(index) * self.step - start) / rate
            let pitch = keyLock ? 1 : rate
            let part = self.repeats.map { index % ($0 * 16) } ?? index
            if index.isMultiple(of: 4) {
                Self.add(frequency: 55 * pitch, amplitude: 0.5, decay: 0.07, at: time, to: &sound)
            }
            for voice in 0 ..< 2 {
                let random = self.random(UInt64(part * 2 + voice))
                let frequency = 150 * pow(2, Double(random % 54) / 12), amplitude = 0.05 + Double(random >> 32 % 100) / 500
                Self.add(frequency: frequency * pitch, amplitude: amplitude, decay: 0.05, at: time, to: &sound)
            }
        }
        return vDSP.multiply(gain, sound)
    }

    /// SplitMix64.
    private func random(_ index: UInt64) -> UInt64 {
        var value = (self.seed &* 1_000_003 &+ index &+ 1) &* 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    private static func add(frequency: Double, amplitude: Double, decay: Double, at time: Double, to sound: inout [Float]) {
        let start = Int((time * self.sampleRate).rounded(.up)), end = Int((time + self.noteLength) * self.sampleRate)
        let range = max(0, start) ..< min(sound.count, max(end, 0))
        guard !range.isEmpty, range.lowerBound < range.upperBound else { return }
        let offset = Double(range.lowerBound) / self.sampleRate - time
        let ramp = { (from: Double, by: Double) in
            vDSP.ramp(withInitialValue: Float(from), increment: Float(by), count: range.count)
        }
        let angle = 2 * Double.pi * frequency
        let wave = vForce.sin(ramp((angle * offset).truncatingRemainder(dividingBy: 2 * .pi), angle / self.sampleRate))
        let envelope = vForce.exp(ramp(-offset / decay + log(amplitude), -1 / decay / self.sampleRate))
        sound.withUnsafeMutableBufferPointer { sound in
            var part = UnsafeMutableBufferPointer(rebasing: sound[range])
            vDSP.add(part, vDSP.multiply(wave, envelope), result: &part)
        }
    }

    static func noise(seconds: Double, seed: UInt64) -> [Float] {
        let source = SoundTestSong(seed: seed)
        return (0 ..< Int(seconds * self.sampleRate)).map { Float(source.random(UInt64($0)) % 20001) / 50000 - 0.2 }
    }
}
