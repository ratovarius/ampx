import AppKit
import Foundation

enum AmpXControlFocus: Equatable {
    case button
    case slider
}

struct AmpXFocusContext: Equatable {
    var module: AmpXModuleID?
    var control: AmpXControlFocus?
    var textResponderActive = false
    var playlistEditingEnabled = true
}

enum AmpXKeyRoute: Equatable {
    case control
    case playlist
    case library
    case enthea
    case global
    case unhandled
}

enum AmpXModuleCommand: Equatable {
    case toggleCollapse
}

/// Player presentation shortcuts that need state the router does not hold.
enum AmpXPlayerCommand: Equatable {
    /// Winamp Ctrl+T: switch the timer between elapsed and remaining time.
    case toggleTimeMode
}

@MainActor
enum AmpXKeyRouter {
    private static let seekStep: TimeInterval = 5

    static func route(event: NSEvent, context: AmpXFocusContext) -> AmpXKeyRoute {
        if self.moduleCommand(for: event) != nil || self.playerCommand(for: event) != nil {
            return .unhandled
        }

        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.keyCode

        if let control = context.control, matchesControlKey(key, control: control) {
            return .control
        }

        if context.module == .playlist, context.playlistEditingEnabled, self.matchesPlaylistKey(event, flags: flags) {
            return .playlist
        }

        if context.module == .library, context.playlistEditingEnabled, self.matchesLibraryKey(event, flags: flags) {
            // While search has focus only ⌘F is the Library's; the rest belong to the text.
            let commandF = flags == [.command] && key == 3
            return !context.textResponderActive || commandF ? .library : .unhandled
        }
        // A text field keeps the caret keys.
        if context.textResponderActive, flags.isEmpty, (123 ... 126).contains(key) {
            return .unhandled
        }

        if context.module == .enthea, self.matchesEntheaKey(event, flags: flags) {
            return .enthea
        }

        if context.textResponderActive, self.isTypingGlobalKey(key, flags: flags) {
            return .unhandled
        }
        if self.matchesGlobalKey(event, flags: flags, playlistFocused: context.module == .playlist) {
            return .global
        }

        return .unhandled
    }

    static func moduleCommand(for event: NSEvent) -> AmpXModuleCommand? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags == [.command, .option] else { return nil }

