import AppKit

/// Footer row (Library Module spec § Layout): result summary LCD, scan status LED, n MISSING, FOLDERS ▾, ADD TO PLAYLIST.
final class LibraryFooterView: AmpXDrawingView {
    static let height: CGFloat = 34
    /// Room right of ADD TO PLAYLIST for the window's resize grip.
    private static let gripClearance: CGFloat = 16
    private static let summaryFontSize: CGFloat = 12
    private static let summaryInset: CGFloat = 10

    let missingButton: AmpXButton
    let rootsButton: AmpXButton
    let enqueueButton: AmpXButton
    /// rekordbox sync indicator; hidden unless a library folder has a rekordbox export.
    let rekordboxButton: AmpXButton
    var onToggleMissing: (() -> Void)?
    var onRekordboxClick: (() -> Void)?
    var onEnqueue: (() -> Void)?

    private(set) var summaryText = "0 TRACKS · 0:00:00"
    private(set) var statusText = "UP TO DATE"
    private var isScanning = false

    override init(skin: any AmpXSkin) {
        self.missingButton = AmpXButton(skin: skin)
        self.rootsButton = AmpXButton(skin: skin)
        self.enqueueButton = AmpXButton(skin: skin)
        self.rekordboxButton = AmpXButton(skin: skin)
        super.init(skin: skin)
        self.rekordboxButton.isHidden = true
        self.rootsButton.label = "FOLDERS"
        self.rootsButton.icon = .dropdown
        self.rootsButton.iconColor = skin.faceInk
        self.rootsButton.iconRect = CGRect(x: 80, y: 11, width: 8, height: 6)
        self.rootsButton.labelBaselineOrigin = CGPoint(x: 14, y: 19)
        self.enqueueButton.label = "ADD TO PLAYLIST"
        self.missingButton.showsActiveIndicator = true
        self.missingButton.isToggle = true
        self.missingButton.isHidden = true
        for button in [self.missingButton, self.rekordboxButton, self.rootsButton, self.enqueueButton] {
            button.applyKeyLabelStyle()
            addSubview(button)
        }
        self.missingButton.toolTip = "Show only tracks whose file is missing"
        self.rekordboxButton.toolTip = "Show the last rekordbox sync report"
        self.rootsButton.toolTip = "Library folders and rekordbox options"
        self.enqueueButton.toolTip = "Add the selected tracks to the Playlist"
        self.missingButton.action = { [weak self] in self?.onToggleMissing?() }
        self.enqueueButton.action = { [weak self] in self?.onEnqueue?() }
        self.rekordboxButton.action = { [weak self] in self?.onRekordboxClick?() }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// nil hides the indicator: no library folder has a rekordbox export (`.hidden`), and ratings aren't synced directly.
    static func rekordboxText(
        _ status: RekordboxSyncStatus,
        ratings: RekordboxRatingSyncState = RekordboxRatingSyncState(),
        toImport: Int = 0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        let lastImport: Date?
        switch status {
        case .syncing: return "REKORDBOX SYNCING"
        case .hidden where !ratings.isOn: return nil
        case .hidden: lastImport = nil
        case let .idle(lastSync): lastImport = lastSync
        }
        let latest = [lastImport, ratings.isOn ? ratings.lastRead : nil].compactMap(\.self).max()
        var text = "REKORDBOX"
        if let latest {
            text += " " + LibraryFormatting.syncTime(latest, now: now, calendar: calendar).uppercased()
        }
        if ratings.isOn, ratings.problem != nil {
            text += " · RATINGS NOT SYNCED"
        }
        for (count, label) in [(ratings.waiting.count, "WAITING"), (toImport, "TO IMPORT")] where count > 0 {
            text += " · \(LibraryFormatting.grouped(count)) \(label)"
        }
        return text
    }

    func update(
        trackCount: Int,
        totalDuration: Double,
        progress: ScanProgress?,
        missing: Int,
        showingMissing: Bool,
        rekordbox: RekordboxSyncStatus = .hidden,
        ratings: RekordboxRatingSyncState = RekordboxRatingSyncState(),
        toImport: Int = 0
    ) {
        let rekordboxText = Self.rekordboxText(rekordbox, ratings: ratings, toImport: toImport)
        self.rekordboxButton.isHidden = rekordboxText == nil
        self.rekordboxButton.label = rekordboxText ?? ""
        needsLayout = true
        let noun = trackCount == 1 ? "TRACK" : "TRACKS"
        self.summaryText = "\(LibraryFormatting.grouped(trackCount)) \(noun) · \(LibraryFormatting.longDuration(totalDuration))"
        if let progress {
            self.isScanning = true
            self.statusText = progress.total > 0
                ? "SCANNING \(LibraryFormatting.grouped(progress.done)) / \(LibraryFormatting.grouped(progress.total))"
                : "SCANNING…"
        } else {
            self.isScanning = false
            self.statusText = "UP TO DATE"
        }
        self.missingButton.isHidden = missing == 0
        self.missingButton.label = "\(LibraryFormatting.grouped(missing)) MISSING"
        self.missingButton.isActive = showingMissing
        needsDisplay = true
    }

    private var buttonsStart: CGFloat {
        [self.missingButton, self.rekordboxButton, self.rootsButton, self.enqueueButton]
            .filter { !$0.isHidden }.map(\.frame.minX).min() ?? bounds.width
    }

    /// The summary, without its total time and then without its noun where the buttons leave no room.
    var displayedSummary: String {
        let count = self.summaryText.components(separatedBy: " · ")[0]
        let number = count.components(separatedBy: " ")[0]
        return [self.summaryText, count].first { self.summaryWidth($0) <= self.buttonsStart } ?? number
    }

    private func summaryWidth(_ text: String) -> CGFloat {
        AmpXLabel(text: text, color: skin.green, fontSize: Self.summaryFontSize).measuredSize(skin: skin).width + Self.summaryInset * 2
    }

    var summaryRect: CGRect {
        CGRect(x: 0, y: 3, width: self.summaryWidth(self.displayedSummary), height: bounds.height - 6)
    }

    var lampRect: CGRect {
        CGRect(x: self.summaryRect.maxX + 16, y: bounds.midY - 4, width: 8, height: 8)
    }

    /// The status yields to the buttons at narrow widths (rekordbox indicator plus MISSING at 910 pt).
    var displayedStatus: String {
        LibraryTrackTableView.fittedText(self.statusText, width: max(0, self.buttonsStart - self.lampRect.maxX - 16), skin: skin)
    }

    override func layout() {
        super.layout()
        let height: CGFloat = 28
        let y = (bounds.height - height) / 2
        var x = bounds.width - Self.gripClearance
        let rekordboxWidth = max(150, ceil(self.rekordboxButton.labelRect.width) + 24)
        let buttons = [
            (self.enqueueButton, CGFloat(136)), (self.rootsButton, 102), (self.rekordboxButton, rekordboxWidth), (self.missingButton, 120),
        ]
        for (button, width) in buttons where !button.isHidden {
            x -= width
            button.frame = CGRect(x: x, y: y, width: width, height: height)
            x -= 6
        }
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let well = self.summaryRect
        skin.displayWell(well, in: context, backingScale: window?.backingScaleFactor ?? 1)
        AmpXLabel(text: self.displayedSummary, color: skin.green, fontSize: Self.summaryFontSize)
            .draw(x: well.minX + Self.summaryInset, baseline: well.midY + 4, context: context, skin: skin)

        let lamp = self.lampRect
        (self.isScanning ? AmpXLamp.busy : .on).draw(in: lamp, context: context)
        AmpXLabel(text: self.displayedStatus, color: skin.text, fontSize: 12, weight: .medium)
            .draw(x: lamp.maxX + 8, baseline: bounds.midY + 4, context: context, skin: skin)
    }
}
