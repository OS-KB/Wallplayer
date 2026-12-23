import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Pasting or dropping a link is local. A separate click starts a Steam download.
struct WorkshopView: View {
    @ObservedObject var model: AppModel
    @ViewState private var root: URL
    @ViewState private var query: String
    @ViewState private var revision = 0
    @ViewState private var completed: Lookup?
    @ViewState private var items: [WorkshopItem] = []
    @ViewState private var selection = Set<String>()
    @ViewState private var failure: String?
    @ViewState private var notice: String?
    @ViewState private var choosing = false
    @ViewState private var dropping = false
    @ViewState private var connection: DownloadPlan?
    @ViewState private var step: SteamCMD.Step?
    @ViewState private var reconnect = false

    private struct DownloadPlan: Identifiable {
        let id: String
        let apply: Bool
        let display: String
    }

    init(model: AppModel, url: URL?) {
        self.model = model
        if let url, url.isFileURL {
            _root = ViewState(initialValue: url)
            _query = ViewState(initialValue: "")
        } else {
            _root = ViewState(initialValue: SteamWorkshop.defaultRoot)
            _query = ViewState(initialValue: url?.absoluteString ?? "")
        }
    }

    /// A title search only filters the current results. Changing the ID or folder
    /// starts a new, cancellable lookup, including after a manual refresh.
    private struct Lookup: Equatable, Sendable {
        let root: URL
        let id: String?
        let invalidLink: Bool
        let revision: Int
    }

    private var text: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var lookup: Lookup {
        let term = text
        let id = SteamWorkshop.itemID(from: term)
        let invalidLink = id == nil && (term.contains("://") || term.lowercased().hasPrefix("steamcommunity.com/")
                                      || term.lowercased().hasPrefix("www.steamcommunity.com/"))
        return Lookup(root: root, id: id, invalidLink: invalidLink, revision: revision)
    }

