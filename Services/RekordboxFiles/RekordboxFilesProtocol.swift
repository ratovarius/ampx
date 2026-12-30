import Foundation

/// What AmpX can ask of the service. It has no sandbox, so it takes no arguments: it lists only what rekordbox has open.
@objc protocol RekordboxFilesProtocol {
    /// Path to bookmark, for each audio file rekordbox has open. Empty when it isn't running.
    func openFiles(reply: @escaping @Sendable ([String: Data]) -> Void)
}
