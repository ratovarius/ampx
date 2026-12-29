import AppKit

/// A part of a window that Help explains. `locate` finds it among the live controls of the sample or of the user's
/// own window, in the module's coordinates; nil while it isn't shown there.
@MainActor
struct HelpPart {
    let name: String
    let text: String
    let keys: [String]
    let locate: (AmpXModuleView) -> CGRect?

    static let windows: [AmpXModuleID] = [.player, .equalizer, .playlist, .library, .automix]

    static func parts(of id: AmpXModuleID) -> [HelpPart] {
        switch id {
        case .player: self.player
        case .equalizer: self.equalizer
        case .playlist: self.playlist
        case .library: self.library
        case .automix: self.automix
        case .enthea: []
        }
    }

    private init(_ name: String, _ text: String, keys: String = "", _ locate: @escaping (AmpXModuleView) -> CGRect?) {
        self.name = name
        self.text = text
        self.keys = keys.split(separator: " ").map(String.init)
        self.locate = { module in
            module.layoutSubtreeIfNeeded()
            return locate(module)
        }
    }

    // MARK: - Finding parts

    private typealias Area = (view: NSView, rect: CGRect)

    /// The area around `areas` that are on screen, in the module's coordinates; `margins` are in the content's points.
    private static func frame(of areas: [Area], margins: NSEdgeInsets, in module: AmpXModuleView) -> CGRect? {
        let visible = areas.filter { !$0.view.isHiddenOrHasHiddenAncestor }.map { $0.view.convert($0.rect, to: module.content) }
        guard var frame = visible.first else { return nil }
        for other in visible.dropFirst() {
            frame = frame.union(other)
        }
        frame = CGRect(
            x: frame.minX - margins.left, y: frame.minY - margins.top,
            width: frame.width + margins.left + margins.right, height: frame.height + margins.top + margins.bottom
        )
        return module.content.convert(frame, to: module).intersection(module.bounds)
    }

    /// The controls VoiceOver knows by these names.
    private static func labelled(_ labels: String..., margins: NSEdgeInsets = NSEdgeInsets()) -> (AmpXModuleView) -> CGRect? {
        { module in
            let views = self.descendants(of: module.content).filter { $0.accessibilityLabel().map(labels.contains) ?? false }
            return self.frame(of: views.map { ($0, $0.bounds) }, margins: margins, in: module)
        }
    }

    private static func kind(_ type: NSView.Type) -> (AmpXModuleView) -> CGRect? {
        { module in
            let views = self.descendants(of: module.content).filter { $0.isKind(of: type) }
            return self.frame(of: views.map { ($0, $0.bounds) }, margins: NSEdgeInsets(), in: module)
        }
    }

