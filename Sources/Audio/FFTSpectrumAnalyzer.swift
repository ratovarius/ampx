import Accelerate
@preconcurrency import AVFoundation
import Foundation
import os
import Synchronization

final class FFTSpectrumAnalyzer: @unchecked Sendable {
    let bandCount: Int
    private let fftSize: Int
    private let hopSize: Int
    private let fft: WindowedFFT
    /// The lowest bands are narrower than one bin of `fft`, so several of them would read the same
    /// bin. They get this longer window; the others keep the short one, which follows transients.
    private let bassFFT: WindowedFFT
    private var bandMappings: [BandMapping] = []
    private var lastSampleRate: Float = 0
    private let processingQueue = DispatchQueue(label: "com.ampx.fft", qos: .userInteractive)
    private let tapStaging = TapPCMStaging()
    private let processingSignal: DispatchSourceUserDataAdd
    private let miniGeneration = Atomic<UInt64>(0)
    private let miniResetLock = OSAllocatedUnfairLock()
    private var streamGeneration: UInt64 = .max
    private var streamRate: Double = 0

    private var windowRing: [Float]
    /// `windowRing` in time order; reused so a hop allocates nothing.
    private var recentSamples: [Float]
    private var ringWriteIndex = 0
    private var samplesUntilFFT = 0

    var onSpectrumUpdate: (@Sendable ([Float]) -> Void)?
    var onWaveformUpdate: (@Sendable ([Float], [Float]) -> Void)?
    var onAnalysisUpdate: (@Sendable (_ bands: [Float], _ left: [Float], _ right: [Float]) -> Void)?
    /// The full linear FFT magnitude spectrum for one hop (`fftSize / 2` bins), quantized
    /// to bytes with the same dB window `AnalyserNode.getByteFrequencyData` uses. Unlike
    /// `spectrum`'s 32 log-spaced bands, bin `i` here sits at a fixed `i * sampleRate / 2 /
    /// count` — required by consumers (e.g. ENTHEA) that index bins linearly or diff
    /// adjacent bins for spectral flux. No smoothing is applied.
    var onRawBins: (@Sendable (_ bins: [UInt8], _ sampleRate: Double) -> Void)?
    /// All FFT hop-frames computed from one audio buffer, plus how long that buffer
    /// spans in seconds, so the consumer can play the frames out across the buffer's
    /// duration instead of showing only the last hop (which steps at the tap rate).
    var onSpectrumFrames: (@Sendable (_ frames: [[Float]], _ batchDuration: Double) -> Void)?
    let waveformChunkSize: Int

    init(
        bandCount: Int = AudioFeatures.spectrumBandCount,
        fftSize: Int = AudioFeatures.fftSize,
        hopSize: Int = AudioFeatures.fftHopSize,
        waveformChunkSize: Int = 32
    ) {
        self.bandCount = bandCount
        self.fftSize = fftSize
        self.hopSize = max(1, min(hopSize, fftSize))
        self.waveformChunkSize = waveformChunkSize
        self.fft = WindowedFFT(size: fftSize)
        self.bassFFT = WindowedFFT(size: max(fftSize, AudioFeatures.bassFFTSize))
        self.windowRing = [Float](repeating: 0, count: self.bassFFT.size)
        self.recentSamples = self.windowRing
        self.processingSignal = DispatchSource.makeUserDataAddSource(queue: self.processingQueue)
        self.prepareBandMappings(sampleRate: 44100)
        self.processingSignal.setEventHandler { [weak self] in self?.processCapturedTap() }
        self.processingSignal.resume()
    }

    deinit {
        self.processingSignal.cancel()
    }

    func installTap(on node: AVAudioNode) {
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }
        self.resetMiniAnalysis()

