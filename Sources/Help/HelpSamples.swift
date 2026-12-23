import AppKit
import Combine

/// AmpX's own windows showing made-up music, for Help's pictures. They only display: the audio player and the
/// playlist are the app's, and nothing here changes them.
@MainActor
final class HelpSamples {
    let skin: any AmpXSkin
    private let audioPlayer: AudioPlayer
    private let playlistManager: PlaylistManager
    private var cancellables = Set<AnyCancellable>()

    init(skin: any AmpXSkin, audioPlayer: AudioPlayer, playlistManager: PlaylistManager) {
        self.skin = skin
        self.audioPlayer = audioPlayer
        self.playlistManager = playlistManager
    }

    /// A window of its own each time, so one picture never changes another. `.enthea` has no sample.
    func module(_ id: AmpXModuleID) -> AmpXModuleView {
        let content: AmpXModuleContent = switch id {
        case .equalizer: self.equalizer()
        case .playlist: self.playlist()
        case .library: self.library()
        case .automix: self.automix()
        case .player, .enthea: self.player()
        }
        return self.window(id, showing: content)
    }

    func window(_ id: AmpXModuleID, showing content: AmpXModuleContent) -> AmpXModuleView {
        let module = AmpXModuleView(moduleID: id, content: content, skin: self.skin)
        module.applyLayout(frame: CGRect(origin: .zero, size: Self.size(of: id)))
        Self.makeInert(module)
        return module
    }

    static func size(of id: AmpXModuleID) -> CGSize {
        switch id {
        case .playlist: CGSize(width: 490, height: 305)
        case .library: CGSize(width: 980, height: 458)
        case .automix: CGSize(width: 490, height: 255)
        case .player, .equalizer, .enthea: CGSize(width: 490, height: 224)
        }
    }

    /// The real views animate while the user's own music plays, and take files from the Finder. Pictures don't.
    private static func makeInert(_ view: NSView) {
        view.unregisterDraggedTypes()
        (view as? AmpXContinuousView)?.displayLinkFactory = { _, _, _ in nil }
        view.subviews.forEach(self.makeInert)
    }

    private func player() -> PlayerModuleContent {
        let content = PlayerModuleContent(
            skin: self.skin, audioPlayer: self.audioPlayer, playlistManager: self.playlistManager, onToggleModule: { _ in }
        )
        content.referencePresentation = Self.playing
        return content
    }

    private func equalizer() -> EqualizerModuleContent {
        let content = EqualizerModuleContent(skin: self.skin, audioPlayer: self.audioPlayer)
        content.referencePresentation = EqualizerReferencePresentation(
            bandDecibels: [4.5, 3.6, 2, 0.4, -1.2, -1.6, -0.4, 1.4, 2.8, 3.6], preampDecibels: -2, isEnabled: true, isAutoEnabled: false
        )
        return content
    }

    /// Never made effectively visible: that would take the Playlist keys from the real one.
    private func playlist() -> PlaylistModuleContent {
        let content = PlaylistModuleContent(skin: self.skin, manager: self.playlistManager, audioPlayer: self.audioPlayer)
        content.referencePresentation = Self.tracks
        content.setRowViewportHeight(AmpXMetrics.defaultPlaylistViewportHeight)
        return content
    }

    private func library() -> LibraryModuleContent {
        let rows = Self.libraryRows
        let model = LibraryBrowserModel(
            services: LibraryBrowserServices(
                query: { $0.evaluate(rows: rows, snapshotVersion: 0, generation: $1) },
                rows: { ids in rows.filter { ids.contains($0.id) } },
                versions: { AsyncStream { $0.finish() } },
                progress: { AsyncStream { $0.finish() } },
                roots: { [] }
            ),
            playlist: self.playlistManager,
            bookmarkStore: .shared,
            beep: {}
        )
        let content = LibraryModuleContent(
            skin: self.skin, controller: nil, playlist: nil, audioPlayer: nil,
            defaults: UserDefaults(suiteName: "AmpX.HelpSample") ?? .standard
        )
        content.sidebar.followsSelection = true
        content.attach(model: model)
        model.$rows
            .filter { !$0.isEmpty }
            .first()
            // The content takes the rows on the main queue too, just before this.
            .receive(on: DispatchQueue.main)
            .sink { [weak content] shown in
                guard let content, let id = rows.first?.id else { return }
                var selection = LibrarySelection()
                selection.click(id, order: shown.map(\.id))
                content.table.selection = selection
                content.table.onSelectionChange?(selection)
            }
            .store(in: &self.cancellables)
        return content
    }

    func automix() -> AutomixModuleContent {
        let content = AutomixModuleContent(
            skin: self.skin, audioPlayer: self.audioPlayer, waveforms: WaveformStore { Self.peaks(for: $0) }
        )
        var settings = AutomixSettings()
        settings.enabled = true
        content.show(settings)
        var status = AutomixStatus()
        status.phase = .mixing
        status.now = Self.nightDrive
        status.next = Self.skyline
        status.plan = Self.mix(bars: 16, transition: .bassSwap)
        let clock = MixClock(status: status, fileTime: Self.mixStart + 5.2 * Self.bar, rate: 1)
        content.waveformView.setEffectivelyVisible(true)
        content.waveformView.show(clock, at: 0)
        content.statusView.show(clock, at: 0)
        return content
    }
}

// MARK: - Made-up music

