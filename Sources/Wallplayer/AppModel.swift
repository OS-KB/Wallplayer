import AppKit
import Combine
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    @Published var preferences: Preferences {
        didSet {
            if preferences.dockMode != oldValue.dockMode { onDockChange?() }
            if sendAction != nil {
                if !mirroring && oldValue != preferences { sendAction?(.preferences(preferences)) }
                return
            }
            if preferences.playlistEnabled != oldValue.playlistEnabled ||
                preferences.playlistMinutes != oldValue.playlistMinutes { scheduleRotation() }
            changed()
        }
    }
    @Published var items: [Wallpaper]
    @Published var displays: [DesktopDisplay] = []
    @Published var assignments: [String: UUID]
    @Published var selectedID: UUID? {
        didSet { if !mirroring && oldValue != selectedID { sendAction?(.selected(selectedID)) } }
    }
    @Published var targetDisplayID = "" {
        didSet {
            updateCurrent()
            if !mirroring && oldValue != targetDisplayID { sendAction?(.target(targetDisplayID)) }
        }
    }
    @Published var playlist: [UUID]
    @Published var paused: Bool
    @Published var statusText = ""
    @Published var isImporting = false
    @Published var workshopRequest: WorkshopRequest?
    @Published var managedBytes: Int64 = 0
    @Published private(set) var loginStatus = SMAppService.Status.notRegistered
    var loginEnabled: Bool { loginStatus == .enabled }
    var loginApprovalRequired: Bool { loginStatus == .requiresApproval }
    @Published var currentID: UUID?
    @Published var audioMonitoringSupported = true
    private(set) var safeMode = false
    private(set) var automaticallyPaused = false
    var current: Wallpaper? { currentID.flatMap { wallpaper(for: $0) } }
    func wallpaper(for id: UUID) -> Wallpaper? { index(id).map { items[$0] } }
    var collections: [String] { Array(Set(items.map(\.collection))).filter { !$0.isEmpty }.sorted() }
    var onShowLibrary: (() -> Void)?
    var onShowSettings: (() -> Void)?
    var onLanguageChange: (() -> Void)?
    var onDockChange: (() -> Void)?
    var onStatus: (() -> Void)?

    var sendAction: ((ManagerAction) -> Void)?
    var openPanel: ((ShowPanel) -> Void)?
    var onIdle: (() -> Void)?
    private var mirroring = false
    private var writes = 0
    @Published private(set) var isExporting = false
    @Published private(set) var steamTask: Task<Void, Never>?
    var isDownloading: Bool { steamTask != nil }
    var managerBusy: Bool { isExporting || isDownloading }
    var busy: Bool { isImporting || writes > 0 || managerBusy }

    func beginSteamTask(_ operation: @escaping @MainActor () async -> Void) {
        guard !stopped, !readOnly, steamTask == nil else { return }
        steamTask = Task {
            await operation()
            steamTask = nil
            onIdle?()
        }
    }

    func beginExport() { isExporting = true }
    func endExport() {
        isExporting = false
        onIdle?()
    }
    private(set) lazy var engine = PlaybackEngine()
    private let disk: LibraryStorage
    private let store: MediaStore
    private var defaultWallpaper: UUID?
    private var saveTask: Task<Void, Never>?
    private var stableTask: Task<Void, Never>?
    private var rotation: Timer?
    private var renderPending = false
    private var stopped = false
    private var readOnly = false
    private var dirty = false

    init(root: URL, manager: Bool = false) {
        let storage = LibraryStorage(root: root)
        disk = storage
        store = MediaStore(root: root)
        let state: LibraryState
        var issue: String?
        do { state = manager ? LibraryState() : try storage.load() }
        catch {
            state = LibraryState()
            issue = L(
                "보관함을 읽지 못해 원본을 보존하고 읽기 전용으로 열었습니다. \(error.localizedDescription)",
                "Couldn’t load your library. Wallplayer opened in read-only mode to preserve the original. \(error.localizedDescription)"
            )
        }
        preferences = state.preferences
        items = state.items
        assignments = state.assignments
        defaultWallpaper = state.defaultWallpaper
        playlist = state.playlist
        paused = state.paused
        if let issue {
            statusText = issue
            readOnly = true
        }
    }

    func start() {
        do { safeMode = try disk.beginSession() }
        catch { statusText = L("시작 기록을 저장할 수 없습니다.", "Couldn’t save the launch record.") + " " + error.localizedDescription }
        if safeMode {
            statusText = L(
                "반복된 시작 오류로 자동 재생을 멈췄습니다. 항목을 선택하고 적용하면 다시 시작합니다.",
                "Playback stopped after repeated launch failures. Select a wallpaper and click Apply to resume."
            )
        }
        stableTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            if let self, !self.safeMode { self.disk.stable() }
        }
        engine.host.onScreensChanged = { [weak self] in self?.screensChanged() }
        engine.onChange = { [weak self] in self?.requestRender() }
        engine.report = { [weak self] text in self?.statusText = text }
        engine.start()
        screensChanged()
        scheduleRotation()
    }

    func stop() {
        steamTask?.cancel()
        stopped = true
        rotation?.invalidate()
        rotation = nil
        saveTask?.cancel()
        stableTask?.cancel()
        engine.stop()
        flush()
        if !safeMode { disk.stable() }
    }

    private func screensChanged() {
        displays = engine.host.displays
        if !targetDisplayID.isEmpty && !displays.contains(where: { $0.id == targetDisplayID }) {
            targetDisplayID = ""
        }
        if let common = defaultWallpaper {
            for display in displays where assignments[display.id] == nil {
                assignments[display.id] = common
            }
        }
        updateCurrent()
        requestRender()
    }

    private func updateCurrent() {
        let key = targetDisplayID.isEmpty ? (displays.first?.id ?? "") : targetDisplayID
        if currentID != assignments[key] { currentID = assignments[key] }
    }

    private func requestRender() {
        guard !renderPending, !stopped else { return }
        renderPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.renderPending = false
            self.engine.update(self)
            self.automaticallyPaused = !self.paused && self.engine.playingCount == 0
            if self.audioMonitoringSupported != self.engine.audioSupported {
                self.audioMonitoringSupported = self.engine.audioSupported
            }
            self.onStatus?()
        }
    }

    private func changed(render: Bool = true) {
        guard sendAction == nil else { return }
        if render { requestRender() }
        guard !readOnly else { return }
        dirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            self?.flush()
        }
    }

    private func flush() {
        guard !readOnly, dirty else { return }
        do {
            try disk.save(LibraryState(preferences: preferences, items: items, assignments: assignments,
                                       defaultWallpaper: defaultWallpaper, playlist: playlist, paused: paused))
            dirty = false
        } catch { statusText = L("보관함을 저장할 수 없습니다.", "Couldn’t save your library.") + " " + error.localizedDescription }
    }

    func markOnboarded() {
        if let sendAction { sendAction(.onboarded); return }
        changed(render: false)
        flush()
    }

    func showLibrary() { onShowLibrary?() }
    func showSettings() { onShowSettings?() }

    private func panel(multiple: Bool) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = multiple
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.folder, .gif, .html, .mpeg4Movie, .quickTimeMovie,
                                     UTType(filenameExtension: "m4v") ?? .movie]
        if multiple { panel.allowedContentTypes.append(.json) }
        panel.message = L(
            "동영상, GIF, HTML 또는 index.html을 포함한 웹 폴더를 선택하세요.",
            "Choose a video, GIF, HTML file, or web folder containing index.html."
        )
        return panel
    }

    func chooseFiles() {
        if let openPanel { openPanel(.files); return }
        guard !isImporting else { return }
        showLibrary()
        let picker = panel(multiple: true)
        picker.prompt = L("추가", "Add")
        if picker.runModal() == .OK { importURLs(picker.urls) }
    }

    func promptURL() {
        if let openPanel { openPanel(.address); return }
        guard !isImporting else { return }
        showLibrary()
        let alert = NSAlert()
        alert.messageText = L("웹 주소 추가", "Add Web Address")
        alert.informativeText = L(
            "웹 주소만 저장하며 재생할 때 인터넷에 연결합니다. YouTube 영상 링크는 플레이어로 열립니다. 신뢰할 수 있는 주소를 입력하세요.",
            "Wallplayer saves the address and connects when the wallpaper plays. YouTube links open in the video player. Only add addresses you trust."
        )
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        input.placeholderString = "https://example.com"
        alert.accessoryView = input
        alert.addButton(withTitle: L("추가", "Add"))
        alert.addButton(withTitle: L("취소", "Cancel"))
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let raw = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = SteamWorkshop.itemID(from: raw), raw == id, let url = URL(string: id) {
            openWorkshop(url)
            return
        }
        guard let url = URL(string: raw.contains("://") ? raw : "https://" + raw),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            statusText = L("올바른 웹 주소를 입력하세요.", "Enter a valid web address.")
            return
        }
        importURLs([url])
    }

    func importURLs(_ urls: [URL]) {
        guard !urls.isEmpty, !isImporting, !readOnly else { return }
        if urls.count == 1, let url = urls.first {
            if let request = WorkshopRequest.destination(for: url) {
                openWorkshop(request)
                return
            }
            if url.isFileURL {
                isImporting = true
                Task {
                    let isProject = await store.hasWorkshopManifest(url)
                    isImporting = false
                    if isProject {
                        openWorkshop(url)
                    } else {
                        importOrdinaryURLs(urls)
                    }
                    if !isImporting { onIdle?() }
                }
                return
            }
        }
        importOrdinaryURLs(urls)
    }

    private func importOrdinaryURLs(_ urls: [URL]) {
        guard !isImporting, !readOnly, !stopped else { return }
        if let sendAction { sendAction(.importURLs(urls)); return }
        isImporting = true
        statusText = ""
        let copy = preferences.copyOnImport
        Task {
            defer { isImporting = false; onIdle?() }
            var issues: [String] = []
            var added: [Wallpaper] = []
            for url in urls {
                if urls.count > 1 {
                    let hasManifest = url.isFileURL ? await store.hasWorkshopManifest(url) : false
                    if hasManifest || WorkshopRequest.destination(for: url) != nil {
                        issues.append(L("Steam 창작마당 항목을 따로 가져오세요.", "Import Steam Workshop items separately."))
                        continue
                    }
                }
                let id = UUID()
                do {
                    let data = try await store.prepare(url, copy: copy, id: id)
                    let item = Wallpaper(id: id, title: data.title, kind: data.kind, url: data.url,
                                         readAccessRoot: data.readAccessRoot, copied: data.copied)
                    added.append(item)
                } catch { issues.append(error.localizedDescription) }
            }
            if !added.isEmpty {
                items.append(contentsOf: added)
                selectedID = added.first?.id
                changed(render: false)
                flush()
            }
            if let issue = issues.first {
                statusText = issues.count == 1 ? issue
                    : L("\(issues.count)개 항목을 가져오지 못했습니다. \(issue)", "Couldn’t import \(issues.count) items. \(issue)")
            }
        }
    }

    func toggleFavorite(_ id: UUID) {
        if let sendAction { sendAction(.toggleFavorite(id)); return }
        guard let i = index(id) else { return }
        items[i].favorite.toggle()
        changed(render: false)
    }

    func rename(_ id: UUID, to title: String) {
        if let sendAction { sendAction(.rename(id,title)); return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = index(id) else { return }
        items[i].title = name
        changed(render: false)
    }

    func setCollection(_ name: String, for id: UUID) {
        if let sendAction { sendAction(.collection(name,id)); return }
        guard let i = index(id) else { return }
        items[i].collection = name.trimmingCharacters(in: .whitespacesAndNewlines)
        changed(render: false)
    }

    func togglePlaylist(_ id: UUID) {
        if let sendAction { sendAction(.togglePlaylist(id)); return }
        if playlist.contains(id) { playlist.removeAll { $0 == id } }
        else if index(id) != nil { playlist.append(id) }
        changed(render: false)
    }

    func setPlaylist(_ ids: [UUID]) {
        if let sendAction { sendAction(.playlist(ids)); return }
        let eligible = Set(items.map(\.id))
        var used: Set<UUID> = []
        playlist = ids.filter { eligible.contains($0) && used.insert($0).inserted }
        changed(render: false)
    }

    func reveal(_ id: UUID) {
        guard let i = index(id), items[i].url.isFileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([items[i].url])
    }

    func relink(_ id: UUID) {
        guard index(id) != nil, !isImporting, !readOnly else { return }
        let picker = panel(multiple: false)
        picker.prompt = L("다시 연결", "Relink")
        guard picker.runModal() == .OK, let url = picker.url else { return }
        if let sendAction { sendAction(.relink(id, url)); return }
        replaceSource(id, with: url)
    }

    private func replaceSource(_ id: UUID, with url: URL) {
        guard let i = index(id), !isImporting, !readOnly else { return }
        let item = items[i]
        isImporting = true
        Task {
            defer { isImporting = false; onIdle?() }
            do {
                let data = try await store.prepare(url, copy: false, id: id)
                guard let position = index(id) else { return }
                guard item.kind == data.kind else {
                    statusText = L("원본과 같은 형식의 파일을 선택하세요.", "Choose a file of the same type as the original.")
                    return
                }
                items[position].url = data.url
                items[position].readAccessRoot = data.readAccessRoot
                items[position].copied = false
                items[position].workshopID = nil
                items[position].importedFromWorkshop = nil
                ThumbnailCache.invalidate(id)
                engine.retry("")
                statusText = ""
                changed()
                flush()
                if item.copied && !dirty { try await store.removeCopy(id: id) }
            } catch { statusText = error.localizedDescription }
        }
    }

    func remove(_ id: UUID, confirmed: Bool = false) {
        guard let i = index(id), !readOnly else { return }
        let item = items[i]
        if item.copied && !confirmed {
            let alert = NSAlert()
            alert.messageText = L("‘\(item.title)’ 항목을 제거할까요?", "Remove “\(item.title)”?")
            alert.informativeText = L(
                "앱에서 관리하는 사본도 삭제합니다. 가져올 때 선택한 원본은 유지됩니다.",
                "This also deletes the copy in Wallplayer. Your original file will be kept."
            )
            alert.addButton(withTitle: L("취소", "Cancel"))
            alert.addButton(withTitle: L("제거", "Remove"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        if let sendAction { sendAction(.remove(id)); return }
        if selectedID == id { selectedID = nil }
        items.removeAll { $0.id == id }
        playlist.removeAll { $0 == id }
        assignments = assignments.filter { $0.value != id }
        if defaultWallpaper == id { defaultWallpaper = nil }
        if safeMode && assignments.isEmpty { safeMode = false; disk.stable() }
        ThumbnailCache.invalidate(id)
        updateCurrent()
        changed()
        flush()
        if item.copied && !dirty {
            writes += 1
            Task {
                defer { writes -= 1; onIdle?() }
                do { try await store.removeCopy(id: id) }
                catch { statusText = L("사본을 제거할 수 없습니다.", "Couldn’t delete the copy.") + " " + error.localizedDescription }
            }
        }
    }

    // Bounded hot lookups avoid both a full UUID map and a library scan on each
    // slider tick. Revalidate an index because the collection may be reordered.
    private var hotIndices: [UUID: Int] = [:]
    private func index(_ id: UUID) -> Int? {
        if let i = hotIndices[id], items.indices.contains(i), items[i].id == id { return i }
        let i = items.firstIndex { $0.id == id }
        if hotIndices.count >= 16 { hotIndices.removeAll(keepingCapacity: true) }
        hotIndices[id] = i
        return i
    }

    struct YouTubeRequest: Identifiable {
        let id = UUID()
        let itemID: UUID?
        let display: String
    }
    @Published var pendingYouTube: YouTubeRequest?

    func needsConsent(_ item: Wallpaper) -> Bool {
        !preferences.youtubeAllowed && item.kind == .web && YouTubeVideo.isYouTube(item.url)
    }

    var waitingForConsent: Bool {
        guard !preferences.youtubeAllowed else { return false }
        return displays.contains { display in
            guard let id = assignments[display.id], let item = wallpaper(for: id) else { return false }
            return needsConsent(item)
        }
    }

    func acceptYouTube(_ request: YouTubeRequest) {
        pendingYouTube = nil
        preferences.youtubeAllowed = true
        if let id = request.itemID, let item = wallpaper(for: id), item.kind == .web,
           YouTubeVideo.isYouTube(item.url),
           request.display.isEmpty || displays.contains(where: { $0.id == request.display }) {
            apply(id, to: request.display)
        }
    }

    func apply(_ id: UUID, to displayID: String = "") {
        guard let i = index(id) else { return }
        if needsConsent(items[i]) {
            if let openPanel, sendAction == nil {
                // The menu-bar process delegates consent to the library window.
                selectedID = id
                openPanel(.youTube(id, displayID))
            } else {
                if sendAction == nil {
                    selectedID = id
                    showLibrary()
                }
                pendingYouTube = YouTubeRequest(itemID: id, display: displayID)
            }
            return
        }
        if let sendAction { sendAction(.apply(id,displayID)); return }
        guard !items[i].isMissing else {
            statusText = L(
                "‘\(items[i].title)’ 원본을 찾을 수 없습니다. 다시 연결해 주세요.",
                "Can’t find the original for “\(items[i].title)”. Relink it to continue."
            )
            return
        }
        statusText = ""
        safeMode = false
        engine.retry(displayID)
        if displayID.isEmpty {
            defaultWallpaper = id
            assignments = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, id) })
        } else {
            defaultWallpaper = nil
            assignments[displayID] = id
        }
        paused = false
        items[i].lastUsed = Date()
        updateCurrent()
        changed()
        scheduleRotation()
    }

    func clear(_ displayID: String = "") {
        if let sendAction { sendAction(.clear(displayID)); return }
        defaultWallpaper = nil
        if displayID.isEmpty { assignments.removeAll() }
        else { assignments[displayID] = nil }
        if assignments.isEmpty {
            paused = false
            if safeMode { disk.stable() }
            safeMode = false
        }
        statusText = ""
        updateCurrent()
        changed()
    }

    func settings(for id: UUID, displayID: String) -> PlaybackSettings {
        guard let i = index(id) else { return PlaybackSettings() }
        return items[i].displaySettings[displayID] ?? items[i].settings
    }

    func updateSettings(_ settings: PlaybackSettings, for id: UUID, displayID: String) {
        guard let i = index(id) else { return }
        if displayID.isEmpty {
            var item = items[i]
            item.settings = settings
            item.displaySettings.removeAll()
            items[i] = item
        } else { items[i].displaySettings[displayID] = settings }
        if let sendAction { sendAction(.settings(settings,id,displayID)); return }
        if assignments.values.contains(id) {
            if engine.hasFailure { statusText = "" }
            engine.retry(displayID)
        }
        changed()
    }

    func resetSettings(for id: UUID, displayID: String) {
        if let sendAction { sendAction(.reset(id,displayID)); return }
        guard let i = index(id) else { return }
        if displayID.isEmpty {
            var defaults = PlaybackSettings()
            let item = items[i]
            if item.kind == .web, item.url.isFileURL {
                // Resetting playback controls must not silently grant network access.
                defaults.allowNetwork = !item.isWorkshopProject && item.settings.allowNetwork &&
                    item.displaySettings.values.allSatisfy(\.allowNetwork)
            }
            updateSettings(defaults, for: id, displayID: "")
        } else {
            items[i].displaySettings[displayID] = nil
            statusText = ""
            engine.retry(displayID)
            changed()
        }
    }

    func togglePause() {
        if let sendAction { sendAction(.pause); return }
        paused.toggle()
        if !paused { engine.retry("") }
        changed()
    }
    func toggleMute() {
        if let sendAction { sendAction(.mute); return }
        preferences.masterMuted.toggle()
    }
    func selectLanguage(_ language: AppLanguage) {
        guard language != AppLanguage.current else { return }
        language.activate()
        onLanguageChange?()
        sendAction?(.language(language))
    }
    func next() {
        if let sendAction { sendAction(.next); return }
        advance()
    }
    func previous() {
        if let sendAction { sendAction(.previous); return }
        advance(backwards: true)
    }
    func randomize() {
        if let sendAction { sendAction(.random); return }
        advance(random: true)
    }

    private func advance(backwards: Bool = false, random: Bool = false) {
        if let id = candidate(after: currentID, backwards: backwards, random: random) {
            apply(id, to: targetDisplayID)
        }
    }

    private func candidate(after current: UUID?, backwards: Bool, random: Bool) -> UUID? {
        let ids = playlist.isEmpty ? items.map(\.id) : playlist
        var next = Rotation.choose(ids, current: current, backwards: backwards, random: random)
        // Check the path only for a candidate. Scanning a library on a network disk is expensive.
        for _ in ids.indices {
            guard let id = next else { return nil }
            if let i = index(id), !needsConsent(items[i]), !items[i].isMissing { return id }
            next = Rotation.choose(ids, current: id, backwards: backwards, random: false)
        }
        return nil
    }

    private func rotateAssignedScreens() {
        guard !paused, !safeMode, !engine.power.lockedOrAsleep else { return }
        if let common = defaultWallpaper {
            guard !automaticallyPaused || engine.hasFailure else { return }
            if let id = candidate(after: common, backwards: false, random: preferences.shuffle),
               id != common { apply(id) }
        } else {
            for display in displays {
                guard let old = assignments[display.id], engine.canRotate(display.id),
                      let id = candidate(after: old, backwards: false, random: preferences.shuffle),
                      id != old else { continue }
                apply(id, to: display.id)
            }
        }
    }

    private func scheduleRotation() {
        rotation?.invalidate()
        rotation = nil
        guard preferences.playlistEnabled else { return }
        let interval = TimeInterval(max(1, preferences.playlistMinutes)) * 60
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rotateAssignedScreens()
            }
        }
        t.tolerance = min(interval * 0.05, 5)
        RunLoop.main.add(t, forMode: .common)
        rotation = t
    }

    func refreshLogin() {
        let status = SMAppService.mainApp.status
        if loginStatus != status { loginStatus = status }
    }

    func setLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        refreshLogin()
        if enabled && loginApprovalRequired {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        guard enabled != loginEnabled else { return }
        do {
            if enabled { try service.register() }
            else { try service.unregister() }
        } catch {
            refreshLogin()
            if loginApprovalRequired {
                SMAppService.openSystemSettingsLoginItems()
                return
            }
            guard enabled != loginEnabled else { return }
            let issue = error as NSError
            let alert = NSAlert()
            alert.messageText = L("로그인 항목을 변경할 수 없습니다", "Couldn’t Change Login Item")
            alert.informativeText = "\(issue.localizedDescription)\n\n\(issue.domain) (\(issue.code))"
            alert.addButton(withTitle: L("확인", "OK"))
            alert.addButton(withTitle: L("로그인 항목 열기…", "Open Login Items…"))
            if alert.runModal() == .alertSecondButtonReturn { SMAppService.openSystemSettingsLoginItems() }
            return
        }
        refreshLogin()
        if enabled && loginApprovalRequired { SMAppService.openSystemSettingsLoginItems() }
    }

    func refreshStorage() { Task { managedBytes = await store.managedBytes() } }
    func clearCache() {
        ThumbnailCache.clear()
        sendAction?(.clearCache)
    }
}


