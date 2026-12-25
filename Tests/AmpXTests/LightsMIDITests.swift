@testable import AmpX
import AVFoundation
import CoreMIDI
import os
import XCTest

/// Lights spec § The MIDI contract, through CoreMIDI, and the pump that sends it.
final class LightsMIDITests: XCTestCase {
    private struct Received: Equatable {
        let word: UInt32
        let time: MIDITimeStamp
    }

    /// Records what a source sends, as Lightkey would receive it.
    private final class Listener {
        private let words = OSAllocatedUnfairLock(initialState: [Received]())
        private var client = MIDIClientRef()
        private var port = MIDIPortRef()

        init(source: MIDIEndpointRef) {
            let words = self.words
            XCTAssertEqual(MIDIClientCreateWithBlock("AmpX Test Listener" as CFString, &self.client, nil), noErr)
            XCTAssertEqual(MIDIInputPortCreateWithProtocol(self.client, "In" as CFString, ._1_0, &self.port) { list, _ in
                for packet in list.unsafeSequence() {
                    // Messages for the same time can share a packet.
                    let received = packet.words().map { Received(word: $0, time: packet.pointee.timeStamp) }
                    words.withLock { $0 += received }
                }
            }, noErr)
            XCTAssertEqual(MIDIPortConnectSource(self.port, source, nil), noErr)
        }

        deinit {
            MIDIPortDispose(self.port)
        }

        func wait(for count: Int) async throws -> [Received] {
            for _ in 0 ..< 200 where self.words.withLock({ $0.count }) < count {
                try await Task.sleep(for: .milliseconds(10))
            }
            return self.words.withLock { $0 }
        }
    }

    private let testID: MIDIUniqueID = 0x416D_7059

    private func source(_ id: MIDIUniqueID) -> MIDIEndpointRef? {
        (0 ..< MIDIGetNumberOfSources()).map(MIDIGetSource).first {
            var found: MIDIUniqueID = 0
            return MIDIObjectGetIntegerProperty($0, kMIDIPropertyUniqueID, &found) == noErr && found == id
        }
    }

    private func name(_ source: MIDIEndpointRef) -> String? {
        var name: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(source, kMIDIPropertyName, &name)
        return name?.takeRetainedValue() as String?
    }

    func testMessagesArriveWithTheirTimes() async throws {
        let output = try LightsMIDISource(name: "AmpX Test", uniqueID: self.testID)
        let listener = try Listener(source: XCTUnwrap(self.source(self.testID)))
        let now = CACurrentMediaTime()
        let kinds: [LightsMessage.Kind] = [.start, .clock, .noteOn(60), .noteOff(60), .stop]
        let messages = kinds.enumerated().map { LightsMessage(kind: $0.element, host: now + 0.02 + Double($0.offset) * 0.001) }
        output.send(messages)
        defer { output.close() }

        let received = try await listener.wait(for: kinds.count)
        XCTAssertEqual(received.map(\.word), [0x10FA_0000, 0x10F8_0000, 0x2090_3C7F, 0x2080_3C00, 0x10FC_0000])
        XCTAssertEqual(received.map(\.time), messages.map { AVAudioTime.hostTime(forSeconds: $0.host) })
    }

    func testSourceExistsOnlyWhileOpen() throws {
        XCTAssertNil(self.source(self.testID))
        for _ in 0 ..< 2 {
            let output = try LightsMIDISource(name: "AmpX Test", uniqueID: self.testID)
            XCTAssertEqual(try self.name(XCTUnwrap(self.source(self.testID))), "AmpX Test")
            output.close()
            XCTAssertNil(self.source(self.testID))
        }
    }

    // MARK: - The pump

    /// 120 BPM, with a bar line 30 ms from now.
    private func moment(_ transport: LightsMoment.Transport = .playing) -> LightsMoment {
        var status = AutomixStatus()
        status.phase = .off
        status.now = AutomixStatus.Deck(
            trackID: UUID(), url: nil, title: "", bpm: 120, camelot: nil,
            grid: MixGrid(segments: [RekordboxBeat(start: 0, bpm: 120, meter: "4/4", beat: 1)], duration: 400), duration: 400
        )
        return LightsMoment(
            transport: transport, clock: MixClock(status: status, fileTime: 9.97, rate: 1), host: CACurrentMediaTime()
        )
    }