extension HelpSamples {
    static let playing = PlayerReferencePresentation(
        trackTitle: "4. Mar Azul - Undertow (6:28)", timeText: "01:51", bitrateText: "320", sampleRateText: "44",
        isMono: false, isStereo: true, isPlaying: true,
        spectrumLevels: [4, 4, 6, 3.3, 4, 2.4, 2.2, 2.5, 1.4, 1, 1, 1, 0.35, 0.3, 0.25, 0.15].map { $0 / 6 },
        spectrumPeaks: [4.6, 5.6, 6, 3.6, 5.6, 3.6, 3.4, 3.6, 2.4, 1.6, 2.6, 1.6, 1.4, 1.4, 1.2, 1.3].map { $0 / 6 },
        volume: 0.762, balance: 0.5, position: 0.286, equalizerOpen: true, playlistOpen: true,
        shuffleEnabled: false, repeatEnabled: false
    )

    static let idle: PlayerReferencePresentation = {
        var idle = HelpSamples.playing
        idle.timeText = "00:00"
        idle.isPlaying = false
        idle.spectrumLevels = Array(repeating: 0, count: 16)
        idle.spectrumPeaks = idle.spectrumLevels
        idle.position = 0
        return idle
    }()

    static let tracks: PlaylistReferencePresentation = {
        let rows = HelpSamples.libraryRows.prefix(7)
        return PlaylistReferencePresentation(
            rows: rows.map { .init(title: "\($0.artist) - \($0.title)", duration: AmpXTimeFormatting.format($0.duration)) },
            selectedIndex: 2, currentIndex: 3,
            summaryText: "7 tracks · \(AmpXTimeFormatting.format(rows.reduce(0) { $0 + $1.duration }))",
            elapsedTotalText: "1:51 / 6:28", remainingText: "−4:37 left"
        )
    }()

    static let noTracks = PlaylistReferencePresentation(
        rows: [], summaryText: "0 tracks · 0:00", elapsedTotalText: "0:00 / --:--", remainingText: "--:-- left"
    )

    nonisolated static let libraryRows: [LibraryRow] = {
        let root = UUID()
        let songs: [(title: String, artist: String, album: String, genre: String, bpm: Double, key: String, seconds: Double)] = [
            ("Night Drive", "Luna Vale", "City Lights", "House", 127, "8A", 372),
            ("Paper Moons", "Luna Vale", "City Lights", "House", 125, "9A", 341),
            ("Coastline", "Mar Azul", "Tides", "Deep House", 122, "7A", 405),
            ("Undertow", "Mar Azul", "Tides", "Deep House", 123, "8A", 388),
            ("First Train Home", "The Kites", "Platform 4", "Indie", 118, "5B", 244),
            ("Red Umbrella", "The Kites", "Platform 4", "Indie", 112, "4A", 218),
            ("Static Bloom", "Ferro", "Voltage", "Techno", 130, "8A", 421),
            ("Night Shift", "Ferro", "Voltage", "Techno", 129, "9A", 399),
            ("Slow Orbit", "Ada Finch", "Small Planets", "Ambient", 90, "3B", 512),
            ("Night Swim", "Ada Finch", "Small Planets", "Ambient", 96, "2B", 366),
            ("Golden Hour", "Rio Santos", "Terraza", "Soul", 104, "6B", 233),
            ("Corner Table", "Rio Santos", "Terraza", "Soul", 98, "5A", 251),
            ("Glasshouse", "Nova Park", "Atrium", "House", 126, "8B", 359),
            ("Skyline", "Nova Park", "Atrium", "House", 128, "8A", 364),
        ]
        return songs.map { song in
            LibraryRow(
                id: UUID(), rootID: root, url: URL(fileURLWithPath: "/Help/\(song.title).mp3"), title: song.title, artist: song.artist,
                album: song.album, albumArtist: song.artist, genre: song.genre, trackNumber: nil, duration: song.seconds, fileSize: 1,
                bpm: song.bpm, musicalKey: song.key, camelotKey: song.key, bitrate: 320, bitrateIsDerived: false, codec: "mp3",
                isAvailable: true, searchKey: song.title.lowercased()
            )
        }
    }()

    // MARK: - A mix from Night Drive into Skyline

    static let nightDrive = deck("Luna Vale - Night Drive", bpm: 127)
    static let skyline = deck("Nova Park - Skyline", bpm: 128)
    static let staticBloom = deck("Ferro - Static Bloom", bpm: 130)

    /// A bar of Night Drive, in seconds.
    static let bar = 240 / 127.0
    /// Where in Night Drive the mix starts.
    static let mixStart = 160 * bar

    static func mix(bars: Int, transition: TransitionStyle) -> MixPlan {
        MixPlan(
            kind: .beatmatched(rate: 127.0 / 128, transition: transition), outgoingStart: self.mixStart, incomingStart: 0,
            length: Double(bars) * self.bar, blendBars: bars, switchTime: self.mixStart + Double(bars / 2) * self.bar
        )
    }

    private static func deck(_ title: String, bpm: Double) -> AutomixStatus.Deck {
        AutomixStatus.Deck(
            trackID: UUID(), url: URL(fileURLWithPath: "/Help/\(Int(bpm)).mp3"), title: title, bpm: bpm, camelot: "8A",
            grid: MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: 400), duration: 400
        )
    }

    /// Kicks on the beat and hats between them, at the tempo the made-up file is named after.
    nonisolated static func peaks(for url: URL) -> WaveformPeaks {
        let beat = 60 / (Double(url.deletingPathExtension().lastPathComponent) ?? 128)
        let phases = (0 ..< 400 * WaveformPeaks.perSecond).map {
            (Double($0) / Double(WaveformPeaks.perSecond) / beat).truncatingRemainder(dividingBy: 1)
        }
        return WaveformPeaks(
            values: phases.map { Float(max(exp(-$0 * 5), 0.45 * exp(-abs($0 - 0.5) * 12))) },
            bass: phases.map { Float(exp(-$0 * 5) * 0.75) },
            duration: 400, level: 1
        )
    }
}