        node.installTap(onBus: 0, bufferSize: AVAudioFrameCount(self.hopSize), format: format) { [weak self] buffer, _ in
            guard let self else { return }
            // Preallocated, nonblocking capture. The reusable dispatch source coalesces
            // wakeups; no per-callback closure or unbounded queued analysis tasks.
            if self.tapStaging.capture(buffer, generation: self.miniGeneration.load(ordering: .acquiring)) {
                self.processingSignal.add(data: 1)
            }
        }
    }

    func removeTap(from node: AVAudioNode) {
        node.removeTap(onBus: 0)
    }

    func resetMiniAnalysis() {
        // Resets may originate on the main actor or audio control queue. Serialize
        // the pair so an older reset cannot store its epoch after a newer reset.
        // The audio callback only performs the atomic load; it never takes this lock.
        self.miniResetLock.lock()
        defer { self.miniResetLock.unlock() }
        let generation = AudioFeatureBus.shared.miniTimeline.reset()
        self.miniGeneration.store(generation, ordering: .releasing)
    }

    private func processCapturedTap() {
        guard let batch = self.tapStaging.take(),
              batch.generation == self.miniGeneration.load(ordering: .acquiring) else { return }
        let copy = batch.pcm
        if batch.discontinuity || self.streamGeneration != batch.generation
            || self.streamRate != copy.format.sampleRate
        {
            self.windowRing = [Float](repeating: 0, count: self.bassFFT.size)
            self.ringWriteIndex = 0
            self.samplesUntilFFT = 0
            self.streamGeneration = batch.generation
            self.streamRate = copy.format.sampleRate
        }
        AudioFeatureBus.shared.waveformRing.append(pcm: copy)
        // Per-buffer FFT analysis cost + cadence: visible in Instruments' os_signpost
        // track under the "Audio" category.
        let analysisSignpost = Instrumentation.audio.beginInterval("fftAnalyze")
        defer { Instrumentation.audio.endInterval("fftAnalyze", analysisSignpost) }
        let waveform = self.extractWaveformSamples(from: copy, sampleCount: self.waveformChunkSize)
        var frames: [[Float]] = []
        var hopOffsets: [Int] = []
        let bands: [Float]
        if let streamed = self.analyzeStreaming(copy, onHop: { hopBands, offset in
            frames.append(hopBands)
            hopOffsets.append(offset)
            self.onSpectrumUpdate?(hopBands)
        }) {
            bands = streamed
        } else {
            bands = self.analyze(copy)
            frames.append(bands)
            hopOffsets.append(Int(copy.frameLength))
            self.onSpectrumUpdate?(bands)
        }
        let sampleRate = copy.format.sampleRate
        let batchDuration = sampleRate > 0 ? Double(copy.frameLength) / sampleRate : 0
        AudioFeatureBus.shared.miniTimeline.publish(
            pcm: copy, spectrumFrames: frames, hopOffsets: hopOffsets,
            arrivalTime: batch.arrivalTime, generation: batch.generation,
            discontinuity: batch.discontinuity
        )
        self.onSpectrumFrames?(frames, batchDuration)
        self.onAnalysisUpdate?(bands, waveform.left, waveform.right)
        self.onWaveformUpdate?(waveform.left, waveform.right)
    }

    /// Exercises the tap processing path without installing an AVAudioNode tap.
    func processBufferForTests(_ buffer: AVAudioPCMBuffer) {
        self.tapStaging.capture(buffer, generation: self.miniGeneration.load(ordering: .acquiring))
        let done = DispatchSemaphore(value: 0)
        self.processingQueue.async {
            self.processCapturedTap()
            done.signal()
        }
        done.wait()
    }

    private struct BandMapping {
        var bins: Range<Int>
        var usesBassFFT: Bool
        var tiltDecibels: Float
    }

    /// Lifts the treble and lowers the bass around 1 kHz. Untilted, bass pins the meter and the top
    /// bands barely move; 3 dB per octave kept typical tracks balanced with the bass slightly ahead.
    private static let tiltPerOctave: Float = 3

    private func prepareBandMappings(sampleRate: Float) {
        let minFreq: Float = 60
        let maxFreq = max(minFreq + 1, sampleRate * 0.5)
        self.bandMappings = (0 ..< self.bandCount).map { band in
            let t0 = Float(band) / Float(self.bandCount)
            let t1 = Float(band + 1) / Float(self.bandCount)
            let f0 = minFreq * pow(maxFreq / minFreq, t0)
            let f1 = minFreq * pow(maxFreq / minFreq, t1)
            let usesBassFFT = f1 - f0 < sampleRate / Float(self.fft.size)
            let size = usesBassFFT ? self.bassFFT.size : self.fft.size
            let bin0 = max(1, Int((f0 * Float(size) / sampleRate).rounded()))
            let bin1 = max(bin0 + 1, Int((f1 * Float(size) / sampleRate).rounded()))
            return BandMapping(
                bins: bin0 ..< min(bin1, size / 2),
                usesBassFFT: usesBassFFT,
                tiltDecibels: Self.tiltPerOctave * log2((f0 * f1).squareRoot() / 1000)
            )
        }
        self.lastSampleRate = sampleRate
    }

    /// Single-window analysis of the buffer's most recent samples, for tests and short buffers.
    func analyze(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let mono = self.makeMonoSamples(from: buffer) else {
            return Array(repeating: 0, count: self.bandCount)
        }
        let recent = mono.suffix(self.bassFFT.size)
        let shortCount = min(recent.count, self.fftSize)
        // Short buffers are followed by silence in the short window, as before.
        self.fft.transform(recent.suffix(shortCount) + [Float](repeating: 0, count: self.fftSize - shortCount))
        self.bassFFT.transform([Float](repeating: 0, count: self.bassFFT.size - recent.count) + recent)
        return self.bands(sampleRate: Float(buffer.format.sampleRate))
    }

    private func analyzeStreaming(
        _ buffer: AVAudioPCMBuffer,
        onHop: (([Float], Int) -> Void)? = nil
    ) -> [Float]? {
        guard let mono = self.makeMonoSamples(from: buffer) else { return nil }

        var latestBands: [Float]?
        for (index, sample) in mono.enumerated() {
            self.windowRing[self.ringWriteIndex] = sample
            self.ringWriteIndex = (self.ringWriteIndex + 1) % self.windowRing.count
            self.samplesUntilFFT += 1

            if self.samplesUntilFFT >= self.hopSize {
                self.samplesUntilFFT = 0
                let older = self.windowRing.count - self.ringWriteIndex
                self.recentSamples.replaceSubrange(..<older, with: self.windowRing[self.ringWriteIndex...])
                self.recentSamples.replaceSubrange(older..., with: self.windowRing[..<self.ringWriteIndex])
                self.bassFFT.transform(self.recentSamples[...])
                self.fft.transform(self.recentSamples.suffix(self.fftSize))
                let bands = self.bands(sampleRate: Float(buffer.format.sampleRate))
                latestBands = bands
                onHop?(bands, index + 1)
            }
        }
        return latestBands
    }

    private func makeMonoSamples(from buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let channelData = buffer.floatChannelData else { return nil }

        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return nil }

        let channels = Int(buffer.format.channelCount)
        if channels == 1 {
            return Array(UnsafeBufferPointer(start: channelData[0], count: frameLength))
        }

        var mono = [Float](repeating: 0, count: frameLength)
        for index in 0 ..< frameLength {
            var sum: Float = 0
            for channel in 0 ..< channels {
                sum += channelData[channel][index]
            }
            mono[index] = sum / Float(channels)
        }
        return mono
    }

    /// Reads the bands from the latest transform of both windows.
    private func bands(sampleRate: Float) -> [Float] {
        if abs(sampleRate - self.lastSampleRate) > 1 {
            self.prepareBandMappings(sampleRate: sampleRate)
        }

        let bands = self.bandMappings.map { mapping in
            // A long-window bin holds a quarter of the noise power of a short one, so bass bands add
            // their bins up; taking the peak would leave a step where the two windows meet.
            let power = mapping.usesBassFFT
                ? self.bassFFT.powers[mapping.bins].reduce(0, +)
                : self.fft.powers[mapping.bins].max() ?? 0
            return self.normalizedMagnitude(power, tiltDecibels: mapping.tiltDecibels)
        }

        if let onRawBins {
            onRawBins(self.fft.powers.map(self.quantizedByte), Double(sampleRate))
        }

        return bands
    }

    func extractWaveformSamples(from buffer: AVAudioPCMBuffer, sampleCount: Int) -> (left: [Float], right: [Float]) {
        self.extractRecentWaveformSamples(from: buffer, sampleCount: sampleCount)
    }

    /// Uses the most recent frames so the scope reacts immediately to the audio tap.
    func extractRecentWaveformSamples(from buffer: AVAudioPCMBuffer, sampleCount: Int) -> (left: [Float], right: [Float]) {
        guard let channelData = buffer.floatChannelData else {
            return ([], [])
        }

        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0, sampleCount > 0 else {
            return ([], [])
        }

        let channels = Int(buffer.format.channelCount)
        var left = [Float](repeating: 0, count: sampleCount)
        var right = [Float](repeating: 0, count: sampleCount)

        let available = min(frameLength, sampleCount)
        let start = frameLength - available

        for index in 0 ..< available {
            let frame = start + index
            if channels == 1 {
                let sample = channelData[0][frame]
                left[index + (sampleCount - available)] = sample
                right[index + (sampleCount - available)] = sample
            } else {
                left[index + (sampleCount - available)] = channelData[0][frame]
                right[index + (sampleCount - available)] = channelData[1][frame]
            }
        }

        return (left, right)
    }

    func extractAveragedWaveformSamples(from buffer: AVAudioPCMBuffer, sampleCount: Int) -> (left: [Float], right: [Float]) {
        guard let channelData = buffer.floatChannelData else {
            return ([], [])
        }

        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0, sampleCount > 0 else {
            return ([], [])
        }

        let channels = Int(buffer.format.channelCount)
        var left = [Float](repeating: 0, count: sampleCount)
        var right = [Float](repeating: 0, count: sampleCount)

        for index in 0 ..< sampleCount {
            let start = (index * frameLength) / sampleCount
            let end = min(frameLength, ((index + 1) * frameLength) / sampleCount)
            guard end > start else { continue }

            var leftSum: Float = 0
            var rightSum: Float = 0
            let sampleSpan = Float(end - start)

            if channels == 1 {
                for frame in start ..< end {
                    let sample = channelData[0][frame]
                    leftSum += sample
                    rightSum += sample
                }
            } else {
                for frame in start ..< end {
                    leftSum += channelData[0][frame]
                    rightSum += channelData[1][frame]
                }
            }

            left[index] = leftSum / sampleSpan
            right[index] = rightSum / sampleSpan
        }

        return (left, right)
    }

    private func normalizedMagnitude(_ power: Float, tiltDecibels: Float) -> Float {
        guard power > 0 else { return 0 }
        let decibels = 10 * log10(power) + tiltDecibels
        let floor: Float = -72
        let ceiling: Float = 0
        let clamped = min(max(decibels, floor), ceiling)
        return (clamped - floor) / (ceiling - floor)
    }

    /// Quantizes a raw squared-magnitude FFT bin to a byte using the same dB window
    /// (`minDecibels` −100, `maxDecibels` −30) that `AnalyserNode.getByteFrequencyData`
    /// uses by default, so downstream consumers built against that Web Audio API shape
    /// need no rescaling. `WindowedFFT.powers` puts 0 dB at full digital scale, the same
    /// reference point `minDecibels`/`maxDecibels` assume.
    private func quantizedByte(_ power: Float) -> UInt8 {
        guard power > 0 else { return 0 }
        let decibels = 10 * log10(power)
        let minDecibels: Float = -100
        let maxDecibels: Float = -30
        let clamped = min(max(decibels, minDecibels), maxDecibels)
        let normalized = (clamped - minDecibels) / (maxDecibels - minDecibels)
        return UInt8((normalized * 255).rounded().clamped(to: 0 ... 255))
    }
}

