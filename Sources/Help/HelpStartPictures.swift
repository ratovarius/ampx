import AppKit

/// Step 1: a folder to drag onto an empty Playlist.
final class HelpFolderPicture: HelpStartPicture {
    private static let home = CGPoint(x: 42, y: 154)

    let folder: HelpFolderView
    let dropOutline: HelpFrameView
    let playlist: PlaylistModuleContent?
    /// The folder is about to go, and had the focus.
    var onFocusedDrop: (() -> Void)?
    private let stage: HelpStageView

    init(samples: HelpSamples) {
        self.stage = HelpStageView(module: samples.module(.playlist), scale: 1.12)
        self.playlist = self.stage.module.content as? PlaylistModuleContent
        self.folder = HelpFolderView(skin: samples.skin)
        self.dropOutline = HelpFrameView(skin: samples.skin)
        super.init(skin: samples.skin)
        self.playlist?.referencePresentation = HelpSamples.noTracks
        self.stage.frame.origin = CGPoint(x: 204, y: 39)
        self.dropOutline.frame = self.stage.frame.insetBy(dx: -4, dy: -4)
        self.dropOutline.isHidden = true
        self.folder.frame = CGRect(origin: Self.home, size: CGSize(width: 112, height: 104))
        self.folder.onTouch = { [weak self] in self?.stopDemo() }
        self.folder.onMove = { [weak self] in self?.moveFolder(to: $0) }
        self.folder.onRelease = { [weak self] in
            guard let self else { return }
            if self.dropOutline.isHidden {
                self.moveFolder(to: Self.home)
            } else {
                self.folder.drop()
            }
        }
        self.folder.onDrop = { [weak self] in self?.fill() }
        for view in [self.stage, self.dropOutline, self.folder] {
            self.addSubview(view, positioned: .below, relativeTo: self.pointer)
        }
    }

    private func moveFolder(to origin: CGPoint) {
        self.folder.setFrameOrigin(origin)
        self.dropOutline.isHidden = !self.stage.frame.contains(CGPoint(x: self.folder.frame.midX, y: self.folder.frame.midY))
    }

    private func fill() {
        if self.window?.firstResponder === self.folder {
            self.onFocusedDrop?()
        }
        self.folder.isHidden = true
        self.dropOutline.isHidden = true
        self.playlist?.referencePresentation = HelpSamples.tracks
        self.stopDemo()
        self.outcome = "Your music is in the Playlist. Next: press Play."
    }

    override func showDemo(at time: TimeInterval) {
        let progress = Self.eased((time - 0.7) / 1.5)
        self.moveFolder(to: CGPoint(x: Self.home.x + progress * 370, y: Self.home.y - progress * 30))
        self.pointer.point(at: CGPoint(x: self.folder.frame.minX + 62, y: self.folder.frame.minY + 44))
        if time >= 2.2 {
            self.folder.drop()
        }
    }

    override func stopDemo() {
        super.stopDemo()
        // Cut short, it goes back; in someone's hand it moves from there.
        if !self.folder.isHidden {
            self.moveFolder(to: Self.home)
        }
    }

    override var focusViews: [NSView] {
        self.folder.isHidden ? [] : [self.folder]
    }
}

/// A folder of music to drag; Return drops it on the Playlist.
final class HelpFolderView: AmpXControlView {
    var onTouch: (() -> Void)?
    var onMove: ((CGPoint) -> Void)?
    var onRelease: (() -> Void)?
    var onDrop: (() -> Void)?
    /// Where in the folder the mouse holds it.
    private var grip: CGPoint?

