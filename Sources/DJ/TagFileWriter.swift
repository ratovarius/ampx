import Foundation
import os

private let writerLogger = Logger(subsystem: "com.ampx.macos", category: "TagWriter")

enum TagWriteOutcome: Sendable {
    case written, unchanged, unsupported, readOnly, failed, halted
}

/// Changes a music file's tags safely: a hidden copy is written, read back and checked before it replaces the
/// original, so a failure or a halt never leaves a damaged or half-written file behind.
struct TagFileWriter: Sendable {
    static let durationTolerance = 0.01
    static let temporaryMarker = ".ampx-tagwrite."

    let files: TagFileAccess

    func write(_ changes: [TagField: String], to url: URL, isHalted: () -> Bool = { false }) -> TagWriteOutcome {
        guard self.files.isWritable(url) else { return .readOnly }
        return self.replace(url, isHalted: isHalted, edit: { try self.files.write(changes, $0) }, isCorrect: { copy in
            let readBack = try self.files.read(copy)
            return changes.allSatisfy { Self.matches(readBack[$0.key], $0.value, field: $0.key) }
        })
    }

    /// 0 clears the rating. A file that already has these stars is not rewritten.
    func writeRating(_ stars: Int, to url: URL, isHalted: () -> Bool = { false }) -> TagWriteOutcome {
        guard TagFileIO.canHoldRating(url) else { return .unsupported }
        if (try? self.files.readRating(url)) == stars {
            return .unchanged
        }
        guard self.files.isWritable(url) else { return .readOnly }
        // Clearing a FLAC's rating removes its field.
        return self.replace(url, mayLose: "RATING", isHalted: isHalted, edit: { try self.files.writeRating(stars, $0) }, isCorrect: {
            try self.files.readRating($0) == stars
        })
    }

    /// Removes hidden copies an interrupted run left behind (a crash, power loss or an unmounted volume mid-write).
    func removeStaleCopies(in folders: Set<URL>) {
        let manager = FileManager.default
        for folder in folders {
            guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names where name.hasPrefix(".") && name.contains(Self.temporaryMarker) {
                try? manager.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    /// Copy, edit the copy, read it back and check it, then replace the original. The extension is kept so the
    /// copy is opened as the same container.
    private func replace(
        _ url: URL,
        mayLose removable: String? = nil,
        isHalted: () -> Bool,
        edit: (URL) throws -> Void,
        isCorrect: (URL) throws -> Bool
    ) -> TagWriteOutcome {
        let manager = FileManager.default
        let name = url.deletingPathExtension().lastPathComponent
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(name)\(Self.temporaryMarker)\(url.pathExtension)")
        defer { try? manager.removeItem(at: temp) }
        do {
            try? manager.removeItem(at: temp)
            let keysBefore = try self.files.otherKeys(url)
            try manager.copyItem(at: url, to: temp)
            try edit(temp)
            let lost = try Self.missing(keysBefore, from: self.files.otherKeys(temp)).filter { $0 != removable }
            guard lost.isEmpty else {
                let fields = lost.joined(separator: ", ")
                writerLogger.error("Writing \(url.path, privacy: .public) would drop \(fields, privacy: .public); original kept")
                return .failed
            }
            guard try isCorrect(temp) else {
                writerLogger.error("Read-back of \(url.path, privacy: .public) did not match; original kept")
                return .failed
            }
            guard try abs(self.files.duration(temp) - self.files.duration(url)) <= Self.durationTolerance else {
                writerLogger.error("Duration of \(url.path, privacy: .public) changed after writing; original kept")
                return .failed
            }
            guard !isHalted() else { return .halted }
            _ = try manager.replaceItemAt(url, withItemAt: temp)
            return .written
        } catch {
            writerLogger.error("Writing tags to \(url.path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    /// Items of `before` that `after` has fewer of.
    private static func missing(_ before: [String], from after: [String]) -> [String] {
        var counts: [String: Int] = [:]
        for key in after {
            counts[key, default: 0] += 1
        }
        var lost: [String] = []
        for key in before {
            if let count = counts[key], count > 0 {
                counts[key] = count - 1
            } else {
                lost.append(key)
            }
        }
        return lost
    }

    private static func matches(_ found: String?, _ expected: String, field: TagField) -> Bool {
        guard let found = found?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        if field == .bpm, let number = TagWritePlanner.tempo(found), let wanted = TagWritePlanner.tempo(expected) {
            return Int(number.rounded()) == Int(wanted.rounded())
        }
        return found == expected
    }
}
