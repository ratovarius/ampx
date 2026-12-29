@testable import AmpX
import os
import QuartzCore

/// Records what the pump sends, and when.
final class FakeLightsOutput: LightsOutput {
    struct State {
        var sent: [(message: LightsMessage, at: Double)] = []
        var isClosed = false
        var sentAfterClose = 0
    }

    let state = OSAllocatedUnfairLock(initialState: State())

    var kinds: [LightsMessage.Kind] {
        self.state.withLock { $0.sent.map(\.message.kind) }
    }

    var isClosed: Bool {
        self.state.withLock { $0.isClosed }
    }

    func send(_ messages: [LightsMessage]) {
        let now = CACurrentMediaTime()
        self.state.withLock { state in
            state.sent += messages.map { ($0, now) }
            state.sentAfterClose += state.isClosed ? messages.count : 0
        }
    }

    func close() {
        self.state.withLock { $0.isClosed = true }
    }
}
