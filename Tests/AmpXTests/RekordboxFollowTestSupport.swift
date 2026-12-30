@testable import AmpX
import AVFoundation
import os
import XCTest

/// rekordbox with songs that a test loads and plays.
final class FakeRekordboxInput: RekordboxInput {
    struct NoOutput: Error {}

    struct State {
        var version: String? = "6.8.8"
        var files: [RekordboxOpenFile] = []
        /// What plays from `start`; silence after it. Nil when no sound arrives at all.
        var sound: [Float]? = []
        var start = 0.0
        var fails = false
        var stops = 0
        /// Listing the files never answers, also not when cancelled.
        var hangs = false
        var hanging: [CheckedContinuation<Void, Never>] = []
    }

    let state = OSAllocatedUnfairLock(initialState: State())
    private let time: @Sendable () -> Double

    init(time: @escaping @Sendable () -> Double) {
        self.time = time
    }

    func set(_ change: @Sendable (inout State) -> Void) {
        self.state.withLock(change)
    }

    func play(_ sound: [Float]) {
        let now = self.time()
        self.state.withLock { ($0.sound, $0.start) = (sound, now) }
    }

    func version() async -> String? {
        self.state.withLock { $0.version }
    }

    /// Lets go of what hangs.
    func release() {
        self.state.withLock { state in
            state.hangs = false
            defer { state.hanging = [] }
            return state.hanging
        }.forEach { $0.resume() }
    }

    func openFiles() async throws -> [RekordboxOpenFile] {
        if self.state.withLock({ $0.hangs }) {
            await withCheckedContinuation { continuation in self.state.withLock { $0.hanging.append(continuation) } }
        }
        return self.state.withLock { $0.files }
    }

    func latest() async throws -> (samples: [Float], host: Double)? {
        let now = self.time(), state = self.state.withLock { $0 }
        if state.fails {
            throw NoOutput()
        }
        guard let sound = state.sound else { return nil }
        let end = Int((now - state.start) * SoundTestSong.sampleRate)
        let samples = (max(0, end - 96000) ..< end).map { $0 < sound.count ? sound[$0] : 0 }
        return (samples, now)
    }

    func stop() async {
        self.state.withLock { $0.stops += 1 }
    }
}

/// A folder with audio files, and rekordbox's own folder with its database and analysis.
struct RekordboxFollowFixture {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let database: RekordboxDatabase

    init() throws {
        self.database = try RekordboxDatabaseTestSupport.make(in: self.folder)
    }

    var lookup: RekordboxTrackLookup {
        let folder = self.folder, database = self.database
        return RekordboxTrackLookup(folder: { folder }, database: { _ in database })
    }

    func remove() {
        try? FileManager.default.removeItem(at: self.folder)
    }

    func file(_ name: String, _ samples: [Float], sampleRate: Double = SoundTestSong.sampleRate) throws -> RekordboxOpenFile {
        let url = self.folder.appendingPathComponent("\(name).wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = buffer.frameCapacity
        try XCTUnwrap(buffer.floatChannelData)[0].update(from: samples, count: samples.count)
        try file.write(from: buffer)
        return try RekordboxOpenFile(path: url.path.precomposedStringWithCanonicalMapping, bookmark: url.bookmarkData())
    }

    /// Puts a file into rekordbox's collection: 140 BPM from 0 s, and sections by their beat and kind (1 intro, 5 drop).
    func analyse(_ file: RekordboxOpenFile, title: String, sections: [(Int, Int)] = [(1, 5)]) throws {
        let id = UUID().uuidString
        let analysis = self.folder.appendingPathComponent("share/PIONEER/USBANLZ/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: analysis, withIntermediateDirectories: true)
        try ANLZTestData.dat(path: "?/a.wav", firstBeat: (0, 140, 1)).write(to: analysis.appendingPathComponent("ANLZ0000.DAT"))
        try ANLZTestData.ext(mood: 1, endBeat: 1000, entries: sections, masked: true)
            .write(to: analysis.appendingPathComponent("ANLZ0000.EXT"))
        try RekordboxDatabaseTestSupport.open(self.database).execute(
            """
            insert into djmdContent (ID, FolderPath, Title, BPM, AnalysisDataPath, rb_local_deleted)
            values (?, ?, ?, 14000, '/PIONEER/USBANLZ/\(id)/ANLZ0000.DAT', 0)
            """,
            [id, file.path, title]
        )
    }
}
