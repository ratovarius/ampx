import AppKit

/// Fills the row area of an empty Playlist: how to add music, or that it is being added.
final class PlaylistEmptyView: AmpXDrawingView {
    private static let hint = "The playlist is empty. Drop files, folders or playlists here."
    private static let keySize = CGSize(width: 120, height: 30)
    private static let keyGap: CGFloat = 6
    /// Below this height only the keys fit.
    private static let textMinimumHeight: CGFloat = 110

    let addFilesKey: AmpXButton
    let addFolderKey: AmpXButton

    var isAdding = false {
        didSet {
            self.addFilesKey.isHidden = self.isAdding
            self.addFolderKey.isHidden = self.isAdding
            setAccessibilityLabel(self.isAdding ? "Adding music" : Self.hint)
            needsDisplay = true
        }
    }

    var title: String {
        self.isAdding ? "ADDING MUSIC…" : "DROP MUSIC HERE"
    }

    var showsText: Bool {
        bounds.height >= Self.textMinimumHeight
    }

    override init(skin: any AmpXSkin) {
        self.addFilesKey = AmpXButton(skin: skin)
        self.addFolderKey = AmpXButton(skin: skin)
        super.init(skin: skin)
        for (key, label, title) in [(self.addFilesKey, "ADD FILES…", "Add Files"), (self.addFolderKey, "ADD FOLDER…", "Add Folder")] {
            key.label = label
            key.applyKeyLabelStyle()
            key.accessibilityTitle = title
            addSubview(key)
        }
        self.addFilesKey.toolTip = "Add files (L)"
        self.addFolderKey.toolTip = "Add a folder and everything in it (⇧L)"
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(Self.hint)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        let size = Self.keySize
        let x = (bounds.midX - size.width - Self.keyGap / 2).rounded()
        let y = (self.showsText ? bounds.midY + 14 : bounds.midY - size.height / 2).rounded()
        self.addFilesKey.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        self.addFolderKey.frame = self.addFilesKey.frame.offsetBy(dx: size.width + Self.keyGap, dy: 0)
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        guard !self.isAdding else {
            self.draw(self.title, size: 17, color: skin.green, baseline: bounds.midY + 6, in: context)
            return
        }
        guard self.showsText else { return }
        self.draw(self.title, size: 17, color: skin.green, baseline: bounds.midY - 32, in: context)
        self.draw(
            "Files, folders or playlists", size: 12, color: skin.green.withAlphaComponent(0.66), baseline: bounds.midY - 10, in: context
        )
    }

    private func draw(_ text: String, size: CGFloat, color: NSColor, baseline: CGFloat, in context: CGContext) {
        let label = AmpXLabel(text: text, color: color, fontSize: size)
        label.draw(x: bounds.midX - label.measuredSize(skin: skin).width / 2, baseline: baseline, context: context, skin: skin)
    }
}