    var body: some View {
        let request = lookup
        let results = filtered(request)
        let chosen = results.filter { $0.source != nil && selection.contains($0.id) }
        VStack(alignment: .leading, spacing: 16) {
            Group {
                heading
                search
                location
            }.disabled(model.isDownloading)
            if let notice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
            }
            contents(request, results)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            actions(chosen, id: results.isEmpty && completed == request ? request.id : nil)
        }
        .padding(24)
        .frame(width: 604, height: 486)
        .interactiveDismissDisabled(model.isDownloading)
        .onDisappear { model.steamTask?.cancel() }
        .sheet(item: $connection) { plan in
            SteamConnection(onCancel: { connection = nil }, onConnect: { name in
                connection = nil
                start(plan, account: name)
            })
        }
        .task(id: request) { await scan(request) }
        .onChange(of: query) { _, _ in
            selection.removeAll()
            notice = nil
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder, .json]) { result in
            switch result {
            case .success(let url): choose(url)
            case .failure(let error): notice = error.localizedDescription
            }
        }
        .dropDestination(for: URL.self, action: { urls, _ in
            guard !model.isDownloading, let url = urls.first else { return false }
            guard urls.count == 1 else {
                notice = L("한 번에 폴더나 링크 하나를 드래그하세요.", "Drop one folder or link at a time.")
                return false
            }
            if url.isFileURL {
                choose(url)
            } else {
                query = url.absoluteString
                reload()
            }
            return true
        }, isTargeted: { dropping = $0 })
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Steam 창작마당", "Steam Workshop"))
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    notice = NSWorkspace.shared.open(SteamWorkshop.browseURL)
                        ? nil : L("기본 브라우저를 열 수 없습니다.", "Couldn’t open your default browser.")
                } label: {
                    Label(L("창작마당 열기", "Browse Workshop"), systemImage: "arrow.up.right.square")
                }
                .studioAction()
                .help(L("기본 브라우저에서 Wallpaper Engine 창작마당 열기",
                        "Open the Wallpaper Engine Workshop in your default browser"))
            }
            Text(L("작품 링크를 붙여넣거나 프로젝트 폴더를 끌어오세요. 먼저 이 Mac에 저장된 파일을 찾습니다.",
                   "Paste an item link or drop a project folder. Wallplayer checks this Mac first."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var location: some View {
        HStack(spacing: 10) {
            Label(root == SteamWorkshop.defaultRoot
                  ? L("이 Mac의 프로젝트", "Projects on this Mac")
                  : root.lastPathComponent, systemImage: "folder")
                .lineLimit(1)
                .truncationMode(.middle)
                .help(root.path)
            Spacer()
            Button(L("폴더 또는 프로젝트 선택…", "Choose Folder or Project…")) { choosing = true }
                .studioAction()
                .help(L("Steam 보관함, 프로젝트 폴더 또는 project.json 선택",
                        "Choose a Steam library, project folder, or project.json"))
            Button(action: reload) {
                Label(L("다시 찾기", "Refresh"), systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .help(L("이 폴더 다시 검색", "Scan this folder again"))
            .studioAction()
        }
    }

    private var search: some View {
        HStack {
            TextField(L("창작마당 링크, 작품 ID 또는 제목", "Workshop link, item ID, or title"), text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .onSubmit { reload() }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Label(L("검색 지우기", "Clear Search"), systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(L("검색 지우기", "Clear Search"))
            }
        }
    }

    @ViewBuilder private func contents(_ request: Lookup, _ results: [WorkshopItem]) -> some View {
        if let step {
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(step.title).font(.headline)
                if step == .signIn {
                    Text(L("로그인 후 여기로 돌아오세요. 취소하려면 터미널 창도 닫아 주세요.",
                           "Come back here after sign-in. If you cancel, close the sign-in window too."))
                        .foregroundStyle(.secondary)
                }
            }.multilineTextAlignment(.center)
        } else if dropping {
            Label(L("폴더나 링크를 여기에 놓으세요", "Drop a folder or link here"), systemImage: "square.and.arrow.down")
                .font(.headline).foregroundStyle(.tint)
        } else if request.invalidLink {
            empty(L("창작마당 항목 링크가 필요합니다", "Invalid Workshop Link"),
                  L("Steam 창작마당의 개별 항목 링크나 숫자 ID를 입력하세요.",
                    "Enter a Steam Workshop item link or numeric ID."))
        } else if completed != request {
            ProgressView(L("이 Mac에서 찾는 중…", "Searching this Mac…"))
                .controlSize(.small)
        } else if let id = request.id, results.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.circle").font(.largeTitle).foregroundStyle(.tint)
                Text(L("창작마당 작품 \(id)", "Workshop item \(id)")).font(.headline)
                Text(notice == nil ? L("이 Mac에 없는 작품입니다. Wallpaper Engine을 보유한 계정으로 Steam에서 다운로드할 수 있습니다.",
                                       "This item isn’t on your Mac. Download it with a Steam account that owns Wallpaper Engine.") :
                                     L("다시 시도하거나 이미 받은 프로젝트 폴더를 선택하세요.",
                                       "Try again or choose an existing project folder."))
                    .foregroundStyle(.secondary).frame(maxWidth: 432)
                Text(L("동영상과 GIF는 바로 적용할 수 있습니다. 웹 작품은 적용 전에 확인합니다.",
                       "Videos and GIFs can play right away. You’ll review web projects first."))
                    .font(.callout).foregroundStyle(.secondary)
                if SteamCMD.local.connected && !reconnect && notice != nil {
                    Button(L("Steam에 다시 로그인…", "Sign In Again…")) {
                        connection = DownloadPlan(id: id, apply: false, display: model.targetDisplayID)
                    }.buttonStyle(.link)
                }
            }.multilineTextAlignment(.center)
        } else if let failure {
            let title = request.root == SteamWorkshop.defaultRoot
                ? L("Steam 기본 폴더에서 읽을 수 없습니다", "Can’t Read the Default Steam Folder")
                : L("프로젝트를 읽을 수 없습니다", "Can’t Read Projects")
            empty(title, failure)
        } else if results.isEmpty {
            if !text.isEmpty {
                empty(L("검색 결과가 없습니다", "No Results"), L("다른 제목을 입력하세요.", "Try another title."))
            } else {
                empty(L("저장된 프로젝트가 없습니다", "No Local Projects"),
                      L("위에 작품 링크를 붙여넣거나 내려받은 폴더를 선택하세요.",
                        "Paste a Workshop link above or choose a downloaded project."))
            }
        } else {
            List(results, selection: $selection) { item in
                WorkshopRow(item: item)
                    .selectionDisabled(item.source == nil)
                    .listRowSeparator(.hidden)
                    .tag(item.id)
            }
            .listStyle(.inset)
            .accessibilityLabel(L("저장된 프로젝트", "Local Projects"))
            .help(L("여러 항목을 선택하려면 Command 또는 Shift를 누른 채 클릭하세요.",
                    "Command-click or Shift-click to select multiple projects."))
        }
    }

    private func empty(_ title: String, _ explanation: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "folder").font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(explanation).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .multilineTextAlignment(.center)
    }

    private func actions(_ chosen: [WorkshopItem], id: String?) -> some View {
        HStack(spacing: 10) {
            if !chosen.isEmpty {
                Text(L("\(chosen.count)개 선택", "\(chosen.count) selected"))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Button(L("취소", "Cancel")) {
                if let task = model.steamTask { task.cancel() }
                else { model.workshopRequest = nil }
            }
            .keyboardShortcut(.cancelAction)
            .studioAction()
            if !model.isDownloading {
                if let id {
                    let setup = !SteamCMD.local.connected || reconnect
                    Button(setup ? L("다운로드…", "Download…") : L("다운로드", "Download")) {
                        requestDownload(id, apply: false)
                    }
                    .studioAction().disabled(model.isImporting)
                    Button(setup ? L("다운로드 후 적용…", "Download and Apply…") : L("다운로드 후 적용", "Download and Apply")) {
                        requestDownload(id, apply: true)
                    }
                    .studioAction(primary: true).disabled(model.isImporting)
                } else if !chosen.isEmpty {
                    if chosen.count == 1 {
                        Button(L("가져와서 적용", "Import and Apply")) {
                            model.importWorkshop(chosen, applyFirst: true)
                        }.studioAction(primary: true).disabled(model.isImporting)
                    }
                    Button(L("가져오기", "Import")) {
                        model.importWorkshop(chosen, applyFirst: false)
                    }.studioAction(primary: chosen.count > 1).disabled(model.isImporting)
                }
            }
        }
        .controlSize(.large)
    }

    @MainActor private func requestDownload(_ id: String, apply: Bool) {
        let plan = DownloadPlan(id: id, apply: apply, display: model.targetDisplayID)
        if !SteamCMD.local.connected || reconnect { connection = plan }
        else { start(plan, account: nil) }
    }

    @MainActor private func start(_ plan: DownloadPlan, account: String?) {
        let client = SteamCMD.local
        let request = lookup
        guard request.id == plan.id, request == completed, !model.isDownloading else { return }
        notice = nil
        model.beginSteamTask {
            defer { step = nil }
            do {
                if let account {
                    step = .preparing
                    try await client.prepare()
                    try Task.checkCancellation()
                    step = .signIn
                    try await client.signIn(as: account)
                    reconnect = false
                }
                try Task.checkCancellation()
                step = .downloading
                let item = try await client.download(id: plan.id)
                try Task.checkCancellation()
                guard request == lookup, item.id == plan.id else { return }
                failure = nil
                items = [item]
                selection = item.source == nil ? [] : [item.id]
                if plan.apply, item.kind == .video || item.kind == .gif, !model.isImporting {
                    model.applySteamMedia(id: item.id, display: plan.display)
                } else if item.kind == .web {
                    notice = L("웹 프로젝트입니다. 출처를 신뢰할 때만 적용하세요. 인터넷 연결은 기본적으로 꺼져 있습니다.",
                               "This is a web project. Only apply it if you trust the creator. Internet access starts off.")
                }
            } catch {
                guard !Task.isCancelled, request == lookup else { return }
                if error as? SteamCMD.Failure == .signIn { reconnect = true }
                notice = error.localizedDescription
            }
        }
    }

    private func choose(_ folder: URL) {
        root = folder
        // A pasted ID should still locate its item when the user switches libraries.
        if SteamWorkshop.itemID(from: text) == nil { query = "" }
        reload()
    }

    private func reload() {
        notice = nil
        revision &+= 1
    }

    private func filtered(_ request: Lookup) -> [WorkshopItem] {
        guard request == completed, failure == nil, !request.invalidLink else { return [] }
        let term = text
        if request.id != nil || term.isEmpty { return items }
        return items.filter { $0.title.localizedStandardContains(term) }
    }

    @MainActor private func scan(_ request: Lookup) async {
        guard !Task.isCancelled, request == lookup, !request.invalidLink else { return }
        completed = nil
        selection.removeAll()
        items = []
        failure = nil
        do {
            if request.id != nil { try await Task.sleep(for: .milliseconds(180)) }
            try Task.checkCancellation()
            let job = Task.detached(priority: .userInitiated) {
                try SteamCMD.local.localProjects(root: request.root, id: request.id)
            }
            let found = try await withTaskCancellationHandler {
                try await job.value
            } onCancel: {
                job.cancel()
            }
            guard !Task.isCancelled, request == lookup else { return }
            items = found
            if found.count == 1, let only = found.first, only.source != nil {
                selection.insert(only.id)
            }
        } catch {
            guard !Task.isCancelled, request == lookup else { return }
            failure = error.localizedDescription
        }
        completed = request
    }
}

private struct WorkshopRow: View {
    let item: WorkshopItem

    private var symbol: String {
        switch item.kind {
        case .video: "film"
        case .gif: "photo.stack"
        case .web: "chevron.left.forwardslash.chevron.right"
        case nil: "exclamationmark.triangle"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.headline).lineLimit(1).truncationMode(.middle)
                if let reason = item.reason {
                    Text(reason).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(item.folder.lastPathComponent)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if item.source == nil {
                Text(L("지원 안 함", "Unsupported")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .help(item.reason ?? item.folder.path)
    }
}

struct SteamConnection: View {
    let onCancel: () -> Void
    let onConnect: (String) -> Void
    @ViewState private var name = SteamCMD.local.accountName ?? ""
    private var account: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(L("Steam 연결", "Connect to Steam"), systemImage: "arrow.down.circle")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(L("Wallpaper Engine을 보유한 계정이 필요합니다. 계속하면 Valve에서 SteamCMD를 받아 서명을 확인하고 터미널에서 실행합니다.",
                   "Use the Steam account that owns Wallpaper Engine. Wallplayer will download SteamCMD from Valve, verify its signature, and open it in Terminal."))
            VStack(alignment: .leading, spacing: 7) {
                Text(L("Steam 계정 이름", "Steam account name")).font(.headline)
                TextField(L("로그인할 때 쓰는 이름", "The name you sign in with"), text: $name)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .accessibilityLabel(L("Steam 계정 이름", "Steam account name"))
            }
            Label {
                Text(L("비밀번호와 Steam Guard 코드는 터미널의 SteamCMD에만 입력하세요. Wallplayer는 계정 이름만 기억하고 로그인 정보는 SteamCMD가 이 Mac에서 관리합니다.",
                       "Enter your password and Steam Guard code only in SteamCMD in Terminal. Wallplayer remembers your account name. SteamCMD manages the session on this Mac."))
            } icon: { Image(systemName: "lock.shield").foregroundStyle(.tint) }
            Text(L("설정 → 개인정보 보호에서 SteamCMD와 로그인 정보를 제거할 수 있습니다.",
                   "Remove SteamCMD and its sign-in data in Settings → Privacy."))
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L("취소", "Cancel"), action: onCancel).keyboardShortcut(.cancelAction).studioAction()
                Button(L("터미널에서 계속", "Continue in Terminal")) { onConnect(account) }
                    .keyboardShortcut(.defaultAction).studioAction(primary: true)
                    .disabled(!SteamCMD.validAccountName(account))
            }.controlSize(.large)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24).frame(width: 480)
    }
}
