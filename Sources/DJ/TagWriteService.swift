import AVFoundation
import Foundation
import os

private let writerLogger = Logger(subsystem: "com.ampx.macos", category: "TagWriter")

/// File access for tag writing, injectable for tests.
struct TagFileAccess: Sendable {
    var read: @Sendable (URL) throws -> [TagField: String]
    var write: @Sendable ([TagField: String], URL) throws -> Void
    /// Audio duration in seconds.
    var duration: @Sendable (URL) throws -> Double
    var isWritable: @Sendable (URL) -> Bool
    /// Every other tag item, one entry per item; a write must not lose any.
    var otherKeys: @Sendable (URL) throws -> [String] = { _ in [] }
    var readRating: @Sendable (URL) throws -> Int = { try TagFileIO.readRating($0) }
    var writeRating: @Sendable (Int, URL) throws -> Void = { try TagFileIO.writeRating($0, to: $1) }

    static let live = TagFileAccess(
        read: { try TagFileIO.read($0) },
        write: { try TagFileIO.write($0, to: $1) },
        duration: { url in
            let file = try AVAudioFile(forReading: url)
            return Double(file.length) / file.processingFormat.sampleRate
        },
        isWritable: { url in
            FileManager.default.isWritableFile(atPath: url.path)
                && FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path)
        },
        otherKeys: { try TagFileIO.otherKeys($0) }
    )
}

/// What turning tag writing on would do, shown before the first write.
struct TagWriteSummary: Equatable, Sendable {
    var filesToUpdate = 0
    var perField: [TagField: Int] = [:]
    var skippedReadOnly: [String] = []
    var unreadable = 0
    var halfDouble: [String] = []
}

/// The outcome of the last write run, kept for the rekordbox report.
struct TagWriteReport: Codable, Equatable, Sendable {
    var written = 0
    var skippedReadOnly: [String] = []
    var failed: [String] = []
    var halfDouble: [String] = []
    /// Files whose stars are only in AmpX, because the file could not be changed.
    var ratingsNotWritten: [String] = []
}

extension TagWriteReport {
    /// Reports saved by earlier versions have no ratings.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.written = try container.decode(Int.self, forKey: .written)
        self.skippedReadOnly = try container.decode([String].self, forKey: .skippedReadOnly)
        self.failed = try container.decode([String].self, forKey: .failed)
        self.halfDouble = try container.decode([String].self, forKey: .halfDouble)
        self.ratingsNotWritten = try container.decodeIfPresent([String].self, forKey: .ratingsNotWritten) ?? []
    }
}

/// What the Library window needs from tag writing (a seam for tests).
protocol TagWriting: AnyObject, Sendable {
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool)
    func preview(rowIDs: Set<UUID>?) async -> TagWriteSummary
    func write(rowIDs: Set<UUID>?, onlyDue: Bool) async -> TagWriteReport
    func lastReport() -> TagWriteReport?
}

/// The tag-writing setting and the last report, in `UserDefaults` (DJ mode spec Revision 2 § Tag writing).
final class TagWriteSettings: @unchecked Sendable {
    static let enabledKey = "AmpX.keepRekordboxTagsInFiles"
    static let reportKey = "AmpX.lastTagWriteReport"
    static let ratingsKey = "AmpX.ratingsToWrite"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var isEnabled: Bool {
        get { self.defaults.bool(forKey: Self.enabledKey) }
        set { self.defaults.set(newValue, forKey: Self.enabledKey) }
    }

    /// Library rows whose stars are not in their file yet, for the next launch or the drive's return.
    var ratingsToWrite: Set<UUID> {
        get { Set((self.defaults.stringArray(forKey: Self.ratingsKey) ?? []).compactMap(UUID.init(uuidString:))) }
        set { self.defaults.set(newValue.map(\.uuidString), forKey: Self.ratingsKey) }
    }

    var lastReport: TagWriteReport? {
        get { self.defaults.data(forKey: Self.reportKey).flatMap { try? JSONDecoder().decode(TagWriteReport.self, from: $0) } }
        set { self.defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.reportKey) }
    }
}

