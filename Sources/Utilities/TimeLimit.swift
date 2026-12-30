import Foundation

/// Returns when the task has ended or the time is over, whichever comes first. The task goes on.
@MainActor
func wait(for task: Task<Void, Never>?, atMost timeout: Duration) async {
    guard let task else { return }
    let gate = Gate()
    await withCheckedContinuation { continuation in
        gate.continuation = continuation
        Task { @MainActor in
            await task.value
            gate.open()
        }
        Task { @MainActor in
            try? await Task.sleep(for: timeout)
            gate.open()
        }
    }
}

/// Resumes once.
@MainActor
private final class Gate {
    var continuation: CheckedContinuation<Void, Never>?

    func open() {
        self.continuation?.resume()
        self.continuation = nil
    }
}
