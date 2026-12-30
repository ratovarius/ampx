import AppKit
import os

private let ratingLogger = Logger(subsystem: "com.ampx.macos", category: "RekordboxRatingSync")

struct RekordboxRatingSyncState: Sendable, Equatable {
    enum Problem: Sendable, Equatable {
        case noAccess, unknownDatabase
        /// The last write did not check out; nothing more is tried until the sync is turned on again or AmpX restarts.
        case undone
    }

    var isOn = false
    var problem: Problem?
    var lastRead: Date?
    /// Paths; see `RekordboxRatingPlan`. The conflicts are all those found since AmpX started or the sync was turned on.
    var waiting: [String] = []
    var duplicates: [String] = []
    var conflicts: [String] = []

    /// While true, ratings don't go through the XML.
    var isActive: Bool {
        self.isOn && self.problem == nil
    }
}

/// Unchecked because `UserDefaults`, its only state, is thread-safe but not marked Sendable.
final class RekordboxRatingSyncSettings: @unchecked Sendable {
    static let onKey = "AmpX.syncsRekordboxRatings"
    static let readKey = "AmpX.rekordboxRatingsReadAt"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var isOn: Bool {
        get { self.defaults.bool(forKey: Self.onKey) }
        set { self.defaults.set(newValue, forKey: Self.onKey) }
    }

    var lastRead: Date? {
        get { self.defaults.object(forKey: Self.readKey) as? Date }
        set { self.defaults.set(newValue, forKey: Self.readKey) }
    }
}

struct RekordboxRatingSyncConfiguration: Sendable {
    let settings: RekordboxRatingSyncSettings
    /// Security-scoped; opened for each run.
    let folder: @Sendable () -> URL?
    let database: @Sendable (URL) -> RekordboxDatabase
    let isRekordboxRunning: @Sendable () -> Bool
    /// Each value asks for a run.
    let triggers: @Sendable () -> AsyncStream<Void>
    var delay: Duration = .seconds(2)
    var retryDelay: Duration = .seconds(5)
}

