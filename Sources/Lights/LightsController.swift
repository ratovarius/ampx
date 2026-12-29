import Combine
import Foundation
import QuartzCore

/// Playback ▸ Lights: while on, tells the pump what the player does (Lights spec § Goals).
@MainActor
final class LightsController {
    static let settingsKey = "AmpX.lightsEnabled"

    private(set) var isOn: Bool

    private let defaults: UserDefaults
    private let player: AudioPlayer
    private let automix: AutomixCoordinator
    private let pump: LightsPump
    /// The last change of the pump; the next one waits for it.
    private var switching: Task<Void, Never>?
    private var following: AnyCancellable?

    init(
        defaults: UserDefaults,
        player: AudioPlayer,
        automix: AutomixCoordinator,
        makeOutput: @escaping @Sendable () throws -> any LightsOutput = { try LightsMIDISource() }
    ) {
        self.defaults = defaults
        self.player = player
        self.automix = automix
        self.pump = LightsPump(makeOutput: makeOutput)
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
        self.switchPump(on: true)
    }

    private func stop() {
        self.automix.feedsLights = false
        self.following = nil
        self.switchPump(on: false)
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
                self.automix.feedsLights = false
                self.following = nil
            }
        }
    }

    private func report() {
        let now = CACurrentMediaTime()
        var status = self.automix.status
        // The player can be on the next track before Automix says so.
        if let track = self.player.currentTrack, track.id != status.now?.trackID, track.id == status.next?.trackID {
            status.hasSwitched = true
        }
        let moment = LightsMoment(
            transport: self.player.isPlaying ? .playing : self.player.isPaused ? .paused : .stopped,
            clock: self.player.hasClock && status.now != nil ? self.player.mixClock(status, at: now) : nil,
            host: now
        )
        Task { await self.pump.update(moment) }
    }
}