extension AppModel {
    func snapshot(_ serial: Int) -> ManagerSnapshot {
        let state = LibraryState(preferences: preferences, items: items, assignments: assignments,
                                 defaultWallpaper: defaultWallpaper, playlist: playlist, paused: paused)
        return ManagerSnapshot(state: state, displays: displays, target: targetDisplayID,
                               selection: selectedID, status: statusText, importing: isImporting,
                               audioAvailable: audioMonitoringSupported, recovery: safeMode, acknowledged: serial)
    }

    func receive(_ snapshot: ManagerSnapshot) {
        mirroring = true
        defer { mirroring = false }
        let state = snapshot.state
        if preferences != state.preferences { preferences = state.preferences }
        if defaultWallpaper != state.defaultWallpaper { defaultWallpaper = state.defaultWallpaper }
        if items != state.items { items = state.items }
        if assignments != state.assignments { assignments = state.assignments }
        if displays != snapshot.displays { displays = snapshot.displays }
        if targetDisplayID != snapshot.target { targetDisplayID = snapshot.target }
        if selectedID != snapshot.selection { selectedID = snapshot.selection }
        if playlist != state.playlist { playlist = state.playlist }
        if paused != state.paused { paused = state.paused }
        if isImporting != snapshot.importing { isImporting = snapshot.importing }
        if statusText != snapshot.status { statusText = snapshot.status }
        if audioMonitoringSupported != snapshot.audioAvailable { audioMonitoringSupported = snapshot.audioAvailable }
        safeMode = snapshot.recovery
        updateCurrent()
    }