    private static func area<Content: AmpXModuleContent>(
        _: Content.Type, _ areas: @escaping (Content) -> [Area]
    ) -> (AmpXModuleView) -> CGRect? {
        { module in
            guard let content = module.content as? Content else { return nil }
            return self.frame(of: areas(content), margins: NSEdgeInsets(), in: module)
        }
    }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + self.descendants(of: $0) }
    }

    private static func titleBar() -> (AmpXModuleView) -> CGRect? {
        { module in
            let header = module.header
            guard !header.isHidden else { return nil }
            let end = header.headerButtonLayout().map(\.frame.minX).min() ?? header.bounds.maxX
            return header.convert(CGRect(x: 0, y: 0, width: end - 6, height: header.bounds.height), to: module)
        }
    }

    // MARK: - The windows

    private static let player = [
        HelpPart(
            "Play",
            "Starts the track, or starts the Playlist if nothing has played yet. While a track plays, it goes back to the beginning. "
                + "The space bar plays and pauses.",
            keys: "X", labelled("Play")
        ),
        HelpPart(
            "Add files", "Chooses music to add to the Playlist. Hold ⇧ with the key to add a whole folder.", keys: "L", labelled("Eject")
        ),
        HelpPart("Menu", "Files, playback and every window in one menu.", labelled("Menu")),
        HelpPart("Balance", "Moves the sound to the left or right speaker. The marks show the middle.", labelled("Balance")),
        HelpPart(
            "EQ, PL and LIB",
            "Show or hide the Equalizer, the Playlist and the Library. A green light means the window is open.",
            labelled("Equalizer", "Playlist", "Library")
        ),
        HelpPart(
            "automix", "Shows or hides the Automix window. Green when Automix is on, and it blinks during a mix.", labelled("Automix")
        ),
        HelpPart(
            "Waveform",
            "The whole track. The white line is now: click or drag to move. With rekordbox's analysis, yellow triangles are drops you can "
                + "click and white lines below are vocals. Right-click to choose the colours.",
            labelled("Position")
        ),
        HelpPart("Clock", "Time played. Click it to see the time left.", keys: "⌘ T", kind(TimeDisplayView.self)),
        HelpPart(
            "Mini visualizer",
            "Click for the next style and double-click for the large visualizer. Right-click to choose a style and colours.",
            labelled("Mini visualizer")
        ),
        HelpPart(
            "Title bar",
            "Every window has one. Drag it to move the window: it snaps to the others and to the edges of the screen. "
                + "Double-click it to collapse the window to a thin bar. Closing the Player quits AmpX.",
            keys: "⌥ ⌘ C", titleBar()
        ),
    ]

    private static let equalizer = [
        HelpPart(
            "Bands", "Each slider makes one range louder or quieter: bass on the left, treble on the right.",
            labelled(
                "60 band", "170 band", "310 band", "600 band", "1K band", "3K band", "6K band", "12K band", "14K band", "16K band",
                margins: NSEdgeInsets(top: 4.5, left: 7, bottom: 23.5, right: 9)
            )
        ),
        HelpPart(
            "Preamp", "Makes everything louder or quieter. Lower it if boosted bands distort.",
            labelled("Preamp", margins: NSEdgeInsets(top: 4.5, left: 15.5, bottom: 23.5, right: 59.5))
        ),
        HelpPart("Auto", "Lowers the preamp for you, so boosted bands don’t distort.", labelled("Equalizer auto")),
        HelpPart(
            "Presets", "Ready-made settings. You can save your own, load Winamp’s EQF files, or reset.", labelled("Equalizer presets")
        ),
    ]

    private static let playlist = [
        HelpPart(
            "Tracks", "Double-click a track to play it. Hold ⇧ or ⌘ and click to select several. Drag music in from the Finder.",
            keys: "↩", labelled("Playlist tracks")
        ),
        HelpPart(
            "Remove", "Removes the selected tracks, everything else, or all of them. Your files stay on the disk.", keys: "⌫",
            labelled("REM")
        ),
        HelpPart("Misc", "Sorts, reverses or mixes up the list, and shows a track’s details.", labelled("MISC")),
        HelpPart("List options", "Starts a new playlist, or saves and loads one.", keys: "⌘ S", labelled("LIST OPTS")),
    ]

    private static let library = [
        HelpPart(
            "Folders",
            "Start here: add the folders where your music is. AmpX finds everything inside, and new files too.",
            labelled("FOLDERS")
        ),
        HelpPart(
            "Tracks", "Double-click to replace the Playlist and play. Click a column’s name to sort by it.", keys: "↩",
            labelled("Library tracks")
        ),
        HelpPart(
            "Add to playlist", "Adds the selected tracks to the Playlist and keeps what is there.", keys: "⌘ ↩",
            area(LibraryModuleContent.self) { [($0.footer.enqueueButton, $0.footer.enqueueButton.bounds)] }
        ),
        HelpPart(
            "BPM", "Shows only tracks between two speeds, in beats per minute.",
            labelled("Minimum BPM", "Maximum BPM", "Clear BPM range", margins: NSEdgeInsets(top: 0, left: 34.5, bottom: 0, right: 0))
        ),
        HelpPart(
            "Mixes well",
            "Tracks with a matching key and a close tempo, for the track that is playing or selected. "
                + "It needs each track’s BPM and key, from rekordbox or the file’s tags.",
            labelled("Mixes well")
        ),
    ]

    private static let automix = [
        HelpPart("On", "Turns Automix on or off. A mix that has started finishes.", labelled("Automix on")),
        HelpPart(
            "8, 16 or 32 bars", "How long two tracks play together. 16 bars are about half a minute.",
            labelled("Blend over 8 bars", "Blend over 16 bars", "Blend over 32 bars")
        ),
        HelpPart(
            "Bass Swap or Crossfade",
            "Bass Swap lets only one track’s bass play at a time. Crossfade fades everything together.",
            labelled("Bass Swap", "Crossfade")
        ),
        HelpPart("Auto-add", "When the Playlist ends, adds a track that mixes well.", labelled("Auto-add")),
        HelpPart(
            "The two tracks",
            "The playing track is green and the next one is blue. The white line is now, "
                + "and the amber line is where the bass changes over. Yellow triangles are drops and white lines below are vocals.",
            kind(AutomixWaveformView.self)
        ),
        HelpPart(
            "Countdown", "Time until the next mix, or until the bass changes over.",
            area(AutomixModuleContent.self) { [($0.statusView, AutomixStatusView.countdownWell)] }
        ),
        HelpPart(
            "Mix", "The next mix, with one block for each bar. Orange text says why a mix will be a plain crossfade.",
            area(AutomixModuleContent.self) { [($0.statusView, AutomixStatusView.mixWell)] }
        ),
        HelpPart("Mix now", "Starts the next mix at the next bar.", labelled("Mix now")),
    ]
}
