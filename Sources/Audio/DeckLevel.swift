import Foundation

enum LevelMode: Equatable, Sendable {
    case off
    case replayGain(preferAlbum: Bool)
    /// Every track at about −14 LUFS (better mixes spec § Loudness).
    case automix
}

/// How loud a deck plays its track.
struct DeckLevel: Sendable {
    /// From rekordbox's level, about −10 LUFS, which many tracks can't reach without distorting. ReplayGain's is as far
    /// below, so the same offset counts up from there.
    static let automixOffsetDB: Float = -4
    /// How long a playing track takes to its new level when Automix is turned on or off.
    static let rideSeconds = 30.0

    var replayGain = ReplayGain()
    var rekordbox: RekordboxLevel?
    private var ride: (from: Float, elapsed: Double)?

    init(replayGain: ReplayGain = ReplayGain(), rekordbox: RekordboxLevel? = nil) {
        self.replayGain = replayGain
        self.rekordbox = rekordbox
    }

    var isRiding: Bool {
        self.ride != nil
    }

    func gain(_ mode: LevelMode) -> Float {
        let target = self.target(mode)
        guard let ride = self.ride else { return target }
        return ride.from * pow(target / ride.from, Float(ride.elapsed / Self.rideSeconds))
    }

    mutating func startRide(from gain: Float) {
        self.ride = (gain, 0)
    }

    mutating func advanceRide(by seconds: Double) {
        guard let ride = self.ride else { return }
        let elapsed = ride.elapsed + seconds
        self.ride = elapsed < Self.rideSeconds ? (ride.from, elapsed) : nil
    }

    mutating func endRide() {
        self.ride = nil
    }

    private func target(_ mode: LevelMode) -> Float {
        switch mode {
        case .off:
            return 1
        case let .replayGain(preferAlbum):
            return self.replayGain.normalizationGain(preferAlbum: preferAlbum)
        case .automix:
            let offset = pow(10, Self.automixOffsetDB / 20)
            if let rekordbox = self.rekordbox {
                return min(Float(rekordbox.gain) * offset, max(1, 1 / Float(rekordbox.peak)))
            }
            return self.replayGain.isEmpty ? offset : self.replayGain.normalizationGain(preferAlbum: false, offsetDB: -Self.automixOffsetDB)
        }
    }
}
