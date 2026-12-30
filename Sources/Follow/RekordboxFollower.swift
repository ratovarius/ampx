import AppKit
import QuartzCore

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

    /// Stops listening before AmpX quits; the setting stays. A call into Core Audio or the service that hangs never blocks
    /// Quit.
    func shutDown(timeout: Duration = .seconds(2)) async {
        self.stop()
        await wait(for: self.running, atMost: timeout)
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

/// What a tap on rekordbox hears.
protocol RekordboxSound: Sendable {
    var latest: (samples: [Float], host: Double)? { get }
    /// False when rekordbox's output changed or went away.
    var isCurrent: Bool { get }
    func stop()
}

/// The real rekordbox: its process, its open files through AmpX's service, and a tap on its output.
actor LiveRekordboxInput: RekordboxInput {
    private static let bundleID = "com.pioneerdj.rekordboxdj"

    /// Buffers come all the time, also while rekordbox is silent. Without them the tap is dead, and Core Audio doesn't say so.
    private static let quietAfter = 2.0
    /// Between two tries, unless there was sound since the first.
    private static let retryAfter = 3.0

    private let time: @Sendable () -> Double
    private let makeTap: @Sendable () throws -> (any RekordboxSound)?
    private var tap: (any RekordboxSound)?
    private var madeAt = -Double.infinity
    private var nextTry = -Double.infinity

    init(
        time: @escaping @Sendable () -> Double = { CACurrentMediaTime() },
        makeTap: @escaping @Sendable () throws -> (any RekordboxSound)? = {
            try LiveRekordboxInput.application.map { try RekordboxTap(pid: $0.processIdentifier) }
        }
    ) {
        self.time = time
        self.makeTap = makeTap
    }

    private static var application: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { !$0.isTerminated }
    }

    func version() -> String? {
        guard let application = Self.application else { return nil }
        let bundle = application.bundleURL.flatMap(Bundle.init(url:))
        return bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    func openFiles() async throws -> [RekordboxOpenFile] {
        try await RekordboxFilesClient().openFiles()
    }

    func latest() throws -> (samples: [Float], host: Double)? {
        if let tap = self.tap, tap.isCurrent {
            let latest = tap.latest
            if self.time() - (latest?.host ?? self.madeAt) < Self.quietAfter {
                self.nextTry = latest == nil ? self.nextTry : -.infinity
                return latest
            }
        }
        guard self.time() >= self.nextTry else { return nil }
        self.stop()
        defer {
            // Making one takes up to 2 s.
            self.madeAt = self.time()
            self.nextTry = self.madeAt + Self.retryAfter
        }
        self.tap = try self.makeTap()
        return nil
    }

    func stop() {
        self.tap?.stop()
        self.tap = nil
    }
}
