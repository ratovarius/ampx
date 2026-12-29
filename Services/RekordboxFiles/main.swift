import AppKit

/// Lists what rekordbox has open and lets AmpX read it. The sandbox stops AmpX from doing either itself.
final class RekordboxFilesService: NSObject, RekordboxFilesProtocol, NSXPCListenerDelegate {
    func openFiles(reply: @escaping @Sendable ([String: Data]) -> Void) {
        let rekordbox = NSRunningApplication.runningApplications(withBundleIdentifier: "com.pioneerdj.rekordboxdj").first
        let paths = rekordbox.map { openAudioFiles(pid: $0.processIdentifier) } ?? []
        reply(paths.reduce(into: [:]) { $0[$1] = try? URL(fileURLWithPath: $1).bookmarkData() })
    }

    func listener(_: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: RekordboxFilesProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
}

let service = RekordboxFilesService()
let listener = NSXPCListener.service()
listener.delegate = service
listener.resume()
