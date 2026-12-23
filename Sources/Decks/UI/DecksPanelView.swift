import AppKit

/// The FLX4 top panel, custom drawn and driven by the mouse (Practice Decks plan Task 8). It scales the
/// 1207 × 668 panel to its bounds, keeping the ratio, and redraws whenever the window's clock ticks.
@MainActor
final class DecksPanelView: NSView {
    private enum Drag {
        case value(DecksControl, start: Double, origin: CGPoint)
        case jog(deck: Int, angle: Double, time: TimeInterval)
        case browse(origin: CGPoint, rows: Int)
        case cue(deck: Int)
    }

    private let controller: DecksController
    private let layout = DecksPanelLayout()
    private var drag: Drag?
    /// ⌥ held: each control shows its key.
    private var showsKeys = false
    /// Console keys now down, with the clock ticks since each went down.
    private var heldKeys: [UInt16: Int] = [:]
    /// View points for a knob's full travel.
    private static let knobTravel = 150.0
    private static let browseStep = 20.0

    init(controller: DecksController) {
        self.controller = controller
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool {
        true
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    // MARK: - Geometry

    private var scale: CGFloat {
        min(self.bounds.width / DecksPanelLayout.size.width, self.bounds.height / DecksPanelLayout.size.height)
    }

    private var offset: CGPoint {
        CGPoint(
            x: (self.bounds.width - DecksPanelLayout.size.width * self.scale) / 2,
            y: (self.bounds.height - DecksPanelLayout.size.height * self.scale) / 2
        )
    }

    private func panelPoint(_ event: NSEvent) -> CGPoint {
        let point = self.convert(event.locationInWindow, from: nil)
        return CGPoint(x: (point.x - self.offset.x) / self.scale, y: (point.y - self.offset.y) / self.scale)
    }

    private func viewPoint(_ event: NSEvent) -> CGPoint {
        self.convert(event.locationInWindow, from: nil)
    }

    // MARK: - Drawing

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: self.offset.x, y: self.offset.y)
        context.scaleBy(x: self.scale, y: self.scale)
        DecksControlDrawing.panel.setFill()
        NSBezierPath(roundedRect: CGRect(origin: .zero, size: DecksPanelLayout.size), xRadius: 18, yRadius: 18).fill()
        for item in self.layout.items {
            DecksControlDrawing.draw(item, state: self.state(of: item.control))
        }
        if self.showsKeys {
            for item in self.layout.items {
                if let label = DecksKeyMap.label(for: item.control) {
                    DecksControlDrawing.keyTag(label, on: item.rect)
                }
            }
        }
        context.restoreGState()
    }

    private func state(of control: DecksControl) -> DecksControlDrawing.State {
        var state = DecksControlDrawing.State()
        let mixer = self.controller.mixer
        switch control {
        case let .deck(deck, deckControl):
            let current = self.controller.decks[deck]
            switch deckControl {
            case .play:
                state.lit = current.isPlaying ? DecksControlDrawing.play : nil
            case .cue:
                let atCue = current.transport.map { abs($0.cuePoint - current.position) < 0.01 } ?? false
                state.lit = !current.isPlaying && atCue ? DecksControlDrawing.lit : nil
            case .shift:
                state.lit = self.controller.shiftHeld ? DecksControlDrawing.lit : nil
            case .sync:
                state.lit = current.sync ? DecksControlDrawing.lit : nil
            case .tempo:
                state.value = (current.tempo.slider + 1) / 2
            case .jog:
                state.angle = current.position / 1.8 * 2 * .pi
            case let .pad(pad):
                state.lit = current.transport?.hotCues[pad] == nil ? nil : DecksControlDrawing.lit
            case let .padMode(name):
                state.lit = name == "HOT CUE" ? DecksControlDrawing.lit : nil
            case .loopButton:
                break
            }
        case let .mixer(mixerControl):
            state.value = self.value(of: mixerControl)
            switch mixerControl {
            case let .cue(channel):
                state.lit = mixer.channels[channel].cue ? DecksControlDrawing.lit : nil
            case .masterCue:
                state.lit = mixer.masterCue ? DecksControlDrawing.lit : nil
            case let .meter(channel):
                state.meter = channel == 0 ? self.controller.meterLevels.0 : self.controller.meterLevels.1
            case let .fader(channel):
                state.value = 1 - mixer.channels[channel].fader
            default:
                break
            }
        case .inactive:
            state.value = 0.5
        }
        return state
    }

    // MARK: - Values

    /// The control's value on its own scale (0…1, CFX −1…1, TEMPO −1…1), nil for buttons.
    private func value(of control: MixerControl) -> Double? {
        let mixer = self.controller.mixer
        return switch control {
        case let .trim(channel): mixer.channels[channel].trim
        case let .hi(channel): mixer.channels[channel].hi
        case let .mid(channel): mixer.channels[channel].mid
        case let .low(channel): mixer.channels[channel].low
        case let .cfx(channel): (mixer.channels[channel].cfx + 1) / 2
        case let .fader(channel): mixer.channels[channel].fader
        case .crossfader: mixer.crossfader
        case .masterLevel: mixer.masterLevel
        case .headphonesMix: mixer.headphonesMix
        case .headphonesLevel: mixer.headphonesLevel
        case .browse, .load, .meter, .cue, .masterCue: nil
        }
    }

