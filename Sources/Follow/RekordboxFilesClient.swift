import Foundation

struct RekordboxOpenFile: Hashable, Sendable {
    /// NFC.
    let path: String
    /// Opens the file also where the sandbox has no access.
    let bookmark: Data
}

/// Asks the service in the app's bundle which audio files rekordbox has open.
struct RekordboxFilesClient: Sendable {
    /// A drive that doesn't respond can hold the service up.
    var timeout = Duration.seconds(2)
    var connect: @Sendable () -> NSXPCConnection = { NSXPCConnection(serviceName: "com.ampx.macos.rekordbox-files") }

    func openFiles() async throws -> [RekordboxOpenFile] {
        // Not Sendable, but it can be invalidated from anywhere.
        nonisolated(unsafe) let connection = self.connect()
        connection.remoteObjectInterface = NSXPCInterface(with: RekordboxFilesProtocol.self)
        connection.resume()
        let limit = Task { [timeout] in
            try await Task.sleep(for: timeout)
            // Calls the error handler below.
            connection.invalidate()
        }
        defer {
            limit.cancel()
            connection.invalidate()
        }
        let files: [String: Data] = try await withCheckedThrowingContinuation { continuation in
            // XPC calls exactly one of the two: the error handler also when the service quits before it replies.
            let proxy = connection.remoteObjectProxyWithErrorHandler { continuation.resume(throwing: $0) }
            guard let service = proxy as? any RekordboxFilesProtocol else {
                continuation.resume(throwing: CocoaError(.xpcConnectionInvalid))
                return
            }
            service.openFiles { continuation.resume(returning: $0) }
        }
        return files.map { RekordboxOpenFile(path: $0.key.precomposedStringWithCanonicalMapping, bookmark: $0.value) }
    }
}
