@testable import AmpX
import XCTest

/// Automix sound spec § Beat correction.
final class EncoderPaddingTests: XCTestCase {
    /// An MPEG-1 Layer III stereo frame; `tag` is the encoder tag after a Xing header with all four fields.
    private func frame(marker: String?, tag: String? = nil, rate48k: Bool = false) -> Data {
        var data = Data([0xFF, 0xFB, rate48k ? 0x94 : 0x90, 0x00]) + Data(count: 413)
        guard let marker else { return data }
        data.replaceSubrange(36 ..< 40, with: Data(marker.utf8))
        data[43] = 0x0F
        if let tag {
            data.replaceSubrange(156 ..< 160, with: Data(tag.utf8))
        }
        return data
    }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try data.write(to: url)
        self.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testLAME() {
        XCTAssertEqual(EncoderPadding.seconds(audio: self.frame(marker: "Xing", tag: "LAME")), 2257.0 / 44100)
        XCTAssertEqual(EncoderPadding.seconds(audio: self.frame(marker: "Info", tag: "LAME")), 2257.0 / 44100)
    }

    func testLAME48k() {
        XCTAssertEqual(EncoderPadding.seconds(audio: self.frame(marker: "Xing", tag: "LAME", rate48k: true)), 2257.0 / 48000)
    }

    func testOtherEncoders() {
        XCTAssertEqual(EncoderPadding.seconds(audio: self.frame(marker: "Info", tag: "Lavc")), 1105.0 / 44100)
        XCTAssertEqual(EncoderPadding.seconds(audio: self.frame(marker: "Xing", tag: "Lame")), 1105.0 / 44100)
        XCTAssertEqual(EncoderPadding.seconds(audio: self.frame(marker: "Xing")), 1105.0 / 44100)
    }

    /// The tag follows only the fields the flags name: here just the frame count.
    func testTagPositionFollowsFlags() {
        var data = self.frame(marker: "Info")
        data[43] = 0x01
        data.replaceSubrange(48 ..< 52, with: Data("LAME".utf8))
        XCTAssertEqual(EncoderPadding.seconds(audio: data), 2257.0 / 44100)
    }

    func testNoHeader() {
        XCTAssertEqual(EncoderPadding.seconds(audio: self.frame(marker: nil)), 529.0 / 44100)
    }

    func testNotMPEG1LayerIII() {
        XCTAssertEqual(EncoderPadding.seconds(audio: Data()), 0)
        XCTAssertEqual(EncoderPadding.seconds(audio: Data(count: 500)), 0)
    }

    func testFileSkipsID3Artwork() throws {
        // 300,000 as a syncsafe size: 0x12, 0x27, 0x60.
        let tag = Data([0x49, 0x44, 0x33, 3, 0, 0, 0x00, 0x12, 0x27, 0x60]) + Data(repeating: 0xFF, count: 300_000)
        let url = try self.file("art.mp3", tag + self.frame(marker: "Xing", tag: "LAME"))
        XCTAssertEqual(EncoderPadding.seconds(for: url), 2257.0 / 44100)
    }

    func testOtherFormatsAndMissingFile() throws {
        let wav = try self.file("x.wav", self.frame(marker: "Xing", tag: "LAME"))
        XCTAssertEqual(EncoderPadding.seconds(for: wav), 0)
        XCTAssertEqual(EncoderPadding.seconds(for: URL(fileURLWithPath: "/nowhere/x.mp3")), 0)
    }
}
