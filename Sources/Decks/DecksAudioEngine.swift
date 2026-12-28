import AudioToolbox
import AVFoundation
import os
import Synchronization

/// Where the console's master and headphone mixes go (Practice Decks spec § Outputs).
enum DecksRouting: Equatable, Sendable {
    /// One device: master in mono on the left, headphones in mono on the right.
    case split
    /// One device, master in stereo; no headphones (the headphones device is gone).
    case mainOnly
    /// Master on the main device, headphones on the other, through a private aggregate device.
    case twoDevices
}

/// Pre-fader peak levels, written by the trim taps and read by the meters.
private final class MeterLevels: Sendable {
    let levels = Mutex<[Float]>([0, 0])
}

/// The Practice Decks' own audio engine (Practice Decks spec § Audio). Per deck:
///
///     player → timePitch → eq (HI/MID/LOW) → filter (CFX) → trim ┬→ channel → masterSum
///                                                                  └→ cueSend → cueSum
///
/// The final stage depends on the routing. Main-actor confined: every call is a parameter change or a schedule.
@MainActor
final class DecksAudioEngine {
    private final class Deck {
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        let eq = AVAudioUnitEQ(numberOfBands: 3)
        let filter = AVAudioUnitEQ(numberOfBands: 1)
        let trim = AVAudioMixerNode()
        let channel = AVAudioMixerNode()
        let cueSend = AVAudioMixerNode()
        var file: AVAudioFile?
        var segmentStart = 0.0
        /// Where the deck was last sent: it is heard from here on.
        var seekPoint = 0.0
        /// The last position read while playing; the engine has none once CoreAudio has stopped it.
        var lastPosition = 0.0
        var isPlaying = false

        var chain: [AVAudioNode] {
            [self.player, self.timePitch, self.eq, self.filter, self.trim]
        }
    }

    /// Frames `AVAudioUnitTimePitch` pulls from the player ahead of what is heard, bypassed or not (measured
    /// 2026-12-21: 3,796–3,960 in steady state at rates 0.94–1.03, any buffer size). Subtracted so the position is the
    /// audible one, within ~4 ms.
    static let timePitchReadAhead = 3960.0
    /// Frames until a deck that must stay on the beat starts: long enough for the engine to get it in time.
    private static let startLead = 2205.0

    private let engine: AVAudioEngine
    private let decks = [Deck(), Deck()]
    private let masterSum = AVAudioMixerNode()
    private let cueSum = AVAudioMixerNode()
    private let phonesMix = AVAudioMixerNode()
    private let meters = MeterLevels()
    private var routing = DecksRouting.split
    /// `.twoDevices`: one converter per device spreads its stereo mix over the aggregate's four channels, and
    /// `aggregateMix` adds them up. (A matrix mixer would do it alone, but AVAudioEngine throws when tearing one down.)
    private var converters: (master: AVAudioUnit, headphones: AVAudioUnit)?
    private let aggregateMix = AVAudioMixerNode()
    /// The graph is built and the meter taps installed (even if `AVAudioEngine.start` then failed).
    private var isStarted = false
    private var mixer = DecksMixer()
    /// CoreAudio stopped the engine because an output device changed.
    var onInterruption: (@MainActor () -> Void)?
    private var configurationObserver: NSObjectProtocol?
    private let logger = Logger(subsystem: "com.ampx.macos", category: "Decks")

    init(engine: AVAudioEngine = AVAudioEngine()) {
        self.engine = engine
        for deck in self.decks {
            Self.configure(deck)
        }
    }

    var testing_nodes: (decks: [[AVAudioNode]], masterSum: AVAudioMixerNode, cueSum: AVAudioMixerNode) {
        (self.decks.map(\.chain), self.masterSum, self.cueSum)
    }

    var isRunning: Bool {
        self.engine.isRunning
    }

    /// The routing in effect: `.twoDevices` falls back to `.mainOnly` until `prepareTwoDevices()` has run.
    var activeRouting: DecksRouting {
        self.routing == .twoDevices && self.converters == nil ? .mainOnly : self.routing
    }