    func process(_ action: ManagerAction) {
        switch action {
        case .preferences(let value): preferences = value
        case .language(let language): selectLanguage(language)
        case .target(let key): targetDisplayID = key
        case .selected(let id): selectedID = id
        case .toggleFavorite(let id): toggleFavorite(id)
        case .collection(let name, let id): setCollection(name, for: id)
        case .rename(let id, let title): rename(id, to: title)
        case .togglePlaylist(let id): togglePlaylist(id)
        case .playlist(let ids): setPlaylist(ids)
        case .apply(let id, let key): apply(id, to: key)
        case .clear(let key): clear(key)
        case .pause: togglePause()
        case .mute: toggleMute()
        case .next: next()
        case .previous: previous()
        case .random: randomize()
        case .settings(let value, let id, let key): updateSettings(value, for: id, displayID: key)
        case .reset(let id, let key): resetSettings(for: id, displayID: key)
        case .importURLs(let urls): importURLs(urls)
        case .importWorkshop(let folders, let display): importWorkshopFolders(folders, display: display)
        case .applySteamMedia(let id, let display): applySteamMedia(id: id, display: display)
        case .relink(let id, let url): replaceSource(id, with: url)
        case .remove(let id): remove(id, confirmed: true)
        case .clearCache: clearCache()
        case .onboarded: markOnboarded()
        case .quit: NSApp.terminate(nil)
        }
    }
}

