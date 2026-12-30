import Combine
import Foundation
import QuartzCore

/// Playback ▸ Lights: while on, tells the pump what the player does (Lights spec § Goals), or rekordbox while the player
/// doesn't play.
@MainActor
@Observable
final class LightsController {
    static let settingsKey = "AmpX.lightsEnabled"

    private(set) var isOn: Bool

    private let defaults: UserDefaults
    private let player: AudioPlayer
    private let automix: AutomixCoordinator
    private let rekordbox: RekordboxFollower?
    private let pump: LightsPump
    /// The last change of the pump; the next one waits for it.
    private var switching: Task<Void, Never>?
    private var following: AnyCancellable?
    private var followingRekordbox: Task<Void, Never>?
    /// The lights show the one that played last, also when the other is only paused.
    private var showsRekordbox = false

    init(
        defaults: UserDefaults,
        player: AudioPlayer,
        automix: AutomixCoordinator,
        rekordbox: RekordboxFollower? = nil,
        settling: Double = 1,
        makeOutput: @escaping @Sendable () throws -> any LightsOutput = { try LightsMIDISource() }
    ) {
        self.defaults = defaults
        self.player = player
        self.automix = automix
        self.rekordbox = rekordbox
        self.pump = LightsPump(settling: settling, makeOutput: makeOutput)
        self.isOn = defaults.bool(forKey: Self.settingsKey)
        if self.isOn {
            self.start()
        }
    }

    func toggle() {
        self.isOn.toggle()
        self.defaults.set(self.isOn, forKey: Self.settingsKey)
        if self.isOn {
            self.start()
        } else {
            self.stop()
        }
    }

    /// Releases every note before AmpX quits; the setting stays.
    func shutDown() async {
        self.stop()
        await self.switching?.value
    }

    private func start() {
        self.automix.feedsLights = true
        self.following = Publishers.Merge5(
            self.automix.$status.map { _ in }, self.player.$isPlaying.map { _ in }, self.player.$isPaused.map { _ in },
            self.player.$currentTrack.map { _ in }, self.player.playbackClock.$currentTime.map { _ in }
        )
        // `@Published` fires before the value changes.
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.report() }
        if let rekordbox = self.rekordbox {
            self.followingRekordbox = Task { [weak self] in
                for await _ in Observations({ rekordbox.status }) {
                    self?.report()
                }
            }
        }
        self.switchPump(on: true)
    }

    private func stop() {
        self.stopFollowing()
        self.switchPump(on: false)
    }

    private func stopFollowing() {
        self.automix.feedsLights = false
        self.following = nil
        self.followingRekordbox?.cancel()
        self.followingRekordbox = nil
    }

    private func switchPump(on: Bool) {
        let previous = self.switching
        self.switching = Task {
            await previous?.value
            let isRunning = await self.pump.setOn(on)
            guard on, self.isOn else { return }
            if isRunning {
                self.report()
            } else {
                // The setting stays, to try again at the next launch.
                self.isOn = false
                self.stopFollowing()
            }
        }
    }

    private func report() {
        let now = CACurrentMediaTime()
        let player = self.playerMoment(at: now), rekordbox = self.rekordbox?.status.moment(at: now)
        if player.transport == .playing {
            self.showsRekordbox = false
        } else if rekordbox?.transport == .playing {
            self.showsRekordbox = true
        }
        let moment = self.showsRekordbox ? rekordbox ?? LightsMoment(transport: .stopped, clock: nil, host: now) : player
        Task { [moment] in await self.pump.update(moment) }
    }

    private func playerMoment(at now: Double) -> LightsMoment {
        var status = self.automix.status
        // The player can be on the next track before Automix says so.
        if let track = self.player.currentTrack, track.id != status.now?.trackID, track.id == status.next?.trackID {
            status.hasSwitched = true
        }
        return LightsMoment(
            transport: self.player.isPlaying ? .playing : self.player.isPaused ? .paused : .stopped,
            clock: self.player.hasClock && status.now != nil ? self.player.mixClock(status, at: now) : nil,
            host: now
        )
    }
}
