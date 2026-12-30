import Foundation

/// A part of a track with vocals, in file seconds.
struct VocalStretch: Equatable, Sendable {
    let start, end: Double
}

/// Vocals and sound numbers from rekordbox's analysis files (better mixes spec § Data). Any unexpected value yields nil,
/// never a guess.
enum RekordboxSoundAnalysis {
    static let soundCount = 64
    private static let packVersion: UInt8 = 1

    // MARK: - Files

    /// The vocal stretches in an `ANLZ0000.2EX` (`PVDI`), by rekordbox's own rule: runs less than 6 s apart are joined,
    /// and a stretch reaches certainty 3 and lasts over 6 s. Empty: no vocals.
    static func vocals(ex2: Data) -> [VocalStretch]? {
        guard let section = RekordboxAnalysisFile.section("PVDI", in: [UInt8](ex2)), section.count >= 24,
              RekordboxAnalysisFile.u32(section[...], 12) == 1024, RekordboxAnalysisFile.u16(section, 16) == 22050,
              RekordboxAnalysisFile.u16(section, 18) == 1, Int(RekordboxAnalysisFile.u32(section[...], 20)) == section.count - 24
        else { return nil }
        let step = 1024.0 / 22050, limit = 6.0
        var runs: [(first: Int, last: Int, certainty: UInt8)] = []
        for (index, byte) in section.dropFirst(24).enumerated() where byte > 0 {
            guard byte <= 4 else { return nil }
            if let run = runs.last, Double(index - run.last - 1) * step < limit {
                runs[runs.count - 1] = (run.first, index, max(run.certainty, byte))
            } else {
                runs.append((index, index, byte))
            }
        }
        return runs.filter { $0.certainty >= 3 && Double($0.last + 1 - $0.first) * step > limit }
            .map { VocalStretch(start: Double($0.first) * step, end: Double($0.last + 1) * step) }
    }

    /// The 64 numbers that describe the whole track's sound, in an `ANLZ0000.3EX`.
    static func sound(ex3: Data) -> [Float]? {
        guard case let .array(items) = MessagePackReader.value(in: ex3)?["embedding"]?["d6"], items.count == self.soundCount
        else { return nil }
        let numbers = items.compactMap { item -> Float? in
            guard case let .number(value) = item, Float(value).isFinite else { return nil }
            return Float(value)
        }
        return numbers.count == items.count ? numbers : nil
    }

    // MARK: - Storage

    /// `LibraryTrack.vocals`: a version byte, then each stretch's start and end as little-endian Float32.
    static func pack(vocals: [VocalStretch]) -> Data {
        self.pack(vocals.flatMap { [Float($0.start), Float($0.end)] })
    }

    static func unpackVocals(_ data: Data) -> [VocalStretch]? {
        guard let values = self.unpack(data), values.count.isMultiple(of: 2) else { return nil }
        return stride(from: 0, to: values.count, by: 2).map {
            VocalStretch(start: Double(values[$0]), end: Double(values[$0 + 1]))
        }
    }

    /// `LibraryTrack.sound`: a version byte, then the numbers as little-endian Float32.
    static func pack(sound: [Float]) -> Data {
        self.pack(sound)
    }

    static func unpackSound(_ data: Data) -> [Float]? {
        self.unpack(data).flatMap { $0.count == self.soundCount ? $0 : nil }
    }

    private static func pack(_ values: [Float]) -> Data {
        Data([self.packVersion] + values.flatMap { value in (0 ..< 4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) } })
    }

    private static func unpack(_ data: Data) -> [Float]? {
        let bytes = [UInt8](data)
        guard bytes.first == self.packVersion, (bytes.count - 1).isMultiple(of: 4) else { return nil }
        // As one expression, this takes Xcode 26's compiler too long.
        return stride(from: 1, to: bytes.count, by: 4).map { offset -> Float in
            var bits: UInt32 = 0
            for index in 0 ..< 4 {
                bits |= UInt32(bytes[offset + index]) << (index * 8)
            }
            return Float(bitPattern: bits)
        }
    }
}
