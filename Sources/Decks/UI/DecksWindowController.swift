import AppKit
import os

/// The DECKS window: the screen strip over the FLX4 panel (Practice Decks spec; plan Task 8). Opening it
/// pauses the main player and starts the console engine; closing it shuts the console down and leaves the
/// main player paused.
@MainActor
final class DecksWindowController: NSWindowController, NSWindowDelegate {
    static let minimumContentSize = NSSize(width: 1100, height: 860)

    let controller: DecksController
    /// Called once the window has closed and the console is shut down.
    var onClose: (() -> Void)?

    private let mainPlayer: AudioPlayer
    private let outputs: DecksOutputSession?
    private let content: DecksContentView
    private var clock: Timer?
    private var started = false
    private var closed = false
    private let logger = Logger(subsystem: "com.ampx.macos", category: "Decks")

    init(controller: DecksController, mainPlayer: AudioPlayer, outputs: DecksOutputSession? = nil) {
        self.controller = controller
        self.mainPlayer = mainPlayer
        self.outputs = outputs
        self.content = DecksContentView(controller: controller, outputs: outputs)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.minimumContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "DECKS"
        window.isReleasedWhenClosed = false
        window.contentMinSize = Self.minimumContentSize
        window.contentAspectRatio = Self.minimumContentSize
        window.contentView = self.content
        window.initialFirstResponder = self.content.panel
        window.center()
        window.setFrameAutosaveName("AmpX.Decks")
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func showWindow(_ sender: Any?) {
        if !self.started {
            self.started = true
            if self.mainPlayer.isPlaying {
                self.mainPlayer.pause()
            }
            do {
                try self.controller.engine.start(routing: .mainOnly)
            } catch {
                self.logger.error("Could not start the console engine: \(error.localizedDescription, privacy: .public)")
            }
            self.controller.engine.onInterruption = { [weak self] in
                self?.outputs?.restart()
            }
            self.outputs?.start()
            self.startClock()
        }
        super.showWindow(sender)
        self.window?.makeFirstResponder(self.content.panel)
    }

    /// The panel takes the keyboard.
    var panelView: DecksPanelView? {
        self.content.panel
    }

    func windowWillClose(_: Notification) {
        self.shutDown()
    }

    func windowDidResignKey(_: Notification) {
        self.content.panel.releaseKeys()
    }

    override func close() {
        super.close()
        self.shutDown()
    }

    private func shutDown() {
        guard !self.closed else { return }
        self.closed = true
        self.clock?.invalidate()
        self.clock = nil
        self.controller.shutDown()
        self.outputs?.stop()
        self.onClose?()
    }

    private func startClock() {
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.clock = timer
    }

    private func tick() {
        self.controller.playlistChanged()
        self.content.panel.repeatHeldKeys()
        self.controller.tick()
        self.content.refresh()
    }
}

/// Lays out the screen strip above the panel; the panel keeps the FLX4's 1207 × 668 ratio.
@MainActor
final class DecksContentView: NSView {
    let strip: DecksScreenView
    let panel: DecksPanelView

    init(controller: DecksController, outputs: DecksOutputSession?) {
        self.strip = DecksScreenView(controller: controller, outputs: outputs)
        self.panel = DecksPanelView(controller: controller)
        super.init(frame: .zero)
        self.addSubview(self.strip)
        self.addSubview(self.panel)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool {
        true
    }

    override func layout() {
        super.layout()
        let panelHeight = min(self.bounds.height, self.bounds.width * DecksPanelLayout.size.height / DecksPanelLayout.size.width)
        let stripHeight = self.bounds.height - panelHeight
        self.strip.frame = CGRect(x: 0, y: 0, width: self.bounds.width, height: stripHeight)
        self.panel.frame = CGRect(x: 0, y: stripHeight, width: self.bounds.width, height: panelHeight)
    }

    /// ⌘+ (or ⌘=) and ⌘− zoom both decks' waveforms. Console keys without ⌘ go to the panel before the
    /// menu sees them: bare L and ⇧L are also File-menu shortcuts.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control])
        if flags.isEmpty, event.type == .keyDown, DecksKeyMap.action(keyCode: event.keyCode) != nil {
            self.panel.keyDown(with: event)
            return true
        }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.shift) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "+", "=":
            self.strip.zoom.zoomIn()
        case "-":
            self.strip.zoom.zoomOut()
        default:
            return super.performKeyEquivalent(with: event)
        }
        self.strip.needsDisplay = true
        return true
    }

    func refresh() {
        self.strip.needsDisplay = true
        self.panel.needsDisplay = true
    }
}
