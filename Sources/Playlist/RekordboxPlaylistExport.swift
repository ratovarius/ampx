import Foundation

/// The Playlist as an M3U8 that rekordbox imports (Export for rekordbox spec): absolute NFC paths, so rekordbox
/// matches the tracks it already analysed.
enum RekordboxPlaylistExport {
    static func content(for tracks: [Track]) -> String {
        var content = "#EXTM3U\n"
        for track in tracks {
            guard let url = track.url else { continue }
            content += "#EXTINF:\(Int(track.duration.rounded())),\(track.artist) - \(track.title)\n"
            content += url.standardizedFileURL.path.precomposedStringWithCanonicalMapping + "\n"
        }
        return content
    }

    static func defaultFileName(playlistName: String?, date: Date) -> String {
        if let playlistName, !playlistName.isEmpty {
            return "\(playlistName).m3u8"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "AmpX set \(formatter.string(from: date)).m3u8"
    }
}
