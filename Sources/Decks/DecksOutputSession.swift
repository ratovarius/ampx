import CoreAudio
import Foundation
import os

/// Why the cue is muted.
enum HeadphonesNotice: Equatable, Sendable {
    /// No headphones device since the window opened.
    case notFound
    /// The headphones went away during the session.
    case disconnected
}

/// Keeps the console on the right outputs while DECKS is open (Practice Decks spec § Outputs): picks the devices,
/// follows them as they come and go, and saves the user's choices.
@MainActor
final class DecksOutputSession {
    private struct Configuration: Equatable {
        let main: String?
        let headphones: OutputChoice
        let routing: DecksRouting
    }

    typealias Apply = @MainActor (AudioDeviceID?, DecksRouting) async throws -> Void

    private(set) var notice: HeadphonesNotice?
    /// The latest reconfiguration; tests await it.
    private(set) var pending: Task<Void, Never>?
    private let hardware: DecksOutputHardware
    private let defaults: UserDefaults
    private let apply: Apply
    private var applied: Configuration?
    private var hadHeadphones = false
    private var stopped = false
    private let logger = Logger(subsystem: "com.ampx.macos", category: "Decks")

    init(hardware: DecksOutputHardware, defaults: UserDefaults = .standard, apply: @escaping Apply) {
        self.hardware = hardware
        self.defaults = defaults
        self.apply = apply
    }

    var devices: [OutputDevice] {
        self.hardware.devices
    }

    var main: String? {
        self.wanted.main
    }

    var headphones: OutputChoice {
        self.wanted.headphones
    }

    /// Split needs headphones as the main output.
    var canSplit: Bool {
        DecksOutputDefaults.routing(main: self.main, headphones: .split, devices: self.devices) == .split
    }

    func start() {
        self.hardware.onChange = { [weak self] in
            self?.refresh()
        }
        self.refresh()
    }

    func stop() {
        self.stopped = true
        self.hardware.invalidate()
    }

    /// The engine stopped by itself (a device changed under it): set the outputs up again.
    func restart() {
        self.applied = nil
        self.refresh()
    }

    func chooseMain(_ uid: String) {
        self.defaults.set(uid, forKey: DecksOutputDefaults.mainKey)
        self.refresh()
    }

    func chooseHeadphones(_ choice: OutputChoice) {
        self.defaults.set(choice.stored, forKey: DecksOutputDefaults.headphonesKey)
        self.refresh()
    }

    private var wanted: Configuration {
        let choice = DecksOutputDefaults.choose(
            devices: self.devices,
            savedMain: self.defaults.string(forKey: DecksOutputDefaults.mainKey),
            savedHeadphones: self.defaults.string(forKey: DecksOutputDefaults.headphonesKey).flatMap(OutputChoice.init(stored:))
        )
        let routing = DecksOutputDefaults.routing(main: choice.main, headphones: choice.headphones, devices: self.devices)
        return Configuration(main: choice.main, headphones: choice.headphones, routing: routing)
    }

    /// One change at a time, each to the state at its turn.
    private func refresh() {
        let previous = self.pending
        self.pending = Task {
            await previous?.value
            await self.reconfigure()
        }
    }

    private func reconfigure() async {
        let wanted = self.wanted
        guard !self.stopped, wanted != self.applied else { return }
        if wanted.routing != .mainOnly {
            self.notice = nil
        } else if self.hadHeadphones {
            self.notice = .disconnected
        } else if self.notice == nil {
            self.notice = .notFound
        }
        self.applied = wanted
        let mainID = self.devices.first { $0.uid == wanted.main }?.id
        do {
            if wanted.routing == .twoDevices, let main = wanted.main, case let .device(headphones) = wanted.headphones {
                try await self.apply(self.hardware.makeAggregate(main: main, headphones: headphones), .twoDevices)
                self.hadHeadphones = true
            } else {
                try await self.apply(mainID, wanted.routing)
                self.hardware.destroyAggregate()
            }
        } catch {
            self.logger.error("Could not set the console outputs: \(error.localizedDescription, privacy: .public)")
            self.notice = .notFound
            try? await self.apply(mainID, .mainOnly)
        }
    }
}
