import AppKit
import Combine
import Foundation
import os
import UniformTypeIdentifiers

private let playlistLogger = Logger(subsystem: "com.ampx.macos", category: "Playlist")

@MainActor
class PlaylistManager: ObservableObject {
    /// Shares the app's one bookmark store with the library, so enqueued library tracks keep access after relaunch.
    static let shared = PlaylistManager(bookmarkStore: .shared)

    @Published var tracks: [Track] = []
    @Published var currentIndex: Int = -1
    @Published var shuffleEnabled: Bool = false {
        didSet {
            if self.shuffleEnabled {
                self.generateShuffledIndices()
            } else {
                self.shuffledIndices.removeAll()
                self.shuffleCurrentIndex = 0
            }
            if !self.isRestoringState {
                self.persistState()
            }
        }
    }

    @Published var repeatEnabled: Bool = false {
        didSet {
            if !self.isRestoringState {
                self.persistState()
            }
        }
    }

    @Published private(set) var lastSaveErrorMessage: String?

    /// Rehearse Transitions marks, by the incoming track's standardized path. Persisted with the Playlist.
    @Published private(set) var pairMarks: [String: PairMark] = [:]
    /// Rehearse only the transitions marked `.practise`. Not persisted.
    @Published var rehearseMarkedOnly = false

    /// Tracks the Automix continuation appended, marked `AUTO` in their rows. Not persisted.
    @Published private(set) var autoTrackIDs: Set<UUID> = []
    /// Files of `AUTO` picks the user removed: the continuation never picks them again this session.
    private(set) var removedAutoURLs: Set<URL> = []
    /// Asked first by `next()`; returns true when it handled Next (Automix completing a blend).
    var nextInterceptor: (@MainActor () -> Bool)?

    /// Emits on any change to what plays next: the tracks, the current track, Shuffle or Repeat.
    var playlistChanged: AnyPublisher<Void, Never> {
        Publishers.Merge4(
            self.$tracks.map { _ in () },
            self.$currentIndex.map { _ in () },
            self.$shuffleEnabled.map { _ in () },
            self.$repeatEnabled.map { _ in () }
        )
        .eraseToAnyPublisher()
    }

    private var playRequestGeneration = 0
    /// While added files are being read; they join the playlist together at the end.
    @Published private(set) var isAddingTracks = false
    private var importsInProgress = 0 {
        didSet { self.isAddingTracks = self.importsInProgress > 0 }
    }

    /// While the saved playlist loads at launch.
    @Published private(set) var isRestoringState = false

    // Shuffle management
    private var shuffledIndices: [Int] = []
    private var shuffleCurrentIndex: Int = 0

    private let audioPlayer: AudioPlaybackControlling
    private let bookmarkStore: SecurityScopedBookmarkStore
    private let fileService: PlaylistFileService
    private let stateStore: PlaylistStateStore
    private let alertPresenter: PlaylistAlertPresenting

    init(
        audioPlayer: AudioPlaybackControlling = AudioPlayer.shared,
        restoreBookmarks: Bool = true,
        restorePlaylist: Bool = true,
        bookmarkStore: SecurityScopedBookmarkStore? = nil,
        stateStore: PlaylistStateStore? = nil,
        alertPresenter: PlaylistAlertPresenting? = nil
    ) {
        self.audioPlayer = audioPlayer
        let store = bookmarkStore ?? SecurityScopedBookmarkStore()
        self.bookmarkStore = store
        self.fileService = PlaylistFileService(bookmarkStore: store)
        self.stateStore = stateStore ?? PlaylistStateStore()
        self.alertPresenter = alertPresenter ?? AppKitPlaylistAlertPresenter()
        if restoreBookmarks {
            store.restore()
        }
        if restorePlaylist {
            self.restorePersistedState()
        }
    }

    deinit {
        bookmarkStore.releaseAll()
    }

    var currentTrack: Track? {
        guard self.currentIndex >= 0, self.currentIndex < self.tracks.count else { return nil }
        return self.tracks[self.currentIndex]
    }

    /// Startup chime plays only on a fresh launch with no restored playlist.
    var shouldPlayStartupSoundOnLaunch: Bool {
        self.tracks.isEmpty && !self.isRestoringState
    }

