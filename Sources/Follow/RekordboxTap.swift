import AVFoundation
import CoreAudio
import os

/// Listens to the first two channels, the master, of rekordbox's output (follow rekordbox spec § How it works, 3). The
/// headphones are on channels 3 and 4. rekordbox stays audible, and nothing is stored.
final class RekordboxTap: RekordboxSound {
    struct Failure: Error {
        let status: OSStatus
    }

    /// What the tap was made for.
    private struct Output: Equatable {
        /// Another one after the controller was unplugged, with the same `uid`.
        let device: AudioObjectID
        let uid: String
        let sampleRate: Double
        let channels: Int
    }

    private struct Objects {
        var tap = AudioObjectID(kAudioObjectUnknown)
        var device = AudioObjectID(kAudioObjectUnknown)
        var io: AudioDeviceIOProcID?

        mutating func destroy() {
            if let io = self.io {
                AudioDeviceStop(self.device, io)
                AudioDeviceDestroyIOProcID(self.device, io)
            }
            if self.device != kAudioObjectUnknown {
                AudioHardwareDestroyAggregateDevice(self.device)
            }
            if self.tap != kAudioObjectUnknown {
                AudioHardwareDestroyProcessTap(self.tap)
            }
            self = Objects()
        }
    }

    private let process: AudioObjectID
    private let output: Output
    /// Core Audio calls the block on `queue`, not on its real-time thread, so a lock and allocations are fine there.
    private let ring: OSAllocatedUnfairLock<SoundRing>
    private let objects: OSAllocatedUnfairLock<Objects>

    /// Creates the tap and starts it.
    init(pid: pid_t) throws {
        let process = try Self.process(pid)
        guard let output = Self.output(of: process) else { throw Failure(status: kAudioHardwareBadDeviceError) }
        let ring = OSAllocatedUnfairLock(uncheckedState: SoundRing())
        var objects = Objects()
        do {
            try Self.start(&objects, process: process, output: output, ring: ring)
        } catch {
            objects.destroy()
            throw error
        }
        self.process = process
        self.output = output
        self.ring = ring
        self.objects = OSAllocatedUnfairLock(uncheckedState: objects)
    }

    deinit {
        self.stop()
    }

    var latest: (samples: [Float], host: Double)? {
        self.ring.withLockUnchecked { $0.latest }
    }

    /// False when rekordbox's output changed or went away: make a new tap.
    var isCurrent: Bool {
        Self.output(of: self.process) == self.output
    }

    func stop() {
        self.objects.withLockUnchecked { $0.destroy() }
    }

    private static func start(
        _ objects: inout Objects, process: AudioObjectID, output: Output, ring: OSAllocatedUnfairLock<SoundRing>
    ) throws {
        let description = CATapDescription(processes: [process], deviceUID: output.uid, stream: 0)
        description.name = "AmpX listens to rekordbox"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try self.check(AudioHardwareCreateProcessTap(description, &objects.tap))

        var format = AudioStreamBasicDescription()
        try self.check(objects.tap.read(kAudioTapPropertyFormat, into: &format))
        let sampleRate = format.mSampleRate
        guard format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32, sampleRate > 0 else {
            throw Failure(status: kAudioDeviceUnsupportedFormatError)
        }

        // Without the auto-start key, with which AudioDeviceStart can wait for ever for rekordbox's first sound.
        let device: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AmpX listens to rekordbox",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true],
            ],
        ]
        try self.check(AudioHardwareCreateAggregateDevice(device as CFDictionary, &objects.device))

        let queue = DispatchQueue(label: "com.ampx.macos.rekordbox-tap", qos: .userInitiated)
        try self.check(AudioDeviceCreateIOProcIDWithBlock(&objects.io, objects.device, queue) { _, input, time, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let host = AVAudioTime.seconds(forHostTime: time.pointee.mHostTime)
            ring.withLockUnchecked { $0.append(buffers, sampleRate: sampleRate, host: host) }
        })
        try self.check(AudioDeviceStart(objects.device, objects.io))
    }

    private static func process(_ pid: pid_t) throws -> AudioObjectID {
        var process = AudioObjectID(kAudioObjectUnknown)
        try self.check(AudioObjectID(kAudioObjectSystemObject).read(
            kAudioHardwarePropertyTranslatePIDToProcessObject, qualifier: pid, into: &process
        ))
        // rekordbox runs, but has no sound yet.
        guard process != kAudioObjectUnknown else { throw Failure(status: kAudioHardwareBadObjectError) }
        return process
    }

    /// Of the devices rekordbox plays to, the one with the most channels: the controller, not the Mac's speakers.
    private static func output(of process: AudioObjectID) -> Output? {
        let outputs = process.objects(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
            .compactMap { device -> Output? in
                var uid: Unmanaged<CFString>?
                var sampleRate = 0.0
                guard device.read(kAudioDevicePropertyDeviceUID, into: &uid) == noErr, let uid,
                      device.read(kAudioDevicePropertyNominalSampleRate, into: &sampleRate) == noErr
                else { return nil }
                return Output(
                    device: device, uid: uid.takeRetainedValue() as String, sampleRate: sampleRate, channels: device.outputChannels
                )
            }
        return outputs.dropFirst().reduce(outputs.first) { best, output in
            output.channels > best?.channels ?? 0 ? output : best
        }
    }

    private static func check(_ status: OSStatus) throws {
        guard status == noErr else { throw Failure(status: status) }
    }
}

private extension AudioObjectID {
    /// `value` has to be of the property's own type.
    func read<Value>(_ selector: AudioObjectPropertySelector, into value: inout Value) -> OSStatus {
        var address = Self.address(selector), size = UInt32(MemoryLayout<Value>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(self, &address, 0, nil, &size, $0) }
    }

    func read<Value>(_ selector: AudioObjectPropertySelector, qualifier: pid_t, into value: inout Value) -> OSStatus {
        var address = Self.address(selector), size = UInt32(MemoryLayout<Value>.size), qualifier = qualifier
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(self, &address, UInt32(MemoryLayout<pid_t>.size), &qualifier, &size, $0)
        }
    }

    func objects(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> [AudioObjectID] {
        var address = Self.address(selector, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    var outputChannels: Int {
        self.objects(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput).reduce(0) { sum, stream in
            var format = AudioStreamBasicDescription()
            return stream.read(kAudioStreamPropertyVirtualFormat, into: &format) == noErr ? sum + Int(format.mChannelsPerFrame) : sum
        }
    }

    static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
