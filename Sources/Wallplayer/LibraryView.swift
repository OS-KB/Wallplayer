import SwiftUI
import AppKit

/// A web wallpaper may be a local HTML project or a link to a remote source.
enum OnlineWallpaperSource {
    case youTube, website

    init?(_ item: Wallpaper) {
        guard item.kind == .web, let scheme = item.url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        self = YouTubeVideo(url: item.url) != nil ? .youTube : .website
    }

    var title: String { self == .youTube ? L("YouTube · 온라인", "YouTube · Online") : L("웹 · 온라인", "Web · Online") }

    var playbackNote: String {
        switch self {
        case .youTube:
            L("주소만 저장합니다. 바탕화면이 절반 넘게 보이면 YouTube에서 영상을 스트리밍합니다.",
              "Only the link is saved. YouTube starts streaming when more than half the desktop is visible.")
        case .website:
            L("보관함에 주소만 저장하고 재생할 때 인터넷에서 페이지를 불러옵니다.",
              "The library stores only the address. The page loads from the internet during playback.")
        }
    }
}

private enum LibrarySection: Hashable {
    case all, favorites, recent, playlist, video, web, collection(String)

    var title: String {
        switch self {
        case .all: L("모든 배경화면", "All Wallpapers")
        case .favorites: L("즐겨찾기", "Favorites")
        case .recent: L("최근 사용", "Recents")
        case .playlist: L("재생목록", "Playlist")
        case .video: L("동영상 및 GIF", "Videos & GIFs")
        case .web: L("웹", "Web")
        case .collection(let name): name
        }
    }

    var symbol: String {
        switch self {
        case .all: "rectangle.stack"
        case .favorites: "heart"
        case .recent: "clock"
        case .playlist: "list.bullet.rectangle"
        case .video: "film"
        case .web: "globe"
        case .collection: "folder"
        }
    }

    var emptyDescription: String {
        switch self {
        case .all:
            L("동영상이나 웹 폴더를 여기로 드래그하세요.\nYouTube 링크나 웹 주소도 사용할 수 있어요.",
              "Drag a video or web project here.\nYou can also add a YouTube link or a web address.")
        case .favorites: L("배경화면에서 하트를 클릭하면 여기에 표시됩니다.", "Click the heart on a wallpaper to add it to Favorites.")
        case .recent: L("디스플레이에 적용한 배경화면이 최근 사용한 순서로 표시됩니다.", "Wallpapers you’ve applied appear here, most recent first.")
        case .playlist: L("배경화면을 보조 클릭하고 ‘재생목록에 추가’를 선택하세요.", "Right-click a wallpaper and choose “Add to Playlist.”")
        case .video: L("동영상 또는 GIF 파일을 이곳에 드래그하세요.", "Drag a video or GIF here.")
        case .web:
            L("YouTube 동영상이나 웹 페이지 주소를 입력하거나 로컬 HTML 파일 또는 폴더를 추가하세요.",
              "Enter a YouTube or website link, or add an HTML file or folder from your Mac.")
        case .collection: L("배경화면을 보조 클릭하고 컬렉션을 선택하세요.", "Right-click a wallpaper and choose a collection.")
        }
    }
}

// The raw values are existing preference keys. Only their menu titles change with the language.
private enum LibrarySort: String, CaseIterable {
    case added = "추가한 날짜"
    case title = "이름"
    case format = "파일 형식"

    var label: String {
        switch self {
        case .added: L(rawValue, "Date Added")
        case .title: L(rawValue, "Name")
        case .format: L(rawValue, "File Type")
        }
    }
}

private extension Wallpaper {
    var favoriteAction: String {
        favorite ? L("즐겨찾기에서 제거", "Remove from Favorites") : L("즐겨찾기에 추가", "Add to Favorites")
    }

    var formatName: String {
        switch kind {
        case .gif: return "GIF"
        case .video:
            let ext = url.pathExtension
            return ext.isEmpty ? L("동영상", "Video") : ext.uppercased()
        case .web: return OnlineWallpaperSource(self)?.title ?? "HTML"
        }
    }
}

