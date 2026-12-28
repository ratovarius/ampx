import AppKit

enum HelpChapter: Int, CaseIterable {
    case start, explore, automix, keyboard, problems, djs

    var title: String {
        switch self {
        case .start: "START HERE"
        case .explore: "EXPLORE"
        case .automix: "HOW AUTOMIX WORKS"
        case .keyboard: "KEYBOARD"
        case .problems: "PROBLEMS"
        case .djs: "FOR DJS"
        }
    }
}

/// One page of Help. `begin` and `end` bracket the time it is on screen: nothing may move outside it.
class HelpChapterView: AmpXDrawingView {
    private(set) var isRunning = false

    func begin() {
        self.isRunning = true
    }

    func end() {
        self.isRunning = false
    }

    /// Takes a key before the rest of the window; `false` leaves it.
    func handleKey(_: NSEvent) -> Bool {
        false
    }

    /// Modifiers held on the keyboard.
    func modifiersChanged(_: NSEvent.ModifierFlags) {}

    /// Views Tab walks through, in order.
    var focusViews: [NSView] {
        []
    }
}
