import Foundation

struct LibraryEngineConfiguration: Sendable {
    /// nil keeps the store in memory (tests).
    var storeURL: URL? = LibraryContainerFactory.defaultURL
    var startupFlag: any LibraryStartupFlag
    /// The one store `PlaylistManager` uses (spec: "Playlist continuity across relaunch").
    var bookmarkStore: SecurityScopedBookmarkStore
    var fileSystem: any LibraryFileSystem = FoundationLibraryFileSystem()
    var loadMetadata: LibraryMetadataLoading = { await TrackMetadataLoader.load(from: $0) }
    var storeDependencies: @Sendable (any LibraryStartupFlag) -> LibraryStoreDependencies = {
        LibraryStoreDependencies(startupFlag: $0)
    }

    var exportDelay: Duration = .seconds(1)
    var watcherLatency: TimeInterval = 2
    var indexTiming: LibraryIndexTiming = .live
    /// rekordbox's analysis folder for phrase import, opened per run. None by default: only the app passes the
    /// granted folder (`live`), so tests never read the user's rekordbox data.
    var analysisSource: @Sendable () -> (any RekordboxAnalysisSource)? = { nil }
    /// The tag-writing setting. nil keeps tag writing off: only the app passes the user's settings.
    var tagWriteSettings: TagWriteSettings?
    /// A new file's stars. None by default: only the app passes its own ratings store and reads tags.
    var initialRating: @Sendable (URL, Data?) async -> InitialRating? = { _, _ in nil }

    /// The direct sync with rekordbox's database. None by default: only the app passes the user's rekordbox folder.
    var ratingSync: RekordboxRatingSyncConfiguration?

    static let liveAnalysisSource: @Sendable () -> (any RekordboxAnalysisSource)? = {
        RekordboxAnalysisAccess(defaults: .standard).resolve().map { RekordboxAnalysisDirectory(folder: $0) }
    }
}