    /// Loads the converters `.twoDevices` needs. Call before routing to two devices.
    func prepareTwoDevices() async throws {
        guard self.converters == nil else { return }
        let description = AudioComponentDescription(
            componentType: kAudioUnitType_FormatConverter, componentSubType: kAudioUnitSubType_AUConverter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        let master = try await AVAudioUnit.instantiate(with: description, options: [])
        let headphones = try await AVAudioUnit.instantiate(with: description, options: [])
        self.converters = (master, headphones)
        if self.isStarted {
            self.engine.attach(master)
            self.engine.attach(headphones)
        }
    }

    /// Plays through `device` (the main device, or the aggregate for `.twoDevices`) with `routing`. Restarts the
    /// engine; decks keep their place and play state.
    func setOutput(device: AudioDeviceID?, routing: DecksRouting) throws {
        guard self.isStarted else { return }
        let saved = self.decks.indices.map { (self.position(deck: $0), self.decks[$0].isPlaying) }
        self.engine.stop()
        if let device {
            try self.engine.outputNode.auAudioUnit.setDeviceID(device)
        }
        self.routing = routing
        self.connectFinalStage()
        self.apply(self.mixer)
        try self.engine.start()
        for (index, (position, playing)) in saved.enumerated() where self.decks[index].file != nil {
            self.seek(deck: index, to: position ?? 0, play: playing)
        }
    }

    var meterLevels: (Float, Float) {
        let levels = self.meters.levels.withLock { $0 }
        return (levels[0], levels[1])
    }

    func start(routing: DecksRouting) throws {
        let stereo = self.stereoFormat
        for node in [self.masterSum, self.cueSum, self.phonesMix, self.aggregateMix] + (self.converters.map { [$0.master, $0.headphones] } ?? []) {
            self.engine.attach(node)
        }
        for (index, deck) in self.decks.enumerated() {
            for node in deck.chain + [deck.channel, deck.cueSend] {
                self.engine.attach(node)
            }
            self.connectChain(deck, format: stereo)
            self.engine.connect(deck.trim, to: [
                AVAudioConnectionPoint(node: deck.channel, bus: 0),
                AVAudioConnectionPoint(node: deck.cueSend, bus: 0),
            ], fromBus: 0, format: stereo)
            self.engine.connect(deck.channel, to: self.masterSum, fromBus: 0, toBus: AVAudioNodeBus(index), format: stereo)
            self.engine.connect(deck.cueSend, to: self.cueSum, fromBus: 0, toBus: AVAudioNodeBus(index), format: stereo)
            deck.trim.installTap(onBus: 0, bufferSize: 1024, format: nil, block: Self.meterTap(self.meters, index: index))
        }
        self.routing = routing
        self.connectFinalStage()
        self.apply(self.mixer)
        self.isStarted = true
        self.configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: self.engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isStarted, !self.engine.isRunning else { return }
                self.onInterruption?()
            }
        }
        try self.engine.start()
    }

    func stop() {
        // Removing a tap that was never installed raises an Objective-C exception.
        guard self.isStarted else { return }
        self.isStarted = false
        if let observer = self.configurationObserver {
            NotificationCenter.default.removeObserver(observer)
            self.configurationObserver = nil
        }
        for deck in self.decks {
            deck.player.stop()
            deck.isPlaying = false
            deck.trim.removeTap(onBus: 0)
        }
        self.engine.stop()
    }

    func load(_ file: AVAudioFile, deck index: Int) {
        let deck = self.decks[index]
        deck.player.stop()
        deck.file = file
        self.connectChain(deck, format: file.processingFormat)
        self.seek(deck: index, to: 0, play: false)
    }

    /// A new place is heard over 100 ms after the seek (measured 2026-12-23: 104–139 ms). With `keepingTime`, the deck
    /// starts at a set moment, from where it would have got to by the time it is heard, so it stays on the beat.
    func seek(deck index: Int, to time: Double, play: Bool, keepingTime: Bool = false) {
        let deck = self.decks[index]
        guard let file = deck.file else { return }
        let rate = file.processingFormat.sampleRate
        let duration = Double(file.length) / rate
        let seekPoint = min(max(time, 0), duration)
        var start = seekPoint
        var startTime: AVAudioTime?
        if keepingTime, let now = deck.player.lastRenderTime, now.isSampleTimeValid {
            let reached = time + (Self.startLead + Self.timePitchReadAhead) / rate
            start = min(max(reached, 0), duration)
            // Before the file's beginning, the deck waits instead.
            let wait = Self.startLead + max(-reached, 0) * rate
            startTime = AVAudioTime(sampleTime: now.sampleTime + AVAudioFramePosition(wait), atRate: now.sampleRate)
        }
        deck.player.stop()
        let frame = AVAudioFramePosition(start * rate)
        let count = AVAudioFrameCount(max(file.length - frame, 0))
        if count > 0 {
            deck.player.scheduleSegment(file, startingFrame: frame, frameCount: count, at: nil)
        }
        deck.segmentStart = start
        deck.seekPoint = seekPoint
        deck.lastPosition = seekPoint
        deck.isPlaying = play
        if play {
            deck.player.play(at: startTime)
        }
    }

    func play(deck index: Int) {
        let deck = self.decks[index]
        guard deck.file != nil, !deck.isPlaying else { return }
        deck.player.play()
        deck.isPlaying = true
    }

    func pause(deck index: Int) {
        guard let position = self.position(deck: index) else { return }
        self.seek(deck: index, to: position, play: false)
    }

    func position(deck index: Int) -> Double? {
        let deck = self.decks[index]
        guard let file = deck.file else { return nil }
        guard deck.isPlaying,
              let render = deck.player.lastRenderTime, render.isSampleTimeValid,
              let playerTime = deck.player.playerTime(forNodeTime: render), playerTime.sampleRate > 0
        else { return deck.lastPosition }
        let duration = Double(file.length) / file.processingFormat.sampleRate
        let played = (Double(playerTime.sampleTime) - Self.timePitchReadAhead) / playerTime.sampleRate
        deck.lastPosition = min(max(deck.segmentStart + played, deck.seekPoint), duration)
        return deck.lastPosition
    }

    func setRate(_ rate: Double, deck index: Int) {
        let timePitch = self.decks[index].timePitch
        timePitch.rate = Float(rate)
        timePitch.bypass = rate == 1
    }

    func apply(_ mixer: DecksMixer) {
        self.mixer = mixer
        for (index, deck) in self.decks.enumerated() {
            let strip = mixer.channels[index]
            deck.trim.outputVolume = DecksMixer.trimGain(strip.trim)
            deck.eq.bands[0].gain = DecksMixer.eqDecibels(strip.hi)
            deck.eq.bands[1].gain = DecksMixer.eqDecibels(strip.mid)
            deck.eq.bands[2].gain = DecksMixer.eqDecibels(strip.low)
            let band = deck.filter.bands[0]
            switch DecksMixer.filter(strip.cfx) {
            case .off:
                band.bypass = true
            case let .lowPass(hz):
                band.filterType = .lowPass
                band.frequency = hz
                band.bypass = false
            case let .highPass(hz):
                band.filterType = .highPass
                band.frequency = hz
                band.bypass = false
            }
            deck.channel.outputVolume = mixer.channelGain(index)
            deck.cueSend.outputVolume = strip.cue ? 1 : 0
        }
        self.masterSum.outputVolume = Float(mixer.masterLevel * mixer.masterLevel)
        let gains = mixer.headphoneGains
        self.cueSum.destination(forMixer: self.phonesMix, bus: 0)?.volume = gains.cue
        // Master CUE treats the master as one more cued source (FLX4 Headphones CUE button (master)).
        self.masterSum.destination(forMixer: self.phonesMix, bus: 1)?.volume = min(1, gains.master + (mixer.masterCue ? gains.cue : 0))
        self.phonesMix.outputVolume = Float(mixer.headphonesLevel * mixer.headphonesLevel)
    }

    // MARK: - Graph

    private var stereoFormat: AVAudioFormat {
        let rate = self.engine.outputNode.outputFormat(forBus: 0).sampleRate
        return AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 44100, channels: 2) ?? self.engine.mainMixerNode.outputFormat(forBus: 0)
    }

    private func connectChain(_ deck: Deck, format: AVAudioFormat) {
        let chain = deck.chain
        for (from, to) in zip(chain, chain.dropFirst()) {
            self.engine.connect(from, to: to, format: from === deck.player ? format : nil)
        }
    }

    private func connectFinalStage() {
        let main = self.engine.mainMixerNode
        self.engine.disconnectNodeOutput(self.masterSum)
        self.engine.disconnectNodeOutput(self.cueSum)
        self.engine.disconnectNodeOutput(self.phonesMix)
        self.engine.disconnectNodeOutput(self.aggregateMix)
        let stereo = self.stereoFormat
        self.engine.disconnectNodeInput(self.engine.outputNode)
        if let converters = self.converters {
            self.engine.disconnectNodeOutput(converters.master)
            self.engine.disconnectNodeOutput(converters.headphones)
            if self.routing == .twoDevices {
                self.connectTwoDevices(converters.master, converters.headphones, stereo: stereo)
                return
            }
        }
        self.engine.connect(main, to: self.engine.outputNode, format: nil)
        switch self.activeRouting {
        case .split:
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: stereo.sampleRate, channels: 1) else { return }
            self.engine.connect(self.masterSum, to: [
                AVAudioConnectionPoint(node: main, bus: 0),
                AVAudioConnectionPoint(node: self.phonesMix, bus: 1),
            ], fromBus: 0, format: mono)
            self.engine.connect(self.cueSum, to: self.phonesMix, fromBus: 0, toBus: 0, format: mono)
            self.engine.connect(self.phonesMix, to: main, fromBus: 0, toBus: 1, format: mono)
            self.masterSum.destination(forMixer: main, bus: 0)?.pan = -1
            self.phonesMix.destination(forMixer: main, bus: 1)?.pan = 1
        case .mainOnly, .twoDevices:
            self.engine.connect(self.masterSum, to: main, fromBus: 0, toBus: 0, format: stereo)
            self.masterSum.destination(forMixer: main, bus: 0)?.pan = 0
        }
    }

    /// Master to the aggregate's channels 1–2 (the main device), headphones to 3–4 (the headphones device).
    private func connectTwoDevices(_ master: AVAudioUnit, _ headphones: AVAudioUnit, stereo: AVAudioFormat) {
        guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 4) else { return }
        let four = AVAudioFormat(standardFormatWithSampleRate: stereo.sampleRate, channelLayout: layout)
        self.engine.connect(self.masterSum, to: [
            AVAudioConnectionPoint(node: master, bus: 0),
            AVAudioConnectionPoint(node: self.phonesMix, bus: 1),
        ], fromBus: 0, format: stereo)
        self.engine.connect(self.cueSum, to: self.phonesMix, fromBus: 0, toBus: 0, format: stereo)
        self.engine.connect(self.phonesMix, to: headphones, format: stereo)
        self.engine.connect(master, to: self.aggregateMix, fromBus: 0, toBus: 0, format: four)
        self.engine.connect(headphones, to: self.aggregateMix, fromBus: 0, toBus: 1, format: four)
        self.engine.connect(self.aggregateMix, to: self.engine.outputNode, format: four)
        for (unit, map) in [(master, [0, 1, -1, -1]), (headphones, [-1, -1, 0, 1])] as [(AVAudioUnit, [Int32])] {
            let size = UInt32(map.count * MemoryLayout<Int32>.size)
            let status = AudioUnitSetProperty(unit.audioUnit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Global, 0, map, size)
            if status != noErr {
                self.logger.error("Could not map an output device's channels: \(status)")
            }
        }
    }

    private static func configure(_ deck: Deck) {
        let bands: [(AVAudioUnitEQFilterType, Float)] = [(.highShelf, 13000), (.parametric, 1000), (.lowShelf, 200)]
        for (band, (type, frequency)) in zip(deck.eq.bands, bands) {
            band.filterType = type
            band.frequency = frequency
            band.bandwidth = 1
            band.gain = 0
            band.bypass = false
        }
        deck.filter.bands[0].bypass = true
        deck.timePitch.bypass = true
    }

    /// Built outside the main actor: the engine calls taps on its own thread.
    private nonisolated static func meterTap(_ meters: MeterLevels, index: Int) -> AVAudioNodeTapBlock {
        { buffer, _ in
            let peak = Self.peak(buffer)
            meters.levels.withLock { $0[index] = peak }
        }
    }

    private nonisolated static func peak(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData else { return 0 }
        var peak: Float = 0
        for channel in 0 ..< Int(buffer.format.channelCount) {
            for frame in 0 ..< Int(buffer.frameLength) {
                peak = max(peak, abs(data[channel][frame]))
            }
        }
        return min(peak, 1)
    }
}