/// Keeps ratings the same in the library and in rekordbox's database (direct ratings spec). It reads at any time and
/// writes only while rekordbox is closed.
actor RekordboxRatingSync {
    private static let maxRetries = 12

    private let store: LibraryStore
    private let fileSystem: any LibraryFileSystem
    private let configuration: RekordboxRatingSyncConfiguration

    private var current = RekordboxRatingSyncState()
    private var published = RekordboxRatingSyncState()
    private var subscribers: [UUID: AsyncStream<RekordboxRatingSyncState>.Continuation] = [:]
    private var listeners: [Task<Void, Never>] = []
    private var timer: Task<Void, Never>?
    private var running: Task<Void, Never>?
    private var retries = 0
    private var stopped = false
    private var onActiveChanged: (@Sendable (Bool) async -> Void)?
    private var onLibraryChanged: (@Sendable () async -> Void)?
    private var onRead: (@Sendable () async -> Void)?

    init(store: LibraryStore, fileSystem: any LibraryFileSystem, configuration: RekordboxRatingSyncConfiguration) {
        self.store = store
        self.fileSystem = fileSystem
        self.configuration = configuration
    }

    func setOnActiveChanged(_ handler: @escaping @Sendable (Bool) async -> Void) {
        self.onActiveChanged = handler
    }

    /// Called after stars from rekordbox changed the library's.
    func setOnLibraryChanged(_ handler: @escaping @Sendable () async -> Void) {
        self.onLibraryChanged = handler
    }

    /// Called after each run that read the ratings, while the sync works.
    func setOnRead(_ handler: @escaping @Sendable () async -> Void) {
        self.onRead = handler
    }

    /// Returns after the first run.
    func start() async {
        self.current.isOn = self.configuration.settings.isOn
        self.current.lastRead = self.configuration.settings.lastRead
        let changes = await self.store.changes()
        let triggers = self.configuration.triggers()
        await self.runNow()
        await self.publish()
        let delay = self.configuration.delay
        self.listeners = [
            Task { [weak self] in
                for await change in changes {
                    switch change {
                    case .rowsChanged, .rootsChanged:
                        await self?.request(after: delay)
                    case .rootRemoved, .rekordboxSourcesChanged, .mixDataChanged:
                        break
                    }
                }
            },
            Task { [weak self] in
                for await _ in triggers {
                    await self?.request(after: .zero)
                }
            },
        ]
    }

    /// Runs once more, so stars given just before quitting are not left out.
    func stop() async {
        self.listeners.forEach { $0.cancel() }
        self.listeners.removeAll()
        self.timer?.cancel()
        await self.runNow()
        self.stopped = true
    }

    /// Turning on runs once; with a problem it stays off, and the returned state says which.
    func setOn(_ isOn: Bool) async -> RekordboxRatingSyncState {
        self.current = RekordboxRatingSyncState(isOn: isOn, lastRead: self.configuration.settings.lastRead)
        self.configuration.settings.isOn = isOn
        guard isOn else {
            await self.publish()
            return self.current
        }
        self.retries = 0
        await self.runNow()
        let answer = self.current
        if answer.problem != nil {
            self.configuration.settings.isOn = false
            self.current = RekordboxRatingSyncState(lastRead: answer.lastRead)
            await self.publish()
        }
        return answer
    }

    func state() -> RekordboxRatingSyncState {
        self.published
    }

    func states() -> AsyncStream<RekordboxRatingSyncState> {
        let (stream, continuation) = AsyncStream.makeStream(of: RekordboxRatingSyncState.self)
        let id = UUID()
        self.subscribers[id] = continuation
        continuation.yield(self.published)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    private func removeSubscriber(_ id: UUID) {
        self.subscribers[id] = nil
    }

    func waitUntilIdle() async {
        while true {
            if let timer = self.timer {
                await timer.value
                if self.timer == timer {
                    self.timer = nil
                }
            } else if let running = self.running {
                await running.value
                if self.running == running {
                    self.running = nil
                }
            } else {
                return
            }
        }
    }

    // MARK: - Runs

    /// Each request starts the wait again.
    private func request(after delay: Duration, isRetry: Bool = false) {
        guard self.current.isOn, !self.stopped else { return }
        self.retries = isRetry ? self.retries + 1 : 0
        self.timer?.cancel()
        self.timer = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await self?.runNow()
        }
    }

    /// Runs never overlap, and a cancelled wait never interrupts one.
    private func runNow() async {
        let previous = self.running
        let run = Task {
            await previous?.value
            await self.run()
        }
        self.running = run
        await run.value
    }

    private func run() async {
        guard self.current.isOn, self.current.problem != .undone, !self.stopped else { return }
        var tookStars = false, didRead = false
        do {
            guard let folder = self.configuration.folder() else { throw RekordboxDatabaseError.cannotOpen("no folder") }
            let isScoped = folder.startAccessingSecurityScopedResource()
            defer {
                if isScoped {
                    folder.stopAccessingSecurityScopedResource()
                }
            }
            let database = self.configuration.database(folder)
            let caseSensitivity = try await self.fileSystem.caseSensitivity(of: self.store.roots())
            let tracks = try database.readRatings()
            let plan = try await RekordboxRatingPlanner.plan(
                tracks, library: self.store.rekordboxRatingLibrary(caseSensitivity: caseSensitivity)
            )
            try self.checkIsOn()
            try await self.store.applyRekordboxRatings(plan.libraryWrites)
            tookStars = plan.libraryWrites.contains { $0.rating != nil }
            let now = Date()
            self.configuration.settings.lastRead = now
            self.current.lastRead = now
            didRead = true
            try self.checkIsOn()
            self.current.problem = nil
            self.current.waiting = plan.waiting
            self.current.duplicates = plan.duplicates
            self.add(conflicts: plan.conflicts)
            if !plan.waiting.isEmpty, !self.configuration.isRekordboxRunning() {
                try await self.write(database, caseSensitivity: caseSensitivity)
            }
        } catch {
            self.handle(error)
        }
        await self.publish()
        if tookStars {
            await self.onLibraryChanged?()
        }
        if didRead, self.current.isActive {
            await self.onRead?()
        }
    }

    /// Plans again with the ratings the database has once nothing else can change them.
    private func write(_ database: RekordboxDatabase, caseSensitivity: [UUID: Bool]) async throws {
        let library = try await self.store.rekordboxRatingLibrary(caseSensitivity: caseSensitivity)
        try self.checkIsOn()
        var plan = RekordboxRatingPlan()
        let written = try database.write { tracks in
            plan = RekordboxRatingPlanner.plan(tracks, library: library)
            return plan.databaseWrites
        }
        ratingLogger.info("Wrote \(written.count) ratings to rekordbox")
        self.current.waiting = []
        self.add(conflicts: plan.conflicts)
        try await self.store.applyRekordboxRatings(plan.afterWriting)
    }

    /// The sync can be turned off while a run waits for the library.
    private func checkIsOn() throws {
        guard self.current.isOn else { throw CancellationError() }
    }

    private func add(conflicts: [String]) {
        self.current.conflicts = Set(self.current.conflicts).union(conflicts).sorted()
    }

    private func handle(_ error: any Error) {
        guard self.current.isOn else { return }
        switch error as? RekordboxDatabaseError {
        case .inUse:
            // rekordbox itself is waited for; a helper that outlives it closes within seconds.
            if !self.configuration.isRekordboxRunning(), self.retries < Self.maxRetries {
                self.request(after: self.configuration.retryDelay, isRetry: true)
            }
            return
        case .unknownStructure:
            self.current.problem = .unknownDatabase
        case .cannotOpen:
            self.current.problem = .noAccess
        case .undone:
            self.current.problem = .undone
        case nil:
            break
        }
        ratingLogger.error("Rating sync failed: \(String(describing: error), privacy: .public)")
        if self.current.problem != nil {
            self.current.waiting = []
        }
    }

    private func publish() async {
        guard self.current != self.published else { return }
        let wasActive = self.published.isActive
        self.published = self.current
        for continuation in self.subscribers.values {
            continuation.yield(self.published)
        }
        if wasActive != self.published.isActive {
            await self.onActiveChanged?(self.published.isActive)
        }
    }
}

