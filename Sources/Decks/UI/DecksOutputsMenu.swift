import AppKit

/// The DECKS window's OUTPUTS pop-up: Main Output and Headphones Output (Practice Decks spec § Outputs).
@MainActor
final class DecksOutputsMenu: NSObject {
    private let session: DecksOutputSession

    init(session: DecksOutputSession) {
        self.session = session
    }

    func makeMenu() -> NSMenu {
        let main = NSMenu()
        let headphones = NSMenu()
        headphones.autoenablesItems = false
        for device in self.session.devices {
            main.addItem(self.item(device.name, #selector(self.chooseMain(_:)), uid: device.uid, on: device.uid == self.session.main))
            if device.uid != self.session.main {
                let on = self.session.headphones == .device(device.uid)
                headphones.addItem(self.item(device.name, #selector(self.chooseHeadphones(_:)), uid: device.uid, on: on))
            }
        }
        headphones.addItem(.separator())
        let split = self.item("Split (Same Device)", #selector(self.chooseSplit(_:)), uid: nil, on: self.session.headphones == .split)
        split.isEnabled = self.session.canSplit
        headphones.addItem(split)

        let menu = NSMenu()
        menu.addItem(withTitle: "Main Output", action: nil, keyEquivalent: "").submenu = main
        menu.addItem(withTitle: "Headphones Output", action: nil, keyEquivalent: "").submenu = headphones
        return menu
    }

    private func item(_ title: String, _ action: Selector, uid: String?, on: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = uid
        item.state = on ? .on : .off
        return item
    }

    @objc private func chooseMain(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        self.session.chooseMain(uid)
    }

    @objc private func chooseHeadphones(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        self.session.chooseHeadphones(.device(uid))
    }

    @objc private func chooseSplit(_: NSMenuItem) {
        self.session.chooseHeadphones(.split)
    }
}