    func addTrack(_ track: Track) {
        self.tracks.append(track)
        self.persistState()
    }

    func addTracks(_ newTracks: [Track]) {
        self.tracks.append(contentsOf: newTracks)
        self.persistState()

        if self.shuffleEnabled {
            self.generateShuffledIndices()
        }
    }

    /// Inserts the tracks before the one with `id`, or adds them to the end when it is nil or gone.
    private func insertTracks(_ newTracks: [Track], before id: UUID?) {
        guard let id, let index = self.tracks.firstIndex(where: { $0.id == id }) else {
            self.addTracks(newTracks)
            return
        }
        self.tracks.insert(contentsOf: newTracks, at: index)
        if self.currentIndex >= index {
            self.currentIndex += newTracks.count
        }
        if self.shuffleEnabled {
            self.generateShuffledIndices()
        }
        self.persistState()
    }

    /// Keeps the list and plays the first of the added tracks.
    func addAndPlay(_ newTracks: [Track]) {
        guard !newTracks.isEmpty else { return }
        let first = self.tracks.count
        self.addTracks(newTracks)
        self.playTrack(at: first)
    }

    func removeTrack(at index: Int) {
        guard index >= 0, index < self.tracks.count else { return }
        self.recordRemovedAuto([self.tracks[index]])
        self.tracks.remove(at: index)

        // Regenerate shuffle order if shuffle is enabled
        if self.shuffleEnabled {
            self.generateShuffledIndices()
        }

        if self.tracks.isEmpty {
            self.currentIndex = -1
            self.audioPlayer.stop()
        } else if index == self.currentIndex {
            // Removed current track — play what is now at this index (former next track)
            self.currentIndex = min(index, self.tracks.count - 1)
            self.playTrack(at: self.currentIndex)
        } else if index < self.currentIndex {
            self.currentIndex -= 1
        }
        self.persistState()
    }

    func presentTrackInfo(at index: Int) {
        guard index >= 0, index < self.tracks.count else { return }
        self.presentTrackInfo(for: self.tracks[index])
    }

    func presentTrackInfo(for track: Track) {
        guard let url = track.url else { return }
        _ = self.bookmarkStore.ensureAccess(for: url)
        self.alertPresenter.presentInfo(
            title: "\(track.artist) — \(track.title)", message: TrackInfoFormatter.summary(for: track)
        )
    }

    /// Moves the tracks' files to the Trash after one confirmation and removes the trashed ones from the list.
    @discardableResult
    func removeTracksFromDisk(at indices: IndexSet, confirm: (([URL]) -> Bool)? = nil) -> Bool {
        var files: [URL] = []
        for index in indices where index < self.tracks.count {
            if let url = self.tracks[index].url, !files.contains(url) {
                files.append(url)
            }
        }
        guard !files.isEmpty else { return false }

        if let locked = files.first(where: { !self.bookmarkStore.ensureAccess(for: $0) }) {
            self.showFileActionError(
                title: "Cannot Move to Trash",
                message: "AmpX does not have permission to modify “\(locked.lastPathComponent)”. "
                    + "Re-add it from its folder to grant access."
            )
            return false
        }
        guard confirm?(files) ?? Self.confirmTrash(for: files) else { return false }

        var trashed = Set<URL>()
        do {
            for url in files {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                trashed.insert(url)
            }
        } catch {
            playlistLogger.error("Failed to trash a file: \(error.localizedDescription, privacy: .public)")
            self.showFileActionError(title: "Could Not Move to Trash", message: error.localizedDescription)
        }
        self.removeTracks(at: indices.filteredIndexSet { index in
            index < self.tracks.count && self.tracks[index].url.map(trashed.contains) == true
        })
        return !trashed.isEmpty
    }

