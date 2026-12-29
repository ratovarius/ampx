@testable import AmpX
import XCTest

/// The service that lists what rekordbox has open (follow rekordbox spec § How it works, 1).
final class RekordboxFilesTests: XCTestCase {
    func testListsOpenAudioFilesOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appendingPathComponent("a.WAV"), text = folder.appendingPathComponent("b.txt")
        try Data([1]).write(to: audio)
        try Data([1]).write(to: text)
        let handles = try [audio, audio, text].map { try FileHandle(forReadingFrom: $0) }

        let here = { openAudioFiles(pid: getpid()).filter { $0.contains(folder.lastPathComponent) } }
        XCTAssertEqual(here().map { ($0 as NSString).lastPathComponent }, ["a.WAV"])
        try handles.forEach { try $0.close() }
        XCTAssertEqual(here(), [])
    }

    func testAProcessThatIsGoneHasNoFiles() {
        XCTAssertEqual(openAudioFiles(pid: -1), [])
    }

    /// With or without rekordbox running.
    func testTheAppReachesItsService() async throws {
        let files = try await RekordboxFilesClient().openFiles()
        XCTAssertTrue(files.allSatisfy { $0.path.hasPrefix("/") && !$0.bookmark.isEmpty })
    }
}