struct WorkshopRequest: Identifiable {
    let id = UUID()
    let url: URL?

    /// Submitting a normal library search, including a numeric title, stays local.
    static func searchLink(_ search: String) -> URL? {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = SteamWorkshop.itemID(from: text), id != text else { return nil }
        return URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=" + id)
    }

    static func destination(for url: URL) -> URL? {
        guard url.isFileURL else {
            return SteamWorkshop.itemID(from: url.absoluteString) == nil ? nil : url
        }
        let parent = url.deletingLastPathComponent()
        if url.lastPathComponent.lowercased() == "project.json" { return parent }
        if url.path.lowercased().hasSuffix("/workshop/content/431960") { return url }
        if parent.lastPathComponent == "431960", SteamWorkshop.itemID(from: url.lastPathComponent) != nil { return url }
        return nil
    }
}

extension AppModel {
    func openWorkshop(_ url: URL? = nil) {
        guard !isImporting, !isDownloading, !readOnly, !stopped else { return }
        showLibrary()
        workshopRequest = WorkshopRequest(url: url)
    }

    func importWorkshop(_ items: [WorkshopItem], applyFirst: Bool) {
        guard !isImporting, !readOnly, !stopped, !items.isEmpty else { return }
        var seen: Set<String> = []
        var folders: [URL] = []
        for item in items {
            guard item.source != nil, item.kind != nil, item.folder.isFileURL else { return }
            if seen.insert(item.folder.path).inserted { folders.append(item.folder) }
        }
        let display = applyFirst ? targetDisplayID : nil
        workshopRequest = nil
        if let sendAction { sendAction(.importWorkshop(folders, display)); return }
        importWorkshopFolders(folders, display: display)
    }