/// A Hann-windowed real FFT with reusable buffers, touched only on the analyzer's serial queue.
private final class WindowedFFT {
    let size: Int
    /// Bin powers of the last transform, scaled so a full-scale, bin-aligned sinusoid reads 1. The
    /// scale is `windowSum^2` for vDSP's real-packed convention, verified against a calibration tone.
    private(set) var powers: [Float]
    private let log2n: vDSP_Length
    private let setup: FFTSetup?
    private var window: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private var powerScale: Float

    init(size: Int) {
        self.size = size
        self.log2n = vDSP_Length(log2(Float(size)))
        self.setup = vDSP_create_fftsetup(self.log2n, FFTRadix(kFFTRadix2))
        self.window = [Float](repeating: 0, count: size)
        self.windowed = [Float](repeating: 0, count: size)
        self.real = [Float](repeating: 0, count: size / 2)
        self.imaginary = [Float](repeating: 0, count: size / 2)
        self.powers = [Float](repeating: 0, count: size / 2)
        vDSP_hann_window(&self.window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        self.powerScale = 1 / pow(self.window.reduce(0, +), 2)
    }

    deinit {
        if let setup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    /// `samples` must hold exactly `size` values.
    func transform(_ samples: ArraySlice<Float>) {
        guard let setup else { return }
        let half = vDSP_Length(self.size / 2)
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            vDSP_vmul(base, 1, self.window, 1, &self.windowed, 1, vDSP_Length(self.size))
        }
        self.real.withUnsafeMutableBufferPointer { realPtr in
            self.imaginary.withUnsafeMutableBufferPointer { imaginaryPtr in
                guard let realBase = realPtr.baseAddress, let imaginaryBase = imaginaryPtr.baseAddress else { return }
                var split = DSPSplitComplex(realp: realBase, imagp: imaginaryBase)
                self.windowed.withUnsafeBytes { raw in
                    guard let base = raw.bindMemory(to: DSPComplex.self).baseAddress else { return }
                    vDSP_ctoz(base, 2, &split, 1, half)
                }
                vDSP_fft_zrip(setup, &split, 1, self.log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &self.powers, 1, half)
            }
        }
        self.powers.withUnsafeMutableBufferPointer { powers in
            guard let base = powers.baseAddress else { return }
            vDSP_vsmul(base, 1, &self.powerScale, base, 1, half)
        }
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
