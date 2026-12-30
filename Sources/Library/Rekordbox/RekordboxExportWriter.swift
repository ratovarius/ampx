import Foundation

/// A track waiting in From AmpX.
struct RekordboxExportTrack: Equatable, Sendable {
    let path, title, artist: String
    let album, genre: String?
    let trackNumber: Int?
    let duration: Double
    let size: Int64
    let rating: Int
    /// What rekordbox has for the track; nil when it is new there.
    var entry: RekordboxEntry?
}

/// The XML rekordbox reads as its "rekordbox xml" library: one playlist, From AmpX (track ratings spec § The XML).
enum RekordboxExportWriter {
    static let fileName = "AmpX for rekordbox.xml"

    static func xml(_ tracks: [RekordboxExportTrack]) -> Data {
        let count = String(tracks.count)
        let keys = tracks.indices.map { String($0 + 1) }
        let root = self.element("DJ_PLAYLISTS", [("Version", "1.0.0")], [
            self.element("PRODUCT", [("Name", "AmpX"), ("Version", "1.0"), ("Company", "AmpX")]),
            self.element("COLLECTION", [("Entries", count)], zip(keys, tracks).map { key, track in
                self.element("TRACK", [("TrackID", key)] + self.attributes(track))
            }),
            self.element("PLAYLISTS", [], [
                self.element("NODE", [("Type", "0"), ("Name", "ROOT"), ("Count", "1")], [
                    self.element(
                        "NODE", [("Name", "From AmpX"), ("Type", "1"), ("KeyType", "0"), ("Entries", count)],
                        keys.map { self.element("TRACK", [("Key", $0)]) }
                    ),
                ]),
            ]),
        ])
        let document = XMLDocument(rootElement: root)
        document.version = "1.0"
        document.characterEncoding = "UTF-8"
        return document.xmlData(options: .nodePrettyPrint)
    }

    /// Precomposed, and escaping everything but unreserved characters, as rekordbox reads it.
    static func location(_ path: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")
        let path = path.precomposedStringWithCanonicalMapping
        return "file://localhost" + (path.addingPercentEncoding(withAllowedCharacters: plain) ?? path)
    }

    /// For a track rekordbox has, an import replaces the title and resets missing numbers, so its own values go back.
    private static func attributes(_ track: RekordboxExportTrack) -> [(String, String)] {
        let rating = ("Rating", String(track.rating * 51))
        if let entry = track.entry {
            return [
                ("Name", entry.title), ("Artist", entry.artist), ("TrackNumber", String(entry.trackNumber)),
                ("DiscNumber", String(entry.discNumber)), ("PlayCount", String(entry.playCount)), rating, ("Location", entry.location),
            ]
        }
        let optional = [("Album", track.album), ("Genre", track.genre), ("TrackNumber", track.trackNumber.map(String.init))]
        return [("Name", track.title), ("Artist", track.artist)]
            + optional.compactMap { name, value in value.map { (name, $0) } }
            + [("TotalTime", String(Int(track.duration.rounded()))), ("Size", String(track.size)), rating]
            + [("Location", self.location(track.path))]
    }

    private static func element(_ name: String, _ attributes: [(String, String)], _ children: [XMLElement] = []) -> XMLElement {
        let element = XMLElement(name: name)
        for (key, value) in attributes {
            let node = XMLNode(kind: .attribute)
            node.name = key
            // Control characters, which some tags hold, are not allowed in XML.
            node.stringValue = String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.value >= 0x20 }))
            element.addAttribute(node)
        }
        element.setChildren(children)
        return element
    }
}
