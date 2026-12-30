import AppKit

/// Custom-drawn track table (Library Module spec § Layout): a header of raised sort keys, 22 pt rows drawn for the
/// visible range only, show/hide columns from the header's context menu, click/⇧/⌘ selection, double-click
/// activation, file-URL drags to the Playlist, and an `AmpXScrollbar`.
final class LibraryTrackTableView: AmpXControlView, NSDraggingSource {
    static let headerHeight: CGFloat = 22
    static let rowHeight: CGFloat = AmpXMetrics.playlistRowHeight
    static let fontSize: CGFloat = 12
    static let cellInset: CGFloat = 6
    /// Width a header key keeps for its sort arrow, right of the title.
    static let sortArrowSpace: CGFloat = 11
    /// Every column but ARTIST and TITLE is dimmed.
    static let secondaryTextAlpha: CGFloat = 0.72

    var rows: [LibraryRow] = [] {
        didSet {
            self.scroll(to: self.scrollOffset)
            self.needsDisplay = true
        }
    }

    /// Stars to show and click in the RATING column.
    var ratings: TrackRatings? {
        didSet {
            self.ratings?.onChange.append { [weak self] in self?.needsDisplay = true }
            needsDisplay = true
        }
    }

    private var starPointer = AmpXStarPointer()
    var hoveredStar: AmpXStarPointer.Hit? {
        self.starPointer.hovered
    }

    var columns = LibraryColumnSet.default {
        didSet { needsDisplay = true }
    }

    var selection = LibrarySelection() {
        didSet { needsDisplay = true }
    }

    var sort: (column: LibrarySortColumn, ascending: Bool) = (.artist, true) {
        didSet { needsDisplay = true }
    }

    var onSelectionChange: ((LibrarySelection) -> Void)?

    /// Centred message over the empty rows area: the Library's empty state or its error.
    var placeholder: String? {
        didSet { needsDisplay = true }
    }

    var placeholderIsError = false
    var onSortClick: ((LibrarySortColumn) -> Void)?
    var onColumnsChange: ((LibraryColumnSet) -> Void)?
    var onActivate: ((UUID) -> Void)?
    /// Builds the menu for a right-clicked row, which is already part of the selection.
    var makeRowMenu: ((LibraryRow) -> NSMenu)?
    /// Called as a drag starts, with the rows being dragged (to register their roots' bookmarks).
    var onDragBegan: (([LibraryRow]) -> Void)?
    /// Replaces the drag session in tests.
    var startDrag: (([LibraryRow], CGPoint, NSEvent) -> Void)?

    private let scrollbar: AmpXScrollbar
    private(set) var scrollOffset: CGFloat = 0
    private var dragStart: (point: CGPoint, index: Int)?
    /// A press on a selected row, which changes the selection only if no drag follows.
    private var clickOnRelease: (y: CGFloat, modifiers: NSEvent.ModifierFlags)?
    /// Header key the current click started on; releasing over it sorts.
    private var trackedColumn: LibraryColumn?
    /// The tracked key while the pointer is over it, painted pressed.
    private(set) var pressedColumn: LibraryColumn? {
        didSet { needsDisplay = true }
    }