    /// One-click download & apply is limited to passive media. Web projects
    /// always require a second, explicit decision after their type is known.
    func applySteamMedia(id: String, display: String) {
        guard SteamWorkshop.itemID(from: id) == id, !readOnly, !stopped, !isImporting else { return }
        workshopRequest = nil
        if let sendAction { sendAction(.applySteamMedia(id, display)); return }
        let folder = SteamCMD(base: disk.root).content.appendingPathComponent(id, isDirectory: true)
        importWorkshopFolders([folder], display: display, mediaOnly: true)
    }

    private func importWorkshopFolders(_ folders: [URL], display: String?, mediaOnly: Bool = false) {
        guard !isImporting, !readOnly, !stopped, !folders.isEmpty else { return }
        isImporting = true
        statusText = ""
        let copy = preferences.copyOnImport
        Task {
            defer { isImporting = false; onIdle?() }
            let result = await store.prepareWorkshop(folders, copy: copy, existing: items, mediaOnly: mediaOnly)
            if !result.added.isEmpty {
                items.append(contentsOf: result.added)
                changed(render: false)
            }
            if let id = result.selection, index(id) != nil { selectedID = id }
            // Never substitute a different wallpaper or display if the original disappeared.
            if let id = result.first, let display, index(id) != nil {
                if displays.contains(where: { display.isEmpty || $0.id == display }) {
                    apply(id, to: display)
                } else {
                    statusText = L("선택한 디스플레이가 연결되어 있지 않습니다.", "The selected display is disconnected.")
                }
            }
            if let issue = result.issue { statusText = issue }
            flush()
        }
    }
}

