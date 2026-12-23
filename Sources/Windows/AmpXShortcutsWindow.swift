import AppKit

/// Help > Keyboard Shortcuts: a plain macOS window with the keys `AmpXKeyRouter` and the menus handle.
@MainActor
final class AmpXShortcutsWindow {
    struct Section {
        let title: String
        let rows: [(keys: String, action: String)]
    }

    static let columns = [[
        Section(title: "Anywhere", rows: [
            ("Space", "Play / pause"),
            ("X", "Play, or restart the track"),
            ("C", "Pause / resume"),
            ("V", "Stop"),
            ("Z  B", "Previous / next track"),
            ("← →", "Seek 5 seconds"),
            ("↑ ↓", "Volume"),
            ("S  R", "Shuffle / repeat"),
            ("⌘T", "Elapsed / remaining time"),
            ("L  ⇧L", "Add files / folder"),
            ("⌘O  ⌘S", "Load / save playlist"),
            ("⌥3", "Get info"),
            ("⌘L", "Show or hide the Library"),
            ("⌘F", "Find in Library"),
            ("⌘D", "Open the Decks"),
            ("⌥⌘C", "Collapse / expand the window"),
            ("⌘W", "Close the window (the Player quits)"),
            ("⌘M", "Minimize"),
        ]),
    ], [
        Section(title: "Playlist", rows: [
            ("↩", "Play"),
            ("⌫", "Remove"),
            ("⌘⌫", "Crop to selection"),
            ("⇧⌘⌫", "Clear playlist"),
            ("⌘A  ⌘I", "Select all / invert"),
            ("⌥↑ ⌥↓", "Move tracks"),
            ("⇧⌘1 2 3", "Sort by title / filename / path"),
            ("⌘R  ⇧⌘R", "Reverse / randomize"),
        ]),
        Section(title: "Library", rows: [
            ("↩", "Replace the playlist and play"),
            ("⌘↩", "Add to playlist"),
            ("⌘A", "Select all"),
        ]),
        Section(title: "Rehearse Transitions", rows: [
            ("G", "Mark as good"),
            ("R", "Mark to practise"),
            ("Z  B", "Previous / next pair"),
        ]),
    ], [
        Section(title: "Decks (deck 1, deck 2)", rows: [
            ("Z,  M", "Cue"),
            ("X,  Comma", "Play / pause"),
            ("A S,  K L", "Slow down / speed up (hold)"),
            ("Q W,  O P", "Tempo down / up"),
            ("E,  I", "Beat sync"),
            ("1–4,  7–0", "Hot cues"),
            ("D F,  H J", "Volume down / up"),
            ("R T,  Y U", "Low EQ down / up"),
            ("C,  N", "Headphones cue"),
            ("⇥,  \\", "Load"),
            ("← →", "Crossfader"),
            ("Space", "Centre the crossfader"),
            ("↑ ↓", "Browse the playlist"),
            ("↩", "Load into the free deck"),
            ("⇧", "The console's SHIFT"),
            ("⌥", "Show the keys (hold)"),
        ]),
    ]]

    private lazy var window: NSWindow = {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "Keyboard Shortcuts"
        window.isReleasedWhenClosed = false
        window.contentView = Self.makeContent()
        window.setContentSize(window.contentView?.fittingSize ?? .zero)
        window.center()
        return window
    }()

    func show() {
        self.window.makeKeyAndOrderFront(nil)
    }

    static func makeContent() -> NSView {
        let content = NSView()
        var leading = (anchor: content.leadingAnchor, gap: CGFloat(24))
        for sections in self.columns {
            let grid = self.makeGrid(sections)
            grid.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(grid)
            NSLayoutConstraint.activate([
                grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
                grid.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -24),
                grid.leadingAnchor.constraint(equalTo: leading.anchor, constant: leading.gap),
            ])
            leading = (grid.trailingAnchor, 40)
        }
        content.trailingAnchor.constraint(equalTo: leading.anchor, constant: 24).isActive = true
        return content
    }

    private static func makeGrid(_ sections: [Section]) -> NSGridView {
        let grid = NSGridView()
        grid.rowSpacing = 6
        grid.columnSpacing = 14
        for section in sections {
            let title = NSTextField(labelWithString: section.title)
            title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
            let titleRow = grid.addRow(with: [title, NSGridCell.emptyContentView])
            titleRow.mergeCells(in: NSRange(location: 0, length: 2))
            titleRow.topPadding = grid.numberOfRows > 1 ? 18 : 0
            for row in section.rows {
                let keys = NSTextField(labelWithString: row.keys)
                keys.textColor = .secondaryLabelColor
                grid.addRow(with: [keys, NSTextField(labelWithString: row.action)])
            }
        }
        return grid
    }
}
