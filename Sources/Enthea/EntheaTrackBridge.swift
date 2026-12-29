import Foundation

/// Pushes natively computed timelines into ENTHEA and drives the `AUDIO.fileEl` playhead shim.
///
/// Analysis runs off the main actor. Position updates are coalesced (~8 Hz) so they do not
/// compete with the 60 Hz audio-bin push.
final class EntheaTrackBridge: @unchecked Sendable {
    private struct Request: Equatable {
        let url: URL
        let sections: [TrackMarks.Section]?
        let drops: [Double]?
    }

    private let queue = DispatchQueue(label: "com.ampx.enthea.track")
    private weak var evaluator: EntheaJavaScriptEvaluating?
    private var analysisGeneration = 0
    private var request: Request?
    /// What the page shows, kept for when it reloads.
    private var timeline: EntheaTimeline?
    private var lastPositionPush: CFAbsoluteTime = 0
    private var lastSeconds: TimeInterval = -1
    private var lastPaused: Bool?
    private var positionInFlight = false
    private var _isActive = false

    var isActive: Bool {
        get { self.queue.sync { self._isActive } }
        set { self.queue.sync { self._isActive = newValue } }
    }

    /// Minimum interval between `setPosition` IPC calls.
    private let positionInterval: CFAbsoluteTime = 1.0 / 8.0

    init(evaluator: EntheaJavaScriptEvaluating? = nil) {
        self.evaluator = evaluator
    }

    func attach(evaluator: EntheaJavaScriptEvaluating?) {
        self.queue.sync { self.evaluator = evaluator }
    }

    /// Cancel in-flight analysis and clear the JS timeline.
    func clearTimeline() {
        self.queue.sync {
            self.analysisGeneration += 1
            self.request = nil
            self.timeline = nil
            self.sendTimeline()
        }
    }

    /// After the WebView reloads, push the timeline again (page state was wiped).
    func hostDidBecomeReady() {
        self.queue.sync {
            if self.timeline != nil {
                self.sendTimeline()
            }
        }
    }

    /// Sends rekordbox's sections and drops, or analyzes the file of a track without them. `marks` is nil while they
    /// are being looked up. Called on every display tick: the same track and marks again do nothing.
    func trackDidChange(url: URL?, marks: TrackMarks? = .empty, duration: Double = 0) {
        self.queue.sync {
            let request = url.map { Request(url: $0, sections: marks?.sections, drops: marks?.drops) }
            guard request != self.request else { return }
            self.request = request
            self.analysisGeneration += 1
            self.timeline = marks.flatMap { EntheaTimeline(marks: $0, duration: duration) }
            self.sendTimeline()
            if let url, marks != nil, self.timeline == nil {
                self.analyze(url, generation: self.analysisGeneration)
            }
        }
    }

    /// On `queue`.
    private func analyze(_ url: URL, generation: Int) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let timeline = try? EntheaTrackAnalyzer.analyze(url: url) else { return }
            self?.queue.sync {
                guard let self, self.analysisGeneration == generation else { return }
                self.timeline = timeline
                self.sendTimeline()
            }
        }
    }

    /// On `queue`.
    private func sendTimeline() {
        let json = self.timeline.flatMap { try? $0.jsonObjectString() } ?? "null"
        self.evaluator?.evaluateJavaScript("window.winampAudio&&window.winampAudio.setTimeline(\(json));", completionHandler: nil)
    }

    /// Drive `AUDIO.fileEl` clock. Call from the host display timer; internally rate-limits.
    func tickPosition(seconds: TimeInterval, paused: Bool) {
        let work: (EntheaJavaScriptEvaluating, String)? = self.queue.sync {
            let inFlight = self.positionInFlight
            let now = CFAbsoluteTimeGetCurrent()
            let due = (now - self.lastPositionPush) >= self.positionInterval
                || self.lastPaused != paused
                || abs(seconds - self.lastSeconds) > 0.5
            guard self._isActive, let evaluator = self.evaluator, !inFlight, due else {
                return nil
            }
            self.lastPositionPush = now
            self.lastSeconds = seconds
            self.lastPaused = paused
            self.positionInFlight = true
            let js = "window.winampAudio&&window.winampAudio.setPosition(\(seconds),\(paused ? "true" : "false"));"
            return (evaluator, js)
        }
        guard let work else { return }
        work.0.evaluateJavaScript(work.1) { [weak self] _, _ in
            self?.queue.sync { self?.positionInFlight = false }
        }
    }
}