private enum GridSize: String, CaseIterable {
    case small = "작게", medium = "보통", large = "크게"

    var label: String {
        switch self {
        case .small: L(rawValue, "Small")
        case .medium: L(rawValue, "Medium")
        case .large: L(rawValue, "Large")
        }
    }

    var width: CGFloat {
        switch self { case .small: 155; case .medium: 230; case .large: 340 }
    }
}

private enum LibraryEdit { case rename, addToCollection }

/// Keep positions tied to the same immutable, copy-on-write snapshot that produced
/// them. A lazy grid can still request an old cell after an import or removal.
private struct LibraryRows: RandomAccessCollection {
    let items: [Wallpaper]
    let positions: [Int]
    let collections: [String]
    let favoriteCount: Int
    let queued: Set<UUID>
    let selected: Int?

    var visibleSelection: Wallpaper? {
        guard let selected, positions.contains(selected) else { return nil }
        return items[selected]
    }
    var startIndex: Int { positions.startIndex }
    var endIndex: Int { positions.endIndex }
    subscript(index: Int) -> Wallpaper { items[positions[index]] }
}

/// Memoize only the active section and query. Playback and UI updates may publish
/// frequently, but neither changes the order or membership of library sections.
private final class LibraryIndex {
    private var items: [Wallpaper] = []
    private var playlist: [UUID] = []
    private var collections: [String] = []
    private var favoriteCount = 0
    private var queued: Set<UUID> = []
    private var selected: Int?
    private var section: LibrarySection?
    private var sort: LibrarySort = .added
    private var order: [Int] = []
    private var formatNames: [String?] = []
    private var query: String?
    private var matches: [Int] = []

    func rows(items incoming: [Wallpaper], playlist ids: [UUID], selectedID: UUID?,
              section requested: LibrarySection, sort sorting: LibrarySort, search: String) -> LibraryRows {
        if items != incoming {
            let recent = section == .recent
            let changed = !items.elementsEqual(incoming) { a, b in
                a.id == b.id && a.favorite == b.favorite && a.collection == b.collection &&
                (!recent || a.lastUsed == b.lastUsed) && a.title == b.title && a.addedAt == b.addedAt &&
                a.kind == b.kind && a.url == b.url
            }
            items = incoming
            if changed {
                var names = Set<String>()
                favoriteCount = 0
                for item in items {
                    if item.favorite { favoriteCount += 1 }
                    if !item.collection.isEmpty { names.insert(item.collection) }
                }
                collections = names.sorted()
                section = nil
                formatNames = []
            }
        }
        if playlist != ids {
            playlist = ids
            queued = Set(ids)
            if section == .playlist { section = nil }
        }
        if let selectedID {
            if selected.map({ items.indices.contains($0) && items[$0].id == selectedID }) != true {
                selected = items.firstIndex { $0.id == selectedID }
            }
        } else { selected = nil }

        if section != requested || sort != sorting {
            section = requested
            sort = sorting
            order = orderedPositions(in: requested)
            query = nil
        }
        if query != search {
            query = search
            if search.isEmpty {
                matches = order
            } else {
                matches = order.filter { index in
                    let item = items[index]
                    return item.title.localizedStandardContains(search) ||
                        item.collection.localizedStandardContains(search) ||
                        format(at: index).localizedStandardContains(search) ||
                        (item.url.host ?? item.url.lastPathComponent).localizedStandardContains(search)
                }
            }
        }
        return LibraryRows(items: items, positions: matches, collections: collections,
                           favoriteCount: favoriteCount, queued: queued, selected: selected)
    }

    /// Don't parse URLs outside the current collection or repeat work for sort comparisons.
    private func format(at index: Int) -> String {
        if formatNames.isEmpty { formatNames = Array(repeating: nil, count: items.count) }
        if let name = formatNames[index] { return name }
        let name = items[index].formatName
        formatNames[index] = name
        return name
    }

