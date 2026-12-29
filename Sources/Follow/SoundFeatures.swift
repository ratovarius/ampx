import Accelerate

/// Sound as 32 bands of power, 100 frames a second (follow rekordbox spec § How it works, 4).
struct SoundFeatures: Sendable {
    static let sampleRate = 12000.0
    static let framesPerSecond = 100.0
    static let bands = 32
    private static let hop = 120
    private static let window = 1024
    /// Frames of the average that `shape` takes away: 1 s.
    private static let average = 100

    private static let fft = RealFFT(length: window)
    private static let hann = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: window, isHalfWindow: false)
    private static let bank = makeBank()

    /// One after another, `frames` values each.
    private(set) var bands: [[Float]]

    var frames: Int {
        self.bands.first?.count ?? 0
    }

    /// Frame *i* is centred on sample 120 · *i*.
    static func power(_ samples: [Float]) -> SoundFeatures {
        let half = self.window / 2, bins = half + 1
        let padding = [Float](repeating: 0, count: half)
        let padded = padding + samples + padding
        let frames = 1 + samples.count / self.hop
        var bands = [[Float]](repeating: [], count: self.bands)
        // In pieces, to keep the memory small.
        for start in stride(from: 0, to: frames, by: 512) {
            let count = min(512, frames - start)
            var power: [Float] = []
            power.reserveCapacity(count * bins)
            for frame in start ..< start + count {
                let first = frame * self.hop
                let spectrum = self.fft.forward(vDSP.multiply(padded[first ..< first + self.window], self.hann))
                var bin = vDSP.add(vDSP.square(spectrum.real), vDSP.square(spectrum.imaginary))
                let highest = spectrum.imaginary[0]
                bin[0] = spectrum.real[0] * spectrum.real[0]
                power += bin
                power.append(highest * highest)
            }
            var result = [Float](repeating: 0, count: self.bands * count)
            var columns = [Float](repeating: 0, count: power.count)
            vDSP_mtrans(power, 1, &columns, 1, vDSP_Length(bins), vDSP_Length(count))
            vDSP_mmul(self.bank, 1, columns, 1, &result, 1, vDSP_Length(self.bands), vDSP_Length(count), vDSP_Length(bins))
            for band in 0 ..< self.bands {
                bands[band] += result[band * count ..< (band + 1) * count]
            }
        }
        return SoundFeatures(bands: bands)
    }

    /// The logarithm less its 1 s average. The floor follows the loudness, so a quiet recording looks the same.
    func shape() -> SoundFeatures {
        guard self.frames > 0 else { return self }
        let means = vDSP.divide(self.bands.dropFirst().reduce(self.bands[0]) { vDSP.add($0, $1) }, Float(self.bands.count))
        let floor = 0.001 * Self.quantile(0.5, means) + 1e-12
        return SoundFeatures(bands: self.bands.map { band in
            let log = vForce.log(vDSP.add(floor, band))
            return vDSP.subtract(log, Self.movingAverage(log))
        })
    }

    func suffix(frames: Int) -> SoundFeatures {
        SoundFeatures(bands: self.bands.map { Array($0.suffix(frames)) })
    }

    func dropLast(frames: Int) -> SoundFeatures {
        SoundFeatures(bands: self.bands.map { Array($0.dropLast(frames)) })
    }

    /// Half the frames and half the bands, for the search through a whole track.
    func coarse() -> SoundFeatures {
        let even = self.frames / 2 * 2
        let halved = self.bands.map { vDSP.downsample($0[..<even], decimationFactor: 2, filter: [0.5, 0.5]) }
        return SoundFeatures(bands: stride(from: 0, to: halved.count, by: 2).map {
            vDSP.multiply(0.5, vDSP.add(halved[$0], halved[$0 + 1]))
        })
    }

    /// Between frames; before the first and after the last one, that one.
    func values(at positions: [Float]) -> SoundFeatures {
        let clipped = vDSP.clip(positions, to: 0 ... max(Float(self.frames) - 1.001, 0))
        return SoundFeatures(bands: self.bands.map { vDSP.linearInterpolate(elementsOf: $0 + [$0.last ?? 0], using: clipped) })
    }

    func changed(_ change: (_ band: Int, _ values: [Float]) -> [Float]) -> SoundFeatures {
        SoundFeatures(bands: self.bands.enumerated().map { change($0.offset, $0.element) })
    }

    /// The sum of the products of all values.
    static func dot(_ a: SoundFeatures, _ b: SoundFeatures) -> Double {
        zip(a.bands, b.bands).reduce(0) { $0 + Double(vDSP.dot($1.0, $1.1)) }
    }

    /// The value that this share of `values` is under.
    static func quantile(_ share: Double, _ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        var sorted = values
        vDSP.sort(&sorted, sortOrder: .ascending)
        return sorted[min(Int(share * Double(sorted.count)), sorted.count - 1)]
    }

    /// Centred, with the values mirrored at both ends.
    private static func movingAverage(_ values: [Float]) -> [Float] {
        let half = self.average / 2
        let mirror = { (index: Int) -> Int in
            let position = abs(index < 0 ? index + 1 : index) % (2 * values.count)
            return position < values.count ? position : 2 * values.count - 1 - position
        }
        let padded = (-half ..< 0).map { Double(values[mirror($0)]) } + vDSP.floatToDouble(values)
            + (values.count ..< values.count + half - 1).map { Double(values[mirror($0)]) }
        var sums = [Double](repeating: 0, count: values.count)
        vDSP_vswsumD(padded, 1, &sums, 1, vDSP_Length(values.count), vDSP_Length(self.average))
        return vDSP.doubleToFloat(vDSP.divide(sums, Double(self.average)))
    }

    /// Triangles from 40 to 5500 Hz, evenly spaced to the ear, one row for each band.
    private static func makeBank() -> [Float] {
        let mel = { (hertz: Double) in 2595 * log10(1 + hertz / 700) }
        let low = mel(40), step = (mel(5500) - mel(40)) / Double(self.bands + 1)
        let edges = (0 ..< self.bands + 2).map { 700 * (pow(10, (low + Double($0) * step) / 2595) - 1) }
        return (0 ..< self.bands).flatMap { band -> [Float] in
            let row = (0 ... self.window / 2).map { bin -> Double in
                let hertz = Double(bin) * self.sampleRate / Double(self.window)
                let up = (hertz - edges[band]) / (edges[band + 1] - edges[band])
                let down = (edges[band + 2] - hertz) / (edges[band + 2] - edges[band + 1])
                return max(0, min(up, down))
            }
            let sum = row.reduce(0, +)
            return row.map { Float($0 / sum) }
        }
    }
}
