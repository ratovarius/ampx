import AppKit
import Combine

/// Folder panels and alerts, injectable so tests never open AppKit UI.
@MainActor
protocol LibraryPanelPresenting: AnyObject {
    func chooseFolder(title: String) async -> URL?
    /// Opens at `directory` when given.
    func chooseFolder(title: String, directory: URL?) async -> URL?
    func confirmRemove(message: String, info: String) async -> Bool
    func showError(_ message: String)
}

extension LibraryPanelPresenting {
    func chooseFolder(title: String, directory _: URL?) async -> URL? {
        await self.chooseFolder(title: title)
    }
}

@MainActor
final class AppKitLibraryPanels: LibraryPanelPresenting {
    func chooseFolder(title: String) async -> URL? {
        await self.chooseFolder(title: title, directory: nil)
    }

    func chooseFolder(title: String, directory: URL?) async -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.directoryURL = directory
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        return await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
        }
    }

    func confirmRemove(message: String, info: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}

/// The Library window's body (Library Module spec): toolbar, GENRE/ARTIST lists, track table, MIXES WELL
/// sidebar and footer over one `LibraryBrowserModel`. Shows an empty state without roots and an error state
/// when the engine cannot open. Closing the window stops only the browser model.
final class LibraryModuleContent: AmpXModuleContent {
    static let overlapMessage = "That folder overlaps a folder already in the library."
    static let emptyMessage = "No library folders yet"
    static let notAnalysisFolderMessage = "That folder has no rekordbox analysis (share/PIONEER/USBANLZ)."
    static let notCollectionFolderMessage = "That folder has no rekordbox collection (master.db)."

    let toolbar: LibraryToolbarView
    let genreList: LibraryFacetListView
    let artistList: LibraryFacetListView
    let table: LibraryTrackTableView
    let sidebar: LibraryMixesSidebarView
    let footer: LibraryFooterView
    let resizeHandle: PlaylistResizeHandleView
    let reportView: LibraryRekordboxReportView
    let tagSummaryView: LibraryTagSummaryView
    let emptyButton: AmpXButton
    private(set) var rekordboxState = RekordboxSyncState(status: .hidden, sources: [])
    private var rekordboxTask: Task<Void, Never>?
    /// Per library folder, the tracks waiting for an import in rekordbox.
    private var rekordboxPending: [UUID: [String]] = [:]
    private var pendingTask: Task<Void, Never>?
    private var ratingSyncState = RekordboxRatingSyncState()
    private var ratingSyncTask: Task<Void, Never>?

    private(set) var filter = LibraryFilterState()
    private(set) var model: LibraryBrowserModel?
    private(set) var errorMessage: String?
    private var preferences: LibraryModulePreferences
    private var rootsLoaded = false
    private let analysisAccess: RekordboxAnalysisAccess
    private let injectedTagWriter: (any TagWriting)?
    private let injectedRatingSync: RekordboxRatingSync?
    /// Called after the user grants access to rekordbox's analysis folder (the engine then imports phrases).
    var onRekordboxAnalysisGranted: (() -> Void)?
    /// Every library row, for MIXES WELL; refreshed whenever the model publishes rows.
    private var libraryRows: [LibraryRow] = []
    /// The library rows by path. String equality ignores whether accents are composed.
    private var rowIDs: [String: UUID] = [:]
    /// Library rows that are in the Playlist, which MIXES WELL leaves out.
    private var queuedIDs: Set<UUID> = []
    private var playlistObservation: AnyCancellable?
    /// The matches for the current reference and tempo; a new request drops the one before.
    private var matchesTask: Task<Void, Never>?

    private let controller: LibraryController?
    private let playlist: PlaylistManager?
    var revealInFinder: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    private let audioPlayer: AudioPlayer?
    private let panels: LibraryPanelPresenting
    private let defaults: UserDefaults
    private var controllerObservation: AnyCancellable?
    private var modelObservations: Set<AnyCancellable> = []
    private var playerObservation: AnyCancellable?
    private var automixObservation: AnyCancellable?