    func testPumpRunsWithoutTheMainThread() async {
        let output = FakeLightsOutput()
        let pump = LightsPump { output }
        let isOn = await pump.setOn(true)
        XCTAssertTrue(isOn)
        await pump.update(self.moment())
        await MainActor.run { Thread.sleep(forTimeInterval: 0.5) }
        let clocks = output.state.withLock { $0.sent.filter { $0.message.kind == .clock } }
        XCTAssertGreaterThanOrEqual(clocks.count, 20)
        XCTAssertTrue(clocks.allSatisfy { $0.at <= $0.message.host })
        await pump.setOn(false)
    }

    /// Work that fills Swift's shared threads, such as a library scan, must not hold up the beat.
    func testPumpRunsWhileEveryTaskThreadIsBusy() async {
        let output = FakeLightsOutput()
        let pump = LightsPump { output }
        await pump.setOn(true)
        await pump.update(self.moment())
        let end = CACurrentMediaTime() + 0.5
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 2 * ProcessInfo.processInfo.activeProcessorCount {
                group.addTask {
                    while CACurrentMediaTime() < end {}
                }
            }
        }
        let clocks = output.state.withLock { $0.sent.filter { $0.message.kind == .clock && $0.at < end } }
        XCTAssertGreaterThanOrEqual(clocks.count, 20)
        await pump.setOn(false)
    }

    func testTurningOffReleasesThenCloses() async throws {
        let output = FakeLightsOutput()
        let pump = LightsPump { output }
        await pump.setOn(true)
        await pump.update(self.moment())
        try await Task.sleep(for: .milliseconds(150))
        await pump.setOn(false)
        let count = output.state.withLock { state in
            XCTAssertTrue(state.isClosed)
            XCTAssertEqual(state.sent.suffix(2).map(\.message.kind), [.stop, .noteOff(62)])
            return state.sent.count
        }
        await pump.update(self.moment())
        try await Task.sleep(for: .milliseconds(50))
        output.state.withLock {
            XCTAssertEqual($0.sent.count, count)
            XCTAssertEqual($0.sentAfterClose, 0)
        }
    }

    /// CoreMIDI drops what it still holds when a source closes, and lights would stay on.
    func testLastNotesArriveBeforeTheSourceCloses() async throws {
        let id = self.testID
        for _ in 0 ..< 5 {
            let pump = LightsPump { try LightsMIDISource(name: "AmpX Test", uniqueID: id) }
            await pump.setOn(true)
            let listener = try Listener(source: XCTUnwrap(self.source(id)))
            await pump.update(self.moment())
            try await Task.sleep(for: .milliseconds(120))
            await pump.setOn(false)
            XCTAssertNil(self.source(id))
            try await Task.sleep(for: .milliseconds(50))
            let words = try await listener.wait(for: 0).map(\.word)
            XCTAssertEqual(words.suffix(2), [0x10FC_0000, 0x2080_3E00])
        }
    }

    /// An idle pump wakes up for the next moment, and an older one doesn't replace a newer one.
    func testPumpFollowsTheNewestMoment() async throws {
        let output = FakeLightsOutput()
        let pump = LightsPump { output }
        await pump.setOn(true)
        let playing = self.moment()
        try await Task.sleep(for: .milliseconds(5))
        await pump.update(self.moment(.paused))
        await pump.update(playing)
        try await Task.sleep(for: .milliseconds(50))
        output.state.withLock { XCTAssertTrue($0.sent.isEmpty) }
        await pump.update(self.moment())
        try await Task.sleep(for: .milliseconds(100))
        output.state.withLock { XCTAssertFalse($0.sent.isEmpty) }
        await pump.setOn(false)
    }

    func testPumpWithoutASourceStaysOff() async {
        let pump = LightsPump { throw LightsMIDISource.Failure(status: -1) }
        let isOn = await pump.setOn(true)
        XCTAssertFalse(isOn)
    }
}