        switch event.keyCode {
        case 8:
            return .toggleCollapse
        default:
            return nil
        }
    }

    static func playerCommand(for event: NSEvent) -> AmpXPlayerCommand? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags == [.command], event.keyCode == 17 else { return nil }
        return .toggleTimeMode
    }

    @discardableResult
    static func dispatch(
        _ event: NSEvent,
        context: AmpXFocusContext,
        controlHandler: () -> Void,
        playlistHandler: () -> Void,
        libraryHandler: () -> Void = {},
        entheaHandler: () -> Void,
        globalHandler: () -> Void
    ) -> Bool {
        switch self.route(event: event, context: context) {
        case .control:
            controlHandler()
            return true
        case .playlist:
            playlistHandler()
            return true
        case .library:
            libraryHandler()
            return true
        case .enthea:
            entheaHandler()
            return true
        case .global:
            globalHandler()
            return true
        case .unhandled:
            return false
        }
    }

    @discardableResult
    static func dispatch(
        _ event: NSEvent,
        context: AmpXFocusContext,
        window: NSWindow?,
        audioPlayer: AudioPlayer?,
        playlistManager: PlaylistManager?,
        entheaTheater: AmpXEntheaTheaterHandling?
    ) -> Bool {
        switch self.route(event: event, context: context) {
        case .control:
            self.dispatchControl(event, window: window)
        case .playlist:
            self.dispatchPlaylist(event, playlistManager: playlistManager)
        case .library:
            self.libraryContent(in: window)?.handleKey(event) ?? false
        case .enthea:
            self.dispatchEnthea(event, entheaTheater: entheaTheater)
        case .global:
            self.dispatchGlobal(
                event,
                audioPlayer: audioPlayer,
                playlistManager: playlistManager,
                playlistFocused: context.module == .playlist
            )
        case .unhandled:
            false
        }
    }

    static func focusContext(from window: NSWindow?) -> AmpXFocusContext {
        guard let window else { return AmpXFocusContext() }

        let textResponderActive = self.isTextResponder(window.firstResponder)

        guard let responder = window.firstResponder as? NSView else {
            return AmpXFocusContext(textResponderActive: textResponderActive)
        }

        var module: AmpXModuleID?
        var control: AmpXControlFocus?
        var playlistEditingEnabled = false

        var view: NSView? = responder
        while let current = view {
            if control == nil {
                if current is AmpXButton || current is TimeDisplayView || current is SpectrumWellView {
                    control = .button
                } else if current is AmpXSlider {
                    control = .slider
                }
            }

            if let moduleView = current as? AmpXModuleView {
                module = moduleView.moduleID
                playlistEditingEnabled = !moduleView.isContentCollapsed && !moduleView.content.isHiddenOrHasHiddenAncestor
                break
            }
            if let header = current as? AmpXModuleHeaderView {
                module = header.moduleID
            }
            view = current.superview
        }

        return AmpXFocusContext(
            module: module,
            control: control,
            textResponderActive: textResponderActive,
            playlistEditingEnabled: playlistEditingEnabled
        )
    }

    /// Rehearse Transitions' marks: G (good) and R (practise), without modifiers, outside text fields.
    static func rehearsalMark(for event: NSEvent, context: AmpXFocusContext) -> PairMark? {
        guard !context.textResponderActive, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            return nil
        }
        switch event.keyCode {
        case 5: return .good
        case 15: return .practise
        default: return nil
        }
    }

    /// Windows that take the whole keyboard themselves: the Practice Decks map Z, X, C… to the console, and
    /// Help keeps them from the player.
    static func yieldsKeys(to window: NSWindow?) -> Bool {
        window?.windowController is DecksWindowController || window?.windowController is HelpWindowController
    }

    @discardableResult
    static func handle(
        _ event: NSEvent,
        window: NSWindow?,
        audioPlayer: AudioPlayer?,
        playlistManager: PlaylistManager?,
        entheaTheater: AmpXEntheaTheaterHandling?,
        moduleCommandHandler: ((AmpXModuleCommand) -> Void)?,
        playerCommandHandler: ((AmpXPlayerCommand) -> Void)? = nil,
        rehearsal: RehearsalCoordinator? = nil
    ) -> NSEvent? {
        guard let window, window.isKeyWindow, !self.yieldsKeys(to: window) else { return event }

        if let rehearsal, rehearsal.isOn, let mark = self.rehearsalMark(for: event, context: self.focusContext(from: window)) {
            rehearsal.mark(mark)
            return nil
        }

        if let entheaTheater, entheaTheater.isInTheater {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags.isEmpty, event.keyCode == 53 {
                entheaTheater.exitTheater()
                return nil
            }
        }

        if let command = moduleCommand(for: event) {
            moduleCommandHandler?(command)
            return nil
        }

        if let command = playerCommand(for: event), let playerCommandHandler {
            playerCommandHandler(command)
            return nil
        }

        let context = self.focusContext(from: window)
        let handled = self.dispatch(
            event,
            context: context,
            window: window,
            audioPlayer: audioPlayer,
            playlistManager: playlistManager,
            entheaTheater: entheaTheater
        )
        if !handled, context.textResponderActive, self.isSingleKeyShortcut(event) {
            // The menu bar would otherwise take the key before the text field sees it.
            window.firstResponder?.keyDown(with: event)
            return nil
        }
        return handled ? nil : event
    }

    /// A global key without ⌘ or ⌃ (or a rehearsal's G), which types a character or moves the caret in a text field.
    private static func isSingleKeyShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        return self.matchesGlobalKey(event, flags: flags, playlistFocused: false) || (flags.isEmpty && event.keyCode == 5)
    }

    private static func matchesControlKey(_ key: UInt16, control: AmpXControlFocus) -> Bool {
        switch control {
        case .button:
            key == 36 || key == 76 || key == 53
        case .slider:
            key == 123 || key == 124 || key == 125 || key == 126 || key == 53
        }
    }

    private static func matchesPlaylistKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        let key = event.keyCode
        let shift = flags.contains(.shift)
        let command = flags.contains(.command)
        let option = flags.contains(.option)
        let control = flags.contains(.control)

        if control, !command {
            return false
        }

        if !command, !option, !control {
            switch key {
            case 126, 125, 115, 119, 116, 121, 36, 51, 117:
                return true
            default:
                return false
            }
        }

        if option, !command, !control, !shift {
            return key == 126 || key == 125
        }

        if command, !option, !control {
            switch key {
            case 0, 34, 51, 117, 15, 18, 19, 20:
                return true
            default:
                return false
            }
        }

        return false
    }

    /// ↑↓ Home End PageUp PageDown (± ⇧), ↩ and ⌘↩, ⌘A and ⌘F, and Esc (closes the rekordbox report).
    private static func matchesLibraryKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        switch event.keyCode {
        case 53:
            flags.isEmpty
        case 125, 126, 115, 119, 116, 121:
            flags.isEmpty || flags == [.shift]
        case 36, 76:
            flags.isEmpty || flags == [.command]
        case 0, 3:
            flags == [.command]
        default:
            false
        }
    }

    /// The Library content that owns the key window's first responder.
    private static func libraryContent(in window: NSWindow?) -> LibraryModuleContent? {
        var view = window?.firstResponder as? NSView
        while let current = view {
            if let moduleView = current as? AmpXModuleView {
                return moduleView.content as? LibraryModuleContent
            }
            view = current.superview
        }
        return nil
    }

    private static func matchesEntheaKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard flags.isEmpty else { return false }
        return event.keyCode == 3 || event.keyCode == 53
    }

    private static func matchesGlobalKey(
        _ event: NSEvent,
        flags: NSEvent.ModifierFlags,
        playlistFocused: Bool
    ) -> Bool {
        let noMods = flags.isEmpty
        let key = event.keyCode

        if noMods, key == 49 {
            return true
        }

        if noMods {
            switch key {
            case 8, 15, 1, 7, 9, 6, 11, 37:
                return true
            default:
                break
            }
        }

        if flags == [.shift], key == 37 {
            return true
        }

        if flags == [.option], key == 20 {
            return true
        }

        // Left/Right seek in every module, as in Winamp; the Playlist keeps Up/Down for its selection.
        if noMods, key == 123 || key == 124 {
            return true
        }

        if noMods, !playlistFocused, key == 126 || key == 125 {
            return true
        }

        return false
    }

    /// Global keys that a focused text field needs as typed characters.
    private static func isTypingGlobalKey(_ key: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        if flags == [.option], key == 20 {
            return true
        }
        guard flags.isEmpty else { return false }
        switch key {
        case 49, 8, 15, 1, 7, 9, 6, 11, 37:
            return true
        default:
            return false
        }
    }

    private static func isTextResponder(_ responder: NSResponder?) -> Bool {
        responder is NSTextView || responder is NSTextField || responder is AmpXTextInput
    }

    @discardableResult
    private static func dispatchControl(_ event: NSEvent, window: NSWindow?) -> Bool {
        guard let responder = window?.firstResponder else { return false }

        switch event.keyCode {
        case 36, 76:
            if let button = responder as? AmpXButton {
                return button.performKeyboardPress()
            }
            if let timer = responder as? TimeDisplayView {
                return timer.performKeyboardPress()
            }
            if let spectrum = responder as? SpectrumWellView {
                return spectrum.accessibilityPerformPress()
            }
        case 123, 124, 125, 126:
            if let slider = responder as? AmpXSlider {
                return slider.handleArrowKey(event)
            }
        case 53:
            window?.makeFirstResponder(nil)
            return true
        default:
            break
        }

        return false
    }

    @discardableResult
    private static func dispatchPlaylist(
        _ event: NSEvent,
        playlistManager: PlaylistManager?
    ) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.keyCode
        let shift = flags.contains(.shift)
        let command = flags.contains(.command)
        let option = flags.contains(.option)
        let control = flags.contains(.control)

        if control, !command {
            return false
        }

        if !command, !option, !control {
            return self.dispatchPlaylistSelection(key: key, shift: shift)
        }

        if option, !command, !control, !shift {
            return self.dispatchPlaylistReorder(key: key)
        }

        if command, !option, !control {
            return self.dispatchPlaylistCommand(key: key, shift: shift, playlistManager: playlistManager)
        }

        return false
    }

    /// Unmodified (or shift-only) keys: move, extend, page, play, and remove the selection.
    private static func dispatchPlaylistSelection(key: UInt16, shift: Bool) -> Bool {
        switch key {
        case 126:
            AmpXPlaylistKeyboard.moveSelection(by: -1, extend: shift)
            return true
        case 125:
            AmpXPlaylistKeyboard.moveSelection(by: 1, extend: shift)
            return true
        case 115:
            AmpXPlaylistKeyboard.jumpToStart(extend: shift)
            return true
        case 119:
            AmpXPlaylistKeyboard.jumpToEnd(extend: shift)
            return true
        case 116:
            AmpXPlaylistKeyboard.pageSelection(direction: -1, extend: shift)
            return true
        case 121:
            AmpXPlaylistKeyboard.pageSelection(direction: 1, extend: shift)
            return true
        case 36:
            AmpXPlaylistKeyboard.playSelectedTrack()
            return true
        case 51, 117:
            AmpXPlaylistKeyboard.removeSelectedTracks()
            return true
        default:
            return false
        }
    }

    /// Option + arrows: move the selected tracks within the playlist.
    private static func dispatchPlaylistReorder(key: UInt16) -> Bool {
        switch key {
        case 126:
            AmpXPlaylistKeyboard.moveSelectedTracks(by: -1)
            return true
        case 125:
            AmpXPlaylistKeyboard.moveSelectedTracks(by: 1)
            return true
        default:
            return false
        }
    }

    /// Command (optionally with shift): select, crop, clear, reorder, and sort.
    private static func dispatchPlaylistCommand(
        key: UInt16,
        shift: Bool,
        playlistManager: PlaylistManager?
    ) -> Bool {
        switch key {
        case 0 where !shift:
            AmpXPlaylistKeyboard.selectAll()
            return true
        case 34 where !shift:
            AmpXPlaylistKeyboard.invertSelection()
            return true
        case 51, 117:
            if shift {
                playlistManager?.clearPlaylist()
                AmpXPlaylistKeyboard.clearSelection()
            } else {
                AmpXPlaylistKeyboard.cropToSelection()
            }
            return true
        case 15:
            if shift {
                playlistManager?.randomizeTracks()
            } else {
                playlistManager?.reverseTracks()
            }
            return true
        case 18 where shift:
            playlistManager?.sortTracks(by: .title)
            return true
        case 19 where shift:
            playlistManager?.sortTracks(by: .fileName)
            return true
        case 20 where shift:
            playlistManager?.sortTracks(by: .path)
            return true
        default:
            return false
        }
    }

    @discardableResult
    private static func dispatchEnthea(
        _ event: NSEvent,
        entheaTheater: AmpXEntheaTheaterHandling?
    ) -> Bool {
        switch event.keyCode {
        case 3:
            entheaTheater?.toggleTheater()
            return true
        case 53:
            if entheaTheater?.isInTheater == true {
                entheaTheater?.exitTheater()
                return true
            }
            return false
        default:
            return false
        }
    }

    @discardableResult
    private static func dispatchGlobal(
        _ event: NSEvent,
        audioPlayer: AudioPlayer?,
        playlistManager: PlaylistManager?,
        playlistFocused: Bool
    ) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let noMods = flags.isEmpty
        let key = event.keyCode

        if noMods, key == 49 || key == 7,
           AmpXTransportActions.startsPlaylist(audioPlayer: audioPlayer, playlistManager: playlistManager)
        {
            return true
        }

        if noMods, key == 49 {
            audioPlayer?.togglePlayPause()
            return true
        }

        if noMods {
            switch key {
            case 7:
                audioPlayer?.playOrRestart()
                return true
            case 8:
                audioPlayer?.pause()
                return true
            case 15:
                playlistManager?.repeatEnabled.toggle()
                return true
            case 1:
                playlistManager?.shuffleEnabled.toggle()
                return true
            case 9:
                audioPlayer?.stop()
                return true
            case 6:
                playlistManager?.previous()
                return true
            case 11:
                playlistManager?.next()
                return true
            case 37:
                playlistManager?.showFilePicker()
                return true
            default:
                break
            }
        }

        if flags == [.shift], key == 37 {
            playlistManager?.showFolderPicker()
            return true
        }

        if flags == [.option], key == 20 {
            self.presentFileInfo(playlistManager: playlistManager, playlistFocused: playlistFocused)
            return true
        }

        if noMods {
            switch key {
            case 123:
                self.seek(audioPlayer, by: -self.seekStep)
                return true
            case 124:
                self.seek(audioPlayer, by: self.seekStep)
                return true
            default:
                break
            }
        }

        if noMods, !playlistFocused {
            switch key {
            case 126:
                audioPlayer?.stepVolume(up: true)
                return true
            case 125:
                audioPlayer?.stepVolume(up: false)
                return true
            default:
                break
            }
        }

        return false
    }

    /// Winamp Alt+3: the Playlist shows its selected track (or the current one); elsewhere the current track.
    private static func presentFileInfo(playlistManager: PlaylistManager?, playlistFocused: Bool) {
        if playlistFocused, AmpXPlaylistKeyboard.isActive {
            AmpXPlaylistKeyboard.presentFileInfo()
        } else if let playlistManager {
            playlistManager.presentTrackInfo(at: playlistManager.currentIndex)
        }
    }

    private static func seek(_ player: AudioPlayer?, by delta: TimeInterval) {
        guard let player else { return }
        player.seek(to: player.currentTime + delta)
    }
}

@MainActor
protocol AmpXEntheaTheaterHandling: AnyObject {
    var isInTheater: Bool { get }
    func toggleTheater()
    func exitTheater()
}
