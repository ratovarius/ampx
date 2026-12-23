import Foundation

/// The standard tag fields DJ mode writes (DJ mode spec Revision 2 § Tag writing).
enum TagField: String, CaseIterable, Codable, Sendable {
    case bpm, key, label, remixer, composer, grouping
}

/// Swift face of the TagLib bridge: reads and writes only `TagField`s, leaving every other tag untouched.
enum TagFileIO {
    static func read(_ url: URL) throws -> [TagField: String] {
        let fields = try AmpXTagFile.readFields(atPath: url.path)
        return Dictionary(uniqueKeysWithValues: fields.compactMap { key, value in TagField(rawValue: key).map { ($0, value) } })
    }

    /// Every other tag item in the file, one entry per item (see `AmpXTagFile.otherKeys`).
    static func otherKeys(_ url: URL) throws -> [String] {
        try AmpXTagFile.otherKeys(atPath: url.path)
    }

    static func write(_ fields: [TagField: String], to url: URL) throws {
        try AmpXTagFile.writeFields(Dictionary(uniqueKeysWithValues: fields.map { ($0.key.rawValue, $0.value) }), toPath: url.path)
    }

    /// The formats rekordbox and other players read a star rating from.
    static func canHoldRating(_ url: URL) -> Bool {
        ["mp3", "aif", "aiff", "wav", "flac"].contains(url.pathExtension.lowercased())
    }

    static func readRating(_ url: URL) throws -> Int {
        try AmpXTagFile.readRating(atPath: url.path).intValue
    }

    static func writeRating(_ stars: Int, to url: URL) throws {
        try AmpXTagFile.writeRating(stars, toPath: url.path)
    }
}
