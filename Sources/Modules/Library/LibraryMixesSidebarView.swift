import AppKit

/// MIXES WELL sidebar (Library Module spec § MIXES WELL in L2; DJ mode spec Revision 2 § MIXES WELL): the
/// PLAYING | SELECTED switch persists, the reference display follows it, and the list shows the tracks that mix well,
/// then a CHANGE CHAPTER group for half- and double-tempo matches. ADD TO PLAYLIST appends the selected match; a match
/// can also be dragged there.
final class LibraryMixesSidebarView: AmpXDrawingView, NSDraggingSource {
    static let width: CGFloat = 230
    static let chapterHeading = "CHANGE CHAPTER"

    let playingButton: AmpXButton
    let selectedButton: AmpXButton
    let queueButton: AmpXButton
    var onModeChange: ((Bool) -> Void)?
    var onQueue: ((LibraryRow) -> Void)?
    var onDragBegan: ((LibraryRow) -> Void)?
    /// Replaces the drag session in tests.
    var startDrag: ((LibraryRow, CGPoint, NSEvent) -> Void)?

    var followsSelection = false {
        didSet {
            self.playingButton.isActive = !self.followsSelection
            self.selectedButton.isActive = self.followsSelection
            needsDisplay = true
        }
    }

    var selectedMatchID: UUID? {
        didSet {
            self.queueButton.isEnabled = self.selectedMatch != nil
            needsDisplay = true
        }
    }

    private enum Entry {
        case heading
        case match(MixesWellMatch)
    }

    private var reference: LibraryRow?
    private var referenceTempo: Double?
    private var result: MixesWellResult?
    private var entries: [Entry] = []
    private let scrollbar: AmpXScrollbar
    private var scrollOffset: CGFloat = 0
    /// The match under a single press, until it is dragged or released.
    private var pressed: (row: LibraryRow, point: CGPoint)?

    private static let titleHeight: CGFloat = 22
    private static let modeHeight: CGFloat = 28
    private static let referenceHeight: CGFloat = 40
    private static let gap: CGFloat = 6
    private static let textInset: CGFloat = 8
    private static let rowHeight: CGFloat = 34
    private static let headingHeight: CGFloat = 22
    private static let queueAreaHeight: CGFloat = 36