/// Writes rekordbox data into files' standard tags (DJ mode spec Revision 2 § Tag writing). Each run is an exclusive
/// job in the scanner's FIFO; `TagFileWriter` keeps each write safe. Star ratings are written whatever the setting
/// says, shortly after the last click (track ratings spec § The rating in the file).
actor TagWriteService: TagWriting {
    private let store: LibraryStore
    private let scanner: LibraryScanner
    private let files: TagFileAccess
    private let writer: TagFileWriter
    /// nil keeps the setting off and the report in memory (engines created by tests).
    private let settings: TagWriteSettings?
    private let halted = OSAllocatedUnfairLock(initialState: false)
    private let latest: OSAllocatedUnfairLock<TagWriteReport?>
    private let pending = OSAllocatedUnfairLock<[Task<Void, Never>]>(initialState: [])
    private var runReport = TagWriteReport()
    private let ratingDelay: Duration
    private let waitingRatings: OSAllocatedUnfairLock<WaitingRatings>

    private struct WaitingRatings {
        var rowIDs: Set<UUID> = []
        /// Taken by the run in progress.
        var writing: Set<UUID> = []
        var timer: Task<Void, Never>?
    }

    init(
        store: LibraryStore,
        scanner: LibraryScanner,
        files: TagFileAccess = .live,
        settings: TagWriteSettings?,
        ratingDelay: Duration = .seconds(2)
    ) {
        self.store = store
        self.scanner = scanner
        self.files = files
        self.writer = TagFileWriter(files: files)
        self.ratingDelay = ratingDelay
        self.settings = settings
        self.latest = OSAllocatedUnfairLock(initialState: settings?.lastReport)
        self.waitingRatings = OSAllocatedUnfairLock(initialState: WaitingRatings(rowIDs: settings?.ratingsToWrite ?? []))
    }

    nonisolated var isEnabled: Bool {
        self.settings?.isEnabled ?? false
    }

    /// No effect without settings (tag writing stays off).
    nonisolated func setEnabled(_ enabled: Bool) {
        self.settings?.isEnabled = enabled
    }

    nonisolated func lastReport() -> TagWriteReport? {
        self.latest.withLock { $0 }
    }

    /// Stops between files; a file being written is left untouched. Ratings still waiting stay for `flushRatings`.
    nonisolated func halt() {
        self.halted.withLock { $0 = true }
        self.waitingRatings.withLock { $0.timer?.cancel() }
    }

    private nonisolated var isHalted: Bool {
        self.halted.withLock { $0 }
    }

    /// After a rekordbox import, or when a root comes back: writes due rows if the setting is on. Returns at once.
    nonisolated func requestAutomaticWrite() {
        guard self.isEnabled, !self.isHalted else { return }
        let task = Task { _ = await self.write(rowIDs: nil, onlyDue: true) }
        self.pending.withLock { $0.append(task) }
    }

    /// Test and teardown hook: returns once no requested run is pending.
    func waitUntilIdle() async {
        while true {
            let tasks = self.pending.withLock { tasks in
                defer { tasks.removeAll() }
                return tasks
            }
            guard !tasks.isEmpty else { return }
            for task in tasks {
                await task.value
            }
        }
    }

    // MARK: - Runs

    /// Reads every candidate file now and counts what a write would change.
    func preview(rowIDs: Set<UUID>?) async -> TagWriteSummary {
        var summary = TagWriteSummary()
        for row in await (try? self.store.tagWriteRows(rowIDs: rowIDs)) ?? [] {
            guard let file = try? self.files.read(row.url) else {
                summary.unreadable += 1
                continue
            }
            let decision = TagWritePlanner.decide(row, file: file)
            if decision.halfDouble {
                summary.halfDouble.append(row.url.path)
            }
            guard !decision.changes.isEmpty else { continue }
            guard self.files.isWritable(row.url) else {
                summary.skippedReadOnly.append(row.url.path)
                continue
            }
            summary.filesToUpdate += 1
            for field in decision.changes.keys {
                summary.perField[field, default: 0] += 1
            }
        }
        return summary
    }

    /// Writes the rows (all rekordbox rows when nil); `onlyDue` skips rows whose values were already written.
    func write(rowIDs: Set<UUID>?, onlyDue: Bool) async -> TagWriteReport {
        guard !self.isHalted else { return TagWriteReport() }
        self.runReport = TagWriteReport()
        await self.scanner.performExclusive { await self.perform(rowIDs: rowIDs, onlyDue: onlyDue) }
        var report = self.runReport
        report.ratingsNotWritten = self.lastReport()?.ratingsNotWritten ?? []
        self.publish(report)
        return report
    }

    private func publish(_ report: TagWriteReport) {
        self.latest.withLock { $0 = report }
        self.settings?.lastReport = report
    }

    // MARK: - Ratings

    /// Writes the rows' stars into their files once the clicks stop. Returns at once.
    nonisolated func requestRatingWrite(rowIDs: Set<UUID>) {
        let isHalted = self.isHalted
        let timer = self.waitingRatings.withLock { waiting -> Task<Void, Never>? in
            waiting.rowIDs.formUnion(rowIDs)
            self.settings?.ratingsToWrite = waiting.rowIDs.union(waiting.writing)
            waiting.timer?.cancel()
            guard !isHalted else { return nil }
            let timer = Task {
                guard await (try? Task.sleep(for: self.ratingDelay)) != nil else { return }
                await self.scanner.performExclusive { await self.writeRatings(isHalted: { self.isHalted }) }
            }
            waiting.timer = timer
            return timer
        }
        if let timer {
            self.pending.withLock { $0.append(timer) }
        }
    }

    /// Writes what an earlier launch, or a drive that was away, left waiting. Returns at once.
    nonisolated func resumeRatingWrites() {
        if self.waitingRatings.withLock({ !$0.rowIDs.isEmpty }) {
            self.requestRatingWrite(rowIDs: [])
        }
    }

    /// Writes the waiting ratings now, even once halted, so quitting right after a click loses nothing.
    func flushRatings() async {
        await self.writeRatings(isHalted: { false })
    }

    private func writeRatings(isHalted: () -> Bool) async {
        let rowIDs = self.waitingRatings.withLock { waiting in
            defer { waiting.rowIDs = [] }
            waiting.writing.formUnion(waiting.rowIDs)
            return waiting.rowIDs
        }
        guard !rowIDs.isEmpty else { return }
        let left = await self.writeRatings(rowIDs, isHalted: isHalted)
        self.waitingRatings.withLock { waiting in
            waiting.writing.subtract(rowIDs)
            waiting.rowIDs.formUnion(left)
            self.settings?.ratingsToWrite = waiting.rowIDs.union(waiting.writing)
        }
    }

    /// Returns the rows still to write: those after a halt, and those whose file is away.
    private func writeRatings(_ rowIDs: Set<UUID>, isHalted: () -> Bool) async -> Set<UUID> {
        guard let rows = try? await self.store.ratingWriteRows(rowIDs: rowIDs) else { return rowIDs }
        var left = Set(rows.map(\.rowID))
        self.writer.removeStaleCopies(in: Set(rows.compactMap { $0.url?.deletingLastPathComponent() }))
        var report = self.lastReport() ?? TagWriteReport()
        for row in rows {
            guard !isHalted() else { break }
            guard let url = row.url else { continue }
            let path = url.path
            switch self.writer.writeRating(row.rating, to: url, isHalted: isHalted) {
            case .written, .unchanged, .unsupported:
                left.remove(row.rowID)
                report.ratingsNotWritten.removeAll { $0 == path }
            case .readOnly, .failed:
                left.remove(row.rowID)
                if !report.ratingsNotWritten.contains(path) {
                    report.ratingsNotWritten.append(path)
                }
            case .halted:
                break
            }
        }
        self.publish(report)
        return left
    }

    private func perform(rowIDs: Set<UUID>?, onlyDue: Bool) async {
        var report = TagWriteReport()
        var hashes: [UUID: Data] = [:]
        defer { self.runReport = report }
        let rows = await (try? self.store.tagWriteRows(rowIDs: rowIDs)) ?? []
        self.writer.removeStaleCopies(in: Set(rows.map { $0.url.deletingLastPathComponent() }))
        for row in rows {
            guard !self.isHalted, !Task.isCancelled else { break }
            if onlyDue, !TagWritePlanner.isDue(row) {
                continue
            }
            // Decided from the file as it is now, never from an earlier summary.
            guard let file = try? self.files.read(row.url) else {
                report.failed.append(row.url.path)
                continue
            }
            let decision = TagWritePlanner.decide(row, file: file)
            let hash = TagWritePlanner.hash(TagWritePlanner.desired(row))
            if decision.halfDouble {
                report.halfDouble.append(row.url.path)
            }
            if decision.changes.isEmpty {
                if !decision.halfDouble {
                    hashes[row.rowID] = hash
                }
                continue
            }
            switch self.writer.write(decision.changes, to: row.url, isHalted: { self.isHalted }) {
            case .written:
                report.written += 1
                // Half/double rows stay due, so they are listed again until the values agree.
                if !decision.halfDouble {
                    hashes[row.rowID] = hash
                }
            case .readOnly:
                report.skippedReadOnly.append(row.url.path)
            case .failed:
                report.failed.append(row.url.path)
            case .unchanged, .unsupported, .halted:
                break
            }
        }
        do {
            try await self.store.markTagsWritten(hashes)
        } catch {
            writerLogger.error("Recording written tags failed: \(error.localizedDescription, privacy: .public)")
        }
        writerLogger.info("Tag write: \(report.written) written, \(report.failed.count) failed, \(report.skippedReadOnly.count) read-only")
    }
}
