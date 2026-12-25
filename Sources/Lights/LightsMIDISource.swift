import AVFoundation
import CoreMIDI

/// Where the lights' messages go.
protocol LightsOutput: Sendable {
    func send(_ messages: [LightsMessage])
    func close()
}

/// The virtual MIDI source that Lightkey listens to (Lights spec § The MIDI contract).
struct LightsMIDISource: LightsOutput {
    struct Failure: Error {
        let status: OSStatus

        static func check(_ status: OSStatus) throws(Failure) {
            guard status == noErr else { throw Failure(status: status) }
        }
    }

    /// One for as long as AmpX runs: once an app disposes its last client, it may not get another.
    private static let client = Result { () throws(Failure) -> MIDIClientRef in
        var client = MIDIClientRef()
        try Failure.check(MIDIClientCreateWithBlock("AmpX" as CFString, &client, nil))
        return client
    }

    private let source: MIDIEndpointRef

    /// With a fixed `uniqueID`, Lightkey recognises the source each time it comes back.
    init(name: String = "AmpX", uniqueID: MIDIUniqueID = 0x416D_7058) throws {
        var source = MIDIEndpointRef()
        try Failure.check(MIDISourceCreateWithProtocol(Self.client.get(), name as CFString, ._1_0, &source))
        // Another copy of AmpX can hold the ID; the source works without it.
        MIDIObjectSetIntegerProperty(source, kMIDIPropertyUniqueID, uniqueID)
        self.source = source
    }

    func send(_ messages: [LightsMessage]) {
        for message in messages {
            var list = MIDIEventList()
            var word = message.kind.word
            let packet = MIDIEventListInit(&list, ._1_0)
            _ = MIDIEventListAdd(
                &list, MemoryLayout<MIDIEventList>.size, packet, AVAudioTime.hostTime(forSeconds: message.host), 1, &word
            )
            MIDIReceivedEventList(self.source, &list)
        }
    }

    func close() {
        MIDIEndpointDispose(self.source)
    }
}

private extension LightsMessage.Kind {
    /// The message as a MIDI 1.0 universal packet: notes on channel 1 at full velocity.
    var word: UInt32 {
        switch self {
        case .clock: 0x10F8_0000
        case .start: 0x10FA_0000
        case .stop: 0x10FC_0000
        case let .noteOn(note): 0x2090_007F | UInt32(note) << 8
        case let .noteOff(note): 0x2080_0000 | UInt32(note) << 8
        }
    }
}
