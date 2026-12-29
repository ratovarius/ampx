import Foundation
import SwiftData

/// The stamp that says whether an export changed since its last import.
struct RekordboxFileStamp: Codable, Sendable, Equatable {
    let size: Int64
    let modifiedAt: Date
}

/// Issued only by `LibraryStore`, one live token per root; revoked when the root is removed or relocated, and
/// stale once any root is relocated (a plan writes rows in every root, matched against their old paths).
struct RekordboxSyncToken: Hashable, Sendable {
    let rootID: UUID
    fileprivate let nonce: UUID
    fileprivate let relocations: Int
}

/// Packed as stored in `LibraryTrack`.
struct LibraryMixData: Sendable {
    let beatGrid, phrases, vocals: Data?
    let level: RekordboxLevel?
}

struct RekordboxSourceSnapshot: Sendable, Equatable {
    let rootID: UUID
    let fileName: String
    let isPresent: Bool
    let stamp: RekordboxFileStamp?
    let lastImportAt: Date?
    let lastReport: RekordboxSyncReport?

    /// Present and matching at least one row. An export of an unrelated collection keeps its stamp and report
    /// (so it is not re-read) but shows nothing.
    var isShown: Bool {
        self.isPresent && (self.lastReport?.matched ?? 0) > 0
    }
}

/// Store side of the rekordbox sync (rekordbox sync spec § `LibraryStore.applyRekordbox`).
extension LibraryStore {
    /// Every root, available or not, and every row. `caseSensitivity` comes from the roots' volumes; a root
    /// missing from it is treated as case-sensitive.
    func rekordboxSnapshot(caseSensitivity: [UUID: Bool] = [:]) throws -> RekordboxLibrarySnapshot {
        let roots = try self.rekordboxRootPaths(caseSensitivity: caseSensitivity)
        let rows = try self.modelContext.fetch(FetchDescriptor<LibraryTrack>()).map {
            RekordboxRowSnapshot(
                id: $0.id, rootID: $0.rootID, relativePath: $0.relativePath, fileSize: $0.fileSize, duration: $0.duration,
                bpm: $0.bpm, musicalKey: $0.musicalKey, analysisSource: $0.analysisSource,
                rating: $0.rating, ratingSource: $0.ratingSource, rekordboxPlayCount: $0.rekordboxPlayCount,
                label: $0.label, remixer: $0.remixer, composer: $0.composer, grouping: $0.grouping, mix: $0.mix,
                beatGrid: $0.beatGrid, cues: $0.cues, rekordboxRating: $0.rekordboxRating,
                rekordboxEntry: $0.rekordboxEntry.flatMap { try? JSONDecoder().decode(RekordboxEntry.self, from: $0) },
                level: $0.level
            )
        }
        return RekordboxLibrarySnapshot(roots: roots, rows: rows)
    }

    func rekordboxRootPaths(caseSensitivity: [UUID: Bool]) throws -> [RekordboxRootPath] {
        try self.modelContext.fetch(FetchDescriptor<LibraryRoot>()).map {
            RekordboxRootPath(
                id: $0.id, path: $0.displayPath.precomposedStringWithCanonicalMapping,
                caseSensitive: caseSensitivity[$0.id] ?? true
            )
        }
    }

    func rekordboxSources() throws -> [RekordboxSourceSnapshot] {
        try self.modelContext.fetch(FetchDescriptor<RekordboxSource>()).map {
            let stamp: RekordboxFileStamp? = if let size = $0.stampSize, let date = $0.stampModifiedAt {
                RekordboxFileStamp(size: size, modifiedAt: date)
            } else {
                nil
            }
            return RekordboxSourceSnapshot(
                rootID: $0.rootID, fileName: $0.fileName, isPresent: $0.isPresent, stamp: stamp,
                lastImportAt: $0.lastImportAt,
                lastReport: $0.lastReport.flatMap { try? JSONDecoder().decode(RekordboxSyncReport.self, from: $0) }
            )
        }
    }

    func beginRekordboxSync(rootID: UUID) throws -> RekordboxSyncToken {
        guard try self.root(rootID) != nil else { throw LibraryStoreError.unknownRoot }
        let token = RekordboxSyncToken(rootID: rootID, nonce: UUID(), relocations: self.rootRelocations)
        self.rekordboxTokens[rootID] = token
        return token
    }

    func revokeRekordboxSync(rootID: UUID) {
        self.rekordboxTokens[rootID] = nil
    }

