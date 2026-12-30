import Foundation
import os
import QuartzCore

private let lightsLogger = Logger(subsystem: "com.ampx.macos", category: "Lights")

/// Runs the timeline every few milliseconds. The beat can't wait for a busy interface, nor for the threads that tasks
/// share, which a library scan can fill: so it has a queue of its own instead of a sleeping task.
actor LightsPump {
    private static let interval = DispatchTimeInterval.milliseconds(5)

    private let queue = DispatchSerialQueue(label: "com.ampx.lights", qos: .userInteractive)
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        self.queue.asUnownedSerialExecutor()
    }

    /// Lightkey misses what comes right after the source appears, and a look is only sent once.
    private let settling: Double
    private var readyAt = 0.0
    private let makeOutput: @Sendable () throws -> any LightsOutput
    private var output: (any LightsOutput)?
    private var timeline = LightsTimeline()
    private var moment: LightsMoment?
    private var timer: (any DispatchSourceTimer)?

    init(settling: Double = 0, makeOutput: @escaping @Sendable () throws -> any LightsOutput) {
        self.settling = settling
        self.makeOutput = makeOutput
    }

    /// Creates the source, or releases every note and removes it. False when it is off afterwards.
    @discardableResult
    func setOn(_ on: Bool) -> Bool {
        if on, self.output == nil {
            do {
                self.output = try self.makeOutput()
                self.readyAt = CACurrentMediaTime() + self.settling
            } catch {
                lightsLogger.error("No MIDI source: \(String(describing: error), privacy: .public)")
            }
        } else if !on, let output = self.output {
            self.stopTimer()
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
        guard self.timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: self.queue)
        timer.schedule(deadline: .now(), repeating: Self.interval, leeway: .nanoseconds(0))
        timer.setEventHandler { [weak self] in
            self?.assumeIsolated { $0.step() }
        }
        self.timer = timer
        timer.resume()
    }

    private func stopTimer() {
        self.timer?.cancel()
        self.timer = nil
    }

    private func step() {
        guard let output = self.output, let moment = self.moment, CACurrentMediaTime() >= self.readyAt else { return }
        let messages = self.timeline.advance(to: CACurrentMediaTime(), moment)
        if !messages.isEmpty {
            output.send(messages)
        }
        // Nothing more to send until the next moment.
        if self.timeline.isIdle {
            self.stopTimer()
        }
    }
}