    override init(skin: any AmpXSkin) {
        super.init(skin: skin)
        self.confinesHitTestingToBounds = true
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.button)
        self.setAccessibilityLabel("Drop the Music folder on the Playlist")
    }

    func drop() {
        self.onDrop?()
    }

    override func accessibilityPerformPress() -> Bool {
        self.drop()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        guard let superview = self.superview else { return }
        let point = superview.convert(event.locationInWindow, from: nil)
        let frame = self.frame
        self.onTouch?()
        self.grip = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        self.onMove?(frame.origin)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip = self.grip, let superview = self.superview else { return }
        let point = superview.convert(event.locationInWindow, from: nil)
        self.onMove?(CGPoint(x: point.x - grip.x, y: point.y - grip.y))
    }

    override func mouseUp(with _: NSEvent) {
        guard self.grip != nil else { return }
        self.grip = nil
        self.onRelease?()
    }

    override func resetCursorRects() {
        self.addCursorRect(self.bounds, cursor: .openHand)
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: self.bounds.midX - 41, y: 0)
        context.setShadow(offset: CGSize(width: 0, height: -4), blur: 6, color: NSColor.black.withAlphaComponent(0.6).cgColor)
        let back = CGMutablePath()
        back.addRoundedRect(in: CGRect(x: 3, y: 14, width: 76, height: 48), cornerWidth: 6, cornerHeight: 6)
        back.addRoundedRect(in: CGRect(x: 3, y: 6, width: 30, height: 30), cornerWidth: 6, cornerHeight: 6)
        context.setFillColor(NSColor(hex: 0x3C86D6).cgColor)
        context.addPath(back)
        context.fillPath()
        context.setShadow(offset: .zero, blur: 0, color: nil)
        let front = CGPath(roundedRect: CGRect(x: 3, y: 22, width: 76, height: 40), cornerWidth: 6, cornerHeight: 6, transform: nil)
        context.setFillColor(NSColor(hex: 0x6CB2F5).cgColor)
        context.addPath(front)
        context.fillPath()
        AmpXLabel(text: "♫", color: NSColor(hex: 0xEAF5FF), fontSize: 28, alignment: .center)
            .draw(x: 41, baseline: 52, context: context, skin: self.skin)
        context.restoreGState()
        AmpXLabel(text: "My Music", color: self.skin.text, fontSize: 12, alignment: .center)
            .draw(x: self.bounds.midX, baseline: 82, context: context, skin: self.skin)
        self.drawFocusRing(in: context, backingScale: self.window?.backingScaleFactor ?? 2)
    }
}

/// Step 2: the Player with Play to press.
final class HelpPlayPicture: HelpStartPicture {
    let player: PlayerModuleContent?
    let playKey: AmpXButton?
    private let outline: HelpFrameView
    private let target: CGPoint

    init(samples: HelpSamples) {
        let module = samples.module(.player)
        self.player = module.content as? PlayerModuleContent
        self.playKey = self.player?.key(labelled: "Play")
        self.outline = HelpFrameView(skin: samples.skin)
        let stage = HelpStageView(module: module, scale: 1.5, clickable: [self.playKey].compactMap(\.self))
        stage.frame.origin = CGPoint(x: 17, y: 42)
        let key = self.playKey.map { module.convert($0.bounds, from: $0) } ?? .zero
        let frame = CGRect(
            x: stage.frame.minX + key.minX * 1.5, y: stage.frame.minY + key.minY * 1.5, width: key.width * 1.5, height: key.height * 1.5
        )
        self.target = CGPoint(x: frame.midX, y: frame.midY)
        super.init(skin: samples.skin)
        self.player?.referencePresentation = HelpSamples.idle
        self.outline.frame = frame.insetBy(dx: -3, dy: -3)
        self.playKey?.action = { [weak self] in self?.play() }
        for view in [stage, self.outline] {
            self.addSubview(view, positioned: .below, relativeTo: self.pointer)
        }
    }

    private func play() {
        self.player?.referencePresentation = HelpSamples.playing
        self.outline.isHidden = true
        self.stopDemo()
        self.outcome = "It plays. ▶ turns green, and the display dances to the music."
    }

    override func showDemo(at time: TimeInterval) {
        let rest = 1 - Self.eased((time - 0.5) / 0.9)
        self.pointer.point(at: CGPoint(x: self.target.x + 180 * rest, y: self.target.y + 35 * rest))
        if time >= 1.9 {
            _ = self.playKey?.performKeyboardPress()
        }
    }

    override var focusViews: [NSView] {
        [self.playKey].compactMap(\.self)
    }
}

/// Step 3: the Player's four keys, which show and hide the other windows.
final class HelpWindowsPicture: HelpStartPicture {
    static let windows: [AmpXModuleID] = [.equalizer, .playlist, .library, .automix]

