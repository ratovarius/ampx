import Combine
import Foundation

/// The playing track's marks, looked up in the library by its file (waveforms spec § Data). The Player and the large
/// visualizer ask for them on their display ticks.
@MainActor
final class PlayingTrackMarks {
    private let library: @MainActor () -> AutomixLibrary?
    private var url: URL?
    private var found: TrackMarks?
    private var lookup: Task<Void, Never>?
    private var cancellable: AnyCancellable?

    init(tracks: AnyPublisher<Track?, Never>, library: @escaping @MainActor () -> AutomixLibrary?) {
        self.library = library
        self.cancellable = tracks.map { $0?.url }
            .removeDuplicates()
            .sink { [weak self] in self?.follow($0) }
    }

    /// Nil while they are being looked up.
    func marks(for url: URL) -> TrackMarks? {
        url == self.url ? self.found : nil
    }

    /// The library opened or changed. What is known stays until the answer is there.
    func reload() {
        self.lookup?.cancel()
        guard let url = self.url else { return }
        guard let library = self.library() else {
            self.found = self.found ?? .empty
            return
        }
        self.lookup = Task { [weak self] in
            // The player's duration still belongs to the last track here: 0 takes the library's.
            let track = await library.track(url: url, duration: 0).track
            guard !Task.isCancelled else { return }
            self?.found = TrackMarks(track)
        }
    }

    private func follow(_ url: URL?) {
        self.url = url
        self.found = nil
        self.reload()
    }
}
