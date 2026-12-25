import Foundation
import os
import QuartzCore

private let lightsLogger = Logger(subsystem: "com.ampx.macos", category: "Lights")

/// Runs the timeline every few milliseconds, away from the main thread so that a busy interface can't hold up the beat.
actor LightsPump {
    private static let interval = Duration.milliseconds(5)

    private let makeOutput: @Sendable () throws -> any LightsOutput
    private var output: (any LightsOutput)?
    private var timeline = LightsTimeline()
    private var moment: LightsMoment?
    private var loop: Task<Void, Never>?

    init(makeOutput: @escaping @Sendable () throws -> any LightsOutput) {
        self.makeOutput = makeOutput
    }

    /// Creates the source, or releases every note and removes it. False when it is off afterwards.
    @discardableResult
    func setOn(_ on: Bool) -> Bool {
        if on, self.output == nil {
            do {
                self.output = try self.makeOutput()
            } catch {
                lightsLogger.error("No MIDI source: \(String(describing: error), privacy: .public)")
            }
        } else if !on, let output = self.output {
            self.loop?.cancel()
            self.loop = nil
            let messages = self.timeline.release(at: CACurrentMediaTime())
            output.send(messages)
            // CoreMIDI holds each message until its time and drops the rest when the source closes. Blocking for these
            // few milliseconds keeps a quick off and on in order.
            if let last = messages.last {
                Thread.sleep(forTimeInterval: max(0, last.host - CACurrentMediaTime()) + 0.01)
            }
            output.close()
            self.output = nil
            self.moment = nil
            self.timeline = LightsTimeline()
        }
        return self.output != nil
    }

    /// Ignored when older than the last one.
    func update(_ moment: LightsMoment) {
        guard self.output != nil, moment.host >= self.moment?.host ?? 0 else { return }
        self.moment = moment
        guard self.loop == nil else { return }
        self.loop = Task(priority: .high) {
            while !Task.isCancelled, self.step() {
                try? await Task.sleep(for: Self.interval, tolerance: .zero)
            }
        }
    }

    /// False once there is nothing to send until the next moment.
    private func step() -> Bool {
        guard let output = self.output, let moment = self.moment else { return false }
        let messages = self.timeline.advance(to: CACurrentMediaTime(), moment)
        if !messages.isEmpty {
            output.send(messages)
        }
        if self.timeline.isIdle {
            self.loop = nil
            return false
        }
        return true
    }
}