    private static func confirmTrash(for files: [URL]) -> Bool {
        let alert = NSAlert()
        if files.count == 1, let file = files.first {
            alert.messageText = "Move to Trash?"
            alert.informativeText = "“\(file.lastPathComponent)” will be moved to the Trash and removed from the playlist."
        } else {
            alert.messageText = "Move \(files.count) Files to Trash?"
            alert.informativeText = "They will be moved to the Trash and removed from the playlist."
        }
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func showFileActionError(title: String, message: String) {
        self.alertPresenter.presentError(title: title, message: message)
    }

    /// Empties the list but, like Winamp, lets the current track keep playing to its end.
    func clearPlaylist() {
        self.recordRemovedAuto(self.tracks)
        self.tracks.removeAll()
        self.currentIndex = -1
        self.shuffledIndices.removeAll()
        self.shuffleCurrentIndex = 0
        self.persistState()
    }

    func playTrack(at index: Int) {
        guard index >= 0, index < self.tracks.count else { return }

        self.playRequestGeneration += 1
        let requestId = self.playRequestGeneration
        let previousIndex = self.currentIndex
        self.currentIndex = index
        let track = self.tracks[index]
        self.persistState()

        self.audioPlayer.loadTrack(track) { [weak self] success in
            Task { @MainActor [weak self] in
                guard let self, requestId == self.playRequestGeneration else { return }
                if success {
                    if self.shuffleEnabled {
                        if let shufflePos = self.shuffledIndices.firstIndex(of: index) {
                            self.shuffleCurrentIndex = shufflePos
                        } else {
                            self.generateShuffledIndices()
                        }
                    }
                    self.audioPlayer.play()
                } else {
                    self.currentIndex = previousIndex
                    self.persistState()
                }
            }
        }
    }

    func moveTrack(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              sourceIndex >= 0, sourceIndex < self.tracks.count,
              destinationIndex >= 0, destinationIndex < self.tracks.count
        else {
            return
        }

        self.moveTracks(at: [sourceIndex], to: destinationIndex)
    }

    /// Gathers the rows into one block, in their order, whose first row lands at `start`.
    func moveTracks(at indices: IndexSet, to start: Int) {
        guard let last = indices.last, last < self.tracks.count else { return }
        var order = self.tracks.indices.filter { !indices.contains($0) }
        order.insert(contentsOf: indices, at: min(max(start, 0), order.count))
        guard order != Array(self.tracks.indices) else { return }

        let current = order.firstIndex(of: self.currentIndex)
        self.tracks = order.map { self.tracks[$0] }
        if let current {
            self.currentIndex = current
        }
        if self.shuffleEnabled {
            self.generateShuffledIndices()
        }
        self.persistState()
    }

    /// Remove multiple rows (highest-index-first safe). Remaps `currentIndex` by track id.
    func removeTracks(at indices: IndexSet) {
        guard !indices.isEmpty else { return }
        let currentID = self.currentTrack?.id
        let removingCurrent = self.currentIndex >= 0 && indices.contains(self.currentIndex)
        let fallbackIndex = indices.min() ?? 0
        self.recordRemovedAuto(indices.filter { $0 < self.tracks.count }.map { self.tracks[$0] })

        self.tracks = self.tracks.enumerated().compactMap { indices.contains($0.offset) ? nil : $0.element }

        if self.shuffleEnabled {
            self.generateShuffledIndices()
        }

        if self.tracks.isEmpty {
            self.currentIndex = -1
            self.audioPlayer.stop()
        } else if let currentID, let idx = self.tracks.firstIndex(where: { $0.id == currentID }) {
            self.currentIndex = idx
        } else if removingCurrent {
            self.currentIndex = min(fallbackIndex, self.tracks.count - 1)
            self.playTrack(at: self.currentIndex)
            return
        } else {
            self.currentIndex = -1
        }
        self.persistState()
    }

    /// Keep only the given indices (AmpX crop).
    func cropToTracks(at indices: IndexSet) {
        guard !indices.isEmpty else { return }
        let remove = IndexSet(integersIn: 0 ..< self.tracks.count).subtracting(indices)
        self.removeTracks(at: remove)
    }

    /// Move all selected tracks as an ordered block by one row (`delta` = −1 or +1).
    func moveSelectedTracks(indices: IndexSet, by delta: Int) {
        guard delta == -1 || delta == 1, let first = indices.first else { return }
        self.moveTracks(at: indices, to: first + delta)
    }

    enum TrackSortKey {
        case title
        case fileName
        case path
    }

    func sortTracks(by key: TrackSortKey) {
        let currentID = self.currentTrack?.id
        self.tracks.sort { lhs, rhs in
            let left: String
            let right: String
            switch key {
            case .title:
                left = "\(lhs.artist) - \(lhs.title)"
                right = "\(rhs.artist) - \(rhs.title)"
            case .fileName:
                left = lhs.url?.lastPathComponent ?? lhs.title
                right = rhs.url?.lastPathComponent ?? rhs.title
            case .path:
                left = lhs.url?.path ?? lhs.title
                right = rhs.url?.path ?? rhs.title
            }
            return left.localizedCaseInsensitiveCompare(right) == .orderedAscending
        }
        self.remapCurrentIndex(preserving: currentID)
    }

    func reverseTracks() {
        let currentID = self.currentTrack?.id
        self.tracks.reverse()
        self.remapCurrentIndex(preserving: currentID)
    }

    func randomizeTracks() {
        let currentID = self.currentTrack?.id
        self.tracks.shuffle()
        self.remapCurrentIndex(preserving: currentID)
    }

    private func remapCurrentIndex(preserving currentID: UUID?) {
        if let currentID, let idx = self.tracks.firstIndex(where: { $0.id == currentID }) {
            self.currentIndex = idx
        } else if self.tracks.isEmpty {
            self.currentIndex = -1
        }
        if self.shuffleEnabled {
            self.generateShuffledIndices()
        }
        self.persistState()
    }

    /// User-requested next track. Like Winamp, a manual skip past the end wraps to the
    /// start (or a fresh shuffle order) instead of stopping; only auto-advance honors repeat.
    func next() {
        if self.nextInterceptor?() == true {
            return
        }
        self.advance(forward: true, wrap: true)
    }

    /// Play when no track is current: starts the Playlist, or asks for files when it is empty and none are being added.
    /// True when Play is dealt with.
    func startIfNothingLoaded(isActive: Bool) -> Bool {
        guard !isActive, self.currentIndex < 0, !self.isRestoringState else { return false }
        if self.tracks.isEmpty {
            if !self.isAddingTracks {
                self.showFilePicker()
            }
            return true
        }
        if self.shuffleEnabled {
            // No track is current, so the order starts with one that hasn't played: step onto it, not past it.
            self.generateShuffledIndices()
            self.shuffleCurrentIndex = -1
        }
        self.advance(forward: true, wrap: true)
        return true
    }

    func previous() {
        self.advance(forward: false, wrap: self.repeatEnabled)
    }

    /// Auto-advance when the current track plays to the end; stops after the last track
    /// unless repeat is on.
    func advanceAfterTrackFinished() {
        self.advance(forward: true, wrap: self.repeatEnabled)
    }

    private func advance(forward: Bool, wrap: Bool) {
        guard !self.tracks.isEmpty else { return }

        if self.shuffleEnabled {
            self.advanceShuffle(forward: forward, wrap: wrap)
        } else {
            self.advanceSequential(forward: forward, wrap: wrap)
        }
    }

    private func advanceShuffle(forward: Bool, wrap: Bool) {
        if self.shuffledIndices.isEmpty {
            self.generateShuffledIndices()
            self.shuffleCurrentIndex = 0
        }

        if forward {
            self.shuffleCurrentIndex += 1

            if self.shuffleCurrentIndex >= self.shuffledIndices.count {
                if wrap {
                    self.generateShuffledIndices()
                    self.shuffleCurrentIndex = 1

                    if self.shuffledIndices.count <= 1 {
                        self.shuffleCurrentIndex = 0
                    }
                } else {
                    self.audioPlayer.stop()
                    return
                }
            }
        } else {
            self.shuffleCurrentIndex -= 1

            if self.shuffleCurrentIndex < 0 {
                if wrap {
                    self.shuffleCurrentIndex = self.shuffledIndices.count - 1
                } else {
                    self.shuffleCurrentIndex = 0
                    return
                }
            }
        }

        let targetIndex = self.shuffledIndices[self.shuffleCurrentIndex]
        self.playTrack(at: targetIndex)
    }

    private func advanceSequential(forward: Bool, wrap: Bool) {
        if forward {
            if let nextIndex = self.sequentialNextIndex(wrap: wrap) {
                self.playTrack(at: nextIndex)
            } else {
                self.audioPlayer.stop()
            }
        } else {
            let prevIndex = self.currentIndex > 0 ? self.currentIndex - 1 : (wrap ? self.tracks.count - 1 : 0)
            self.playTrack(at: prevIndex)
        }
    }

    private func sequentialNextIndex(wrap: Bool) -> Int? {
        let nextIndex = self.currentIndex + 1
        if nextIndex < self.tracks.count {
            return nextIndex
        }
        return wrap && !self.tracks.isEmpty ? 0 : nil
    }

    private func generateShuffledIndices() {
        // Generate a shuffled list of indices, ensuring current track is first
        var indices = Array(0 ..< self.tracks.count)

        // Remove current index from the list
        if self.currentIndex >= 0, self.currentIndex < indices.count {
            indices.remove(at: self.currentIndex)
        }

        // Shuffle the remaining indices
        indices.shuffle()

        // Put current index at the beginning
        if self.currentIndex >= 0, self.currentIndex < self.tracks.count {
            self.shuffledIndices = [self.currentIndex] + indices
        } else {
            self.shuffledIndices = indices
        }

        // Don't reset shuffleCurrentIndex here - let the caller manage it
        // This allows us to set it appropriately when regenerating for repeat
    }

    func test_setShuffledIndices(_ indices: [Int], position: Int) {
        self.shuffledIndices = indices
        self.shuffleCurrentIndex = position
    }

    var test_shuffledIndices: [Int] {
        self.shuffledIndices
    }

    var test_shuffleCurrentIndex: Int {
        self.shuffleCurrentIndex
    }

    var test_playRequestGeneration: Int {
        self.playRequestGeneration
    }

    var test_bookmarkStore: SecurityScopedBookmarkStore {
        self.bookmarkStore
    }

    var test_stateStore: PlaylistStateStore {
        self.stateStore
    }

    func pairMark(forIncoming track: Track) -> PairMark? {
        track.url.flatMap { self.pairMarks[$0.standardizedFileURL.path] }
    }

    /// Whether any track is marked `.practise` as the incoming one of a pair.
    var hasPairsToPractise: Bool {
        self.tracks.dropFirst().contains { self.pairMark(forIncoming: $0) == .practise }
    }

    func setPairMark(_ mark: PairMark?, forIncoming track: Track) {
        guard let path = track.url?.standardizedFileURL.path else { return }
        self.pairMarks[path] = mark
        self.persistState()
    }

    func persistStateForTests() {
        self.persistState()
    }

    private func persistState() {
        let paths = self.tracks.compactMap { $0.url?.standardizedFileURL.path }
        // A removed track takes its mark with it.
        let kept = Set(paths)
        if self.pairMarks.keys.contains(where: { !kept.contains($0) }) {
            self.pairMarks = self.pairMarks.filter { kept.contains($0.key) }
        }
        self.stateStore.saveState(
            PersistedPlaylistState(
                trackPaths: paths,
                currentIndex: self.currentIndex,
                shuffleEnabled: self.shuffleEnabled,
                repeatEnabled: self.repeatEnabled,
                pairMarks: self.pairMarks.isEmpty ? nil : self.pairMarks
            )
        )
    }

    private func restorePersistedState() {
        guard let state = self.stateStore.loadState(), !state.trackPaths.isEmpty else { return }

        self.isRestoringState = true
        let paths = state.trackPaths
        let savedIndex = state.currentIndex
        let savedShuffle = state.shuffleEnabled
        let savedRepeat = state.repeatEnabled
        let savedMarks = state.pairMarks ?? [:]

        Task.detached(priority: .userInitiated) { [bookmarkStore] in
            var restoredTracks: [Track] = []
            var accessDeniedPaths: [String] = []
            var missingPaths: [String] = []

            for path in paths {
                let url = URL(fileURLWithPath: path)
                guard bookmarkStore.ensureAccess(for: url) else {
                    accessDeniedPaths.append(path)
                    playlistLogger.warning("Skipped restore (no access): \(path, privacy: .public)")
                    continue
                }
                guard FileManager.default.fileExists(atPath: url.path) else {
                    missingPaths.append(path)
                    playlistLogger.warning("Skipped restore (missing file): \(path, privacy: .public)")
                    continue
                }
                await restoredTracks.append(Track.load(from: url))
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                defer { self.isRestoringState = false }

                if restoredTracks.isEmpty {
                    // Do not persist an empty playlist — a transient permission failure would
                    // otherwise wipe the saved track list on the next launch.
                    self.currentIndex = -1
                    if !accessDeniedPaths.isEmpty {
                        playlistLogger.error(
                            "Playlist restore loaded 0/\(paths.count) tracks (\(accessDeniedPaths.count) permission, \(missingPaths.count) missing)"
                        )
                    }
                    return
                }

                self.tracks = restoredTracks
                self.pairMarks = savedMarks
                self.repeatEnabled = savedRepeat
                self.currentIndex = min(max(savedIndex, 0), restoredTracks.count - 1)
                self.shuffleEnabled = savedShuffle

                // Keep paths that only failed permission so a later launch can retry; drop
                // confirmed-missing files from the saved list.
                if !accessDeniedPaths.isEmpty {
                    let loadedPaths = restoredTracks.compactMap { $0.url?.standardizedFileURL.path }
                    self.stateStore.saveState(
                        PersistedPlaylistState(
                            trackPaths: loadedPaths + accessDeniedPaths,
                            currentIndex: self.currentIndex,
                            shuffleEnabled: self.shuffleEnabled,
                            repeatEnabled: self.repeatEnabled,
                            pairMarks: savedMarks.isEmpty ? nil : savedMarks
                        )
                    )
                } else {
                    self.persistState()
                }

                let track = restoredTracks[self.currentIndex]
                self.audioPlayer.loadTrack(track, completion: nil)
            }
        }
    }

    func acknowledgeSaveError() {
        self.lastSaveErrorMessage = nil
    }

    private func m3uPlaylistContent(relativeTo playlistFile: URL) -> String {
        var content = "#EXTM3U\n"
        for track in self.tracks {
            if let trackUrl = track.url {
                content += self.m3uEntry(for: trackUrl, relativeTo: playlistFile) + "\n"
            }
        }
        return content
    }

    private func m3uEntry(for trackURL: URL, relativeTo playlistFile: URL) -> String {
        let playlistDirectory = playlistFile.deletingLastPathComponent().standardizedFileURL
        let normalizedTrack = trackURL.standardizedFileURL
        let directoryPrefix = playlistDirectory.path + "/"
        let trackPath = normalizedTrack.path
        if trackPath.hasPrefix(directoryPrefix) {
            return String(trackPath.dropFirst(directoryPrefix.count))
        }
        return trackPath
    }

    private func saveM3UPlaylist(to url: URL) {
        do {
            try self.m3uPlaylistContent(relativeTo: url).write(to: url, atomically: true, encoding: .utf8)
            self.lastSaveErrorMessage = nil
        } catch {
            playlistLogger.error("Failed to save M3U playlist: \(error.localizedDescription, privacy: .public)")
            let message = "Could not save playlist. Check the folder permissions and try again."
            self.lastSaveErrorMessage = message
            self.showFileActionError(title: "Could Not Save Playlist", message: message)
        }
    }

    func testing_saveM3UPlaylist(to url: URL) {
        self.saveM3UPlaylist(to: url)
    }

    func testing_m3uEntry(for trackURL: URL, relativeTo playlistFile: URL) -> String {
        self.m3uEntry(for: trackURL, relativeTo: playlistFile)
    }

    /// A drop of several items. Audio files load in one ordered batch, and a file already covered by a
    /// saved bookmark (e.g. a Library root, bookmarked when the drag began) saves no bookmark of its own:
    /// each save re-resolves the whole store, so per-file saves on a large drop would stall the app.
    /// `index` is the row they land before, even if the list changes while they load; nil adds them to the end.
    func importDroppedURLs(_ urls: [URL], at index: Int? = nil) {
        let nextID = index.flatMap { self.tracks.indices.contains($0) ? self.tracks[$0].id : nil }
        var files: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            guard exists, !isDirectory.boolValue, M3UParser.isSupportedAudioExtension(url.pathExtension) else {
                self.importDroppedURL(url, before: nextID)
                continue
            }
            if !self.bookmarkStore.isCoveredByBookmark(url) {
                self.bookmarkStore.saveBookmark(for: url)
            }
            files.append(url)
        }
        guard !files.isEmpty else { return }
        self.importTracksInBackground({ [files] in
            var tracks: [Track] = []
            for url in files {
                await tracks.append(Track.load(from: url))
            }
            return tracks
        }, before: nextID)
    }