    /// One transaction: the plan's rows plus the root's source. Writes for rows that no longer exist are skipped.
    func applyRekordbox(
        _ plan: RekordboxImportPlan,
        fileName: String,
        stamp: RekordboxFileStamp,
        token: RekordboxSyncToken
    ) throws {
        try self.checkRekordbox(token)
        try self.commit(nil) {
            let changes = try self.writeRekordbox(plan.writes)
            try self.recordExport(fileName, stamp: stamp, report: plan.report, rootID: token.rootID)
                .lastImportAt = self.dependencies.now()
            return changes + [.rekordboxSourcesChanged]
        }
    }

    /// An export that is not read, because rekordbox is read directly. Its folder still takes part in
    /// `AmpX for rekordbox.xml`, which needs a record of an export.
    func recordUnreadExport(
        fileName: String,
        stamp: RekordboxFileStamp,
        report: RekordboxSyncReport,
        token: RekordboxSyncToken
    ) throws {
        try self.checkRekordbox(token)
        try self.commit(nil) {
            _ = try self.recordExport(fileName, stamp: stamp, report: report, rootID: token.rootID)
            return [.rekordboxSourcesChanged]
        }
    }

    private func recordExport(
        _ fileName: String,
        stamp: RekordboxFileStamp,
        report: RekordboxSyncReport,
        rootID: UUID
    ) throws -> RekordboxSource {
        let source = try self.rekordboxSource(rootID) ?? {
            let created = RekordboxSource(rootID: rootID, fileName: fileName)
            self.modelContext.insert(created)
            return created
        }()
        source.fileName = fileName
        source.isPresent = true
        source.stampSize = stamp.size
        source.stampModifiedAt = stamp.modifiedAt
        source.lastReport = try JSONEncoder().encode(report)
        return source
    }

    /// The same for an import that read rekordbox directly: every folder's token must hold, and no export is recorded.
    func applyRekordbox(_ plan: RekordboxImportPlan, tokens: [RekordboxSyncToken]) throws {
        for token in tokens {
            try self.checkRekordbox(token)
        }
        guard !plan.writes.isEmpty else { return }
        try self.commit(nil) {
            try self.writeRekordbox(plan.writes)
        }
    }

    private func writeRekordbox(_ writes: [RekordboxRowWrite]) throws -> [LibraryChange] {
        let rows = try Dictionary(
            uniqueKeysWithValues: self.modelContext.fetch(FetchDescriptor<LibraryTrack>()).map { ($0.id, $0) }
        )
        var roots: [UUID] = []
        for write in writes {
            guard let row = rows[write.rowID] else { continue }
            var values = write.values
            if row.rating != write.seenRating || row.ratingSource != write.seenSource {
                values.rating = row.rating
                values.ratingSource = row.ratingSource
            }
            if !write.writesRatings {
                values.rating = row.rating
                values.ratingSource = row.ratingSource
                values.rekordboxRating = row.rekordboxRating
            }
            try Self.apply(values, to: row)
            if !roots.contains(row.rootID) {
                roots.append(row.rootID)
            }
        }
        return Self.changes(in: roots)
    }

    /// What rekordbox knows about a row, for Automix.
    func mixData(rowID: UUID) throws -> LibraryMixData? {
        var descriptor = FetchDescriptor<LibraryTrack>(predicate: #Predicate { $0.id == rowID })
        descriptor.fetchLimit = 1
        return try self.modelContext.fetch(descriptor).first.map { track in
            LibraryMixData(
                beatGrid: track.beatGrid, phrases: track.phrases, vocals: track.vocals,
                level: track.level
            )
        }
    }

    /// The stamps of the analysis files each row was last read from.
    func analysisStamps() throws -> [UUID: [RekordboxAnalysisPart: Data]] {
        try Dictionary(uniqueKeysWithValues: self.modelContext.fetch(FetchDescriptor<LibraryTrack>()).map { track in
            var stamps: [RekordboxAnalysisPart: Data] = [:]
            stamps[.phrases] = track.phrasesStamp
            stamps[.vocals] = track.vocalsStamp
            stamps[.sound] = track.soundStamp
            return (track.id, stamps)
        })
    }

    /// One transaction for an import run; writes for rows that no longer exist are skipped.
    func applyRekordboxAnalysis(_ writes: [RekordboxAnalysisWrite]) throws {
        guard !writes.isEmpty else { return }
        try self.commit(nil) {
            let rows = try Dictionary(
                uniqueKeysWithValues: self.modelContext.fetch(FetchDescriptor<LibraryTrack>()).map { ($0.id, $0) }
            )
            var roots: [UUID] = []
            for write in writes {
                guard let row = rows[write.rowID] else { continue }
                switch write.part {
                case .phrases: (row.phrases, row.phrasesStamp) = (write.value, write.stamp)
                case .vocals: (row.vocals, row.vocalsStamp) = (write.value, write.stamp)
                case .sound: (row.sound, row.soundStamp) = (write.value, write.stamp)
                }
                if !roots.contains(row.rootID) {
                    roots.append(row.rootID)
                }
            }
            return Self.changes(in: roots)
        }
    }

    /// What rekordbox data written to these folders changes.
    private static func changes(in roots: [UUID]) -> [LibraryChange] {
        roots.isEmpty ? [] : roots.map { .rowsChanged(rootID: $0) } + [.mixDataChanged]
    }

    /// Rows with rekordbox values in available roots, not missing; limited to `rowIDs` when given (tag writing).
    /// Label, remixer, composer and grouping only ever come from rekordbox; BPM and key only when `analysisSource`
    /// says so, so a file's own BPM/key is never written back.
    func tagWriteRows(rowIDs: Set<UUID>?) throws -> [TagWriteRow] {
        let roots = try Dictionary(self.roots().filter(\.isAvailable).map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })
        return try self.modelContext.fetch(FetchDescriptor<LibraryTrack>())
            .filter { track in
                let hasRekordboxText = [track.label, track.remixer, track.composer, track.grouping].contains { $0 != nil }
                return (track.analysisSource == .rekordbox || hasRekordboxText) && !track.isMissing
                    && (rowIDs?.contains(track.id) ?? true)
            }
            .compactMap { track in
                let analysis = track.analysisSource == .rekordbox
                return roots[track.rootID].map { root in
                    TagWriteRow(
                        rowID: track.id, rootID: track.rootID, url: root.appendingPathComponent(track.relativePath),
                        bpm: analysis ? track.bpm : nil, musicalKey: analysis ? track.musicalKey : nil,
                        label: track.label, remixer: track.remixer,
                        composer: track.composer, grouping: track.grouping, tagsWrittenHash: track.tagsWrittenHash
                    )
                }
            }
            .sorted { $0.url.path < $1.url.path }
    }

