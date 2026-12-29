import Accelerate

/// A real FFT of one length. The spectrum is packed as vDSP does: bin 0 holds the constant and the highest frequency.
final class RealFFT: @unchecked Sendable {
    struct Spectrum: Sendable {
        var real, imaginary: [Float]
    }

    let length: Int
    private let log2: vDSP_Length
    /// Never changes after `init`, and vDSP allows its use from several threads. That makes this class Sendable.
    private let setup: FFTSetup

    /// `length` is a power of two.
    init(length: Int) {
        self.length = length
        self.log2 = vDSP_Length(length.trailingZeroBitCount)
        guard length.nonzeroBitCount == 1, let setup = vDSP_create_fftsetup(self.log2, FFTRadix(kFFTRadix2)) else {
            preconditionFailure("No FFT of length \(length)")
        }
        self.setup = setup
    }

    deinit {
        vDSP_destroy_fftsetup(self.setup)
    }

    var zero: Spectrum {
        Spectrum(real: [Float](repeating: 0, count: self.length / 2), imaginary: [Float](repeating: 0, count: self.length / 2))
    }

    /// Twice the spectrum of `values`, filled up with zeros.
    func forward(_ values: [Float]) -> Spectrum {
        let padded = values + [Float](repeating: 0, count: self.length - values.count)
        var result = self.zero
        self.withSplit(&result) { split in
            padded.withUnsafeBytes { bytes in
                guard let pairs = bytes.bindMemory(to: DSPComplex.self).baseAddress else { return }
                vDSP_ctoz(pairs, 2, &split, 1, vDSP_Length(self.length / 2))
            }
            vDSP_fft_zrip(self.setup, &split, 1, self.log2, FFTDirection(FFT_FORWARD))
        }
        return result
    }

    /// The values whose `forward` spectrum this is, times `2 * length`.
    func inverse(_ spectrum: Spectrum) -> [Float] {
        var spectrum = spectrum
        var result = [Float](repeating: 0, count: self.length)
        self.withSplit(&spectrum) { split in
            vDSP_fft_zrip(self.setup, &split, 1, self.log2, FFTDirection(FFT_INVERSE))
            result.withUnsafeMutableBytes { bytes in
                guard let pairs = bytes.bindMemory(to: DSPComplex.self).baseAddress else { return }
                vDSP_ztoc(&split, 1, pairs, 2, vDSP_Length(self.length / 2))
            }
        }
        return result
    }

    private func withSplit(_ spectrum: inout Spectrum, _ body: (inout DSPSplitComplex) -> Void) {
        spectrum.real.withUnsafeMutableBufferPointer { real in
            spectrum.imaginary.withUnsafeMutableBufferPointer { imaginary in
                guard let real = real.baseAddress, let imaginary = imaginary.baseAddress else { return }
                var split = DSPSplitComplex(realp: real, imagp: imaginary)
                body(&split)
            }
        }
    }

    /// Adds `b` times the conjugate of `a` to `sum`: in time, how well `a` fits `b` at each shift.
    func addCorrelation(_ a: Spectrum, _ b: Spectrum, to sum: inout Spectrum) {
        let constant = sum.real[0] + a.real[0] * b.real[0], highest = sum.imaginary[0] + a.imaginary[0] * b.imaginary[0]
        self.withSplit(&sum) { sum in
            Self.withSplit(a) { a in
                Self.withSplit(b) { b in
                    var a = a, b = b, before = sum
                    vDSP_zvcma(&a, 1, &b, 1, &before, 1, &sum, 1, vDSP_Length(self.length / 2))
                }
            }
        }
        sum.real[0] = constant
        sum.imaginary[0] = highest
    }

    /// Only for reading: vDSP's type has no constant version.
    private static func withSplit(_ spectrum: Spectrum, _ body: (DSPSplitComplex) -> Void) {
        spectrum.real.withUnsafeBufferPointer { real in
            spectrum.imaginary.withUnsafeBufferPointer { imaginary in
                guard let real = real.baseAddress, let imaginary = imaginary.baseAddress else { return }
                body(DSPSplitComplex(realp: UnsafeMutablePointer(mutating: real), imagp: UnsafeMutablePointer(mutating: imaginary)))
            }
        }
    }
}