/// Composes store, scanner, index and watcher, and coordinates root operations (spec: "Architecture").
/// Dormant until a caller invokes `openIfConfigured` or `open`; no app code does so in L1.
actor LibraryEngine {
    private final class WeakEngine: @unchecked Sendable {
        weak var engine: LibraryEngine?
    }

    nonisolated let index: LibraryIndex
    nonisolated let bookmarkStore: SecurityScopedBookmarkStore
    nonisolated let store: LibraryStore
    nonisolated let scanner: LibraryScanner
    nonisolated let watcher: LibraryWatcher
    /// Imports rekordbox exports found at roots' top level after their scans (rekordbox sync spec).
    nonisolated let rekordbox: RekordboxSync
    /// Imports rekordbox's phrase analysis after each import, at launch and on grant (DJ mode spec Revision 2).
    nonisolated let phraseSync: RekordboxPhraseSync
    /// Writes rekordbox data into file tags when the user turned it on (DJ mode spec Revision 2).
    nonisolated let tagWriter: TagWriteService
    /// Lists ratings to import in rekordbox, beside each export (track ratings spec).
    nonisolated let rekordboxExporter: RekordboxExporter
    /// Keeps ratings the same in rekordbox's database (direct ratings spec), and says when to read the rest.
    /// nil in a build without its key.
    nonisolated let ratingSync: RekordboxRatingSync?
    nonisolated let mixFeatures: MixFeatureIndex
    private var watchedURLs: [UUID: URL] = [:]
    private var listener: Task<Void, Never>?
    private var pendingRewatches: [Task<Void, Never>] = []
    /// Roots last seen available; one coming back retries the tag writes it missed.
    private var availableRoots: Set<UUID> = []

    private init(
        store: LibraryStore,
        index: LibraryIndex,
        scanner: LibraryScanner,
        watcher: LibraryWatcher,
        rekordbox: RekordboxSync,
        phraseSync: RekordboxPhraseSync,
        tagWriter: TagWriteService,
        exportDelay: Duration,
        ratingSync: RekordboxRatingSync?,
        mixFeatures: MixFeatureIndex,
        bookmarkStore: SecurityScopedBookmarkStore
    ) {
        self.rekordbox = rekordbox
        self.ratingSync = ratingSync
        self.mixFeatures = mixFeatures
        self.rekordboxExporter = RekordboxExporter(store: store, delay: exportDelay) { await ratingSync?.state().isActive ?? false }
        self.phraseSync = phraseSync
        self.tagWriter = tagWriter
        self.store = store
        self.index = index
        self.scanner = scanner
        self.watcher = watcher
        self.bookmarkStore = bookmarkStore
    }

    /// Flag false → nil without opening a container. Flag true → open; no roots → clear the flag, stop, nil;
    /// otherwise start access, watch, and queue one catch-up scan per available root.
    static func openIfConfigured(_ configuration: LibraryEngineConfiguration) async throws -> LibraryEngine? {
        guard configuration.startupFlag.hasRoots else { return nil }
        let engine = try await self.open(configuration)
        if try await engine.store.clearStartupFlagIfEmpty() {
            await engine.stop()
            return nil
        }
        return engine
    }

    /// Opens unconditionally — for L2's first "Add Folder to Library…".
    static func open(_ configuration: LibraryEngineConfiguration) async throws -> LibraryEngine {
        let container = try LibraryContainerFactory.make(url: configuration.storeURL)
        let store = LibraryStore(modelContainer: container, dependencies: configuration.storeDependencies(configuration.startupFlag))
        let index = await LibraryIndex(container: container, changes: store.changes(), timing: configuration.indexTiming)
        let scanner = LibraryScanner(
            store: store, fileSystem: configuration.fileSystem, loadMetadata: configuration.loadMetadata,
            initialRating: configuration.initialRating
        )
        let reference = WeakEngine()
        let watcher = LibraryWatcher(latency: configuration.watcherLatency) { event in
            // Never call back into the watcher synchronously from its queue.
            Task { await reference.engine?.handle(event) }
        }
        let ratingSync = configuration.ratingSync.map {
            RekordboxRatingSync(store: store, fileSystem: configuration.fileSystem, configuration: $0)
        }
        let directCollection = configuration.ratingSync.map { RekordboxDirectCollection(folder: $0.folder, database: $0.database) }
        let engine = await LibraryEngine(
            store: store,
            index: index,
            scanner: scanner,
            watcher: watcher,
            rekordbox: RekordboxSync(
                store: store, scanner: scanner, fileSystem: configuration.fileSystem,
                readsExport: { stamp in
                    guard let state = await ratingSync?.state() else { return true }
                    return !state.isActive && stamp.modifiedAt > state.lastRead ?? .distantPast
                },
                directCollection: {
                    guard await ratingSync?.state().isActive ?? false else { return nil }
                    return try await directCollection?.read()
                }
            ),
            phraseSync: RekordboxPhraseSync(
                store: store, scanner: scanner, fileSystem: configuration.fileSystem, source: configuration.analysisSource
            ),
            tagWriter: TagWriteService(store: store, scanner: scanner, settings: configuration.tagWriteSettings),
            exportDelay: configuration.exportDelay,
            ratingSync: ratingSync,
            mixFeatures: MixFeatureIndex(container: container, changes: store.changes()),
            bookmarkStore: configuration.bookmarkStore
        )
        reference.engine = engine
        try await engine.start(changes: store.changes())
        return engine
    }

    private func start(changes: AsyncStream<LibraryChange>) async throws {
        self.listener = Task { [weak self] in
            for await change in changes {
                await self?.follow(change)
            }
        }
        await self.watcher.startVolumeObservation()
        // Before the launch scans, so their `finished` events trigger the rekordbox checks.
        let phraseSync = self.phraseSync, tagWriter = self.tagWriter
        // Neither waits for its run: the import is itself an exclusive job, and their runs queue behind it.
        await self.rekordbox.setOnImported {
            await phraseSync.requestRun()
            tagWriter.requestAutomaticWrite()
        }
        await self.rekordbox.start()
        await phraseSync.requestRun()
        let roots = try await self.store.startAccessForAvailableRoots()
        await self.startRatingSync()
        await self.rekordboxExporter.start()
        for root in roots {
            self.availableRoots.insert(root.id)
            self.watch(root)
            await self.scanner.requestScan(rootID: root.id)
        }
        tagWriter.resumeRatingWrites()
    }

    /// Before the exporter and the launch scans, so both know whether ratings go through the XML.
    private func startRatingSync() async {
        guard let ratingSync = self.ratingSync else { return }
        let store = self.store, rekordbox = self.rekordbox, exporter = self.rekordboxExporter, tagWriter = self.tagWriter
        await ratingSync.setOnActiveChanged { isActive in
            await exporter.refresh()
            guard !isActive else { return }
            await rekordbox.endDirect()
            for root in await (try? store.roots()) ?? [] {
                await rekordbox.requestCheck(rootID: root.id, force: true)
            }
        }
        await ratingSync.setOnRead { await rekordbox.requestDirect() }
        await ratingSync.setOnLibraryChanged { tagWriter.requestAutomaticWrite() }
        await ratingSync.start()
    }

    // MARK: - Roots

    func roots() async throws -> [LibraryRootSnapshot] {
        try await self.store.roots()
    }

    func progress() async -> AsyncStream<ScanProgress> {
        await self.scanner.progress()
    }

    func addRoot(url: URL) async throws -> UUID {
        let id = try await self.store.addRoot(url: url)
        await self.rekordbox.rootAdded(id)
        try await self.syncWatch(id)
        await self.scanner.requestScan(rootID: id)
        return id
    }

    func relocateRoot(id: UUID, to url: URL) async throws {
        await self.scanner.cancelScans(rootID: id)
        try await self.store.relocateRoot(id: id, to: url)
        await self.rekordbox.rootAdded(id)
        try await self.syncWatch(id)
        await self.scanner.requestScan(rootID: id)
    }

    func removeRoot(id: UUID) async throws {
        await self.scanner.cancelScans(rootID: id)
        try await self.store.removeRoot(id: id)
        self.unwatch(id)
    }

    // MARK: - Events

    func handle(_ event: LibraryWatchEvent) async {
        switch event {
        case let .changed(rootID):
            await self.scanner.requestScan(rootID: rootID)
        case let .rootChanged(rootID):
            // The watched path is stale; step 0 of the next run re-resolves the bookmark.
            self.unwatch(rootID)
            await self.scanner.cancelScans(rootID: rootID)
            await self.scanner.requestScan(rootID: rootID)
            // Re-watch from the scan's outcome, not from whichever change events it happens to publish: a root
            // back at the same path with an unchanged status publishes none.
            let scanner = self.scanner
            self.pendingRewatches.append(Task {
                await scanner.waitUntilIdle()
                try? await self.syncWatch(rootID)
            })
        case .mounted:
            for root in await (try? self.store.roots()) ?? [] where !root.isAvailable {
                await self.scanner.requestScan(rootID: root.id)
            }
        case let .unmounted(volume):
            let volumePath = volume.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            for root in await (try? self.store.roots()) ?? []
                where root.url.standardizedFileURL.resolvingSymlinksInPath().pathComponents.starts(with: volumePath)
            {
                await self.scanner.cancelScans(rootID: root.id)
                try? await self.store.markUnavailable(id: root.id)
                self.unwatch(root.id)
            }
        }
    }

    /// Test and teardown hook: returns once no scan is queued or running.
    func waitUntilIdle() async {
        await self.scanner.waitUntilIdle()
        await self.rekordbox.waitUntilIdle()
        await self.phraseSync.waitUntilIdle()
        await self.tagWriter.waitUntilIdle()
        while !self.pendingRewatches.isEmpty {
            let tasks = self.pendingRewatches
            self.pendingRewatches.removeAll()
            for task in tasks {
                await task.value
            }
        }
        await self.ratingSync?.waitUntilIdle()
        await self.rekordboxExporter.waitUntilIdle()
    }

    func stop() async {
        self.listener?.cancel()
        self.listener = nil
        self.pendingRewatches.forEach { $0.cancel() }
        self.pendingRewatches.removeAll()
        await self.rekordbox.halt()
        await self.phraseSync.halt()
        self.tagWriter.halt()
        await self.scanner.stop()
        await self.rekordbox.waitUntilIdle()
        await self.phraseSync.waitUntilIdle()
        await self.tagWriter.waitUntilIdle()
        // Before the ratings: writing many files can outlast the time the app has to quit.
        await self.ratingSync?.stop()
        await self.rekordboxExporter.stop()
        await self.tagWriter.flushRatings()
        await self.watcher.stop()
        self.watchedURLs.removeAll()
        await self.index.stop()
        await self.mixFeatures.stop()
        await self.store.stopAllAccess()
    }

    // MARK: - Watching

    /// Keeps the watcher on each available root's current location (scans can change availability).
    private func follow(_ change: LibraryChange) async {
        switch change {
        case let .rootsChanged(rootID):
            try? await self.syncWatch(rootID)
            let isAvailable = await (try? self.store.roots())?.first { $0.id == rootID }?.isAvailable ?? false
            if isAvailable, self.availableRoots.insert(rootID).inserted {
                self.tagWriter.requestAutomaticWrite()
                self.tagWriter.resumeRatingWrites()
            } else if !isAvailable {
                self.availableRoots.remove(rootID)
            }
        case let .rootRemoved(rootID):
            self.unwatch(rootID)
            self.availableRoots.remove(rootID)
        case .rowsChanged, .rekordboxSourcesChanged, .mixDataChanged:
            break
        }
    }

    private func syncWatch(_ rootID: UUID) async throws {
        guard let root = try await self.store.roots().first(where: { $0.id == rootID }), root.isAvailable else {
            self.unwatch(rootID)
            return
        }
        self.watch(root)
    }

    private func watch(_ root: LibraryRootSnapshot) {
        guard self.watchedURLs[root.id] != root.url else { return }
        self.watcher.bind(rootID: root.id, url: root.url)
        self.watchedURLs[root.id] = root.url
    }

    private func unwatch(_ rootID: UUID) {
        guard self.watchedURLs.removeValue(forKey: rootID) != nil else { return }
        self.watcher.unbind(rootID: rootID)
    }
}
