import AVFoundation

/// One deck of the two-deck graph (DJ mode spec Revision 2 § Audio graph):
///
///     player → timePitch → lowCut → fade → deckSum
///
/// ReplayGain stays on `player.volume`; the blend envelope lives on `fade` (two gain stages). At rate 1 with no cut,
/// both units are bypassed. Touched only on the owning player's audio queue, like the rest of the graph.
final class AudioDeck: @unchecked Sendable {
    static let lowCutFrequency: Float = 150

    let player = AVAudioPlayerNode()
    let timePitch = AVAudioUnitTimePitch()
    let lowCut = AVAudioUnitEQ(numberOfBands: 1)
    let fade = AVAudioMixerNode()

    init() {
        let band = self.lowCut.bands[0]
        band.filterType = .highPass
        band.frequency = Self.lowCutFrequency
        band.bypass = false
        self.reset()
    }

    func attach(to engine: AVAudioEngine) {
        for node in [self.player, self.timePitch, self.lowCut, self.fade] as [AVAudioNode] {
            engine.attach(node)
        }
        engine.connect(self.player, to: self.timePitch, format: nil)
        engine.connect(self.timePitch, to: self.lowCut, format: nil)
        engine.connect(self.lowCut, to: self.fade, format: nil)
    }

    /// The nearest rate the time-pitch unit really plays: it rounds to 1/512 (measured), so a rate set without
    /// rounding drifts by up to 1 ms per second.
    static func playedRate(_ rate: Double) -> Double {
        (rate * 512).rounded() / 512
    }

    /// Seconds a player's clock runs ahead of what its deck plays: the time-pitch unit pulls 4,096 samples early, also
    /// at rate 1 and while bypassed (measured; it reports no latency).
    static func readAhead(sampleRate: Double) -> Double {
        4096 / sampleRate
    }

    func setRate(_ rate: Float) {
        let played = Float(Self.playedRate(Double(rate)))
        self.timePitch.rate = played
        self.timePitch.bypass = played == 1
    }

    func setLowCut(_ on: Bool) {
        self.lowCut.bypass = !on
    }

    /// Rate 1, no cut, full level.
    func reset() {
        self.setRate(1)
        self.setLowCut(false)
        self.fade.outputVolume = 1
    }
}