    /// A folder, an M3U playlist or a supported audio file.
    static func canImport(_ url: URL) -> Bool {
        M3UParser.isSupportedAudioExtension(url.pathExtension) || M3UParser.isM3UExtension(url.pathExtension)
            || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    func importDroppedURL(_ url: URL, before nextID: UUID? = nil) {
        let ext = url.pathExtension

        if M3UParser.isM3UExtension(ext) {
            self.fileService.bookmarkM3UResources(for: url)
            self.importTracksInBackground({ [fileService] in
                await fileService.loadM3UPlaylist(from: url)
            }, before: nextID)
            return
        }

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            self.bookmarkStore.saveBookmark(for: url)
            self.addTracksFromFolder(url, before: nextID)
            return
        }

        guard M3UParser.isSupportedAudioExtension(ext) else { return }
        self.bookmarkStore.saveBookmark(for: url)
        self.importTracksInBackground({ await [Track.load(from: url)] }, before: nextID)
    }

    /// Add Files panel types: the single audio extension set plus `m3u`, so the panel and folder import agree.
    static var addFilesPanelContentTypes: [UTType] {
        (M3UParser.supportedExtensions.sorted() + ["m3u"]).compactMap { UTType(filenameExtension: $0) }
    }

    func showFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = Self.addFilesPanelContentTypes