private struct WorkshopBatch {
    var added: [Wallpaper] = []
    var selection: UUID?
    var first: UUID?
    var issue: String?
}

private extension MediaStore {
    func hasWorkshopManifest(_ folder: URL) -> Bool {
        // The same bounded, local-only reader handles renamed projects and unsupported types.
        (try? SteamWorkshop.project(in: folder)) != nil
    }

    func prepareWorkshop(_ folders: [URL], copy: Bool, existing: [Wallpaper], mediaOnly: Bool) -> WorkshopBatch {
        var batch = WorkshopBatch()
        var byID: [String: Wallpaper] = [:]
        var byPath: [String: Wallpaper] = [:]
        for wallpaper in existing where wallpaper.url.isFileURL {
            if wallpaper.kind == .web {
                // Ordinary websites may allow the network or only grant access to one file.
                // Neither permission set can stand in for a Workshop project.
                guard wallpaper.isWorkshopProject, let root = wallpaper.readAccessRoot,
                      root.path == wallpaper.url.deletingLastPathComponent().path else { continue }
                byPath[root.path] = wallpaper
            } else {
                byPath[wallpaper.url.path] = wallpaper
            }
            if let id = wallpaper.workshopID { byID[id] = wallpaper }
        }
        var seen: Set<String> = []
        for (offset, folder) in folders.enumerated() where seen.insert(folder.path).inserted {
            do {
                // IPC carries no trusted metadata or playback URLs. Reopen the manifest here.
                let project = try SteamWorkshop.project(in: folder)
                guard let source = project.source, let kind = project.kind else {
                    batch.issue = project.reason ?? L("지원하지 않는 프로젝트입니다.", "Unsupported project.")
                    continue
                }
                guard !mediaOnly || kind == .video || kind == .gif else {
                    batch.issue = L("웹 프로젝트를 먼저 확인하세요.", "Review the web project before applying it.")
                    continue
                }
                let number = SteamWorkshop.itemID(from: project.id) == project.id ? project.id : nil
                let path = source.resolvingSymlinksInPath().standardizedFileURL.path
                let id: UUID
                if let match = number.flatMap({ byID[$0] }) ?? byPath[path], match.kind == kind,
                   kind != .web || match.workshopID == number, !match.isMissing {
                    id = match.id
                } else {
                    id = UUID()
                    let data = try prepare(source, copy: copy, id: id)
                    guard data.kind == kind, kind != .web || data.url.lastPathComponent.lowercased() == "index.html" else {
                        if data.copied { try removeCopy(id: id) }
                        batch.issue = L("프로젝트 파일이 변경되었습니다.", "The project files changed.")
                        continue
                    }
                    var item = Wallpaper(id: id, title: project.title, kind: kind, url: data.url,
                                         readAccessRoot: data.readAccessRoot, copied: data.copied, workshopID: number)
                    if number == nil { item.importedFromWorkshop = true }
                    if kind == .web { item.settings.allowNetwork = false }
                    batch.added.append(item)
                    byPath[path] = item
                    if let number { byID[number] = item }
                }
                if batch.selection == nil { batch.selection = id }
                if offset == 0 { batch.first = id }
            } catch { batch.issue = error.localizedDescription }
        }
        return batch
    }
}
