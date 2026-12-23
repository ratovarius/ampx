import AppKit

/// The Help window (Help ▸ AmpX Help, ⌘?). It changes nothing in the player, and keeps plain keys away from it.
@MainActor
final class HelpWindowController: NSWindowController, NSWindowDelegate {
    let content: HelpContentView
    /// Called once the window has closed.
    var onClose: (() -> Void)?
    private var closed = false

    init(skin: any AmpXSkin, audioPlayer: AudioPlayer, playlistManager: PlaylistManager) {
        self.content = HelpContentView(samples: HelpSamples(skin: skin, audioPlayer: audioPlayer, playlistManager: playlistManager))
        let window = AmpXHostWindow(
            contentRect: NSRect(origin: .zero, size: HelpContentView.size),
            styleMask: [.borderless, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "AmpX Help"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = self.content
        window.center()
        window.setFrameAutosaveName("AmpX.Help")
        let saved = CGRect(origin: window.frame.origin, size: HelpContentView.size)
        window.setFrame(Self.placed(saved, on: NSScreen.screens.map(\.visibleFrame)), display: false)
        super.init(window: window)
        window.delegate = self
        self.content.onClose = { [weak self] in self?.close() }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Opens `chapter`, or stays at the open one.
    func show(_ chapter: HelpChapter? = nil) {
        if let chapter, chapter != self.content.chapter {
            self.content.show(chapter)
        }
        if self.window?.isMiniaturized == true {
            self.window?.deminiaturize(nil)
        }
        self.showWindow(nil)
    }

    /// `frame`, or the middle of the first screen when no screen shows enough of its title bar to drag it.
    static func placed(_ frame: CGRect, on screens: [CGRect]) -> CGRect {
        let height = HelpContentView.headerHeight
        let titleBar = CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
        let reachable = screens.contains {
            let visible = $0.intersection(titleBar)
            return visible.width >= 100 && visible.height >= height
        }
        guard !reachable, let screen = screens.first else { return frame }
        let y = min(screen.midY - frame.height / 2, screen.maxY - frame.height)
        return CGRect(x: screen.midX - frame.width / 2, y: y, width: frame.width, height: frame.height)
    }

    func windowDidMiniaturize(_: Notification) {
        self.content.chapterView.end()
    }

    func windowDidDeminiaturize(_: Notification) {
        self.content.chapterView.begin()
    }

    func windowWillClose(_: Notification) {
        guard !self.closed else { return }
        self.closed = true
        self.content.chapterView.end()
        // The next Help window takes over the saved place.
        self.window?.setFrameAutosaveName("")
        self.onClose?()
    }
}
