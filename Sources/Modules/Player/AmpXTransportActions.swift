import Foundation

@MainActor
enum AmpXTransportActions {
    static func make(
        for icon: AmpXIcon,
        audioPlayer: AudioPlayer,
        playlistManager: PlaylistManager
    ) -> (() -> Void)? {
        switch icon {
        case .previous: { [weak playlistManager] in playlistManager?.previous() }
        case .play: { [weak audioPlayer] in audioPlayer?.playOrResume() }
        case .pause: { [weak audioPlayer] in audioPlayer?.pause() }
        case .stop: { [weak audioPlayer] in audioPlayer?.stop() }
        case .next: { [weak playlistManager] in playlistManager?.next() }
        default: nil
        }
    }

    /// Name and global shortcut (`AmpXKeyRouter`) of a transport key.
    static func toolTip(for icon: AmpXIcon) -> String? {
        switch icon {
        case .previous: "Previous (Z)"
        case .play: "Play (X)"
        case .pause: "Pause (C)"
        case .stop: "Stop (V)"
        case .next: "Next (B)"
        case .eject: "Add files (L)"
        case .repeat: "Repeat (R)"
        default: nil
        }
    }
}