    /// Sets a continuous control from a 0…1 position (CFX and TEMPO map it onto −1…1).
    private func set(_ control: DecksControl, to unit: Double) {
        let unit = min(max(unit, 0), 1)
        switch control {
        case let .deck(deck, .tempo):
            self.controller.setTempoSlider(unit * 2 - 1, deck: deck)
        case let .mixer(mixerControl):
            switch mixerControl {
            case let .trim(channel): self.controller.mixer.channels[channel].trim = unit
            case let .hi(channel): self.controller.mixer.channels[channel].hi = unit
            case let .mid(channel): self.controller.mixer.channels[channel].mid = unit
            case let .low(channel): self.controller.mixer.channels[channel].low = unit
            case let .cfx(channel): self.controller.mixer.channels[channel].cfx = unit * 2 - 1
            case let .fader(channel): self.controller.mixer.channels[channel].fader = unit
            case .crossfader: self.controller.mixer.crossfader = unit
            case .masterLevel: self.controller.mixer.masterLevel = unit
            case .headphonesMix: self.controller.mixer.headphonesMix = unit
            case .headphonesLevel: self.controller.mixer.headphonesLevel = unit
            case .browse, .load, .meter, .cue, .masterCue: break
            }
        default:
            break
        }
    }

    private func unitValue(of control: DecksControl) -> Double? {
        switch control {
        case let .deck(deck, .tempo): (self.controller.decks[deck].tempo.slider + 1) / 2
        case let .mixer(mixerControl): self.value(of: mixerControl)
        default: nil
        }
    }

    /// ⌥-click resets: TRIM and EQ to unity, CFX off, MIX to the middle.
    private func reset(_ control: DecksControl) -> Bool {
        switch control {
        case .mixer(.trim), .mixer(.hi), .mixer(.mid), .mixer(.low), .mixer(.cfx), .mixer(.headphonesMix):
            self.set(control, to: 0.5)
            return true
        default:
            return false
        }
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        let point = self.panelPoint(event)
        guard let item = self.layout.items.first(where: { $0.control == self.layout.hit(point) }), item.isActive else { return }
        let control = item.control
        if event.modifierFlags.contains(.option), self.reset(control) {
            self.needsDisplay = true
            return
        }
        switch control {
        case let .deck(deck, .jog):
            self.drag = .jog(deck: deck, angle: self.angle(of: point, around: item.rect), time: event.timestamp)
        case .mixer(.browse):
            self.drag = .browse(origin: self.viewPoint(event), rows: 0)
        case let .deck(deck, .cue):
            self.press(control)
            self.drag = .cue(deck: deck)
        default:
            if let start = self.unitValue(of: control) {
                self.drag = .value(control, start: start, origin: self.viewPoint(event))
            } else {
                self.press(control)
            }
        }
        self.needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag = self.drag else { return }
        let point = self.viewPoint(event)
        switch drag {
        case let .value(control, start, origin):
            self.set(control, to: start + self.travel(of: control, from: origin, to: point))
        case let .jog(deck, previous, time):
            guard let rect = self.layout.item(.deck(deck, .jog))?.rect else { return }
            let angle = self.angle(of: self.panelPoint(event), around: rect)
            var delta = angle - previous
            if delta > .pi { delta -= 2 * .pi }
            if delta < -.pi { delta += 2 * .pi }
            self.controller.jogTurn(deck: deck, turns: delta / (2 * .pi), elapsed: max(event.timestamp - time, 1.0 / 240))
            self.drag = .jog(deck: deck, angle: angle, time: event.timestamp)
        case let .browse(origin, rows):
            let target = Int(((origin.y - point.y) / Self.browseStep).rounded(.towardZero))
            if target != rows {
                self.controller.browse.move(-(target - rows), count: self.controller.playlistCount)
                self.drag = .browse(origin: origin, rows: target)
            }
        case .cue:
            break
        }
        self.needsDisplay = true
    }

    override func mouseUp(with _: NSEvent) {
        switch self.drag {
        case let .jog(deck, _, _):
            self.controller.setBend(0, deck: deck)
        case let .cue(deck):
            self.controller.cueUp(deck: deck)
        default:
            break
        }
        self.drag = nil
        self.needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard let control = self.layout.hit(self.panelPoint(event)) else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        if control == .mixer(.browse) {
            let notches = event.hasPreciseScrollingDeltas ? Int((delta / Self.browseStep).rounded()) : (delta > 0 ? 1 : delta < 0 ? -1 : 0)
            self.controller.browse.move(-notches, count: self.controller.playlistCount)
        } else if let start = self.unitValue(of: control) {
            self.set(control, to: start + delta / Self.knobTravel)
        }
        self.needsDisplay = true
    }

