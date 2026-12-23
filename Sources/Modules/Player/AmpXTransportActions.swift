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
        case .play:
            { [weak audioPlayer, weak playlistManager] in
                guard !self.startsPlaylist(audioPlayer: audioPlayer, playlistManager: playlistManager) else { return }
                audioPlayer?.playOrResume()
            }
        case .pause: { [weak audioPlayer] in audioPlayer?.pause() }
        case .stop: { [weak audioPlayer] in audioPlayer?.stop() }
        case .next: { [weak playlistManager] in playlistManager?.next() }
        default: nil
        }
    }

    /// For every Play key and menu item, before it plays: true when no track was current and the Playlist took over.
    static func startsPlaylist(audioPlayer: AudioPlayer?, playlistManager: PlaylistManager?) -> Bool {
        guard let audioPlayer, let playlistManager else { return false }
        return playlistManager.startIfNothingLoaded(isActive: audioPlayer.isPlaying || audioPlayer.isPaused)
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
