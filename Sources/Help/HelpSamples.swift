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
        shuffleEnabled: false, repeatEnabled: false, waveform: HelpSamples.undertow
    )

    static let idle: PlayerReferencePresentation = {
        var idle = HelpSamples.playing
        idle.timeText = "00:00"
        idle.isPlaying = false
        idle.spectrumLevels = Array(repeating: 0, count: 16)
        idle.spectrumPeaks = idle.spectrumLevels
        idle.position = 0
        idle.waveform = nil
        return idle
    }()

    /// A made-up track with two drops and one vocal part, at 123 BPM.
    private static let undertow: PlayerWaveform = {
        struct Part {
            let beat: Int
            let kind: RekordboxPhraseKind
            let bass, mids, highs: Float
        }
        let parts = [
            Part(beat: 1, kind: .intro, bass: 0.75, mids: 0.3, highs: 0.4), Part(beat: 129, kind: .up, bass: 0.45, mids: 0.6, highs: 0.6),
            Part(beat: 193, kind: .chorus, bass: 1, mids: 0.7, highs: 0.8),
            Part(beat: 321, kind: .down, bass: 0.15, mids: 0.6, highs: 0.35),
            Part(beat: 417, kind: .up, bass: 0.4, mids: 0.7, highs: 0.7), Part(beat: 481, kind: .chorus, bass: 1, mids: 0.75, highs: 0.8),
            Part(beat: 641, kind: .outro, bass: 0.75, mids: 0.25, highs: 0.35),
        ]
        let (duration, beat) = (388.0, 60 / 123.0)
        var whole: [Float] = [], bass: [Float] = [], mids: [Float] = [], highs: [Float] = []
        for index in 0 ..< Int(duration) * WaveformPeaks.perSecond {
            let time = Double(index) / Double(WaveformPeaks.perSecond)
            guard let part = parts.last(where: { Double($0.beat - 1) * beat <= time }) else { continue }
            // Slow swells keep the picture from looking like blocks.
            let swell = Float(0.85 + 0.1 * sin(time * 0.9) + 0.05 * sin(time * 2.3))
            bass.append(part.bass * swell)
            mids.append(part.mids * Float(0.85 + 0.15 * sin(time * 1.7)))
            highs.append(part.highs * Float(0.8 + 0.2 * sin(time * 3.1)))
            whole.append(min(max(bass[index], mids[index], highs[index]) * 1.1, 1))
        }
        var waveform = PlayerWaveform()
        waveform.duration = duration
        waveform.peaks = WaveformPeaks(values: whole, bass: bass, mids: mids, highs: highs, duration: duration, level: 1)
        waveform.marks = TrackMarks(
            grid: MixGrid(segments: [RekordboxBeat(start: 0, bpm: 123, meter: "4/4", beat: 1)], duration: duration),
            phrases: RekordboxPhraseAnalysis(mood: 1, endBeat: 795, phrases: parts.map { RekordboxPhrase(beat: $0.beat, kind: $0.kind) }),
            vocals: [VocalStretch(start: 160, end: 226)], duration: duration
        )
        return waveform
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
        struct Song {
            let title, artist, album, genre: String
            let bpm: Double
            let key: String
            let seconds: Double
        }
        let songs = [
            Song(title: "Night Drive", artist: "Luna Vale", album: "City Lights", genre: "House", bpm: 127, key: "8A", seconds: 372),
            Song(title: "Paper Moons", artist: "Luna Vale", album: "City Lights", genre: "House", bpm: 125, key: "9A", seconds: 341),
            Song(title: "Coastline", artist: "Mar Azul", album: "Tides", genre: "Deep House", bpm: 122, key: "7A", seconds: 405),
            Song(title: "Undertow", artist: "Mar Azul", album: "Tides", genre: "Deep House", bpm: 123, key: "8A", seconds: 388),
            Song(title: "First Train Home", artist: "The Kites", album: "Platform 4", genre: "Indie", bpm: 118, key: "5B", seconds: 244),
            Song(title: "Red Umbrella", artist: "The Kites", album: "Platform 4", genre: "Indie", bpm: 112, key: "4A", seconds: 218),
            Song(title: "Static Bloom", artist: "Ferro", album: "Voltage", genre: "Techno", bpm: 130, key: "8A", seconds: 421),
            Song(title: "Night Shift", artist: "Ferro", album: "Voltage", genre: "Techno", bpm: 129, key: "9A", seconds: 399),
            Song(title: "Slow Orbit", artist: "Ada Finch", album: "Small Planets", genre: "Ambient", bpm: 90, key: "3B", seconds: 512),
            Song(title: "Night Swim", artist: "Ada Finch", album: "Small Planets", genre: "Ambient", bpm: 96, key: "2B", seconds: 366),
            Song(title: "Golden Hour", artist: "Rio Santos", album: "Terraza", genre: "Soul", bpm: 104, key: "6B", seconds: 233),
            Song(title: "Corner Table", artist: "Rio Santos", album: "Terraza", genre: "Soul", bpm: 98, key: "5A", seconds: 251),
            Song(title: "Glasshouse", artist: "Nova Park", album: "Atrium", genre: "House", bpm: 126, key: "8B", seconds: 359),
            Song(title: "Skyline", artist: "Nova Park", album: "Atrium", genre: "House", bpm: 128, key: "8A", seconds: 364),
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

    static let nightDrive = deck("Luna Vale - Night Drive", bpm: 127, dropBar: 152, vocalBars: 150 ... 167)
    static let skyline = deck("Nova Park - Skyline", bpm: 128, dropBar: 8, vocalBars: 24 ... 40)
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

    private static func deck(
        _ title: String, bpm: Double, dropBar: Int? = nil, vocalBars: ClosedRange<Int>? = nil
    ) -> AutomixStatus.Deck {
        let bar = 240 / bpm
        var deck = AutomixStatus.Deck(
            trackID: UUID(), url: URL(fileURLWithPath: "/Help/\(Int(bpm)).mp3"), title: title, bpm: bpm, camelot: "8A",
            grid: MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: 400), duration: 400
        )
        if let dropBar {
            deck.phrases = RekordboxPhraseAnalysis(
                mood: 1, endBeat: 800, phrases: [.init(beat: 1, kind: .up), .init(beat: dropBar * 4 + 1, kind: .chorus)]
            )
        }
        deck.vocals = vocalBars.map { [VocalStretch(start: Double($0.lowerBound) * bar, end: Double($0.upperBound) * bar)] }
        return deck
    }

    /// Kicks on the beat and hats between them, at the tempo the made-up file is named after.
    nonisolated static func peaks(for url: URL) -> WaveformPeaks {
        let beat = 60 / (Double(url.deletingPathExtension().lastPathComponent) ?? 128)
        let phases = (0 ..< 400 * WaveformPeaks.perSecond).map {
            (Double($0) / Double(WaveformPeaks.perSecond) / beat).truncatingRemainder(dividingBy: 1)
        }
        let hats = phases.map { Float(0.45 * exp(-abs($0 - 0.5) * 12)) }
        return WaveformPeaks(
            values: zip(phases, hats).map { max(Float(exp(-$0 * 5)), $1) },
            bass: phases.map { Float(exp(-$0 * 5)) },
            mids: phases.map { Float(0.7 * exp(-$0 * 3)) },
            highs: hats,
            duration: 400, level: 1
        )
    }
}