    override init(skin: any AmpXSkin) {
        self.playingButton = AmpXButton(skin: skin)
        self.selectedButton = AmpXButton(skin: skin)
        self.queueButton = AmpXButton(skin: skin)
        self.scrollbar = AmpXScrollbar(skin: skin)
        super.init(skin: skin)
        self.playingButton.label = "PLAYING"
        self.selectedButton.label = "SELECTED"
        self.queueButton.label = "ADD TO PLAYLIST"
        self.queueButton.isEnabled = false
        self.playingButton.toolTip = "Match the track that is playing"
        self.selectedButton.toolTip = "Match the track selected in the list"
        self.queueButton.toolTip = "Add the chosen match to the Playlist"
        for button in [self.playingButton, self.selectedButton, self.queueButton] {
            button.applyKeyLabelStyle()
            addSubview(button)
        }
        for button in [self.playingButton, self.selectedButton] {
            button.showsActiveIndicator = true
            button.isToggle = true
            button.labelBaselineOrigin = CGPoint(x: 28, y: 19)
        }
        self.scrollbar.fixedThumbLength = AmpXMetrics.playlistScrollbarThumbLength
        self.scrollbar.onScroll = { [weak self] offset in self?.scroll(to: offset) }
        addSubview(self.scrollbar)
        self.playingButton.isActive = true
        self.playingButton.action = { [weak self] in self?.setMode(followsSelection: false) }
        self.selectedButton.action = { [weak self] in self?.setMode(followsSelection: true) }
        self.queueButton.action = { [weak self] in self?.queueSelection() }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Mixes well")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// What the list area says instead of matches; nil while matches are shown.
    var placeholderText: String? {
        guard let reference = self.reference else { return "Matches appear here" }
        guard reference.bpm != nil, reference.camelotKey != nil else { return "This track has no BPM or key." }
        guard let result = self.result, !result.matches.isEmpty || !result.chapter.isEmpty else { return "No matches." }
        return nil
    }

    /// The reference display: artist and title, then tempo and key; one line when there is no reference.
    var referenceLines: [String] {
        guard let row = self.reference else { return [self.followsSelection ? "Nothing selected" : "Nothing playing"] }
        let camelot = row.camelotKey == row.musicalKey ? nil : row.camelotKey
        let tempo = self.referenceTempo.map { String(format: "@ %.1f BPM", $0) } ?? row.bpm.map { "\(Int($0.rounded())) BPM" }
        let facts = [tempo, row.musicalKey, camelot].compactMap(\.self)
        return [Self.title(row), facts.joined(separator: " · ")]
    }

    /// The drawn list as text, in order: per match its title line then its tags line, and the chapter heading.
    var lines: [String] {
        self.entries.flatMap { entry -> [String] in
            switch entry {
            case .heading: [Self.chapterHeading]
            case let .match(match): [Self.title(match.row), match.tags.joined(separator: "  ")]
            }
        }
    }

    private var selectedMatch: MixesWellMatch? {
        guard let id = self.selectedMatchID else { return nil }
        for case let .match(match) in self.entries where match.row.id == id {
            return match
        }
        return nil
    }

    private func setMode(followsSelection: Bool) {
        guard followsSelection != self.followsSelection else { return }
        self.followsSelection = followsSelection
        self.onModeChange?(followsSelection)
    }

    /// `tempo`: the tempo the matches use when it is not the file's (Automix's live tempo), shown as `@ 126.4 BPM`.
    func updateReference(_ row: LibraryRow?, tempo: Double? = nil) {
        self.reference = row
        self.referenceTempo = tempo
        if row == nil {
            self.updateMatches(nil)
        }
        needsDisplay = true
    }

    func updateMatches(_ result: MixesWellResult?) {
        self.result = result
        var entries = (result?.matches ?? []).map(Entry.match)
        if let chapter = result?.chapter, !chapter.isEmpty {
            entries.append(.heading)
            entries += chapter.map(Entry.match)
        }
        self.entries = entries
        if self.selectedMatch == nil {
            self.selectedMatchID = nil
        }
        self.scroll(to: self.scrollOffset)
        needsLayout = true
        needsDisplay = true
    }

    private func queueSelection() {
        if let match = self.selectedMatch {
            self.onQueue?(match.row)
        }
    }

    private static func title(_ row: LibraryRow) -> String {
        "\(row.artist) – \(row.title)"
    }

    // MARK: - List geometry

    private var referenceWell: CGRect {
        CGRect(x: 0, y: Self.titleHeight + Self.modeHeight + Self.gap, width: bounds.width, height: Self.referenceHeight)
    }

    /// Full width until the matches need a scrollbar.
    private var listWell: CGRect {
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - Self.queueAreaHeight))
        let top = self.referenceWell.maxY + Self.gap
        let full = CGRect(x: 0, y: top, width: area.width, height: max(0, area.height - top))
        let fits = self.contentHeight <= LibraryModuleLayout.rowsViewport(in: full).height
        return fits ? full : LibraryModuleLayout.listWell(in: area, top: top)
    }

    private var listViewport: CGRect {
        LibraryModuleLayout.rowsViewport(in: self.listWell)
    }

    private func height(of entry: Entry) -> CGFloat {
        if case .heading = entry {
            return Self.headingHeight
        }
        return Self.rowHeight
    }

    private var contentHeight: CGFloat {
        self.entries.reduce(0) { $0 + self.height(of: $1) }
    }

    private func scroll(to offset: CGFloat) {
        self.scrollOffset = min(max(0, offset), max(0, self.contentHeight - self.listViewport.height))
        self.scrollbar.offset = self.scrollOffset
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        self.scroll(to: self.scrollOffset - event.scrollingDeltaY)
    }

    /// The entry under a point in view coordinates, with its frame.
    private func entry(at point: CGPoint) -> (Entry, CGRect)? {
        let viewport = self.listViewport
        guard viewport.contains(point) else { return nil }
        var y = viewport.minY - self.scrollOffset
        for entry in self.entries {
            let frame = CGRect(x: viewport.minX, y: y, width: viewport.width, height: self.height(of: entry))
            if frame.contains(point) {
                return (entry, frame)
            }
            y += frame.height
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        self.pressed = nil
        guard let (entry, _) = self.entry(at: point), case let .match(match) = entry else {
            super.mouseDown(with: event)
            return
        }
        self.selectedMatchID = match.row.id
        if event.clickCount == 2 {
            self.onQueue?(match.row)
        } else if event.clickCount == 1 {
            self.pressed = (match.row, point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let pressed = self.pressed,
              hypot(point.x - pressed.point.x, point.y - pressed.point.y) > Self.libraryDragThreshold
        else { return }
        self.pressed = nil
        self.onDragBegan?(pressed.row)
        if let startDrag = self.startDrag {
            startDrag(pressed.row, point, event)
        } else {
            beginDrag(of: [pressed.row], at: point, event: event, source: self)
        }
    }

    override func mouseUp(with _: NSEvent) {
        self.pressed = nil
    }

    func draggingSession(_: NSDraggingSession, sourceOperationMaskFor _: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func layout() {
        super.layout()
        let half = (bounds.width - Self.gap) / 2
        self.playingButton.frame = CGRect(x: 0, y: Self.titleHeight, width: half, height: Self.modeHeight)
        self.selectedButton.frame = CGRect(x: half + Self.gap, y: Self.titleHeight, width: half, height: Self.modeHeight)
        self.queueButton.frame = CGRect(x: 0, y: bounds.height - 28, width: bounds.width, height: 28)
        let viewport = self.listViewport
        let well = self.listWell
        self.scrollbar.frame = CGRect(
            x: bounds.width - AmpXMetrics.playlistScrollbar.width, y: well.minY,
            width: AmpXMetrics.playlistScrollbar.width, height: well.height
        )
        self.scrollbar.contentLength = self.contentHeight
        self.scrollbar.viewportLength = viewport.height
        self.scrollbar.isHidden = self.contentHeight <= viewport.height
        self.scroll(to: self.scrollOffset)
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let backingScale = window?.backingScaleFactor ?? 1
        AmpXLabel(text: "MIXES WELL", color: skin.text, fontSize: 12, weight: .medium)
            .draw(x: 1, baseline: Self.titleHeight / 2 + 3, context: context, skin: skin)
        skin.displayWell(self.referenceWell, in: context, backingScale: backingScale)
        self.drawReference(context)
        skin.displayWell(self.listWell, in: context, backingScale: backingScale)

        if let placeholder = self.placeholderText {
            AmpXLabel(text: placeholder, color: skin.textDim, fontSize: 11)
                .draw(x: Self.textInset, baseline: self.listWell.minY + 20, context: context, skin: skin)
            return
        }
        self.drawList(context)
    }

    private func drawReference(_ context: CGContext) {
        let well = self.referenceWell
        let lines = self.referenceLines
        let first = LibraryTrackTableView.fittedText(lines[0], width: well.width - Self.textInset * 2, skin: skin)
        AmpXLabel(text: first, color: self.reference == nil ? skin.textDim : skin.green, fontSize: 12)
            .draw(x: Self.textInset, baseline: lines.count == 1 ? well.midY + 4 : well.minY + 17, context: context, skin: skin)
        if lines.count > 1 {
            let color = skin.green.withAlphaComponent(LibraryTrackTableView.secondaryTextAlpha)
            AmpXLabel(text: lines[1], color: color, fontSize: 11)
                .draw(x: Self.textInset, baseline: well.minY + 31, context: context, skin: skin)
        }
    }

    private func drawList(_ context: CGContext) {
        let viewport = self.listViewport
        context.saveGState()
        context.clip(to: viewport)
        var y = viewport.minY - self.scrollOffset
        for entry in self.entries {
            let height = self.height(of: entry)
            defer { y += height }
            guard y + height >= viewport.minY, y <= viewport.maxY else { continue }
            switch entry {
            case .heading:
                AmpXLabel(text: Self.chapterHeading, color: skin.text, fontSize: 11, weight: .medium)
                    .draw(x: Self.textInset, baseline: y + 15, context: context, skin: skin)
            case let .match(match):
                if match.row.id == self.selectedMatchID {
                    context.setFillColor(skin.selection.cgColor)
                    context.fill(CGRect(x: viewport.minX, y: y, width: viewport.width, height: height))
                }
                let title = LibraryTrackTableView.fittedText(Self.title(match.row), width: viewport.width - 16, skin: skin)
                AmpXLabel(text: title, color: skin.green, fontSize: 12)
                    .draw(x: Self.textInset, baseline: y + 14, context: context, skin: skin)
                self.drawTags(match, baseline: y + 28, context: context)
            }
        }
        context.restoreGState()
    }

    private func drawTags(_ match: MixesWellMatch, baseline: CGFloat, context: CGContext) {
        let tags = match.tags.filter { $0 != MixesWellMatch.vocalsTag }.map { $0 + "  " }.joined()
        let label = AmpXLabel(text: tags, color: skin.textDim, fontSize: 10)
        label.draw(x: Self.textInset, baseline: baseline, context: context, skin: skin)
        guard match.vocalsClash else { return }
        AmpXLabel(text: MixesWellMatch.vocalsTag, color: skin.orange, fontSize: 10)
            .draw(x: Self.textInset + label.measuredSize(skin: skin).width, baseline: baseline, context: context, skin: skin)
    }

    // MARK: - Accessibility

    /// The buttons, then each visible match (title and tags) and the chapter heading as static text.
    override func accessibilityChildren() -> [Any]? {
        var children: [Any] = [self.playingButton, self.selectedButton]
        let viewport = self.listViewport
        var y = viewport.minY - self.scrollOffset
        for entry in self.entries {
            let height = self.height(of: entry)
            defer { y += height }
            let frame = CGRect(x: viewport.minX, y: y, width: viewport.width, height: height).intersection(viewport)
            guard !frame.isEmpty else { continue }
            let text: String = switch entry {
            case .heading: Self.chapterHeading
            case let .match(match): "\(Self.title(match.row)), \(match.tags.joined(separator: ", "))"
            }
            let element = NSAccessibilityElement()
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityValue(text)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(frame)
            children.append(element)
        }
        children.append(self.queueButton)
        return children
    }
}