// MARK: - The app's configuration

extension RekordboxRatingSyncConfiguration {
    private static let rekordboxID = "com.pioneerdj.rekordboxdj"

    /// nil in a build without rekordbox's database key (see BUILDING.md).
    static func live(access: RekordboxAnalysisAccess) -> Self? {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "AmpXRekordboxDatabaseKey") as? String, !key.isEmpty else { return nil }
        return Self(
            settings: RekordboxRatingSyncSettings(defaults: .standard),
            folder: { access.resolve() },
            database: { folder in
                RekordboxDatabase(
                    file: folder.appendingPathComponent(RekordboxDatabase.fileName), key: key,
                    backupFolder: URL.applicationSupportDirectory.appendingPathComponent("AmpX/rekordbox backups", isDirectory: true)
                )
            },
            isRekordboxRunning: {
                NSRunningApplication.runningApplications(withBundleIdentifier: self.rekordboxID).contains { !$0.isTerminated }
            },
            triggers: { self.liveTriggers() }
        )
    }

    /// AmpX comes to the front, or rekordbox quits.
    private static func liveTriggers() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        let tasks = [
            Task {
                let activations = NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification).map { _ in }
                for await _ in activations {
                    continuation.yield()
                }
            },
            Task {
                let quits = NSWorkspace.shared.notificationCenter
                    .notifications(named: NSWorkspace.didTerminateApplicationNotification)
                    .map { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier }
                for await id in quits where id == self.rekordboxID {
                    continuation.yield()
                }
            },
        ]
        continuation.onTermination = { _ in tasks.forEach { $0.cancel() } }
        return stream
    }
}