    override init(skin: any AmpXSkin) {
        self.scrollbar = AmpXScrollbar(skin: skin)
        super.init(skin: skin)
        self.confinesHitTestingToBounds = true
        self.scrollbar.fixedThumbLength = AmpXMetrics.playlistScrollbarThumbLength
        self.scrollbar.onScroll = { [weak self] offset in self?.scroll(to: offset) }
        addSubview(self.scrollbar)
        setAccessibilityRole(.table)
        setAccessibilityLabel("Library tracks")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Geometry

    private var scrollbarWidth: CGFloat {
        AmpXMetrics.playlistScrollbar.width
    }

    private var rowsWell: CGRect {
        LibraryModuleLayout.listWell(in: bounds, top: Self.headerHeight)
    }

    var rowsViewport: CGRect {
        LibraryModuleLayout.rowsViewport(in: self.rowsWell)
    }

    private var contentLength: CGFloat {
        CGFloat(self.rows.count) * Self.rowHeight
    }

    func columnFrames() -> [(LibraryColumn, CGRect)] {
        let viewport = self.rowsViewport
        return self.columns.frames(width: viewport.width).map { ($0.0, $0.1.offsetBy(dx: viewport.minX, dy: 0)) }
    }

    var visibleRowRange: Range<Int> {
        guard !self.rows.isEmpty else { return 0 ..< 0 }
        let first = max(0, Int(floor(self.scrollOffset / Self.rowHeight)))
        let last = min(self.rows.count, Int(ceil((self.scrollOffset + self.rowsViewport.height) / Self.rowHeight)))
        return first ..< max(first, last)
    }

    override func layout() {
        super.layout()
        self.scrollbar.frame = CGRect(
            x: bounds.width - self.scrollbarWidth,
            y: Self.headerHeight,
            width: self.scrollbarWidth,
            height: max(0, bounds.height - Self.headerHeight)
        )
        self.syncScrollbar()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
        self.scroll(to: self.scrollOffset)
    }

    func scroll(to offset: CGFloat) {
        let clamped = AmpXControlMath.clampedScrollOffset(
            offset, contentLength: self.contentLength, viewportLength: self.rowsViewport.height
        )
        self.scrollOffset = clamped
        self.hover(nil)
        self.syncScrollbar()
        needsDisplay = true
    }

    private func syncScrollbar() {
        self.scrollbar.contentLength = self.contentLength
        self.scrollbar.viewportLength = self.rowsViewport.height
        self.scrollbar.offset = self.scrollOffset
    }

    /// Scrolls the focused row into view (keyboard navigation).
    func scrollToFocused() {
        guard let focused = self.selection.focused, let index = self.rows.firstIndex(where: { $0.id == focused }) else { return }
        let top = CGFloat(index) * Self.rowHeight
        let viewport = self.rowsViewport.height
        if top < self.scrollOffset {
            self.scroll(to: top)
        } else if top + Self.rowHeight > self.scrollOffset + viewport {
            self.scroll(to: top + Self.rowHeight - viewport)
        }
    }

    var visibleRowCount: Int {
        max(1, Int(self.rowsViewport.height / Self.rowHeight))
    }

    // MARK: - Text

    static func textWidth(_ text: String, skin: any AmpXSkin) -> CGFloat {
        AmpXLabel(text: text, color: .white, fontSize: self.fontSize).measuredSize(skin: skin).width
    }

    /// `text` truncated with "…" to fit `width`; empty when not even the ellipsis fits.
    static func fittedText(_ text: String, width: CGFloat, skin: any AmpXSkin) -> String {
        if self.textWidth(text, skin: skin) <= width {
            return text
        }
        guard self.textWidth("…", skin: skin) <= width else { return "" }
        let characters = Array(text)
        var low = 0
        var high = characters.count
        while low < high {
            let mid = (low + high + 1) / 2
            if self.textWidth(String(characters[0 ..< mid]) + "…", skin: skin) <= width {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return String(characters[0 ..< low]) + "…"
    }

    func cellText(_ column: LibraryColumn, row: LibraryRow, index: Int) -> String {
        switch column {
        case .number: return String(index + 1)
        case .artist: return row.artist
        case .title: return row.title
        case .rating: return ""
        case .genre: return row.genre ?? ""
        case .time: return AmpXTimeFormatting.format(row.duration)
        case .bpm:
            guard let bpm = row.bpm else { return "—" }
            return bpm.rounded() == bpm ? String(Int(bpm)) : String(format: "%.1f", bpm)
        case .key: return row.musicalKey ?? "—"
        case .camelot: return row.camelotKey ?? "—"
        case .kbps:
            guard row.bitrate > 0 else { return "—" }
            let kbps = String(Int((Double(row.bitrate) / 1000).rounded()))
            return row.bitrateIsDerived ? "~" + kbps : kbps
        case .format: return row.codec.uppercased()
        case .label: return row.label ?? ""
        case .remixer: return row.remixer ?? ""
        case .composer: return row.composer ?? ""
        case .grouping: return row.grouping ?? ""
        case .mix: return row.mix ?? ""
        }
    }

    // MARK: - Drawing

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let backingScale = window?.backingScaleFactor ?? 1
        skin.displayWell(self.rowsWell, in: context, backingScale: backingScale)
        let frames = self.columnFrames()
        self.drawHeader(frames: frames, context: context, backingScale: backingScale)

        let viewport = self.rowsViewport
        if let placeholder = self.placeholder {
            let rect = CGRect(x: viewport.minX + 16, y: viewport.midY - 26, width: max(0, viewport.width - 32), height: 20)
            AmpXLabel(
                text: placeholder,
                color: self.placeholderIsError ? skin.orange : skin.textDim,
                fontSize: 13,
                alignment: .center
            ).draw(in: rect, context: context, skin: skin)
        }
        context.saveGState()
        context.clip(to: viewport)
        for index in self.visibleRowRange {
            let row = self.rows[index]
            let rect = CGRect(
                x: viewport.minX, y: viewport.minY + CGFloat(index) * Self.rowHeight - self.scrollOffset,
                width: viewport.width, height: Self.rowHeight
            )
            if self.selection.ids.contains(row.id) {
                context.setFillColor(skin.selection.cgColor)
                context.fill(rect)
            }
            if self.selection.focused == row.id {
                context.setStrokeColor(skin.green.withAlphaComponent(0.6).cgColor)
                context.setLineWidth(1 / backingScale)
                context.stroke(AmpXPixelGrid.strokeRect(rect.insetBy(dx: 0.5, dy: 0.5), lineWidth: 1, backingScale: backingScale))
            }
            let baseline = rect.minY + Self.rowHeight / 2 + 4
            for (column, frame) in frames {
                if column == .rating {
                    self.drawStars(row, frame: frame, rowRect: rect, context: context)
                    continue
                }
                let text = self.cellText(column, row: row, index: index)
                let isMain = column == .artist || column == .title
                let green = isMain ? skin.green : skin.green.withAlphaComponent(Self.secondaryTextAlpha)
                let color = !row.isAvailable || text == "—" ? skin.textDim : green
                self.drawCell(text, column: column, frame: frame, baseline: baseline, color: color, context: context)
            }
        }
        context.restoreGState()
        drawFocusRing(in: context, backingScale: backingScale)
    }

    private func drawStars(_ row: LibraryRow, frame: CGRect, rowRect: CGRect, context: CGContext) {
        context.saveGState()
        if !row.isAvailable {
            context.setAlpha(0.5)
        }
        AmpXStars.draw(
            rating: self.rating(row), hover: self.hoveredStar?.id == row.id ? self.hoveredStar?.star : nil,
            in: self.starsRect(column: frame, row: rowRect), context: context, skin: skin
        )
        context.restoreGState()
    }

    /// The clicked rating at once; the row's own follows when the index catches up.
    private func rating(_ row: LibraryRow) -> Int {
        self.ratings?.stars(for: row.url) ?? row.rating
    }

    private func starsRect(column: CGRect, row: CGRect) -> CGRect {
        CGRect(x: column.minX + Self.cellInset, y: row.minY, width: AmpXStars.width, height: row.height)
    }

    /// One raised key per column; the outer keys reach the edges of the well below them.
    private func drawHeader(frames: [(LibraryColumn, CGRect)], context: CGContext, backingScale: CGFloat) {
        let well = self.rowsWell
        for (index, (column, frame)) in frames.enumerated() {
            let minX = index == 0 ? well.minX : frame.minX
            let maxX = index == frames.count - 1 ? well.maxX : frame.maxX - 1
            let key = CGRect(x: minX, y: 0, width: maxX - minX, height: Self.headerHeight - 2)
            let style = AmpXFaceStyle.resolve(pressed: self.pressedColumn == column, hovered: false)
            skin.raisedFace(key, style: style, in: context, backingScale: backingScale)

            let sink = style.isPressed ? AmpXButton.pressedInkOffset : 0
            let isSorted = column.sortColumn == self.sort.column
            var cell = frame
            if isSorted {
                cell.size.width -= Self.sortArrowSpace
                let arrow = CGRect(x: frame.maxX - Self.cellInset - 7, y: key.midY - 2.5 + sink, width: 7, height: 5)
                self.drawSortArrow(in: arrow, context: context)
            }
            self.drawCell(
                column.title, column: column, frame: cell, baseline: key.midY + 4 + sink,
                color: isSorted ? skin.text : skin.faceInk, context: context
            )
        }
    }

    private func drawSortArrow(in rect: CGRect, context: CGContext) {
        context.saveGState()
        if self.sort.ascending {
            context.translateBy(x: 0, y: rect.midY * 2)
            context.scaleBy(x: 1, y: -1)
        }
        AmpXIcon.dropdown.draw(in: rect, context: context, skin: skin, color: skin.faceGreen)
        context.restoreGState()
    }

    private func drawCell(_ text: String, column: LibraryColumn, frame: CGRect, baseline: CGFloat, color: NSColor, context: CGContext) {
        let available = max(0, frame.width - Self.cellInset * 2)
        let fitted = Self.fittedText(text, width: available, skin: skin)
        guard !fitted.isEmpty else { return }
        let width = Self.textWidth(fitted, skin: skin)
        let x = column.isRightAligned ? frame.maxX - Self.cellInset - width : frame.minX + Self.cellInset
        AmpXLabel(text: fitted, color: color, fontSize: Self.fontSize).draw(x: x, baseline: baseline, context: context, skin: skin)
    }

    // MARK: - Mouse

    override func mouseMoved(with event: NSEvent) {
        self.hover(self.starHit(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        self.hover(nil)
    }

    private func hover(_ hit: AmpXStarPointer.Hit?) {
        if self.starPointer.move(to: hit) {
            needsDisplay = true
        }
    }

    private func starHit(at point: CGPoint) -> AmpXStarPointer.Hit? {
        guard self.ratings != nil, self.rowsViewport.contains(point),
              let index = self.rowIndex(atRowY: point.y - self.rowsViewport.minY),
              let column = self.columnFrames().first(where: { $0.0 == .rating })?.1
        else { return nil }
        return AmpXStars.star(at: point.x, in: self.starsRect(column: column, row: .zero)).map { .init(id: self.rows[index].id, star: $0) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard !self.starPointer.press(self.starHit(at: point), clickCount: event.clickCount) else { return }
        window?.makeFirstResponder(self)
        if point.y < Self.headerHeight {
            let column = self.column(atX: point.x)
            self.trackedColumn = column?.sortColumn == nil ? nil : column
            self.pressedColumn = self.trackedColumn
            return
        }
        let rowY = point.y - self.rowsViewport.minY
        let flags = event.modifierFlags.intersection([.shift, .command])
        let index = self.rowIndex(atRowY: rowY)
        if let index, event.clickCount == 1, !flags.contains(.shift), self.selection.ids.contains(self.rows[index].id) {
            self.clickOnRelease = (rowY, flags)
        } else {
            self.handleRowClick(atY: rowY, modifiers: flags, clickCount: event.clickCount)
        }
        if let index {
            self.dragStart = (point, index)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !self.starPointer.isPressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let tracked = self.trackedColumn {
            let isOver = (0 ..< Self.headerHeight).contains(point.y) && self.column(atX: point.x) == tracked
            self.pressedColumn = isOver ? tracked : nil
            return
        }
        guard let start = self.dragStart,
              hypot(point.x - start.point.x, point.y - start.point.y) > Self.libraryDragThreshold
        else { return }
        self.dragStart = nil
        self.clickOnRelease = nil
        let dragged = self.draggedRows(fromRowAt: start.index)
        guard !dragged.isEmpty else { return }
        self.onDragBegan?(dragged)
        if let startDrag = self.startDrag {
            startDrag(dragged, point, event)
        } else {
            beginDrag(of: dragged, at: point, event: event, source: self)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if self.starPointer.isPressed {
            if let clicked = self.starPointer.release(self.starHit(at: convert(event.locationInWindow, from: nil))),
               let row = self.rows.first(where: { $0.id == clicked.id })
            {
                self.ratings?.rate(AmpXStars.result(clicking: clicked.star, current: self.rating(row)), urls: [row.url])
            }
            return
        }
        let sort = self.pressedColumn?.sortColumn
        let click = self.clickOnRelease
        self.cancelInteraction()
        if let click {
            self.handleRowClick(atY: click.y, modifiers: click.modifiers, clickCount: 1)
        }
        if let sort {
            self.onSortClick?(sort)
        }
    }

    override func cancelInteraction() {
        self.starPointer.cancel()
        self.dragStart = nil
        self.clickOnRelease = nil
        self.trackedColumn = nil
        self.pressedColumn = nil
    }

    override func scrollWheel(with event: NSEvent) {
        self.scroll(to: self.scrollOffset - event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8))
    }

    override var acceptsFirstResponder: Bool {
        isEnabled
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        return point.y < Self.headerHeight ? self.headerMenu() : self.rowMenu(atY: point.y - self.rowsViewport.minY)
    }

    /// Right-clicking an unselected row selects it first, as in the Playlist.
    private func rowMenu(atY y: CGFloat) -> NSMenu? {
        guard y >= 0, let index = self.rowIndex(atRowY: y) else { return nil }
        let row = self.rows[index]
        if !self.selection.ids.contains(row.id) {
            self.handleRowClick(atY: y, modifiers: [], clickCount: 1)
        }
        return self.makeRowMenu?(row)
    }

    private func column(atX x: CGFloat) -> LibraryColumn? {
        self.columnFrames().first { $0.1.minX <= x && x < $0.1.maxX }?.0
    }

    /// `y` is measured from the top of the rows area.
    func handleRowClick(atY y: CGFloat, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
        guard let index = self.rowIndex(atRowY: y) else { return }
        let id = self.rows[index].id
        let order = self.rows.map(\.id)
        var selection = self.selection
        if modifiers.contains(.shift) {
            selection.shiftClick(id, order: order)
        } else if modifiers.contains(.command) {
            selection.commandClick(id)
        } else {
            selection.click(id, order: order)
        }
        self.selection = selection
        self.onSelectionChange?(selection)
        if clickCount >= 2 {
            self.onActivate?(id)
        }
    }

    private func rowIndex(atRowY y: CGFloat) -> Int? {
        let index = Int(floor((y + self.scrollOffset) / Self.rowHeight))
        return index >= 0 && index < self.rows.count ? index : nil
    }

    /// The available rows a drag carries: the selection when the dragged row is in it, else that row alone.
    func draggedRows(fromRowAt index: Int) -> [LibraryRow] {
        guard index >= 0, index < self.rows.count else { return [] }
        let row = self.rows[index]
        let rows = self.selection.ids.contains(row.id) ? self.rows.filter { self.selection.ids.contains($0.id) } : [row]
        return rows.filter(\.isAvailable)
    }

    func headerMenu() -> NSMenu {
        let menu = NSMenu(title: "Columns")
        let shown = self.columnFrames().map(\.0)
        for column in LibraryColumn.allCases where column.isHideable {
            let item = NSMenuItem(title: column.title, action: #selector(self.toggleColumn(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = column.rawValue
            if self.columns.visible.contains(column) {
                item.state = shown.contains(column) ? .on : .mixed
                item.toolTip = shown.contains(column) ? nil : "Shown when the window is wider"
            }
            menu.addItem(item)
        }
        return menu
    }

    @objc private func toggleColumn(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let column = LibraryColumn(rawValue: raw) else { return }
        var columns = self.columns
        columns.toggle(column)
        self.columns = columns
        self.onColumnsChange?(columns)
    }

    // MARK: - NSDraggingSource

    func draggingSession(_: NSDraggingSession, sourceOperationMaskFor _: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    // MARK: - Accessibility

    override func accessibilityChildren() -> [Any]? {
        self.visibleRowRange.map { index in
            let row = self.rows[index]
            let element = LibraryRowAccessibilityElement(
                isSelected: { [weak self] in self?.selection.ids.contains(row.id) ?? false },
                select: { [weak self] in
                    guard let self else { return }
                    var selection = self.selection
                    selection.click(row.id, order: self.rows.map(\.id))
                    self.selection = selection
                    self.onSelectionChange?(selection)
                }
            )
            element.setAccessibilityRole(.row)
            element.setAccessibilityParent(self)
            element.setAccessibilityLabel(
                "\(row.artist), \(row.title), \(AmpXTimeFormatting.format(row.duration))" +
                    (row.bpm.map { ", \(Int($0.rounded())) BPM" } ?? "") + ", \(AmpXStars.spoken(self.rating(row)))"
            )
            let viewport = self.rowsViewport
            element.setAccessibilityFrameInParentSpace(CGRect(
                x: viewport.minX, y: viewport.minY + CGFloat(index) * Self.rowHeight - self.scrollOffset,
                width: viewport.width, height: Self.rowHeight
            ))
            return element
        }
    }

    override func accessibilitySelectedRows() -> [Any]? {
        self.accessibilityChildren()?.filter { ($0 as? NSAccessibilityElement)?.isAccessibilitySelected() == true }
    }
}

/// A table row for VoiceOver whose selection reads and writes the table's `LibrarySelection`.
final class LibraryRowAccessibilityElement: NSAccessibilityElement {
    private let isSelected: () -> Bool
    private let select: () -> Void

    init(isSelected: @escaping () -> Bool, select: @escaping () -> Void) {
        self.isSelected = isSelected
        self.select = select
        super.init()
    }

    override func isAccessibilitySelected() -> Bool {
        self.isSelected()
    }

    override func setAccessibilitySelected(_ selected: Bool) {
        if selected {
            self.select()
        }
    }
}
