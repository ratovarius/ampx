import AppKit
import Combine

@MainActor
final class PlaylistFooterView: AmpXDrawingView {
    private static let miniTransportIcons: [AmpXIcon] = [.previous, .play, .pause, .stop, .next]

    private let manager: PlaylistManager
    private let audioPlayer: AudioPlayer
    private let keyboardAdapter: PlaylistKeyboardAdapter
    let listOptionsMenu: PlaylistListOptionsMenu
    private let menuActions: PlaylistFooterMenuActions

    private var footerButtonsViews: [AmpXButton] = []
    private var miniTransportButtons: [AmpXButton] = []
    private let summaryReadout: PlaylistReadout
    private let elapsedTotalReadout: PlaylistReadout
    private let remainingReadout: PlaylistReadout
    private var cancellables = Set<AnyCancellable>()

    var reference: PlaylistReferencePresentation? {
        didSet {
            self.summaryReadout.referenceText = self.reference?.summaryText
            self.elapsedTotalReadout.referenceText = self.reference?.elapsedTotalText
            self.remainingReadout.referenceText = self.reference?.remainingText
        }
    }

    init(
        skin: any AmpXSkin,
        manager: PlaylistManager,
        audioPlayer: AudioPlayer,
        keyboardAdapter: PlaylistKeyboardAdapter,
        listOptionsMenu: PlaylistListOptionsMenu? = nil
    ) {
        self.manager = manager
        self.audioPlayer = audioPlayer
        self.keyboardAdapter = keyboardAdapter
        self.listOptionsMenu = listOptionsMenu ?? PlaylistListOptionsMenu(manager: manager, keyboardAdapter: keyboardAdapter)
        self.menuActions = PlaylistFooterMenuActions(manager: manager, keyboardAdapter: keyboardAdapter)
        self.summaryReadout = PlaylistReadout(skin: skin)
        self.elapsedTotalReadout = PlaylistReadout(skin: skin)
        self.remainingReadout = PlaylistReadout(skin: skin)
        super.init(skin: skin)
        self.configureControls()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setPlaybackIcon(_ icon: AmpXIcon?) {
        for button in self.miniTransportButtons {
            button.isActive = button.icon == icon
        }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        self.layoutControls()
    }

    private func configureControls() {
        self.manager.$tracks.sink { [weak self] tracks in
            self?.summaryReadout.text = Self.summary(for: tracks)
        }.store(in: &self.cancellables)

        self.audioPlayer.$currentTrack
            .map { [weak audioPlayer] track -> AnyPublisher<TimeInterval, Never> in
                guard let audioPlayer, let track else { return Just(0).eraseToAnyPublisher() }
                // A new track is published before the decoder replaces the previous duration.
                let initial = track.id == audioPlayer.currentTrack?.id ? audioPlayer.duration : 0
                return audioPlayer.$duration.dropFirst()
                    .prepend(initial)
                    .map { $0 > 0 ? $0 : track.duration }
                    .eraseToAnyPublisher()
            }
            .switchToLatest()
            .combineLatest(self.audioPlayer.playbackClock.$currentTime.map { $0.rounded(.down) }.removeDuplicates())
            .sink { [weak self] duration, elapsed in
                let times = Self.trackTimes(elapsed: elapsed, duration: duration)
                self?.elapsedTotalReadout.text = times.progress
                self?.remainingReadout.text = times.remaining
            }.store(in: &self.cancellables)

        for (label, _) in AmpXMetrics.playlistFooterButtons {
            let button = AmpXButton(skin: skin)
            button.label = label
            button.applyKeyLabelStyle()
            button.accessibilityTitle = label
            button.toolTip = Self.toolTips[label]
            button.action = { [weak self, weak button] in
                guard let button else { return }
                self?.showMenu(for: label, button: button)
            }
            self.footerButtonsViews.append(button)
            addSubview(button)
        }

        for (index, icon) in Self.miniTransportIcons.enumerated() {
            let button = AmpXButton(skin: skin)
            button.icon = icon
            button.iconRect = AmpXMetrics.playlistFooterTransport[index].glyph
            button.accessibilityTitle = self.miniTransportLabel(for: icon)
            button.toolTip = AmpXTransportActions.toolTip(for: icon)
            button.action = self.transportAction(for: icon)
            self.miniTransportButtons.append(button)
            addSubview(button)
        }

        addSubview(self.summaryReadout)
        addSubview(self.elapsedTotalReadout)
        addSubview(self.remainingReadout)
        self.layoutControls()
    }

    static let toolTips = [
        "ADD": "Add files or folders",
        "REM": "Remove tracks",
        "SEL": "Select tracks",
        "MISC": "Sort tracks and show their info",
        "LIST OPTS": "Start, save or load a playlist",
    ]

    static func summary(for tracks: [Track]) -> String {
        let total = tracks.reduce(0.0) { $0 + ($1.duration.isFinite ? max(0, $1.duration) : 0) }
        let noun = tracks.count == 1 ? "track" : "tracks"
        return "\(tracks.count) \(noun) · \(AmpXTimeFormatting.format(total))"
    }

    static func trackTimes(elapsed: TimeInterval, duration: TimeInterval) -> (progress: String, remaining: String) {
        guard duration.isFinite, duration > 0 else { return ("0:00 / --:--", "--:-- left") }
        let total = duration.rounded(.down)
        let current = min(total, max(0, elapsed.rounded(.down)))
        let progress = AmpXTimeFormatting.format(current) + " / " + AmpXTimeFormatting.format(total)
        return (progress, "−" + AmpXTimeFormatting.format(total - current) + " left")
    }

    private func layoutControls() {
        let extra = max(0, bounds.width - AmpXMetrics.compositionWidth)
        for (button, item) in zip(self.footerButtonsViews, AmpXMetrics.playlistFooterButtons) {
            button.frame = item.rect.offsetBy(dx: item.label == "LIST OPTS" ? extra : 0, dy: 0)
        }
        for (button, item) in zip(self.miniTransportButtons, AmpXMetrics.playlistFooterTransport) {
            button.frame = item.frame.offsetBy(dx: extra, dy: 0)
        }
        var summary = AmpXMetrics.playlistFooterSummaryWell
        summary.size.width += extra
        self.summaryReadout.frame = summary
        var progress = AmpXMetrics.playlistFooterCounterWell
        progress.size.width += extra
        self.elapsedTotalReadout.frame = progress
        self.remainingReadout.frame = AmpXMetrics.playlistFooterRemainingWell.offsetBy(dx: extra, dy: 0)
    }

    private func showMenu(for label: String, button: AmpXButton) {
        self.makeMenu(for: label)?.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    func makeMenu(for label: String) -> NSMenu? {
        typealias Actions = PlaylistFooterMenuActions
        typealias Key = AmpXMenuCatalog.Key
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "", _ modifiers: NSEvent.ModifierFlags = []) {
            menu.addItem(titled: title, action: action, target: self.menuActions, keyEquivalent: key, modifiers: modifiers)
        }
        switch label {
        case "ADD":
            add(AmpXMenuCatalog.FileItem.addFiles.rawValue, #selector(Actions.addFiles), key: "l")
            add(AmpXMenuCatalog.FileItem.addFolder.rawValue, #selector(Actions.addFolder), key: "l", .shift)
        case "REM":
            add("Remove", #selector(Actions.removeSelected), key: Key.delete)
            add("Crop", #selector(Actions.cropSelected), key: Key.delete, .command)
            add("Clear Playlist", #selector(Actions.clearPlaylist), key: Key.delete, [.command, .shift])
        case "SEL":
            add("Select All", #selector(Actions.selectAll), key: "a", .command)
            add("Select None", #selector(Actions.selectNone))
            add("Invert Selection", #selector(Actions.invertSelection), key: "i", .command)
        case "MISC":
            add("Sort by Title", #selector(Actions.sortByTitle), key: "1", [.command, .shift])
            add("Sort by Filename", #selector(Actions.sortByFilename), key: "2", [.command, .shift])
            add("Sort by Path", #selector(Actions.sortByPath), key: "3", [.command, .shift])
            menu.addItem(.separator())
            add("Reverse", #selector(Actions.reverseTracks), key: "r", .command)
            add("Randomize", #selector(Actions.randomizeTracks), key: "r", [.command, .shift])
            menu.addItem(.separator())
            add("Get Info", #selector(Actions.getInfo), key: "3", .option)
        case "LIST OPTS":
            return self.listOptionsMenu.makeMenu()
        default:
            return nil
        }
        return menu
    }

    private func miniTransportLabel(for icon: AmpXIcon) -> String {
        switch icon {
        case .previous: "Previous"
        case .play: "Play"
        case .pause: "Pause"
        case .stop: "Stop"
        case .next: "Next"
        default: "Transport"
        }
    }

    private func transportAction(for icon: AmpXIcon) -> (() -> Void)? {
        switch icon {
        case .previous:
            { [weak manager] in manager?.previous() }
        case .play:
            { [weak audioPlayer] in audioPlayer?.playOrResume() }
        case .pause:
            { [weak audioPlayer] in audioPlayer?.pause() }
        case .stop:
            { [weak audioPlayer] in audioPlayer?.stop() }
        case .next:
            { [weak manager] in manager?.next() }
        default:
            nil
        }
    }
}

@MainActor
private final class PlaylistFooterMenuActions: NSObject {
    private let manager: PlaylistManager
    private let keyboardAdapter: PlaylistKeyboardAdapter

    init(manager: PlaylistManager, keyboardAdapter: PlaylistKeyboardAdapter) {
        self.manager = manager
        self.keyboardAdapter = keyboardAdapter
    }

    @objc func addFiles() {
        self.manager.showFilePicker()
    }

    @objc func addFolder() {
        self.manager.showFolderPicker()
    }

    @objc func removeSelected() {
        self.keyboardAdapter.removeSelectedTracks()
    }

    @objc func cropSelected() {
        self.keyboardAdapter.cropToSelection()
    }

    @objc func clearPlaylist() {
        PlaylistChromeActions.clearList(manager: self.manager, selection: &self.keyboardAdapter.selection)
        self.keyboardAdapter.onSelectionChanged?()
    }

    @objc func selectAll() {
        self.keyboardAdapter.selectAll()
    }

    @objc func selectNone() {
        PlaylistChromeActions.selectNone(selection: &self.keyboardAdapter.selection); self.keyboardAdapter.onSelectionChanged?()
    }

    @objc func invertSelection() {
        self.keyboardAdapter.invertSelection()
    }

    @objc func sortByTitle() {
        self.manager.sortTracks(by: .title)
    }

    @objc func sortByFilename() {
        self.manager.sortTracks(by: .fileName)
    }

    @objc func sortByPath() {
        self.manager.sortTracks(by: .path)
    }

    @objc func reverseTracks() {
        self.manager.reverseTracks()
    }

    @objc func randomizeTracks() {
        self.manager.randomizeTracks()
    }

    @objc func getInfo() {
        PlaylistChromeActions.presentFileInfo(manager: self.manager, selection: self.keyboardAdapter.selection)
    }
}

@MainActor
private final class PlaylistReadout: AmpXDrawingView {
    var text = "" {
        didSet { needsDisplay = true }
    }

    var referenceText: String? {
        didSet { needsDisplay = true }
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, bounds.width > 6 else { return }
        skin.displayWell(bounds, in: context, backingScale: window?.backingScaleFactor ?? 1)
        var label = AmpXLabel(text: self.referenceText ?? self.text, color: skin.green, fontSize: AmpXMetrics.playlistFooterReadoutFontSize)
        let width = label.measuredSize(skin: skin).width
        if width > bounds.width - 6 {
            label.fontSize *= (bounds.width - 6) / width
        }
        let ink = label.inkBounds(skin: skin)
        label.draw(x: bounds.midX - ink.midX, baseline: bounds.midY + ink.midY, context: context, skin: skin)
    }
}