    private func orderedPositions(in section: LibrarySection) -> [Int] {
        var positions: [Int]
        switch section {
        case .all: positions = Array(items.indices)
        case .favorites: positions = items.indices.filter { items[$0].favorite }
        case .recent:
            positions = items.indices.filter { items[$0].lastUsed != nil }
            positions.sort { (items[$0].lastUsed ?? .distantPast) > (items[$1].lastUsed ?? .distantPast) }
            return positions
        case .playlist:
            guard !playlist.isEmpty else { return [] }
            var lookup = [UUID: Int](minimumCapacity: queued.count)
            for index in items.indices where queued.contains(items[index].id) {
                lookup[items[index].id] = index
                if lookup.count == queued.count { break }
            }
            return playlist.compactMap { lookup[$0] }
        case .video: positions = items.indices.filter { items[$0].kind != .web }
        case .web: positions = items.indices.filter { items[$0].kind == .web }
        case .collection(let name): positions = items.indices.filter { items[$0].collection == name }
        }
        positions.sort { a, b in
            if sort == .added && items[a].addedAt != items[b].addedAt {
                return items[a].addedAt > items[b].addedAt
            }
            if sort == .format {
                let first = format(at: a), second = format(at: b)
                if first != second {
                    let order = first.localizedStandardCompare(second)
                    if order != .orderedSame { return order == .orderedAscending }
                }
            }
            return items[a].title.localizedStandardCompare(items[b].title) == .orderedAscending
        }
        return positions
    }
}

/// The library uses the same display target and selection as the inspector and menu bar.
struct LibraryView: View {
    @ObservedObject var model: AppModel
    @Environment(\.studioTheme) private var theme
    @AppStorage("library.tileSize") private var tileSize = GridSize.medium
    @ViewState private var selection: LibrarySection? = .all
    @ViewState private var query = ""
    @ViewState private var inspecting = false
    @ViewState private var dropActive = false
    @ViewState private var editItem: UUID?
    @ViewState private var editAction: LibraryEdit = .rename
    @ViewState private var editText = ""
    @ViewState private var editing = false
    @ViewState private var replacement: [UUID] = []
    @ViewState private var confirmingPlaylist = false
    @ViewState private var index = LibraryIndex()
    @AppStorage("library.sort") private var sorting: LibrarySort = .added

