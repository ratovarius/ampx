import AppKit
import AVFoundation
import Combine

/// A part of the Automix window that draws the mix at the current moment. While playback stands still it stops
/// animating and only follows new statuses and seeks.
class AutomixDisplayView: AmpXContinuousView {
    static let nextColor = NSColor(hex: 0x4FA8FF)
    static let swapColor = NSColor(hex: 0xFFB000)

    private weak var coordinator: AutomixCoordinator?
    private weak var audioPlayer: AudioPlayer?
    private var cancellables = Set<AnyCancellable>()

    init(skin: any AmpXSkin, audioPlayer: AudioPlayer) {
        self.audioPlayer = audioPlayer
        super.init(skin: skin)
        audioPlayer.$isPlaying
            .sink { [weak self] in self?.setContinuousRenderingPaused(!$0) }
            .store(in: &self.cancellables)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func follow(_ coordinator: AutomixCoordinator?) {
        self.coordinator = coordinator
        guard let coordinator, let audioPlayer = self.audioPlayer else { return }
        Publishers.Merge3(
            coordinator.$status.map { _ in }, audioPlayer.$isPlaying.map { _ in }, audioPlayer.playbackClock.$currentTime.map { _ in }
        )
        // `@Published` fires before the value changes.
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            guard let self, self.isContinuousRenderingPaused else { return }
            self.tick(at: CACurrentMediaTime())
        }
        .store(in: &self.cancellables)
    }

    override func tick(at time: TimeInterval) {
        if let clock = self.readClock(at: time) {
            self.show(clock, at: time)
        }
    }

    func readClock(at time: TimeInterval) -> MixClock? {
        guard let status = self.coordinator?.status else { return nil }
        return self.audioPlayer?.mixClock(status, at: time)
    }

    /// `time` is the display's clock, for what moves by itself.
    func show(_: MixClock, at _: TimeInterval) {
        self.needsDisplay = true
    }
}

extension AudioPlayer {
    /// The mix at host time `time`. Nil for the moment between another track starting and the coordinator noticing it.
    func mixClock(_ status: AutomixStatus, at time: TimeInterval) -> MixClock? {
        if let track = self.currentTrack, status.now != nil,
           track.id != (status.hasSwitched ? status.next : status.now)?.trackID
        {
            return nil
        }
        let live = self.liveClock(at: AVAudioTime.hostTime(forSeconds: time))
        return MixClock(status: status, fileTime: live?.fileTime ?? 0, rate: live?.rate ?? 1)
    }
}
