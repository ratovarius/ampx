import AppKit

@MainActor
final class PlaylistListOptionsMenu: NSObject {
    private let manager: PlaylistManager
    private let keyboardAdapter: PlaylistKeyboardAdapter

    init(manager: PlaylistManager, keyboardAdapter: PlaylistKeyboardAdapter) {
        self.manager = manager
        self.keyboardAdapter = keyboardAdapter
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let save = AmpXMenuCatalog.FileItem.savePlaylist.rawValue
        for (title, action, key) in [
            ("New Playlist", #selector(self.newList), ""),
            (save, #selector(self.saveList), "s"),
            (AmpXMenuCatalog.FileItem.loadPlaylist.rawValue, #selector(self.loadList), "o"),
        ] {
            menu.addItem(titled: title, action: action, target: self, keyEquivalent: key, modifiers: .command)
        }
        menu.item(withTitle: save)?.isEnabled = !self.manager.tracks.isEmpty
        return menu
    }

    func show(relativeTo button: AmpXButton) {
        self.makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    @objc private func newList() {
        PlaylistChromeActions.clearList(manager: self.manager, selection: &self.keyboardAdapter.selection)
        self.keyboardAdapter.onSelectionChanged?()
    }

    @objc private func saveList() {
        self.manager.saveM3UPlaylist()
    }

    @objc private func loadList() {
        self.manager.showLoadM3UPicker()
    }
}