    private var section: LibrarySection { selection ?? .all }
    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var editedName: String { editText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let rows = index.rows(items: model.items, playlist: model.playlist, selectedID: model.selectedID,
                              section: section, sort: sorting, search: search)
        NavigationSplitView {
            sidebar(rows)
                .navigationSplitViewColumnWidth(min: 176, ideal: 210, max: 280)
        } detail: {
            detail(rows)
                .background(theme.canvas.ignoresSafeArea())
                .navigationTitle(section.title)
                .navigationSubtitle(rows.isEmpty ? "" : L("\(rows.count)개", rows.count == 1 ? "1 item" : "\(rows.count) items"))
                .searchable(text: $query, placement: .toolbar, prompt: Text(verbatim: L("검색 또는 Steam 링크", "Search or paste a Steam link")))
                .onSubmit(of: .search) {
                    guard let url = WorkshopRequest.searchLink(search),
                          !model.isImporting, !model.isDownloading else { return }
                    model.openWorkshop(url)
                    if model.workshopRequest != nil { query = "" }
                }
                .toolbar { libraryToolbar(rows) }
        }
        .inspector(isPresented: $inspecting) {
            if let selected = rows.selected {
                let item = rows.items[selected]
                InspectorView(model: model, item: item)
                    // Reset the selected pane when the available tabs change.
                    .id(OnlineWallpaperSource(item) == .youTube)
                    .inspectorColumnWidth(min: 318, ideal: 350, max: 440)
            }
        }
        .sheet(item: $model.workshopRequest) { request in
            WorkshopView(model: model, url: request.url)
        }
        .sheet(item: $model.pendingYouTube) { request in
            RemoteDisclosure(onAgree: { model.acceptYouTube(request) },
                             onCancel: { model.pendingYouTube = nil })
        }
        .onChange(of: selection) { _, _ in
            query = ""
            inspecting = false
        }
        .onChange(of: model.items.count) { oldCount, newCount in
            if newCount > oldCount {
                selection = .all
                query = ""
            }
        }
        .onChange(of: rows.collections) { _, names in
            if case .collection(let name) = section, !names.contains(name) { selection = .all }
        }
        .onChange(of: model.selectedID) { _, id in
            if id == nil { inspecting = false }
        }
        .alert(editAction == .rename ? L("배경화면 이름 변경", "Rename Wallpaper") : L("새로운 컬렉션", "New Collection"),
               isPresented: $editing) {
            TextField(L("이름", "Name"), text: $editText)
            Button(L("취소", "Cancel"), role: .cancel) {}
            Button(editAction == .rename ? L("변경", "Rename") : L("추가", "Add")) {
                guard let id = editItem, !editedName.isEmpty else { return }
                switch editAction {
                case .rename: model.rename(id, to: editedName)
                case .addToCollection: model.setCollection(editedName, for: id)
                }
            }
            .disabled(editedName.isEmpty)
        }
        .confirmationDialog(L("기존 재생목록을 교체할까요?", "Replace the current playlist?"),
                            isPresented: $confirmingPlaylist, titleVisibility: .visible) {
            Button(L("교체", "Replace"), role: .destructive) { savePlaylist(replacement) }
            Button(L("취소", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("현재 표시된 배경화면 \(replacement.count)개로 재생목록을 교체합니다. 보관함의 원본은 유지됩니다.",
                   replacement.count == 1
                       ? "The visible wallpaper will replace your playlist. Your library won’t change."
                       : "These \(replacement.count) wallpapers will replace your playlist. Your library won’t change."))
        }
    }

    private func sidebar(_ rows: LibraryRows) -> some View {
        List(selection: $selection) {
            Section(L("보관함", "Library")) {
                sidebarRow(.all, count: model.items.count)
                sidebarRow(.favorites, count: rows.favoriteCount)
                sidebarRow(.recent)
                sidebarRow(.playlist, count: model.playlist.count)
            }
            Section(L("유형", "Media Types")) {
                sidebarRow(.video)
                sidebarRow(.web)
            }
            if !rows.collections.isEmpty {
                Section(L("컬렉션", "Collections")) {
                    ForEach(rows.collections, id: \.self) { name in
                        sidebarRow(.collection(name))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, alignment: .leading, spacing: 0) {
            WallplayerWordmark(compact: true)
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 4)
        }
        .environment(\.defaultMinListRowHeight, 34)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 16) {
                Button { model.openWorkshop() } label: {
                    Label(L("Steam 창작마당", "Steam Workshop"), systemImage: "square.and.arrow.down")
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help(L("창작마당 배경화면 찾아보기 및 가져오기", "Browse and import Workshop wallpapers"))
                .disabled(model.isImporting)
                Button(action: model.showSettings) {
                    Label(L("설정", "Settings"), systemImage: "gearshape")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("설정 열기", "Open Settings"))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private func sidebarRow(_ tab: LibrarySection, count: Int = 0) -> some View {
        Label(tab.title, systemImage: tab.symbol)
            .lineLimit(1)
            .badge(count)
            .tag(tab)
    }

    private func detail(_ rows: LibraryRows) -> some View {
        VStack(spacing: 0) {
            if model.waitingForConsent {
                HStack {
                    Label(L("YouTube 재생 대기 중", "YouTube needs permission"), systemImage: "play.rectangle")
                    Spacer()
                    Button(L("이용 안내…", "Review Terms…")) {
                        model.pendingYouTube = .init(itemID: nil, display: "")
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
            }
            if section == .playlist && !model.playlist.isEmpty {
                playlistControls
            }
            if rows.isEmpty {
                // Keep split-view sizing independent of the wrapped text's ideal height.
                GeometryReader { viewport in
                    ScrollView {
                        emptyView
                            .frame(maxWidth: .infinity, minHeight: viewport.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                LibraryGrid(model: model, rows: rows, size: tileSize, inspecting: $inspecting) { item, action in
                    editItem = item.id
                    editText = action == .rename ? item.title : ""
                    editAction = action
                    editing = true
                }
            }
            if model.isImporting || !model.statusText.isEmpty {
                HStack {
                    if model.isImporting {
                        ProgressView().controlSize(.small)
                        Text(L("가져오는 중…", "Importing…"))
                    }
                    if !model.statusText.isEmpty {
                        Text(model.statusText).textSelection(.enabled)
                    }
                    Spacer()
                }
                .font(.callout)
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !rows.isEmpty, section != .playlist, !inspecting,
               let item = model.current ?? rows.visibleSelection ?? rows.first {
                PlaybackStrip(model: model, item: item, inspecting: $inspecting)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self, action: { urls, _ in
            guard !urls.isEmpty, !model.isImporting else { return false }
            model.importURLs(urls)
            return true
        }, isTargeted: { dropActive = $0 })
        .overlay {
            if dropActive && !model.isImporting {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.tint, lineWidth: 3)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var emptyView: some View {
        if !search.isEmpty {
            ContentUnavailableView {
                Label(L("검색 결과가 없습니다", "No Results"), systemImage: "magnifyingglass")
            } description: {
                Text(L("다른 이름이나 파일 형식으로 검색해 보세요.", "Try a different name or file type."))
            } actions: {
                Button(L("검색 지우기", "Clear Search")) { query = "" }
            }
        } else if section == .all {
            VStack(spacing: 14) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 52, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                    .padding(.bottom, 6)
                Text(L("첫 배경화면 추가", "Add Your First Wallpaper"))
                    .font(.system(.largeTitle, design: .default, weight: .bold))
                Text(section.emptyDescription)
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { importActions }
                    VStack(spacing: 12) { importActions }
                }
                .padding(.top, 10)
                .controlSize(.large)
                .disabled(model.isImporting)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label(L("\(section.title) 항목이 없습니다", "No Items in \(section.title)"), systemImage: section.symbol)
            } description: {
                Text(section.emptyDescription).frame(maxWidth: 340)
            } actions: {
                if section == .video || section == .web {
                    HStack(spacing: 10) { importActions }.disabled(model.isImporting)
                } else {
                    Button(L("모든 배경화면 보기", "Show All Wallpapers")) { selection = .all }.studioAction()
                }
            }
        }
    }

    @ViewBuilder private var importActions: some View {
        Button(L("파일 또는 폴더 선택…", "Choose Files or Folders…"), systemImage: "folder", action: model.chooseFiles)
            .studioAction(primary: true)
        if section != .video {
            Button(L("웹 주소 추가…", "Add Web Address…"), systemImage: "link", action: model.promptURL)
                .studioAction()
        }
    }

    @ToolbarContentBuilder
    private func libraryToolbar(_ rows: LibraryRows) -> some ToolbarContent {
        ToolbarItemGroup {
            Menu {
                Button(L("파일 또는 폴더 추가…", "Add Files or Folders…"), systemImage: "folder.badge.plus", action: model.chooseFiles)
                Button(L("웹 주소 추가…", "Add Web Address…"), systemImage: "link", action: model.promptURL)
                Button(L("Steam 창작마당…", "Steam Workshop…"), systemImage: "square.and.arrow.down") {
                    model.openWorkshop()
                }
            } label: {
                Label(L("배경화면 추가", "Add Wallpaper"), systemImage: "plus")
            }
            .disabled(model.isImporting)
            .help(L("배경화면 추가", "Add Wallpaper"))

            if (inspecting || rows.isEmpty || section == .playlist) && model.displays.contains(where: { model.assignments[$0.id] != nil }) {
                Button(action: model.togglePause) {
                    Label(model.paused ? L("재생", "Play") : L("일시 정지", "Pause"), systemImage: model.paused ? "play" : "pause")
                }
                .help(model.paused ? L("배경화면 재생", "Play Wallpaper") : L("배경화면 일시 정지", "Pause Wallpaper"))
            }

            if section != .playlist {
                Menu {
                    Picker(L("미리보기 크기", "Thumbnail Size"), selection: $tileSize) {
                        ForEach(GridSize.allCases, id: \.self) { value in Text(value.label).tag(value) }
                    }
                    Divider()
                    if section != .recent {
                        Picker(L("정렬 기준", "Sort By"), selection: $sorting) {
                            ForEach(LibrarySort.allCases, id: \.self) { order in
                                Text(order.label).tag(order)
                            }
                        }
                        .pickerStyle(.inline)
                        Divider()
                    }
                    Button(L("표시된 항목으로 재생목록 만들기", "Create Playlist from Visible Items"), systemImage: "text.badge.plus") {
                        let ids = rows.map(\.id)
                        if model.playlist.isEmpty || model.playlist == ids {
                            savePlaylist(ids)
                        } else {
                            replacement = ids
                            confirmingPlaylist = true
                        }
                    }
                } label: {
                    Label(L("보기 옵션", "View Options"), systemImage: "slider.horizontal.3")
                }
                .disabled(rows.isEmpty)
                .help(L("미리보기 크기, 정렬 및 재생목록", "Thumbnail size, sorting, and playlist"))
            }

            Button { inspecting.toggle() } label: {
                Label(L("배경화면 세부사항", "Wallpaper Details"), systemImage: "sidebar.right")
            }
            .disabled(model.selectedID == nil)
            .help(L("배경화면 세부사항 보기 또는 가리기", "Show or hide wallpaper details"))
        }
    }

    private func savePlaylist(_ ids: [UUID]) {
        model.setPlaylist(ids)
        selection = .playlist
        replacement = []
    }

    private var playlistControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                intervalSwitch.fixedSize()
                Spacer()
                playlistTransport
            }
            VStack(alignment: .leading, spacing: 8) {
                intervalSwitch
                playlistTransport
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    private var intervalSwitch: some View {
        let minutes = model.preferences.playlistMinutes
        return SwitchRow(L("\(minutes)분마다 전환", minutes == 1 ? "Change every minute" : "Change every \(minutes) minutes"),
                      isOn: $model.preferences.playlistEnabled)
    }

    private var playlistTransport: some View {
        HStack {
            SwitchRow(L("임의 재생", "Shuffle"), isOn: $model.preferences.shuffle)
                .fixedSize()
                .padding(.trailing, 8)
            Button(action: model.previous) { Label(L("이전", "Previous"), systemImage: "backward.end") }
                .labelStyle(.iconOnly).help(L("이전 배경화면", "Previous Wallpaper"))
            Button(action: model.next) { Label(L("다음", "Next"), systemImage: "forward.end") }
                .labelStyle(.iconOnly).help(L("다음 배경화면", "Next Wallpaper"))
        }
    }
}

/// Transport floats above the collection with the system glass material. The
/// compact version preserves controls when the sidebar occupies more space.
private struct PlaybackStrip: View {
    @ObservedObject var model: AppModel
    let item: Wallpaper
    @Binding var inspecting: Bool
    private var current: Bool { model.currentID == item.id && !model.needsConsent(item) }
    private var playbackLabel: String {
        if !current { return L("선택한 배경화면", "Selected") }
        return model.paused ? L("일시 정지", "Paused") : L("적용 중", "Applied")
    }
    private var displayTitle: String {
        if model.targetDisplayID.isEmpty {
            if model.displays.count > 1 { return L("모든 디스플레이", "All Displays") }
            return model.displays.first?.name ?? L("디스플레이", "Display")
        }
        return model.displays.first(where: { $0.id == model.targetDisplayID })?.name ?? L("디스플레이", "Display")
    }
    private var displayLabel: String {
        if current {
            let matches = model.displays.filter { model.assignments[$0.id] == item.id }
            if model.targetDisplayID.isEmpty && matches.count == 1 { return matches[0].name }
            if model.targetDisplayID.isEmpty && matches.count < model.displays.count {
                return L("디스플레이 \(matches.count)대", "\(matches.count) Displays")
            }
        }
        return displayTitle
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.selectedID = item.id
                inspecting = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "display")
                        .foregroundStyle(current ? Color(nsColor: .systemBlue) : Color.secondary)
                        .font(.title2.weight(.medium))
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.headline).lineLimit(1).truncationMode(.middle)
                        Text(playbackLabel + " · " + displayLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("세부사항 보기", "Show Details"))
            Spacer(minLength: 2)
            if current {
                if model.items.count > 1 {
                    control(L("이전 배경화면", "Previous Wallpaper"), "backward.end.fill", model.previous)
                }
                control(model.paused ? L("재생", "Play") : L("일시 정지", "Pause"), model.paused ? "play.fill" : "pause.fill", model.togglePause)
                if model.items.count > 1 {
                    control(L("다음 배경화면", "Next Wallpaper"), "forward.end.fill", model.next)
                }
                control(model.preferences.masterMuted ? L("음소거 해제", "Unmute") : L("음소거", "Mute"),
                        model.preferences.masterMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", model.toggleMute)
            } else {
                Button(L("적용", "Apply")) { model.apply(item.id, to: model.targetDisplayID) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(item.isMissing)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: 760, minHeight: 66)
        .studioTransport()
        .frame(maxWidth: .infinity)
    }

    private func control(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.title3.weight(.medium))
                .frame(width: 30, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

private struct LibraryGrid: View {
    @ObservedObject var model: AppModel
    let rows: LibraryRows
    let size: GridSize
    @Binding var inspecting: Bool
    let edit: (Wallpaper, LibraryEdit) -> Void

    var body: some View {
        let activeIDs = Set(model.displays.compactMap { model.assignments[$0.id] })
        let single = rows.count == 1 && model.items.count == 1
        ScrollView {
            if single, let item = rows.first {
                tile(item, activeIDs: activeIDs, large: true)
                    .frame(maxWidth: 760)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 30)
                    .frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: size.width), spacing: 20)], spacing: 26) {
                    ForEach(rows) { item in
                        tile(item, activeIDs: activeIDs, large: false)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 22)
            }
        }
    }

    private func tile(_ item: Wallpaper, activeIDs: Set<UUID>, large: Bool) -> some View {
        LibraryTile(model: model, item: item, active: activeIDs.contains(item.id),
                    selected: model.selectedID == item.id, paused: model.paused,
                    source: OnlineWallpaperSource(item), large: large, inspecting: $inspecting)
            .contextMenu {
                actions(item, queued: rows.queued.contains(item.id), collections: rows.collections)
            }
    }

    @ViewBuilder
    private func actions(_ item: Wallpaper, queued: Bool, collections: [String]) -> some View {
        Button(L("모든 디스플레이에 적용", "Apply to All Displays"), systemImage: "display") { model.apply(item.id) }
        if model.displays.count > 1 {
            Menu(L("디스플레이 선택", "Choose Display")) {
                ForEach(model.displays) { display in
                    Button(display.name) { model.apply(item.id, to: display.id) }
                }
            }
        }
        if item.kind == .video, item.url.isFileURL {
            SaverExportButton(model: model, item: item)
        }
        Button(L("세부사항 보기", "Show Details"), systemImage: "sidebar.right") {
            model.selectedID = item.id
            inspecting = true
        }
        Button(L("이름 변경…", "Rename…"), systemImage: "pencil") { edit(item, .rename) }
        Divider()
        Button(item.favoriteAction, systemImage: "heart") {
            model.toggleFavorite(item.id)
        }
        Button(queued ? L("재생목록에서 제거", "Remove from Playlist") : L("재생목록에 추가", "Add to Playlist"),
               systemImage: "text.badge.plus") {
            model.togglePlaylist(item.id)
        }
        Menu(L("컬렉션으로 이동", "Move to Collection")) {
            Button(L("새로운 컬렉션…", "New Collection…"), systemImage: "folder.badge.plus") { edit(item, .addToCollection) }
            if !collections.isEmpty {
                Divider()
                ForEach(collections, id: \.self) { name in
                    Button(name) { model.setCollection(name, for: item.id) }
                        .disabled(item.collection == name)
                }
            }
            if !item.collection.isEmpty {
                Divider()
                Button(L("컬렉션에서 제거", "Remove from Collection")) { model.setCollection("", for: item.id) }
            }
        }
        Divider()
        if item.url.isFileURL {
            Button(L("Finder에서 보기", "Show in Finder"), systemImage: "folder") { model.reveal(item.id) }
            Button(L("파일 다시 연결…", "Relink File…"), systemImage: "link") { model.relink(item.id) }
        }
        Button(L("보관함에서 제거", "Remove from Library"), systemImage: "trash", role: .destructive) { model.remove(item.id) }
    }
}

/// Hover is local to each visible card. A pointer move never invalidates the
/// entire grid or rebuilds its context menus and playlist membership.
private struct LibraryTile: View {
    let model: AppModel
    let item: Wallpaper
    let active: Bool
    let selected: Bool
    let paused: Bool
    let source: OnlineWallpaperSource?
    let large: Bool
    @Environment(\.studioTheme) private var theme
    @Binding var inspecting: Bool
    @ViewState private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            previewButton
            caption
        }
        .onHover { if item.kind != .web { hovering = $0 } }
        .onDisappear { hovering = false }
    }

    private var previewButton: some View {
        let helpText = L("\(item.title) · 두 번 클릭하여 적용", "\(item.title) · Double-click to apply")
            + (source.map { "\n" + $0.playbackNote } ?? "")
        return Button {
            model.selectedID = item.id
            inspecting = true
        } label: {
            Color.clear
                .aspectRatio(CGFloat(16.0 / 9.0), contentMode: .fit)
                .overlay {
                    ThumbnailView(item: item, hovered: hovering && !paused && !active, large: large)
                }
                .clipShape(RoundedRectangle(cornerRadius: large ? 22 : 14, style: .continuous))
                .overlay {
                    if selected && !large {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color(nsColor: .systemBlue), lineWidth: 2)
                            .padding(-4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityHint(L("배경화면의 세부사항을 엽니다.", "Opens wallpaper details."))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Text(verbatim: L("배경화면 적용", "Apply Wallpaper"))) {
            model.apply(item.id, to: model.targetDisplayID)
        }
        .help(helpText)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            model.apply(item.id, to: model.targetDisplayID)
        })
    }

    private var caption: some View {
        let favoriteTitle = item.favoriteAction
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(large ? .title2.weight(.semibold) : .body.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    if active {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color(nsColor: .systemBlue))
                            .accessibilityLabel(L("적용 중", "Applied"))
                            .help(L("디스플레이에 적용 중", "Applied to a display"))
                    }
                    if let source {
                        Text(source.title).fixedSize().help(source.playbackNote)
                        if source == .website, let host = item.url.host {
                            Text(host).lineLimit(1)
                        }
                    } else {
                        Text(item.formatName)
                        if !item.collection.isEmpty { Text(item.collection).lineLimit(1) }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { model.toggleFavorite(item.id) } label: {
                Label(favoriteTitle, systemImage: item.favorite ? "heart.fill" : "heart")
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .foregroundStyle(item.favorite ? Color(nsColor: .systemBlue) : theme.secondary)
            .font(.title3)
            .help(favoriteTitle)
        }
    }
}
