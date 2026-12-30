import Foundation

/// The padding an MP3 encoder adds before the music. rekordbox counts it as audio and macOS skips it, so an imported
/// grid sits this much late (Automix sound spec § Beat correction).
enum EncoderPadding {
    private static let lame = 2257
    private static let otherEncoder = 1105
    private static let noHeader = 529

    static func seconds(for url: URL) -> Double {
        guard url.pathExtension.lowercased() == "mp3", let file = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? file.close() }
        guard let id3 = try? file.read(upToCount: 10), (try? file.seek(toOffset: self.audioStart(id3: Array(id3)))) != nil,
              let audio = try? file.read(upToCount: 8192)
        else { return 0 }
        return self.seconds(audio: audio)
    }

    /// `audio` starts right after any ID3v2 tag.
    static func seconds(audio: Data) -> Double {
        let bytes = Array(audio)
        guard let start = bytes.indices.first(where: { self.sampleRate(bytes, frame: $0) != nil }),
              let sampleRate = self.sampleRate(bytes, frame: start)
        else { return 0 }
        return Double(self.samples(Array(bytes[start...]))) / sampleRate
    }

    private static func audioStart(id3: [UInt8]) -> UInt64 {
        guard id3.count == 10, id3.starts(with: Array("ID3".utf8)) else { return 0 }
        let size = id3[6...].reduce(UInt64(0)) { $0 << 7 | UInt64($1 & 0x7F) }
        let footer: UInt64 = id3[5] & 0x10 == 0 ? 0 : 10
        return 10 + size + footer
    }

    /// The sample rate of the MPEG-1 Layer III frame at `frame`; nil when there is none.
    private static func sampleRate(_ bytes: [UInt8], frame: Int) -> Double? {
        guard frame + 4 <= bytes.count, bytes[frame] == 0xFF, bytes[frame + 1] & 0xFE == 0xFA,
              (1 ... 14).contains(bytes[frame + 2] >> 4)
        else { return nil }
        let rates: [Double] = [44100, 48000, 32000]
        let index = Int(bytes[frame + 2] >> 2 & 0x03)
        return index < rates.count ? rates[index] : nil
    }

    private static func samples(_ frame: [UInt8]) -> Int {
        let markers = [Array("Xing".utf8), Array("Info".utf8)]
        let marker = frame.indices.prefix(200).first { index in markers.contains { frame[index...].starts(with: $0) } }
        guard let marker, marker + 8 <= frame.count else { return self.noHeader }
        // The encoder tag follows the fields the flags name: frames, bytes, seek table, quality.
        let sizes = [4, 4, 100, 4]
        let tag = sizes.indices.reduce(marker + 8) { frame[marker + 7] >> $1 & 1 == 1 ? $0 + sizes[$1] : $0 }
        return frame.dropFirst(tag).starts(with: Array("LAME".utf8)) ? self.lame : self.otherEncoder
    }
}
