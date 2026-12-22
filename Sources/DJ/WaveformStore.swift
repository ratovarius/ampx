import Foundation

/// The waveforms of the tracks on screen, computed one at a time in the background. A file that can't be read keeps
/// an empty lane.
@MainActor
final class WaveformStore {
    var onChange: (() -> Void)?

    private let compute: @Sendable (URL) async throws -> WaveformPeaks
    private var wanted: [URL] = []
    private var ready: [URL: WaveformPeaks] = [:]
    private var failed: Set<URL> = []
    private var running: (url: URL, task: Task<Void, Never>)?

    init(compute: @escaping @Sendable (URL) async throws -> WaveformPeaks = WaveformPeaks.compute) {
        self.compute = compute
    }

    func peaks(for url: URL) -> WaveformPeaks? {
        self.ready[url]
    }

    /// Computes what is missing of `urls`, in order, and forgets every other track.
    func keep(_ urls: [URL]) {
        guard urls != self.wanted else { return }
        self.wanted = urls
        self.ready = self.ready.filter { urls.contains($0.key) }
        self.failed.formIntersection(urls)
        if let running, !urls.contains(running.url) {
            running.task.cancel()
            self.running = nil
        }
        self.computeNext()
    }

    private func computeNext() {
        guard self.running == nil,
              let url = self.wanted.first(where: { self.ready[$0] == nil && !self.failed.contains($0) })
        else { return }
        let compute = self.compute
        let task = Task { [weak self] in
            let work = Task.detached(priority: .utility) { try await compute(url) }
            let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.running = nil
            switch result {
            case let .success(peaks): self.ready[url] = peaks
            case .failure: self.failed.insert(url)
            }
            self.onChange?()
            self.computeNext()
        }
        self.running = (url, task)
    }
}