        panel.begin { [weak self] response in
            guard let self, response == .OK else { return }
            self.importPickedURLs(panel.urls) { [weak self] in self?.addTracks($0) }
        }
    }

    /// Finder's Open With: adds the files and plays the first of them.
    func openFiles(_ urls: [URL]) {
        let supported = urls.filter {
            M3UParser.isM3UExtension($0.pathExtension) || M3UParser.isSupportedAudioExtension($0.pathExtension)
        }
        self.importPickedURLs(supported) { [weak self] in self?.addAndPlay($0) }
    }

    private func importPickedURLs(_ urls: [URL], completion: @escaping @MainActor @Sendable ([Track]) -> Void) {
        for url in urls {
            if M3UParser.isM3UExtension(url.pathExtension) {
                self.fileService.bookmarkM3UResources(for: url)
            } else {
                self.bookmarkStore.saveBookmark(for: url)
            }
        }

        self.importTracksInBackground({ [fileService] in
            var newTracks: [Track] = []
            for url in urls {
                if M3UParser.isM3UExtension(url.pathExtension) {
                    if let m3uTracks = await fileService.loadM3UPlaylist(from: url) {
                        newTracks.append(contentsOf: m3uTracks)
                    }
                } else {
                    await newTracks.append(Track.load(from: url))
                }
            }
            return newTracks
        }, completion: completion)
    }

    func loadM3UPlaylist(from url: URL) async -> [Track]? {
        await self.fileService.loadM3UPlaylist(from: url)
    }

    func saveM3UPlaylist() {
        guard !self.tracks.isEmpty else {
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "m3u")].compactMap(\.self)
        panel.nameFieldStringValue = "playlist.m3u"
        panel.title = "Save Playlist As"
        panel.message = "Choose a name and location for your playlist"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.showsTagField = false

        let response = panel.runModal()

        if response == .OK, let url = panel.url {
            self.saveM3UPlaylist(to: url)
        }
    }

    /// File ▸ Export Playlist for rekordbox… (Export for rekordbox spec).
    func exportForRekordbox() {
        guard !self.tracks.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "m3u8")].compactMap(\.self)
        panel.nameFieldStringValue = RekordboxPlaylistExport.defaultFileName(playlistName: nil, date: Date())
        panel.title = "Export Playlist for rekordbox"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try RekordboxPlaylistExport.content(for: self.tracks).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            playlistLogger.error("Failed to export playlist: \(error.localizedDescription, privacy: .public)")
            self.showFileActionError(
                title: "Could Not Export Playlist",
                message: "Could not export the playlist. Check the folder permissions and try again."
            )
        }
    }

    func showLoadM3UPicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.init(filenameExtension: "m3u")].compactMap(\.self)
        panel.title = "Load Playlist"
        panel.message = "Choose an M3U playlist to load"

        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                await self.replacePlaylist(fromM3U: url)
            }
        }
    }

    func replacePlaylist(fromM3U url: URL) async {
        self.importsInProgress += 1
        defer { self.importsInProgress -= 1 }
        self.fileService.bookmarkM3UResources(for: url)
        let loaded = await self.fileService.loadM3UPlaylist(from: url) ?? []
        self.clearPlaylist()
        if !loaded.isEmpty {
            self.addTracks(loaded)
        }
    }

    func showFolderPicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false

        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url {
                self?.bookmarkStore.saveBookmark(for: url)
                self?.addTracksFromFolder(url)
            }
        }
    }

    private func addTracksFromFolder(_ folder: URL, before nextID: UUID? = nil) {
        self.importTracksInBackground({ [fileService] in
            let fileURLs = fileService.collectAudioFiles(in: folder)
            var tracks: [Track] = []
            for url in fileURLs {
                await tracks.append(Track.load(from: url))
            }
            return tracks
        }, before: nextID)
    }

    /// `completion` gets what was loaded, if anything; without one the tracks go before the track with `nextID`, or at the end.
    private func importTracksInBackground(
        _ loadTracks: @escaping @Sendable () async -> [Track]?,
        before nextID: UUID? = nil,
        completion: (@MainActor @Sendable ([Track]) -> Void)? = nil
    ) {
        self.importsInProgress += 1
        Task.detached(priority: .userInitiated) {
            let tracks = await loadTracks() ?? []
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let completion, !tracks.isEmpty {
                    completion(tracks)
                } else if !tracks.isEmpty {
                    self.insertTracks(tracks, before: nextID)
                }
                self.importsInProgress -= 1
            }
        }
    }
}

