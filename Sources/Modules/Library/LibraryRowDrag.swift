import AppKit

extension NSView {
    static let libraryDragThreshold: CGFloat = 4

    /// Drags the rows' files, which the Playlist takes like any others.
    func beginDrag(of rows: [LibraryRow], at point: CGPoint, event: NSEvent, source: any NSDraggingSource) {
        let items = rows.map { row -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: row.url as NSURL)
            let size = CGSize(width: 160, height: LibraryTrackTableView.rowHeight)
            item.setDraggingFrame(CGRect(origin: point, size: size), contents: nil)
            return item
        }
        beginDraggingSession(with: items, event: event, source: source)
    }
}
