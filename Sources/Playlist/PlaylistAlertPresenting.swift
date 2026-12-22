import AppKit

/// Presents track details and playlist file-action errors to the user. Injected so unit tests never call `NSAlert.runModal`.
@MainActor
protocol PlaylistAlertPresenting: AnyObject {
    func presentError(title: String, message: String)
    func presentInfo(title: String, message: String)
}

@MainActor
final class AppKitPlaylistAlertPresenter: PlaylistAlertPresenting {
    func presentError(title: String, message: String) {
        self.present(title: title, message: message, style: .warning)
    }

    func presentInfo(title: String, message: String) {
        self.present(title: title, message: message, style: .informational)
    }

    private func present(title: String, message: String, style: NSAlert.Style) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// No-op presenter for unit tests and headless runs.
@MainActor
final class SilentPlaylistAlertPresenter: PlaylistAlertPresenting {
    func presentError(title _: String, message _: String) {}
    func presentInfo(title _: String, message _: String) {}
}