    private func travel(of control: DecksControl, from origin: CGPoint, to point: CGPoint) -> Double {
        let scale = self.scale
        switch control {
        case .mixer(.crossfader):
            guard let rect = self.layout.item(control)?.rect else { return 0 }
            return (point.x - origin.x) / (rect.width * scale)
        case .mixer(.fader):
            guard let rect = self.layout.item(control)?.rect else { return 0 }
            return (origin.y - point.y) / (rect.height * scale)
        case .deck(_, .tempo):
            guard let rect = self.layout.item(control)?.rect else { return 0 }
            return (point.y - origin.y) / (rect.height * scale)
        default:
            return (origin.y - point.y) / Self.knobTravel
        }
    }

    private func angle(of point: CGPoint, around rect: CGRect) -> Double {
        atan2(point.y - rect.midY, point.x - rect.midX)
    }

    /// Buttons act on mouse-down. A latched SHIFT applies to the next on-screen button, then releases.
    private func press(_ control: DecksControl) {
        if case .deck(_, .shift) = control {
            self.controller.shiftHeld.toggle()
            return
        }
        switch control {
        case let .deck(deck, .play): self.controller.playPressed(deck: deck)
        case let .deck(deck, .cue): self.controller.cueDown(deck: deck)
        case let .deck(deck, .sync): self.controller.syncPressed(deck: deck)
        case let .deck(deck, .pad(pad)): self.controller.pad(pad, deck: deck)
        case let .mixer(.load(deck)): self.controller.load(deck: deck)
        case let .mixer(.cue(channel)): self.controller.mixer.channels[channel].cue.toggle()
        case .mixer(.masterCue): self.controller.mixer.masterCue.toggle()
        default: break
        }
        self.controller.shiftHeld = false
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.command), let action = DecksKeyMap.action(keyCode: event.keyCode) else {
            super.keyDown(with: event)
            return
        }
        guard !event.isARepeat else { return }
        self.heldKeys[event.keyCode] = 0
        self.perform(action)
        self.needsDisplay = true
    }

    /// Repeats every held key, not just the last one as macOS does: after 0.4 s, 15 times a second. The window's
    /// 30 Hz clock calls it.
    func repeatHeldKeys() {
        for (keyCode, ticks) in self.heldKeys {
            guard let action = DecksKeyMap.action(keyCode: keyCode), action.repeats else { continue }
            self.heldKeys[keyCode] = ticks + 1
            if ticks + 1 >= 12, (ticks + 1).isMultiple(of: 2) {
                self.perform(action)
            }
        }
    }

    /// The key-ups will go elsewhere (another window, or a ⌘ shortcut): let everything go.
    func releaseKeys() {
        self.heldKeys = [:]
        self.controller.shiftHeld = false
        self.showsKeys = false
        for deck in 0 ..< 2 {
            self.controller.cueUp(deck: deck)
            self.controller.setBend(0, deck: deck)
        }
    }

    override func keyUp(with event: NSEvent) {
        self.heldKeys[event.keyCode] = nil
        switch DecksKeyMap.action(keyCode: event.keyCode) {
        case let .cue(deck):
            self.controller.cueUp(deck: deck)
        case let .jog(deck, _):
            self.controller.setBend(0, deck: deck)
        case .none:
            super.keyUp(with: event)
        default:
            break
        }
        self.needsDisplay = true
    }

    override func flagsChanged(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            self.releaseKeys()
        }
        self.controller.shiftHeld = event.modifierFlags.contains(.shift)
        self.showsKeys = event.modifierFlags.contains(.option)
        self.needsDisplay = true
    }

    private func perform(_ action: DecksKeyAction) {
        switch action {
        case let .cue(deck): self.controller.cueDown(deck: deck)
        case let .play(deck): self.controller.playPressed(deck: deck)
        case let .jog(deck, bend): self.controller.setBend(bend, deck: deck)
        case let .tempoStep(deck, points): self.controller.stepTempo(points, deck: deck)
        case let .sync(deck): self.controller.syncPressed(deck: deck)
        case let .hotCue(deck, pad): self.controller.pad(pad, deck: deck)
        case let .faderStep(deck, step):
            self.controller.mixer.channels[deck].fader = min(max(self.controller.mixer.channels[deck].fader + step, 0), 1)
        case let .lowStep(deck, step):
            self.controller.mixer.channels[deck].low = min(max(self.controller.mixer.channels[deck].low + step, 0), 1)
        case let .headphonesCue(deck): self.controller.mixer.channels[deck].cue.toggle()
        case let .load(deck): self.controller.load(deck: deck)
        case let .crossfader(step): self.controller.mixer.crossfader = min(max(self.controller.mixer.crossfader + step, 0), 1)
        case .crossfaderCentre: self.controller.mixer.crossfader = 0.5
        case let .browse(rows): self.controller.browse.move(rows, count: self.controller.playlistCount)
        case .loadIdle: self.controller.loadHighlightedIntoIdleDeck()
        }
    }
}