// MARK: - Automix

extension PlaylistManager {
    /// The index `advanceAfterTrackFinished` would play, without changing anything. Nil after the last track with
    /// Repeat off, and at the end of a shuffle order (Repeat then reshuffles at random).
    func nextTrackIndex() -> Int? {
        guard !self.tracks.isEmpty else { return nil }
        guard self.shuffleEnabled else { return self.sequentialNextIndex(wrap: self.repeatEnabled) }
        let position = self.shuffleCurrentIndex + 1
        return position < self.shuffledIndices.count ? self.shuffledIndices[position] : nil
    }

    /// Appends the continuation's pick, marked `AUTO`. With Shuffle on it goes right after the current position in
    /// the shuffle order, so it plays next and the played part of the order is kept (no reshuffle).
    func appendAutoTrack(_ track: Track) {
        self.tracks.append(track)
        self.autoTrackIDs.insert(track.id)
        if self.shuffleEnabled {
            if self.shuffledIndices.isEmpty {
                self.generateShuffledIndices()
            } else {
                self.shuffledIndices.insert(self.tracks.count - 1, at: min(self.shuffleCurrentIndex + 1, self.shuffledIndices.count))
            }
        }
        self.persistState()
    }

    /// The Automix transport switch: `index` is now playing, already loaded on the incoming deck.
    func advanceToIncoming(index: Int) {
        guard index >= 0, index < self.tracks.count else { return }
        self.playRequestGeneration += 1
        self.currentIndex = index
        if self.shuffleEnabled, let position = self.shuffledIndices.firstIndex(of: index) {
            self.shuffleCurrentIndex = position
        }
        self.persistState()
    }

    private func recordRemovedAuto(_ removed: [Track]) {
        for track in removed where self.autoTrackIDs.remove(track.id) != nil {
            if let url = track.url {
                self.removedAutoURLs.insert(url)
            }
        }
    }
}
