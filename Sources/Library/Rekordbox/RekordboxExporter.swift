import Foundation
import os

private let exportLogger = Logger(subsystem: "com.ampx.macos", category: "RekordboxExporter")

/// Keeps `AmpX for rekordbox.xml` up to date beside each rekordbox export: the tracks whose stars rekordbox does not
/// have yet (track ratings spec § The XML). Failures reach only the console log.
actor RekordboxExporter {
    private let store: LibraryStore
    private let delay: Duration
    /// True while changed ratings go straight to rekordbox's database (direct ratings spec).
    private let leavesChangedOut: @Sendable () async -> Bool
    private var listener: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    private var lastPending: [UUID: [String]] = [:]
    private var subscribers: [UUID: AsyncStream<[UUID: [String]]>.Continuation] = [:]

    init(
        store: LibraryStore,
        delay: Duration = .seconds(1),
        leavesChangedOut: @escaping @Sendable () async -> Bool = { false }
    ) {
        self.store = store
        self.delay = delay
        self.leavesChangedOut = leavesChangedOut
    }

    func start() async {
        let changes = await self.store.changes()
        self.listener = Task { [weak self] in
            for await _ in changes {
                await self?.schedule()
            }
        }
        self.schedule()
    }

    /// Writes once more, so a rating given just before quitting is not left out.
    func stop() async {
        self.listener?.cancel()
        self.writing?.cancel()
        await self.writing?.value
        await self.write()
    }

    func waitUntilIdle() async {
        await self.writing?.value
    }

    /// Per root, the paths waiting for an import in rekordbox.
    func pending() -> AsyncStream<[UUID: [String]]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [UUID: [String]].self)
        let id = UUID()
        self.subscribers[id] = continuation
        continuation.yield(self.lastPending)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    private func removeSubscriber(_ id: UUID) {
        self.subscribers[id] = nil
    }

    /// For a change of `leavesChangedOut`.
    func refresh() {
        self.schedule()
    }

    /// Each change starts the wait again; a write already running ends first.
    private func schedule() {
        let previous = self.writing
        previous?.cancel()
        self.writing = Task { [delay] in
            await previous?.value
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await self.write()
        }
    }

    private func write() async {
        guard let roots = try? await self.store.roots() else { return }
        let includesChanged = await !self.leavesChangedOut()
        var pending: [UUID: [String]] = [:]
        for root in roots where root.isAvailable {
            guard let tracks = try? await self.store.rekordboxPending(rootID: root.id, includesChanged: includesChanged) else { continue }
            pending[root.id] = tracks.map(\.path)
            let file = root.url.appendingPathComponent(RekordboxExportWriter.fileName)
            let data = RekordboxExportWriter.xml(tracks)
            // Writing the same bytes would wake the folder watcher, and so this again.
            guard data != (try? Data(contentsOf: file)) else { continue }
            do {
                try data.write(to: file, options: .atomic)
            } catch {
                exportLogger.error("Cannot write \(file.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        guard pending != self.lastPending else { return }
        self.lastPending = pending
        for continuation in self.subscribers.values {
            continuation.yield(pending)
        }
    }
}
