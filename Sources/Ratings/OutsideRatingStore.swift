import Foundation
import os

private let ratingLogger = Logger(subsystem: "com.ampx.macos", category: "Ratings")

/// The first rating of a file that joins the library.
struct InitialRating: Sendable, Equatable {
    let stars: Int
    let source: RatingSource

    /// Stars given in AmpX before the file joined, then the ones in its tag.
    static func reader(_ outside: OutsideRatingStore) -> @Sendable (URL, Data?) async -> InitialRating? {
        { url, fingerprint in
            if let fingerprint, let stars = await outside.rating(fingerprint: fingerprint) {
                return InitialRating(stars: stars, source: .user)
            }
            guard TagFileIO.canHoldRating(url), let stars = try? TagFileIO.readRating(url), stars > 0 else { return nil }
            return InitialRating(stars: stars, source: .fileTag)
        }
    }
}

/// Ratings of files that no Library folder holds, in a small JSON file (track ratings spec § Tracks outside the
/// Library). Each one is also written into its file, shortly after the last click.
actor OutsideRatingStore {
    private struct Entry: Codable {
        let path: String
        /// Finds the file again once it is moved into a Library folder.
        var fingerprint: Data?
        let rating: Int
    }

    static var defaultURL: URL {
        LibraryContainerFactory.defaultURL.deletingLastPathComponent().appendingPathComponent("OutsideRatings.json")
    }

    private let fileURL: URL?
    private let writer: TagFileWriter
    private let ratingDelay: Duration
    private var loaded: [String: Entry]?
    /// Files whose tag is still to be written, by path key.
    private var waiting: [String: URL] = [:]
    private var timer: Task<Void, Never>?

    /// A nil `fileURL` keeps the ratings in memory (tests).
    init(fileURL: URL?, writer: TagFileWriter, ratingDelay: Duration = .seconds(2)) {
        self.fileURL = fileURL
        self.writer = writer
        self.ratingDelay = ratingDelay
    }

    /// Stars by path key.
    func all() -> [String: Int] {
        self.entries().mapValues(\.rating)
    }

    func rating(fingerprint: Data) -> Int? {
        self.entries().values.first { $0.fingerprint == fingerprint }?.rating
    }

    /// 0 forgets the rating.
    func set(_ stars: Int, for url: URL) {
        let key = TrackRatings.pathKey(url)
        var entries = self.entries()
        entries[key] = stars == 0 ? nil : Entry(path: key, fingerprint: try? LibraryFingerprint.read(from: url), rating: stars)
        self.save(entries)

        self.waiting[key] = url
        self.timer?.cancel()
        self.timer = Task {
            guard await (try? Task.sleep(for: self.ratingDelay)) != nil else { return }
            self.flush()
        }
    }

    /// Writes the waiting tags now.
    func flush() {
        self.timer?.cancel()
        self.timer = nil
        guard !self.waiting.isEmpty else { return }
        var entries = self.entries()
        for (key, url) in self.waiting where self.writer.writeRating(entries[key]?.rating ?? 0, to: url) == .written {
            // Writing the tag changed the content the fingerprint describes.
            entries[key]?.fingerprint = try? LibraryFingerprint.read(from: url)
        }
        self.waiting = [:]
        self.save(entries)
    }

    private func entries() -> [String: Entry] {
        if let loaded = self.loaded {
            return loaded
        }
        let entries = self.read()
        self.loaded = entries
        return entries
    }

    private func read() -> [String: Entry] {
        guard let fileURL = self.fileURL, let data = try? Data(contentsOf: fileURL) else { return [:] }
        do {
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            return Dictionary(entries.map { ($0.path, $0) }, uniquingKeysWith: { _, last in last })
        } catch {
            ratingLogger
                .error("Ratings of files outside the library are damaged; kept aside: \(error.localizedDescription, privacy: .public)")
            let aside = fileURL.deletingPathExtension().appendingPathExtension("damaged.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: fileURL, to: aside)
            return [:]
        }
    }

    private func save(_ entries: [String: Entry]) {
        self.loaded = entries
        guard let fileURL = self.fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries.values.sorted { $0.path < $1.path }).write(to: fileURL, options: .atomic)
        } catch {
            ratingLogger.error("Saving ratings failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
