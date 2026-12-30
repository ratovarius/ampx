import AppKit

@MainActor
final class PlaylistRowsView: AmpXControlView {
    private static let dragThreshold: CGFloat = 6

    var playbackIcon: AmpXIcon? {
        didSet { needsDisplay = true }
    }

    weak var manager: PlaylistManager?
    weak var keyboardAdapter: PlaylistKeyboardAdapter?

    /// Stars to show and click; nil shows none.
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

    var scrollOffset: CGFloat = 0 {
        didSet {
            self.hover(nil)
            needsDisplay = true
        }
    }

    var onScrollOffsetChange: ((CGFloat) -> Void)?

    /// Files being dragged in would land before this row; drawn as a line.
    private(set) var dropIndex: Int? {
        didSet {
            if self.dropIndex != oldValue {
                needsDisplay = true
            }
        }
    }

    private var pressedIndex: Int?
    private var draggedTrackIndex: Int?
    private var dragStartPoint: NSPoint?
    /// Where a drag was last seen; the scroll repeats it while the pointer stands still.
    private var dragPoint: NSPoint?
    private var dragScroll: Task<Void, Never>?

    override init(skin: any AmpXSkin) {
        super.init(skin: skin)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Playlist tracks")
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func revealCursor() {
        guard let adapter = keyboardAdapter,
              let cursorID = adapter.selection.cursorID,
              let index = manager?.tracks.firstIndex(where: { $0.id == cursorID })
        else { return }

        let rowTop = CGFloat(index) * PlaylistRowLayout.rowHeight
        let rowBottom = rowTop + PlaylistRowLayout.rowHeight
        let viewport = bounds.height

        if rowTop < self.scrollOffset {
            self.onScrollOffsetChange?(rowTop)
        } else if rowBottom > self.scrollOffset + viewport {
            self.onScrollOffsetChange?(rowBottom - viewport)
        }
    }

    /// Display-only rows for deterministic reference presentation; `nil` draws the live playlist.
    var reference: PlaylistReferencePresentation? {
        didSet { needsDisplay = true }
    }

    private struct DisplayRow {
        var title: String
        var duration: String
        var isSelected: Bool
        var isCurrent: Bool
        var isAuto = false
        /// nil: not a file, so it can't be rated.
        var rating: Int?
        var id: UUID?
        var pairMark: PairMark?
    }

    private func displayRows() -> [DisplayRow] {
        if let reference {
            return reference.rows.enumerated().map { index, row in
                DisplayRow(
                    title: row.title,
                    duration: row.duration,
                    isSelected: index == reference.selectedIndex,
                    isCurrent: index == reference.currentIndex
                )
            }
        }
        guard let manager else { return [] }
        let selection = self.keyboardAdapter?.selection ?? PlaylistSelectionModel()
        return manager.tracks.enumerated().map { index, track in
            DisplayRow(
                title: "\(track.artist) - \(track.title)",
                duration: AmpXTimeFormatting.format(track.duration),
                isSelected: selection.selectedIDs.contains(track.id),
                isCurrent: index == manager.currentIndex,
                isAuto: manager.autoTrackIDs.contains(track.id),
                rating: self.canRate(track) ? self.ratings?.stars(for: track.url) : nil,
                id: track.id,
                pairMark: manager.pairMark(forIncoming: track)
            )
        }
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let backingScale = window?.backingScaleFactor ?? 1
        context.setFillColor(skin.display.cgColor)
        context.fill(bounds)

        let rows = self.displayRows()
        let offset = self.reference == nil ? self.scrollOffset : 0
        let range = PlaylistRowLayout.visibleRange(offset: offset, viewport: bounds.height, count: rows.count)
        let hasStars = self.ratings != nil && self.reference == nil

        // Partially scrolled rows must not spill over the well lip (views don't clip by default on macOS 14+).
        context.saveGState()
        context.clip(to: bounds)
        for index in range {
            let item = rows[index]
            let row = PlaylistRowLayout.rowRect(index: index, width: bounds.width).offsetBy(dx: 0, dy: -offset)
            guard row.intersects(bounds) else { continue }

            if item.isSelected {
                context.setFillColor(skin.selection.cgColor)
                context.fill(row)
            }

            let color = PlaylistRowLayout.textColor(isSelected: item.isSelected, isCurrent: item.isCurrent, skin: skin)
            let text = PlaylistRowLayout.textLayout(
                number: index + 1, title: item.title, duration: item.duration, in: row, hasStars: hasStars, skin: skin
            )
            let size = AmpXMetrics.playlistRowFontSize
            let numberColor = item.isCurrent ? color : color.withAlphaComponent(0.66)
            let durationColor = item.isCurrent ? color : color.withAlphaComponent(0.82)
            if item.isCurrent, let icon = self.playbackIcon {
                icon.draw(in: PlaylistRowLayout.markerRect(for: text), context: context, skin: skin, color: skin.green)
            }
            AmpXLabel(text: "\(index + 1).", color: numberColor, fontSize: size)
                .draw(x: text.numberRect.minX, baseline: text.baseline, context: context, skin: skin)
            var titleClip = text.titleRect
            if item.isAuto {
                let tag = PlaylistRowLayout.autoTagRect(in: row, hasStars: hasStars)
                titleClip.size.width = max(0, min(titleClip.maxX, tag.minX - 4) - titleClip.minX)
                AmpXLabel(text: PlaylistRowLayout.autoTag, color: skin.green, fontSize: size)
                    .draw(x: tag.minX, baseline: text.baseline, context: context, skin: skin)
            }
            if let glyph = PlaylistRowLayout.pairMarkGlyph(item.pairMark) {
                let mark = PlaylistRowLayout.pairMarkRect(in: row, hasStars: hasStars)
                titleClip.size.width = max(0, min(titleClip.maxX, mark.minX - 2) - titleClip.minX)
                AmpXLabel(text: glyph, color: item.pairMark == .good ? skin.green : color, fontSize: size)
                    .draw(x: mark.minX, baseline: text.baseline, context: context, skin: skin)
            }
            context.saveGState()
            context.clip(to: titleClip)
            AmpXLabel(text: item.title, color: color, fontSize: size)
                .draw(x: text.titleRect.minX, baseline: text.baseline, context: context, skin: skin)
            context.restoreGState()
            if let rating = item.rating {
                AmpXStars.draw(
                    rating: rating, hover: self.hoveredStar?.id == item.id ? self.hoveredStar?.star : nil,
                    in: PlaylistRowLayout.starsRect(in: row), context: context, skin: skin
                )
            }
            AmpXLabel(text: item.duration, color: durationColor, fontSize: size)
                .draw(x: text.durationRect.minX, baseline: text.baseline, context: context, skin: skin)
        }
        if let dropIndex, !rows.isEmpty {
            let y = CGFloat(dropIndex) * PlaylistRowLayout.rowHeight - offset
            context.setFillColor(skin.text.cgColor)
            context.fill(CGRect(x: 0, y: min(max(y - 1, 0), bounds.height - 2), width: bounds.width, height: 2))
        }
        context.restoreGState()

        drawFocusRing(in: context, backingScale: backingScale)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard !self.starPointer.press(self.starHit(at: point), clickCount: event.clickCount) else { return }
        self.pressedIndex = self.trackIndex(at: point)
        self.dragStartPoint = point
        self.draggedTrackIndex = nil
    }

    override func cancelInteraction() {
        self.starPointer.cancel()
        self.pressedIndex = nil
        self.draggedTrackIndex = nil
        self.dragStartPoint = nil
    }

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

    private func canRate(_ track: Track) -> Bool {
        track.url?.isFileURL ?? false
    }

    private func starHit(at point: NSPoint) -> AmpXStarPointer.Hit? {
        guard self.ratings != nil, let manager, let index = self.trackIndex(at: point), self.canRate(manager.tracks[index])
        else { return nil }
        let row = PlaylistRowLayout.rowRect(index: 0, width: bounds.width)
        return AmpXStars.star(at: point.x, in: PlaylistRowLayout.starsRect(in: row)).map { .init(id: manager.tracks[index].id, star: $0) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled, !self.starPointer.isPressed else { return }
        let point = convert(event.locationInWindow, from: nil)

        if self.draggedTrackIndex == nil, let start = dragStartPoint, let pressedIndex {
            let distance = hypot(point.x - start.x, point.y - start.y)
            if distance >= Self.dragThreshold {
                self.draggedTrackIndex = pressedIndex
            }
        }

        guard self.draggedTrackIndex != nil else { return }
        self.moveDraggedRows(to: point)
        self.scrollWhileHeld(at: point)
    }

    /// A pointer beyond the rows counts as at their edge.
    private func moveDraggedRows(to point: NSPoint) {
        let inside = NSPoint(x: point.x, y: min(max(point.y, 0), bounds.height - 1))
        guard let from = draggedTrackIndex,
              let to = trackIndex(at: inside),
              from != to,
              let manager, manager.tracks.indices.contains(from)
        else { return }

        // Dragging a selected row takes the whole selection, with the dragged row under the pointer.
        let rows = self.draggedRows(from: from)
        let above = rows.count(in: 0 ..< from)
        let start = min(max(to - above, 0), manager.tracks.count - rows.count)
        manager.moveTracks(at: rows, to: start)
        self.draggedTrackIndex = start + above
        self.pressedIndex = self.draggedTrackIndex
        needsDisplay = true
    }

    // MARK: - Scrolling during a drag

    /// Rows are being moved, or files are held over them.
    var isDragging: Bool {
        self.draggedTrackIndex != nil || self.dropIndex != nil
    }

    private func scrollWhileHeld(at point: NSPoint) {
        self.dragPoint = point
        guard self.dragScroll == nil, self.dragScrollOffset(after: 1) != nil else { return }
        self.dragScroll = Task { [weak self] in
            var last = ContinuousClock.now
            while self?.dragScrollOffset(after: 1) != nil {
                try? await Task.sleep(for: .seconds(1) / 60)
                let now = ContinuousClock.now
                self?.scrollDrag(by: min((now - last) / .seconds(1), 0.1))
                last = now
            }
            self?.dragScroll = nil
        }
    }

    /// nil when the drag ended or the rows can't scroll any further its way.
    private func dragScrollOffset(after seconds: Double) -> CGFloat? {
        guard self.isDragging, let point = self.dragPoint else { return nil }
        let speed = PlaylistRowLayout.dragScrollSpeed(y: point.y, viewport: bounds.height)
        let offset = AmpXControlMath.clampedScrollOffset(
            self.scrollOffset + speed * seconds, contentLength: self.contentLength, viewportLength: bounds.height
        )
        return offset == self.scrollOffset ? nil : offset
    }

    func scrollDrag(by seconds: Double) {
        guard let offset = self.dragScrollOffset(after: seconds), let point = self.dragPoint else { return }
        self.scrollOffset = offset
        self.onScrollOffsetChange?(offset)
        if self.draggedTrackIndex != nil {
            self.moveDraggedRows(to: point)
        } else {
            self.dropIndex = self.dropIndex(at: point)
        }
    }

    private func draggedRows(from index: Int) -> IndexSet {
        guard let manager, let selection = keyboardAdapter?.selection,
              selection.selectedIDs.contains(manager.tracks[index].id)
        else { return [index] }
        return PlaylistChromeActions.selectedIndices(tracks: manager.tracks, selection: selection)
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        if self.starPointer.isPressed {
            if let clicked = self.starPointer.release(self.starHit(at: convert(event.locationInWindow, from: nil))),
               let ratings, let url = self.manager?.tracks.first(where: { $0.id == clicked.id })?.url
            {
                ratings.rate(AmpXStars.result(clicking: clicked.star, current: ratings.stars(for: url)), urls: [url])
            }
            return
        }
        defer {
            pressedIndex = nil
            draggedTrackIndex = nil
            dragStartPoint = nil
        }

        guard self.draggedTrackIndex == nil,
              let index = pressedIndex,
              let manager,
              index >= 0,
              index < manager.tracks.count
        else { return }

        let track = manager.tracks[index]
        if event.clickCount >= 2 {
            manager.playTrack(at: index)
            return
        }

        self.applyClickSelection(to: track.id)
    }

    // MARK: - Row context menu

    /// Replaces the Trash confirmation alert; tests use it to avoid a modal.
    var confirmDiskRemoval: (([URL]) -> Bool)?
    var revealInFinder: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    /// nil leaves Show in Library out of the menu.
    var onShowInLibrary: ((URL) -> Void)?

    /// Right-clicking an unselected row selects it first, like Finder and Winamp.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard isEnabled, self.reference == nil else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        guard let index = trackIndex(at: point) else { return nil }
        return self.contextMenu(forTrackAt: index)
    }

    func contextMenu(forTrackAt index: Int) -> NSMenu? {
        guard let manager, manager.tracks.indices.contains(index) else { return nil }
        let id = manager.tracks[index].id
        if let adapter = keyboardAdapter, !adapter.selection.selectedIDs.contains(id) {
            adapter.selection.selectOnly(id)
            adapter.onSelectionChanged?()
            needsDisplay = true
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, key: String = "", _ modifiers: NSEvent.ModifierFlags = []) {
            menu.addItem(titled: title, action: action, target: self, keyEquivalent: key, modifiers: modifiers)
            menu.items.last?.representedObject = id
        }
        add("Play", #selector(self.playFromMenu(_:)), key: AmpXMenuCatalog.Key.enter)
        add("Get Info", #selector(self.getInfoFromMenu(_:)), key: "3", .option)
        add("Show in Finder", #selector(self.showInFinderFromMenu(_:)))
        if self.onShowInLibrary != nil {
            add("Show in Library", #selector(self.showInLibraryFromMenu(_:)))
            menu.items.last?.isEnabled = self.ratings?.isInLibrary(manager.tracks[index].url) ?? false
        }
        if let ratings {
            let urls = self.selectedOrRow(index).map { manager.tracks[$0] }.filter(self.canRate).compactMap(\.url)
            let stars = Set(urls.map { ratings.stars(for: $0) })
            let item = AmpXStars.menuItem(current: stars.count == 1 ? stars.first : nil) { ratings.rate($0, urls: urls) }
            item.isEnabled = !urls.isEmpty
            menu.addItem(item)
        }
        menu.addItem(.separator())
        add("Remove from Playlist", #selector(self.removeFromPlaylistFromMenu(_:)), key: AmpXMenuCatalog.Key.delete)
        add("Move to Trash…", #selector(self.moveToTrashFromMenu(_:)))
        return menu
    }

    /// What a menu command acts on: the selection, or the clicked row where there is none.
    private func selectedOrRow(_ index: Int) -> IndexSet {
        guard let manager, let adapter = keyboardAdapter else { return [index] }
        return PlaylistChromeActions.selectedIndices(tracks: manager.tracks, selection: adapter.selection)
    }

    private func menuTrackIndex(_ sender: NSMenuItem) -> Int? {
        guard let id = sender.representedObject as? UUID else { return nil }
        return self.manager?.tracks.firstIndex(where: { $0.id == id })
    }

    @objc private func playFromMenu(_ sender: NSMenuItem) {
        guard let index = menuTrackIndex(sender) else { return }
        self.manager?.playTrack(at: index)
    }

    @objc private func getInfoFromMenu(_ sender: NSMenuItem) {
        guard let index = menuTrackIndex(sender) else { return }
        self.manager?.presentTrackInfo(at: index)
    }

    @objc private func showInFinderFromMenu(_ sender: NSMenuItem) {
        guard let index = menuTrackIndex(sender), let url = self.manager?.tracks[index].url else { return }
        self.revealInFinder([url])
    }

    @objc private func showInLibraryFromMenu(_ sender: NSMenuItem) {
        guard let index = menuTrackIndex(sender), let url = self.manager?.tracks[index].url else { return }
        self.onShowInLibrary?(url)
    }

    /// Removes every selected row; the right-clicked row is always part of the selection.
    @objc private func removeFromPlaylistFromMenu(_ sender: NSMenuItem) {
        guard let index = menuTrackIndex(sender), let manager else { return }
        if let adapter = keyboardAdapter {
            adapter.removeSelectedTracks()
        } else {
            manager.removeTrack(at: index)
        }
        needsDisplay = true
    }

    /// Trashes every selected row, like Remove from Playlist.
    @objc private func moveToTrashFromMenu(_ sender: NSMenuItem) {
        guard let index = menuTrackIndex(sender), let manager, manager.removeTracksFromDisk(
            at: self.selectedOrRow(index),
            confirm: self.confirmDiskRemoval
        ) else { return }
        if let adapter = keyboardAdapter {
            adapter.selection.prune(toValidIDs: Set(manager.tracks.map(\.id)))
            adapter.onSelectionChanged?()
        }
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard isEnabled else {
            nextResponder?.scrollWheel(with: event)
            return
        }
        let next = AmpXControlMath.clampedScrollOffset(
            self.scrollOffset - event.deltaY * 8,
            contentLength: self.contentLength,
            viewportLength: bounds.height
        )
        guard next != self.scrollOffset else { return }
        self.scrollOffset = next
        self.onScrollOffsetChange?(next)
    }

    // A drop on the rows lands between them; the window takes the rest (`AmpXModuleView`).

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        self.draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !AmpXModuleView.files(in: sender).isEmpty else { return [] }
        let point = convert(sender.draggingLocation, from: nil)
        self.dropIndex = self.dropIndex(at: point)
        self.scrollWhileHeld(at: point)
        return .copy
    }

    override func draggingExited(_: NSDraggingInfo?) {
        self.dropIndex = nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        self.dropIndex = nil
        let files = AmpXModuleView.files(in: sender)
        guard let manager, !files.isEmpty else { return false }
        manager.importDroppedURLs(files, at: self.dropIndex(at: convert(sender.draggingLocation, from: nil)))
        return true
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func accessibilityValue() -> Any? {
        guard let manager, let adapter = keyboardAdapter else { return nil }
        let tracks = manager.tracks
        let range = PlaylistRowLayout.visibleRange(
            offset: self.scrollOffset,
            viewport: bounds.height,
            count: tracks.count
        )
        let visible = range.map { index in
            let track = tracks[index]
            let rating = self.ratings.map { ", \(AmpXStars.spoken($0.stars(for: track.url)))" } ?? ""
            return "\(index + 1). \(track.artist) - \(track.title)\(rating)"
        }
        let selected = tracks.enumerated().compactMap { index, track -> String? in
            guard adapter.selection.selectedIDs.contains(track.id) else { return nil }
            return "\(index + 1). \(track.artist) - \(track.title)"
        }
        return "Visible rows: \(visible.joined(separator: "; ")). Selected rows: \(selected.joined(separator: "; "))"
    }

    private var contentLength: CGFloat {
        CGFloat(self.manager?.tracks.count ?? 0) * PlaylistRowLayout.rowHeight
    }

    /// Where a file drop at `point` lands; nil outside the rows.
    private func dropIndex(at point: NSPoint) -> Int? {
        guard let manager, bounds.contains(point) else { return nil }
        return PlaylistRowLayout.dropIndex(y: point.y + self.scrollOffset, count: manager.tracks.count)
    }

    private func trackIndex(at point: NSPoint) -> Int? {
        guard let manager, !manager.tracks.isEmpty else { return nil }
        let contentY = point.y + self.scrollOffset
        let index = Int(contentY / PlaylistRowLayout.rowHeight)
        guard index >= 0, index < manager.tracks.count else { return nil }
        return index
    }

    private func applyClickSelection(to id: UUID) {
        guard let adapter = keyboardAdapter else { return }
        let flags = NSEvent.modifierFlags.intersection([.command, .shift])
        let ordered = self.manager?.tracks.map(\.id) ?? []
        if flags.contains(.shift) {
            adapter.selection.selectRange(to: id, orderedIDs: ordered)
        } else if flags.contains(.command) {
            adapter.selection.toggle(id)
        } else {
            adapter.selection.selectOnly(id)
        }
        self.keyboardAdapter?.onSelectionChanged?()
        needsDisplay = true
    }
}