    /// Automix's settings and live tempo, set by the host once Automix exists. The PLAYING reference matches against
    /// the live tempo.
    var automix: LibraryAutomixLink? {
        didSet {
            self.automixObservation = self.automix.map { automix in
                automix.tempoChanges.removeDuplicates()
                    .combineLatest(automix.settings.$settings.map(\.blendBars).removeDuplicates())
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.updateSidebarReference() }
            }
            self.updateSidebarReference()
        }
    }

    var onResizeViewport: ((PlaylistResizeHandleView.Phase) -> Void)? {
        get { self.resizeHandle.onResize }
        set { self.resizeHandle.onResize = newValue }
    }

    init(
        skin: any AmpXSkin,
        controller: LibraryController?,
        playlist: PlaylistManager?,
        audioPlayer: AudioPlayer?,
        panels: LibraryPanelPresenting = AppKitLibraryPanels(),
        defaults: UserDefaults = .standard,
        analysisAccess: RekordboxAnalysisAccess? = nil,
        tagWriter: (any TagWriting)? = nil,
        ratingSync: RekordboxRatingSync? = nil,
        ratings: TrackRatings? = nil
    ) {
        self.toolbar = LibraryToolbarView(skin: skin)
        self.genreList = LibraryFacetListView(skin: skin, title: "GENRE")
        self.artistList = LibraryFacetListView(skin: skin, title: "ARTIST")
        self.table = LibraryTrackTableView(skin: skin)
        self.sidebar = LibraryMixesSidebarView(skin: skin)
        self.footer = LibraryFooterView(skin: skin)
        self.resizeHandle = PlaylistResizeHandleView(skin: skin)
        self.reportView = LibraryRekordboxReportView(skin: skin)
        self.tagSummaryView = LibraryTagSummaryView(skin: skin)
        self.emptyButton = AmpXButton(skin: skin)
        self.controller = controller
        self.playlist = playlist
        self.audioPlayer = audioPlayer
        self.panels = panels
        self.defaults = defaults
        self.analysisAccess = analysisAccess ?? RekordboxAnalysisAccess(defaults: defaults)
        self.injectedTagWriter = tagWriter
        self.injectedRatingSync = ratingSync
        self.table.ratings = ratings
        self.preferences = LibraryModulePreferences.load(defaults)
        super.init(skin: skin)

        for view in [
            self.toolbar,
            self.genreList,
            self.artistList,
            self.table,
            self.sidebar,
            self.footer,
            self.emptyButton,
            self.reportView,
            self.tagSummaryView,
            self.resizeHandle,
        ] as [NSView] {
            addSubview(view)
        }
        self.emptyButton.label = "ADD FOLDER…"
        self.emptyButton.applyKeyLabelStyle()
        self.emptyButton.isHidden = true
        self.emptyButton.action = { [weak self] in self?.startTask { await $0.addFolder() } }
        self.reportView.isHidden = true
        self.tagSummaryView.isHidden = true
        self.reportView.onClose = { [weak self] in self?.reportView.isHidden = true }
        self.footer.onRekordboxClick = { [weak self] in self?.showLatestRekordboxReport() }

        self.table.columns = self.preferences.columns
        self.filter.restoreSort(self.preferences.sort, ascending: self.preferences.ascending)
        self.filter.columnsChanged(self.preferences.columns)
        self.sidebar.followsSelection = self.preferences.mixesFollowsSelection
        self.wireViews()
        self.applyFilter()

        self.controllerObservation = controller?.$state.sink { [weak self] state in
            DispatchQueue.main.async { self?.controllerStateChanged(state) }
        }
        self.playerObservation = audioPlayer?.$currentTrack.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateSidebarReference() }
        }
        self.playlistObservation = playlist?.$tracks.receive(on: DispatchQueue.main).sink { [weak self] tracks in
            self?.updateQueued(tracks)
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Library")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - State

    var isShowingEmptyState: Bool {
        guard self.errorMessage == nil else { return false }
        if self.model == nil {
            return self.controller != nil && self.controller?.state != .opening
        }
        return self.controller != nil && self.rootsLoaded && (self.model?.roots.isEmpty ?? true)
    }

    private func controllerStateChanged(_ state: LibraryController.State) {
        switch state {
        case .ready:
            self.errorMessage = nil
            if self.model == nil, let playlist = self.playlist, let model = self.controller?.makeBrowserModel(playlist: playlist) {
                self.attach(model: model)
                if let engine = self.controller?.engine {
                    self.startTask { await $0.attachRekordbox(engine.rekordbox.states()) }
                    self.startTask { await $0.attachRekordboxPending(engine.rekordboxExporter.pending()) }
                    if let ratingSync = engine.ratingSync {
                        self.startTask { await $0.attachRatingSync(ratingSync.states()) }
                    }
                }
            }
        case let .failed(message):
            self.errorMessage = message
        case .notConfigured, .opening:
            break
        }
        self.refreshOverlay()
    }

    /// Drives the views from `model` (also the test seam for synthetic rows).
    func attach(model: LibraryBrowserModel) {
        self.model?.stop()
        self.modelObservations.removeAll()
        self.model = model
        self.rootsLoaded = false
        model.$rows.sink { [weak self] rows in
            DispatchQueue.main.async { self?.rowsChanged(rows) }
        }.store(in: &self.modelObservations)
        model.$facets.sink { [weak self] facets in
            DispatchQueue.main.async {
                self?.genreList.counts = facets.genres
                self?.artistList.counts = facets.artists
            }
        }.store(in: &self.modelObservations)
        model.$progress.combineLatest(model.$unavailableTotal).sink { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateFooter() }
        }.store(in: &self.modelObservations)
        model.matchesUpdated.sink { [weak self] in self?.updateSidebarReference() }.store(in: &self.modelObservations)
        model.$roots.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.rootsLoaded = true
                self?.refreshOverlay()
            }
        }.store(in: &self.modelObservations)
        model.setQuery(self.filter.query)
        self.startTask { content in
            await content.model?.reloadRoots()
            content.rootsLoaded = true
            content.refreshOverlay()
        }
        self.refreshOverlay()
    }

    /// Window closed: stop the browser model only; the engine keeps scanning and watching.
    func windowDidClose() {
        self.rekordboxTask?.cancel()
        self.rekordboxTask = nil
        self.pendingTask?.cancel()
        self.pendingTask = nil
        self.ratingSyncTask?.cancel()
        self.ratingSyncTask = nil
        self.matchesTask?.cancel()
        self.model?.stop()
        self.model = nil
        self.modelObservations.removeAll()
    }

    private func rowsChanged(_ rows: [LibraryRow]) {
        var selection = self.table.selection
        selection.retain(present: rows.map(\.id))
        self.table.rows = rows
        self.table.selection = selection
        self.syncSelectionToModel(selection)
        self.updateFooter()
        self.updateSidebarReference()
        self.refreshLibraryRows()
    }

    private func refreshLibraryRows() {
        self.startTask { content in
            guard let rows = await content.model?.allRows() else { return }
            if rows != content.libraryRows {
                content.libraryRows = rows
                content.rowIDs = Dictionary(rows.map { (Self.path($0.url), $0.id) }, uniquingKeysWith: { first, _ in first })
            }
            content.queuedIDs = content.libraryIDs(of: content.playlist?.tracks ?? [])
            content.updateSidebarReference()
        }
    }

    private func updateQueued(_ tracks: [Track]) {
        let ids = self.libraryIDs(of: tracks)
        guard ids != self.queuedIDs else { return }
        self.queuedIDs = ids
        self.updateSidebarReference()
    }

    private func libraryIDs(of tracks: [Track]) -> Set<UUID> {
        Set(tracks.compactMap { $0.url.flatMap { self.rowIDs[Self.path($0)] } })
    }

    private static func path(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    /// The footer shows scan progress only while a run is going.
    static func displayedProgress(_ progress: ScanProgress?) -> ScanProgress? {
        progress.flatMap { $0.phase == .finished || ($0.phase == .parsing && $0.done == $0.total) ? nil : $0 }
    }

    private func updateFooter() {
        let rows = self.table.rows
        self.footer.update(
            trackCount: rows.count,
            totalDuration: rows.reduce(0) { $0 + $1.duration },
            progress: Self.displayedProgress(self.model?.progress),
            missing: self.model?.unavailableTotal ?? 0,
            showingMissing: self.filter.showMissing,
            rekordbox: self.rekordboxState.status,
            ratings: self.ratingSyncState,
            toImport: self.rekordboxPending.values.reduce(0) { $0 + $1.count }
        )
    }

    /// The reference follows the switch: the focused row, or the playing track looked up across the whole library
    /// (it may be filtered out of the table). Matches use the reference's BPM until Automix supplies the live tempo.
    private func updateSidebarReference() {
        let row: LibraryRow? = if self.sidebar.followsSelection {
            self.table.selection.focused.flatMap { id in self.table.rows.first { $0.id == id } }
        } else {
            self.audioPlayer?.currentTrack?.url.flatMap { url in
                self.libraryRows.first { $0.url == url } ?? self.table.rows.first { $0.url == url }
            }
        }
        // With Automix on, the playing track's live tempo can differ from its file BPM by up to 6%.
        let liveTempo = self.sidebar.followsSelection || self.automix?.settings.settings.enabled != true
            ? nil : self.automix?.effectiveTempo()
        self.sidebar.updateReference(row, tempo: liveTempo)
        self.matchesTask?.cancel()
        guard let row, let tempo = liveTempo ?? row.bpm, let model = self.model else {
            self.sidebar.updateMatches(nil)
            return
        }
        let settings = self.automix?.settings.settings ?? AutomixSettings()
        let rows = self.libraryRows.filter { !self.queuedIDs.contains($0.id) }
        self.matchesTask = Task { [weak self] in
            let matches = await model.matches(reference: row, tempo: tempo, rows: rows, settings: settings)
            guard !Task.isCancelled else { return }
            self?.sidebar.updateMatches(matches)
        }
    }

    private func refreshOverlay() {
        self.emptyButton.isHidden = !self.isShowingEmptyState
        self.table.placeholderIsError = self.errorMessage != nil
        self.table.placeholder = self.errorMessage ?? (self.isShowingEmptyState ? Self.emptyMessage : nil)
    }

    // MARK: - rekordbox

    /// Follows the sync's state (also the test seam).
    func attachRekordbox(_ states: AsyncStream<RekordboxSyncState>) {
        self.rekordboxTask?.cancel()
        self.rekordboxTask = Task { [weak self] in
            for await state in states {
                self?.rekordboxState = state
                self?.updateFooter()
            }
        }
    }

    func attachRekordboxPending(_ pending: AsyncStream<[UUID: [String]]>) {
        self.pendingTask?.cancel()
        self.pendingTask = Task { [weak self] in
            for await paths in pending {
                self?.rekordboxPending = paths
                self?.updateFooter()
            }
        }
    }

    func attachRatingSync(_ states: AsyncStream<RekordboxRatingSyncState>) {
        self.ratingSyncTask?.cancel()
        self.ratingSyncTask = Task { [weak self] in
            for await state in states {
                self?.ratingSyncState = state
                self?.updateFooter()
            }
        }
    }

    func showRekordboxReport(rootID: UUID) {
        // A direct import covers every folder.
        if let report = self.rekordboxState.direct {
            self.showReport(report, toImport: self.rekordboxPending.values.flatMap(\.self).sorted())
        } else if let report = self.rekordboxState.sources.first(where: { $0.rootID == rootID })?.lastReport {
            self.showReport(report, toImport: self.rekordboxPending[rootID] ?? [])
        }
    }

    private func showReport(_ report: RekordboxSyncReport?, toImport: [String] = []) {
        self.reportView.show(report, tags: self.tagWriter?.lastReport(), toImport: toImport, ratings: self.ratingSyncState)
        self.reportView.isHidden = false
    }

    /// FOLDERS ▸ Allow Access to rekordbox Analysis…: a folder panel at `~/Library/Pioneer/rekordbox`.
    func allowRekordboxAnalysis() async {
        guard let folder = await self.chooseRekordboxFolder() else { return }
        self.grantRekordboxFolder(folder)
    }

    private func chooseRekordboxFolder() async -> URL? {
        await self.panels.chooseFolder(title: "Choose the rekordbox Folder", directory: RekordboxAnalysisAccess.suggestedFolder)
    }

    /// One grant serves the analysis and the ratings. False after an error, which was shown.
    @discardableResult
    private func grantRekordboxFolder(_ folder: URL) -> Bool {
        do {
            try self.analysisAccess.grant(folder)
            if let engine = self.controller?.engine {
                Task { await engine.phraseSync.requestRun() }
            }
            self.onRekordboxAnalysisGranted?()
            return true
        } catch RekordboxAccessError.notAnAnalysisFolder {
            self.panels.showError(Self.notAnalysisFolderMessage)
        } catch {
            self.panels.showError(error.localizedDescription)
        }
        return false
    }

    /// The engine's sync with rekordbox, or the one a test injected; nil in a build without rekordbox's database key.
    private var ratingSync: RekordboxRatingSync? {
        self.injectedRatingSync ?? self.controller?.engine?.ratingSync
    }

    /// FOLDERS ▸ Sync with rekordbox…. Turning it on always asks for the folder: the access given for the analysis
    /// doesn't turn it on. Turning it off is immediate.
    func toggleRatingSync() async {
        guard let sync = self.ratingSync else { return }
        if await sync.state().isOn {
            _ = await sync.setOn(false)
            return
        }
        guard let folder = await self.chooseRekordboxFolder() else { return }
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(RekordboxDatabase.fileName).path) else {
            self.panels.showError(Self.notCollectionFolderMessage)
            return
        }
        guard self.grantRekordboxFolder(folder) else { return }
        if let problem = await sync.setOn(true).problem {
            self.panels.showError(LibraryRekordboxReportView.message(problem))
        }
    }

    // MARK: - Tag writing

    /// The engine's tag writer, or the one a test injected.
    private var tagWriter: (any TagWriting)? {
        self.injectedTagWriter ?? self.controller?.engine?.tagWriter
    }

    /// FOLDERS ▸ Keep rekordbox Data in File Tags. Turning it on shows the summary first; turning it off is immediate.
    func toggleTagWriting() async {
        guard let writer = self.tagWriter else { return }
        if writer.isEnabled {
            writer.setEnabled(false)
            return
        }
        await self.confirmTagWrite(rowIDs: nil, writer: writer) { writer.setEnabled(true) }
    }

    /// FOLDERS ▸ Write rekordbox Tags to Selected Tracks: the same summary, for the selection only; the setting stays.
    func writeTagsForSelection() async {
        let ids = self.table.selection.ids
        guard let writer = self.tagWriter, !ids.isEmpty else { return }
        await self.confirmTagWrite(rowIDs: ids, writer: writer) {}
    }

    private func confirmTagWrite(rowIDs: Set<UUID>?, writer: any TagWriting, beforeWrite: @escaping () -> Void) async {
        let summary = await writer.preview(rowIDs: rowIDs)
        self.tagSummaryView.show(summary)
        self.tagSummaryView.isHidden = false
        self.tagSummaryView.onCancel = { [weak self] in self?.tagSummaryView.isHidden = true }
        self.tagSummaryView.onWrite = { [weak self] in
            self?.tagSummaryView.isHidden = true
            beforeWrite()
            self?.startTask { _ in _ = await writer.write(rowIDs: rowIDs, onlyDue: false) }
        }
    }

    private func showLatestRekordboxReport() {
        let latest = self.rekordboxState.sources.filter(\.isShown).max {
            ($0.lastImportAt ?? .distantPast) < ($1.lastImportAt ?? .distantPast)
        }
        if let latest {
            self.showRekordboxReport(rootID: latest.rootID)
        } else if self.ratingSyncState.isOn {
            self.showReport(self.rekordboxState.direct, toImport: self.rekordboxPending.values.flatMap(\.self).sorted())
        }
    }

    // MARK: - Wiring

    private func wireViews() {
        self.toolbar.onSearch = { [weak self] text in
            self?.filter.search = text
            self?.applyFilter()
        }
        self.toolbar.onBpm = { [weak self] low, high in
            self?.filter.bpmMin = low
            self?.filter.bpmMax = high
            self?.applyFilter()
        }
        self.toolbar.onClear = { [weak self] in
            self?.filter.clear()
            self?.applyFilter()
        }
        // ↩ in search moves to the results, as in Winamp's Media Library.
        self.toolbar.search.onCommit = { [weak self] _ in
            guard let self else { return }
            window?.makeFirstResponder(self.table)
        }
        self.genreList.onClick = { [weak self] value, command in
            self?.filter.facetClick(value, facet: \.genres, command: command)
            self?.applyFilter()
        }
        self.artistList.onClick = { [weak self] value, command in
            self?.filter.facetClick(value, facet: \.artists, command: command)
            self?.applyFilter()
        }
        self.footer.onToggleMissing = { [weak self] in
            guard let self else { return }
            self.filter.showMissing.toggle()
            self.applyFilter()
        }
        self.footer.onEnqueue = { [weak self] in self?.startTask { await $0.enqueueSelection(append: true) } }
        self.footer.rootsButton.action = { [weak self] in
            guard let self else { return }
            let button = self.footer.rootsButton
            self.rootsMenu().popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.maxY + 2), in: button)
        }
        self.table.onSortClick = { [weak self] column in
            guard let self else { return }
            self.filter.sortBy(column)
            self.savePreferences()
            self.applyFilter()
        }
        self.table.onColumnsChange = { [weak self] columns in
            guard let self else { return }
            self.preferences.columns = columns
            self.table.columns = columns
            self.filter.columnsChanged(columns)
            self.savePreferences()
            self.applyFilter()
        }
        self.table.onSelectionChange = { [weak self] selection in
            self?.selectionChanged(selection)
        }
        self.table.onActivate = { [weak self] id in
            self?.startTask { await $0.model?.enqueue(append: false, clickedID: id) }
        }
        self.table.makeRowMenu = { [weak self] row in self?.rowMenu(for: row) ?? NSMenu() }
        self.table.onDragBegan = { [weak self] rows in self?.registerRoots(of: rows) }
        self.sidebar.onDragBegan = { [weak self] row in self?.registerRoots(of: [row]) }
        self.sidebar.onQueue = { [weak self] row in self?.startTask { await $0.model?.append([row]) } }
        self.sidebar.onModeChange = { [weak self] followsSelection in
            guard let self else { return }
            self.preferences.mixesFollowsSelection = followsSelection
            self.savePreferences()
            self.updateSidebarReference()
        }
    }

    private func applyFilter() {
        self.toolbar.apply(self.filter)
        self.genreList.selected = self.filter.genres
        self.artistList.selected = self.filter.artists
        let query = self.filter.query
        self.table.sort = (query.sort, query.ascending)
        self.model?.setQuery(query)
        self.updateFooter()
    }

    private func savePreferences() {
        let query = self.filter.query
        self.preferences.sort = query.sort
        self.preferences.ascending = query.ascending
        self.preferences.save(self.defaults)
    }

    /// The user changed the selection, by mouse, keyboard or VoiceOver.
    private func selectionChanged(_ selection: LibrarySelection) {
        self.syncSelectionToModel(selection)
        if self.sidebar.followsSelection {
            self.updateSidebarReference()
        }
    }

    private func syncSelectionToModel(_ selection: LibrarySelection) {
        self.model?.selection = selection.ids
        self.model?.focusedID = selection.focused
    }

    private func registerRoots(of rows: [LibraryRow]) {
        let rootIDs = Set(rows.map(\.rootID))
        let store = self.controller?.bookmarkStore ?? .shared
        for root in self.model?.roots ?? [] where rootIDs.contains(root.id) {
            store.saveBookmark(for: root.url)
        }
    }

    private func startTask(_ work: @escaping @MainActor (LibraryModuleContent) async -> Void) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await work(self)
        }
    }

    // MARK: - Actions

    func selectAllRows() {
        var selection = self.table.selection
        selection.selectAll(order: self.table.rows.map(\.id))
        self.table.selection = selection
        self.selectionChanged(selection)
    }

    /// Edit > Select All, through the responder chain.
    override func selectAll(_: Any?) {
        self.selectAllRows()
    }

    func rowMenu(for row: LibraryRow) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let selected = self.table.selection.ids
        let canPlay = self.table.rows.contains { selected.contains($0.id) && $0.isAvailable }
        let play = ClosureMenuItem(title: "Play Now") { [weak self] in self?.startTask { await $0.model?.playNow() } }
        let add = ClosureMenuItem(title: "Add to Playlist") { [weak self] in
            self?.startTask { await $0.enqueueSelection(append: true) }
        }
        add.keyEquivalent = AmpXMenuCatalog.Key.enter
        let info = ClosureMenuItem(title: "Get Info") { [weak self] in
            self?.registerRoots(of: [row])
            self?.playlist?.presentTrackInfo(for: row.makeTrack())
        }
        let finder = ClosureMenuItem(title: "Show in Finder") { [weak self] in self?.revealInFinder([row.url]) }
        play.isEnabled = canPlay
        add.isEnabled = canPlay
        info.isEnabled = row.isAvailable
        finder.isEnabled = row.isAvailable
        menu.items = [play, add, .separator(), info, finder]
        if let ratings = self.table.ratings {
            let urls = self.table.rows.filter { selected.contains($0.id) }.map(\.url)
            let stars = Set(urls.map { ratings.stars(for: $0) })
            menu.addItem(AmpXStars.menuItem(current: stars.count == 1 ? stars.first : nil) { ratings.rate($0, urls: urls) })
        }
        return menu
    }

    func enqueueSelection(append: Bool) async {
        await self.model?.enqueue(append: append, clickedID: nil)
    }

    /// Selects the file's track and scrolls to it, without the filters when they hide it.
    func show(_ url: URL) async {
        if self.model == nil, let state = self.controller?.state {
            // A window that just opened counts as visible only a moment later.
            self.controllerStateChanged(state)
        }
        let path = Self.path(url)
        guard let model = self.model, let id = await model.allRows().first(where: { Self.path($0.url) == path })?.id else { return }
        await model.waitForRefresh()
        if !model.rows.contains(where: { $0.id == id }) {
            self.filter.clear()
            self.applyFilter()
            await model.waitForRefresh()
        }
        // The window may have closed meanwhile.
        guard model === self.model else { return }
        self.reportView.isHidden = true
        self.tagSummaryView.isHidden = true
        if self.table.rows != model.rows {
            self.rowsChanged(model.rows)
        }
        layoutSubtreeIfNeeded()
        var selection = self.table.selection
        selection.click(id, order: [])
        self.table.selection = selection
        self.selectionChanged(selection)
        self.table.scrollToFocused()
        window?.makeFirstResponder(self.table)
    }

    func focusSearch() {
        window?.makeFirstResponder(self.toolbar.search)
    }

    /// On open, keyboard focus goes to the table (the module view asks for this).
    override var preferredFocusView: NSView? {
        self.table
    }

    /// Tab order after the header: search, BPM, the facets, the table, the MIXES WELL switch, then the footer.
    override func focusableControls() -> [NSView] {
        [
            self.toolbar.search, self.toolbar.bpmMin, self.toolbar.bpmMax, self.toolbar.clearBpmButton,
            self.toolbar.clearButton, self.genreList, self.artistList, self.table,
            self.sidebar.playingButton, self.sidebar.selectedButton, self.sidebar.queueButton,
            self.footer.missingButton, self.footer.rootsButton, self.footer.enqueueButton,
        ] // Hidden or disabled views stay in the chain; AppKit skips them while they cannot take focus.
    }

    /// Keys `AmpXKeyRouter` routes here (`.library`): ↑↓ Home End PageUp PageDown (± ⇧) move the table's
    /// focus, ↩ replaces and plays, ⌘↩ appends, ⌘A selects all and ⌘F focuses search.
    func handleKey(_ event: NSEvent) -> Bool {
        if !self.tagSummaryView.isHidden, self.tagSummaryView.handleKey(event) {
            return true
        }
        if !self.reportView.isHidden, self.reportView.handleKey(event) {
            return true
        }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if let facet = window?.firstResponder as? LibraryFacetListView, facet === self.genreList || facet === self.artistList,
           facet.handleKey(event)
        {
            return true
        }
        let extend = flags.contains(.shift)
        let order = self.table.rows.map(\.id)
        var selection = self.table.selection
        switch event.keyCode {
        case 125, 126:
            selection.moveFocus(by: event.keyCode == 125 ? 1 : -1, extend: extend, order: order)
        case 116, 121:
            let page = self.table.visibleRowCount
            selection.moveFocus(by: event.keyCode == 121 ? page : -page, extend: extend, order: order)
        case 115, 119:
            selection.moveFocusToEdge(end: event.keyCode == 119, extend: extend, order: order)
        case 36, 76:
            let append = flags.contains(.command)
            self.startTask { await $0.enqueueSelection(append: append) }
            return true
        case 0:
            self.selectAllRows()
            return true
        case 3:
            self.focusSearch()
            return true
        default:
            return false
        }
        self.table.selection = selection
        self.table.scrollToFocused()
        self.selectionChanged(selection)
        return true
    }

    func rootsMenu() -> NSMenu {
        LibraryRootsMenu.make(
            roots: self.model?.roots ?? [],
            rekordboxSources: Dictionary(self.rekordboxState.sources.map { ($0.rootID, $0) }, uniquingKeysWith: { first, _ in first }),
            rekordbox: LibraryRootsMenu.RekordboxState(
                analysisGranted: self.analysisAccess.isGranted,
                tagWriting: self.tagWriter?.isEnabled ?? false,
                hasSelection: !self.table.selection.ids.isEmpty,
                ratingSync: self.ratingSync == nil ? nil : self.ratingSyncState.isOn,
                isDirect: self.rekordboxState.isDirect
            ),
            actions: .init(
                add: { [weak self] in self?.startTask { await $0.addFolder() } },
                relocate: { [weak self] id in self?.startTask { await $0.relocateRoot(id) } },
                remove: { [weak self] id in self?.startTask { await $0.removeRoot(id) } },
                viewRekordboxReport: { [weak self] id in self?.showRekordboxReport(rootID: id) },
                allowRekordboxAnalysis: { [weak self] in self?.startTask { await $0.allowRekordboxAnalysis() } },
                toggleTagWriting: { [weak self] in self?.startTask { await $0.toggleTagWriting() } },
                writeTagsForSelection: { [weak self] in self?.startTask { await $0.writeTagsForSelection() } },
                toggleRatingSync: { [weak self] in self?.startTask { await $0.toggleRatingSync() } }
            )
        )
    }

    func addFolder() async {
        guard let controller = self.controller, let url = await self.panels.chooseFolder(title: "Add Folder to Library") else { return }
        do {
            let engine = try await controller.ensureEngine()
            _ = try await engine.addRoot(url: url)
            await self.model?.reloadRoots()
        } catch {
            self.panels.showError(Self.message(for: error))
        }
    }

    func relocateRoot(_ id: UUID) async {
        guard let engine = self.controller?.engine,
              let url = await self.panels.chooseFolder(title: "Relocate Library Folder")
        else { return }
        do {
            try await engine.relocateRoot(id: id, to: url)
            await self.model?.reloadRoots()
        } catch {
            self.panels.showError(Self.message(for: error))
        }
    }

    func removeRoot(_ id: UUID) async {
        guard let engine = self.controller?.engine else { return }
        do {
            guard let root = try await engine.roots().first(where: { $0.id == id }) else { return }
            let count = try await engine.index.query(LibraryQuery(), generation: 0).rows.filter { $0.rootID == id }.count
            let text = LibraryRootsMenu.removeConfirmation(rootName: root.url.lastPathComponent, trackCount: count)
            guard await self.panels.confirmRemove(message: text.message, info: text.info) else { return }
            try await engine.removeRoot(id: id)
            await self.model?.reloadRoots()
        } catch {
            self.panels.showError(Self.message(for: error))
        }
    }

    private static func message(for error: Error) -> String {
        if case LibraryStoreError.overlappingRoot = error {
            return self.overlapMessage
        }
        return LibraryController.message(for: error)
    }

    // MARK: - Layout and drawing

    override func layout() {
        super.layout()
        let frames = LibraryModuleLayout.frames(size: bounds.size)
        self.toolbar.frame = frames.toolbar
        self.genreList.frame = frames.genre
        self.artistList.frame = frames.artist
        self.table.frame = frames.table
        self.sidebar.frame = frames.sidebar
        self.footer.frame = frames.footer
        let rows = self.table.rowsViewport.offsetBy(dx: frames.table.minX, dy: frames.table.minY)
        self.emptyButton.frame = CGRect(x: rows.midX - 70, y: rows.midY + 4, width: 140, height: 28)
        self.reportView.frame = frames.table
        self.tagSummaryView.frame = frames.table
        self.resizeHandle.frame = bounds
    }

    override func setEffectivelyVisible(_ visible: Bool) {
        super.setEffectivelyVisible(visible)
        if visible {
            self.controllerStateChanged(self.controller?.state ?? .notConfigured)
        }
    }
}

/// What the Library window needs from Automix.
struct LibraryAutomixLink {
    let settings: AutomixSettingsStore
    let effectiveTempo: @MainActor () -> Double?
    let tempoChanges: AnyPublisher<Double?, Never>
}
