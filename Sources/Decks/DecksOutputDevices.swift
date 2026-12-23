import CoreAudio
import Foundation
import os

/// An audio output the console can play through.
struct OutputDevice: Equatable, Sendable {
    enum Kind: Sendable {
        case builtInSpeakers, builtInHeadphones, usb, bluetooth, other
    }

    let id: AudioDeviceID
    let uid: String
    let name: String
    let kind: Kind
}

/// Where the headphones (cue) go: a device by UID, the main device's right channel, or nowhere.
enum OutputChoice: Equatable, Sendable {
    case device(String)
    case split
    case off

    /// The `UserDefaults` form; `off` is never a saved choice.
    var stored: String? {
        switch self {
        case let .device(uid): "device:\(uid)"
        case .split: "split"
        case .off: nil
        }
    }

    init?(stored: String) {
        if stored == "split" {
            self = .split
        } else if stored.hasPrefix("device:") {
            self = .device(String(stored.dropFirst("device:".count)))
        } else {
            return nil
        }
    }
}

/// Practice Decks spec § Outputs: which devices to use and how to route them. Pure.
enum DecksOutputDefaults {
    static let mainKey = "AmpXDecksMainOutput"
    static let headphonesKey = "AmpXDecksHeadphonesOutput"

    /// Main = built-in speakers; headphones = USB, else built-in headphones, else off. Saved choices win while
    /// their device is present. Split is only ever the user's choice, and never on the speakers.
    static func choose(devices: [OutputDevice], savedMain: String?, savedHeadphones: OutputChoice?) -> (main: String?, headphones: OutputChoice) {
        let uids = Set(devices.map(\.uid))
        let main = savedMain.flatMap { uids.contains($0) ? $0 : nil }
            ?? devices.first { $0.kind == .builtInSpeakers }?.uid
            ?? devices.first { $0.kind != .other }?.uid
            ?? devices.first?.uid
        if let savedHeadphones, self.routing(main: main, headphones: savedHeadphones, devices: devices) != .mainOnly {
            return (main, savedHeadphones)
        }
        let candidates = devices.filter { $0.uid != main }
        if let usb = candidates.first(where: { $0.kind == .usb }) ?? candidates.first(where: { $0.kind == .builtInHeadphones }) {
            return (main, .device(usb.uid))
        }
        return (main, .off)
    }

    /// Never Split on the speakers: the cue would play out loud.
    static func routing(main: String?, headphones: OutputChoice, devices: [OutputDevice]) -> DecksRouting {
        let mainDevice = devices.first { $0.uid == main }
        switch headphones {
        case let .device(uid):
            return uid != main && mainDevice != nil && devices.contains { $0.uid == uid } ? .twoDevices : .mainOnly
        case .split:
            return mainDevice == nil || mainDevice?.kind == .builtInSpeakers ? .mainOnly : .split
        case .off:
            return .mainOnly
        }
    }
}

enum DecksOutputError: Error {
    case coreAudio(OSStatus)
}

/// The output devices as the session sees them; a seam for tests.
@MainActor
protocol DecksOutputHardware: AnyObject {
    var devices: [OutputDevice] { get }
    var onChange: (@MainActor () -> Void)? { get set }
    func makeAggregate(main: String, headphones: String) throws -> AudioDeviceID
    func destroyAggregate()
    func invalidate()
}

/// The system's output devices, a listener for changes, and the private aggregate device that joins the main
/// and headphones devices (main = clock, drift correction on the headphones).
@MainActor
final class DecksOutputDevices: DecksOutputHardware {
    private(set) var devices: [OutputDevice] = []
    /// Called on the main queue when devices come or go.
    var onChange: (@MainActor () -> Void)?
    private(set) var aggregateID: AudioDeviceID?
    private var listener: AudioObjectPropertyListenerBlock?
    private let logger = Logger(subsystem: "com.ampx.macos", category: "Decks")
    private nonisolated static let devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
    )

    init() {
        self.devices = Self.outputDevices()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.devices = Self.outputDevices()
                self.onChange?()
            }
        }
        var address = Self.devicesAddress
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block) == noErr {
            self.listener = block
        }
    }

    /// Removes the listener and any aggregate; the window calls it on close.
    func invalidate() {
        if let listener = self.listener {
            var address = Self.devicesAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
            self.listener = nil
        }
        self.destroyAggregate()
    }

    /// A private aggregate of `main` (outputs 1–2, the clock) and `headphones` (outputs 3–4, drift-corrected).
    func makeAggregate(main: String, headphones: String) throws -> AudioDeviceID {
        self.destroyAggregate()
        let description: [String: Any] = [
            kAudioAggregateDeviceUIDKey: "com.ampx.decks.aggregate.\(UUID().uuidString)",
            kAudioAggregateDeviceNameKey: "AmpX Decks",
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceMainSubDeviceKey: main,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: main],
                [kAudioSubDeviceUIDKey: headphones, kAudioSubDeviceDriftCompensationKey: 1],
            ],
        ]
        var id = AudioDeviceID(0)
        let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &id)
        guard status == noErr else { throw DecksOutputError.coreAudio(status) }
        self.aggregateID = id
        return id
    }

    func destroyAggregate() {
        guard let id = self.aggregateID else { return }
        let status = AudioHardwareDestroyAggregateDevice(id)
        if status != noErr {
            self.logger.error("Could not destroy the decks aggregate device: \(status)")
        }
        self.aggregateID = nil
    }

    // MARK: - CoreAudio queries

    nonisolated static func outputDevices() -> [OutputDevice] {
        var address = self.devicesAddress
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard self.outputChannels(id) > 0, let uid = self.string(id, kAudioDevicePropertyDeviceUID),
                  !uid.hasPrefix("com.ampx.decks.aggregate")
            else { return nil }
            let name = self.string(id, kAudioObjectPropertyName) ?? uid
            return OutputDevice(id: id, uid: uid, name: name, kind: self.kind(id, name: name))
        }
    }

    private nonisolated static func kind(_ id: AudioDeviceID, name: String) -> OutputDevice.Kind {
        switch self.uint32(id, kAudioDevicePropertyTransportType, scope: kAudioObjectPropertyScopeGlobal) {
        case kAudioDeviceTransportTypeBuiltIn:
            let source = self.uint32(id, kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput)
            if source == Self.fourCC("hdpn") || name.localizedCaseInsensitiveContains("Headphones") {
                return .builtInHeadphones
            }
            return .builtInSpeakers
        case kAudioDeviceTransportTypeUSB:
            return .usb
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return .bluetooth
        default:
            return .other
        }
    }

    private nonisolated static func fourCC(_ code: String) -> UInt32 {
        code.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }

    private nonisolated static func outputChannels(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private nonisolated static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private nonisolated static func uint32(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
