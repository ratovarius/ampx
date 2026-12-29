import AppKit

/// Playback ▸ Follow rekordbox: while on, finds out what rekordbox plays (follow rekordbox spec).
@MainActor
@Observable
final class RekordboxFollower {
    static let settingsKey = "AmpX.followRekordbox"

    private(set) var isOn: Bool
    private(set) var status = RekordboxFollowStatus()

    private let defaults: UserDefaults
    private let loop: RekordboxFollowLoop
    /// The last run; the next one waits until it has ended.
    private var running: Task<Void, Never>?

    init(defaults: UserDefaults, input: any RekordboxInput, lookup: RekordboxTrackLookup) {
        self.defaults = defaults
        self.loop = RekordboxFollowLoop(input: input, lookup: lookup)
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

    /// Stops listening before AmpX quits; the setting stays.
    func shutDown() async {
        self.stop()
        await self.running?.value
    }

    private func start() {
        let previous = self.running, loop = self.loop
        self.running = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            await loop.run { status in
                if !Task.isCancelled {
                    self?.status = status
                }
            }
        }
    }

    private func stop() {
        self.running?.cancel()
        self.status = RekordboxFollowStatus()
    }
}

extension RekordboxFollower {
    /// With the folder access and the database key that the library uses.
    static func live(defaults: UserDefaults) -> RekordboxFollower {
        let access = RekordboxAnalysisAccess(defaults: .standard)
        let database = RekordboxRatingSyncConfiguration.live(access: access)?.database
        let lookup = RekordboxTrackLookup(folder: { access.resolve() }, database: { database?($0) })
        return RekordboxFollower(defaults: defaults, input: LiveRekordboxInput(), lookup: lookup)
    }
}

/// The real rekordbox: its process, its open files through AmpX's service, and a tap on its output.
actor LiveRekordboxInput: RekordboxInput {
    private static let bundleID = "com.pioneerdj.rekordboxdj"

    private var tap: RekordboxTap?

    private var application: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first { !$0.isTerminated }
    }

    func version() -> String? {
        guard let application = self.application else { return nil }
        let bundle = application.bundleURL.flatMap(Bundle.init(url:))
        return bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    func openFiles() async throws -> [RekordboxOpenFile] {
        try await RekordboxFilesClient().openFiles()
    }

    func latest() throws -> (samples: [Float], host: Double)? {
        if let tap = self.tap, tap.isCurrent {
            return tap.latest
        }
        self.stop()
        guard let application = self.application else { return nil }
        self.tap = try RekordboxTap(pid: application.processIdentifier)
        return nil
    }

    func stop() {
        self.tap?.stop()
        self.tap = nil
    }
}