    let keys: [AmpXButton]
    let hint: HelpText
    let player: PlayerModuleContent?
    let playerStage: HelpStageView
    private(set) var stages: [AmpXModuleID: HelpStageView] = [:]
    private let outline: HelpFrameView
    private var places: [AmpXModuleID: CGRect] = [:]

    init(samples: HelpSamples) {
        let skin = samples.skin
        let module = samples.module(.player)
        let player = module.content as? PlayerModuleContent
        self.player = player
        let onPicture: [NSView?] = [
            player?.key(labelled: "Equalizer"), player?.key(labelled: "Playlist"), player?.key(labelled: "Library"), player?.automixLight,
        ]
        self.playerStage = HelpStageView(module: module, scale: 0.5, clickable: onPicture.compactMap(\.self))
        self.keys = ["EQ", "PL", "LIB", "automix"].map { AmpXButton.help($0, skin: skin) }
        self.hint = HelpText("These four keys are on the Player.", skin: skin, size: 12, color: skin.textDim)
        self.outline = HelpFrameView(skin: skin)
        super.init(skin: skin)
        self.playerStage.frame.origin = CGPoint(x: 18, y: 12)
        self.addSubview(self.playerStage)
        let origins = [CGPoint(x: 18, y: 124), CGPoint(x: 18, y: 236), CGPoint(x: 263, y: 12), CGPoint(x: 263, y: 241)]
        for (index, id) in Self.windows.enumerated() {
            let stage = HelpStageView(module: samples.module(id), scale: 0.5)
            stage.frame.origin = origins[index]
            stage.isHidden = id == .library || id == .automix
            self.stages[id] = stage
            self.addSubview(stage)
            self.places[id] = onPicture[index].map { module.convert($0.bounds, from: $0) }

            let key = self.keys[index]
            key.showsActiveFace = true
            key.isToggle = true
            key.accessibilityTitle = id.title
            key.labelBaselineOrigin = CGPoint(x: 12, y: 18.5)
            key.frame = CGRect(x: 540, y: 284 + CGFloat(index) * 32, width: 214, height: 28)
            key.action = { [weak self] in self?.toggle(id) }
            self.addSubview(key)
            (onPicture[index] as? AmpXButton)?.action = key.action
        }
        player?.automixLight.action = self.keys[3].action
        self.outline.isHidden = true
        self.hint.place(x: 540, y: 244, width: 214)
        self.addSubview(self.hint)
        self.addSubview(self.outline)
        self.refresh()
    }

    override func startDemo() {}

    private func toggle(_ id: AmpXModuleID) {
        guard let stage = self.stages[id], let place = self.places[id] else { return }
        stage.isHidden.toggle()
        self.hint.show(Self.descriptions[id] ?? "")
        self.hint.place(x: 540, y: 244, width: 214)
        self.outline.frame = CGRect(
            x: self.playerStage.frame.minX + place.minX * 0.5, y: self.playerStage.frame.minY + place.minY * 0.5,
            width: place.width * 0.5, height: place.height * 0.5
        ).insetBy(dx: -3, dy: -3)
        self.outline.isHidden = false
        self.refresh()
    }

    private static let descriptions: [AmpXModuleID: String] = [
        .equalizer: "Equalizer: shape the sound", .playlist: "Playlist: what plays next",
        .library: "Library: search all your music", .automix: "Automix: blend tracks like a DJ",
    ]

    private func isShown(_ id: AmpXModuleID) -> Bool {
        self.stages[id]?.isHidden == false
    }

    private func refresh() {
        for (key, id) in zip(self.keys, Self.windows) {
            key.isActive = self.isShown(id)
        }
        var presentation = HelpSamples.playing
        presentation.equalizerOpen = self.isShown(.equalizer)
        presentation.playlistOpen = self.isShown(.playlist)
        presentation.libraryOpen = self.isShown(.library)
        self.player?.referencePresentation = presentation
    }

    override var focusViews: [NSView] {
        self.keys
    }
}

private extension PlayerModuleContent {
    func key(labelled label: String) -> AmpXButton? {
        self.subviews.lazy.compactMap { $0 as? AmpXButton }.first { $0.accessibilityLabel() == label }
    }
}