    /// Records what was written to, or confirmed in, each file. Nothing displayed changes, so nothing is published.
    func markTagsWritten(_ hashes: [UUID: Data]) throws {
        guard !hashes.isEmpty else { return }
        try self.commit(nil) {
            for track in try self.modelContext.fetch(FetchDescriptor<LibraryTrack>()) {
                if let hash = hashes[track.id] {
                    track.tagsWrittenHash = hash
                }
            }
            return []
        }
    }

    /// The export is gone: keep its values, stamp and report, and mark it not present.
    func markRekordboxSourceAbsent(rootID: UUID) throws {
        try self.commit(nil) {
            guard let source = try self.rekordboxSource(rootID), source.isPresent else { return [] }
            source.isPresent = false
            return [.rekordboxSourcesChanged]
        }
    }

    func rekordboxSource(_ rootID: UUID) throws -> RekordboxSource? {
        var descriptor = FetchDescriptor<RekordboxSource>(predicate: #Predicate { $0.rootID == rootID })
        descriptor.fetchLimit = 1
        return try self.modelContext.fetch(descriptor).first
    }

    private func checkRekordbox(_ token: RekordboxSyncToken) throws {
        guard self.rekordboxTokens[token.rootID] == token, token.relocations == self.rootRelocations else {
            throw LibraryStoreError.revokedToken
        }
        guard try self.root(token.rootID) != nil else {
            self.rekordboxTokens[token.rootID] = nil
            throw LibraryStoreError.unknownRoot
        }
    }

    private static func apply(_ values: RekordboxRowValues, to row: LibraryTrack) throws {
        row.bpm = values.bpm
        row.musicalKey = values.musicalKey
        row.analysisSource = values.analysisSource
        row.camelotKey = values.musicalKey.flatMap(CamelotKey.from(musicalKey:))
        row.rating = values.rating
        row.ratingSource = values.ratingSource
        row.rekordboxRating = values.rekordboxRating
        row.rekordboxEntry = try values.rekordboxEntry.map { try JSONEncoder().encode($0) }
        row.rekordboxPlayCount = values.rekordboxPlayCount
        row.label = values.label
        row.remixer = values.remixer
        row.composer = values.composer
        row.grouping = values.grouping
        row.mix = values.mix
        row.beatGrid = values.beatGrid
        row.tempoSpread = values.beatGrid.flatMap(RekordboxBeatGrid.unpack).flatMap(RekordboxBeatGrid.tempoSpread)
        row.cues = values.cues
        row.level = values.level
    }
}

extension LibraryTrack {
    fileprivate var level: RekordboxLevel? {
        get { self.rekordboxGain.flatMap { gain in self.rekordboxPeak.map { RekordboxLevel(gain: gain, peak: $0) } } }
        set { (self.rekordboxGain, self.rekordboxPeak) = (newValue?.gain, newValue?.peak) }
    }
}
