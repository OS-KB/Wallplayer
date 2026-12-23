import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, playback, lockScreen, sound, menu, privacy, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: L("일반", "General")
        case .appearance: L("외관", "Appearance")
        case .playback: L("재생", "Playback")
        case .lockScreen: L("잠금 화면", "Lock Screen")
        case .sound: L("사운드", "Sound")
        case .menu: L("메뉴 막대", "Menu Bar")
        case .privacy: L("개인정보 보호", "Privacy")
        case .about: L("앱 정보", "About")
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .playback: "play.circle"
        case .lockScreen: "lock.rectangle"
        case .sound: "speaker.wave.2"
        case .menu: "menubar.rectangle"
        case .privacy: "hand.raised"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    let onDone: () -> Void
    @Environment(\.studioTheme) private var theme
    @ViewState private var selected: SettingsPane?
    @ViewState private var document: AppDocument?
    @ViewState private var permissions = false
    @ViewState private var youtube = false
    @ViewState private var removingSteam = false
    @ViewState private var steamNotice: String?

    init(model: AppModel, initialPane: SettingsPane = .general, onDone: @escaping () -> Void) {
        self.model = model
        self.onDone = onDone
        _selected = ViewState(initialValue: initialPane)
    }

    private var pane: SettingsPane { selected ?? .general }

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $selected) { item in
                Label(item.title, systemImage: item.symbol)
                    .imageScale(.large)
                    .tag(item)
            }
            .listStyle(.sidebar)
            .environment(\.defaultMinListRowHeight, 36)
            .navigationSplitViewColumnWidth(min: 184, ideal: 205, max: 240)
            .safeAreaInset(edge: .bottom, alignment: .leading) { signature }
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch pane {
                    case .general: general
                    case .appearance: AppearancePreferences()
                    case .playback: PlaybackPreferences(model: model)
                    case .lockScreen: LockScreenPreferences(model: model)
                    case .sound: SoundPreferences(preferences: $model.preferences, canMonitor: model.audioMonitoringSupported)
                    case .menu: MenuPreferences(preferences: $model.preferences)
                    case .privacy: privacy
                    case .about: about
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .id(pane)
            .scrollBounceBehavior(.basedOnSize)
            .background(theme.canvas.ignoresSafeArea())
            .navigationTitle(pane.title)
        }
        .navigationSplitViewStyle(.balanced)
        .onExitCommand(perform: onDone)
        .sheet(item: $document) { LocalDocumentView(document: $0) }
        .sheet(isPresented: $permissions) { PermissionsGuide() }
        .alert(L("SteamCMD를 제거할까요?", "Remove SteamCMD?"), isPresented: $removingSteam) {
            Button(L("취소", "Cancel"), role: .cancel) {}
            Button(L("휴지통으로 이동", "Move to Trash"), role: .destructive) {
                do {
                    try SteamCMD.local.removeClient()
                    steamNotice = L("SteamCMD와 로그인 정보를 휴지통으로 옮겼습니다.",
                                    "SteamCMD and its sign-in data are in the Trash.")
                } catch { steamNotice = error.localizedDescription }
            }
        } message: {
            Text(L("Wallplayer에서 받은 SteamCMD와 로그인 정보를 휴지통으로 이동합니다. 다운로드한 배경화면과 기존 Steam 앱은 그대로 둡니다.",
                   "Only Wallplayer’s copy of SteamCMD and its sign-in data move to the Trash. Your downloaded wallpapers and desktop Steam app stay in place."))
        }
        .sheet(isPresented: $youtube) {
            RemoteDisclosure(onAgree: {
                model.preferences.youtubeAllowed.toggle()
                youtube = false
            }, onCancel: { youtube = false }, accepted: model.preferences.youtubeAllowed)
        }
    }

    private var signature: some View {
        VStack(alignment: .leading, spacing: 4) {
            WallplayerWordmark(compact: true)
            Text(verbatim: AppIdentity.current.release + "   " + AppIdentity.current.copyright)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 16).padding(.vertical, 18)
    }

    @ViewBuilder private var general: some View {
        PreferenceGroup(L("언어", "Language")) {
            let label = L("앱 언어", "App language")
            LabeledContent(label) {
                Picker(label, selection: Binding(
                    get: { AppLanguage.current }, set: model.selectLanguage
                )) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(verbatim: language.title).tag(language)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.large)
                .fixedSize()
                .accessibilityLabel(label)
                .accessibilityIdentifier("settings.general.language")
            }
        }
        PreferenceGroup(L("앱 실행", "Startup")) {
            SwitchRow(L("로그인 시 열기", "Open at login"), isOn: Binding(
                get: { model.loginEnabled }, set: { model.setLogin($0) }
            ))
            .disabled(model.loginApprovalRequired)
            if model.loginApprovalRequired {
                LabeledContent(L("로그인 항목 승인 필요", "Approval required")) {
                    Button(L("시스템 설정 열기…", "Open System Settings…")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
            }
            let dock = L("Dock 아이콘", "Dock icon")
            LabeledContent(dock) {
                Picker(dock, selection: $model.preferences.dockMode) {
                    Text(L("관리 창을 열 때만 표시", "When the library is open")).tag(DockMode.automatic)
                    Text(L("항상 표시", "Always show")).tag(DockMode.always)
                    Text(L("항상 가리기", "Always hide")).tag(DockMode.hidden)
                }.labelsHidden().fixedSize()
            }
        }
        PreferenceGroup(L("보관함", "Library"), note: model.preferences.copyOnImport
            ? L("새로 추가한 파일의 사본을 이 Mac에 저장합니다.", "New imports are copied to this Mac.")
            : L("원래 위치에서 파일을 재생합니다. 파일을 옮기면 다시 연결해 주세요.", "Files play from their original location. Relink them if you move them.")) {
            SwitchRow(L("가져올 때 보관함에 복사", "Copy files on import"), isOn: $model.preferences.copyOnImport)
            LabeledContent(L("저장된 사본", "Stored copies")) {
                Text(model.managedBytes, format: .byteCount(style: .file))
                    .monospacedDigit().foregroundStyle(.secondary)
                Button(action: model.refreshStorage) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("저장 공간 다시 계산", "Recalculate storage"))
                    .help(L("저장 공간 다시 계산", "Recalculate storage"))
            }
            LabeledContent(L("미리보기 캐시", "Preview cache")) {
                Button(L("캐시 비우기", "Clear Cache"), action: model.clearCache)
            }
        }
        .onAppear { model.refreshStorage() }
        .onChange(of: model.items.count) { _, _ in model.refreshStorage() }
    }

    @ViewBuilder private var privacy: some View {
        HStack(spacing: 14) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 36)).foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(L("내 보관함은 이 Mac에", "Your library stays on this Mac"))
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(L("가입 없이 사용할 수 있고, 사용 통계를 보내지 않습니다.",
                       "No Wallplayer account. No usage tracking.")).foregroundStyle(.secondary)
            }
        }
        PreferenceGroup(L("Mac 접근 권한", "Mac permissions")) {
            LabeledContent(L("손쉬운 사용", "Accessibility")) {
                Text(L("필요 없음", "Not required")).foregroundStyle(.secondary)
                Button(L("권한 안내…", "How it works…")) { permissions = true }
            }
            privacyNote(L("바탕화면이 가려졌는지는 창의 위치와 크기로, 소리가 나는지는 오디오 출력 상태로 확인합니다. 화면이나 소리를 녹화하거나 녹음하지 않습니다.",
                          "Auto-pause checks window positions and sizes. Auto-mute checks whether audio is playing. Wallplayer doesn’t record your screen or audio."))
        }
        PreferenceGroup(L("인터넷 연결", "Internet access")) {
            LabeledContent(L("YouTube 플레이어", "YouTube player")) {
                Text(model.preferences.youtubeAllowed ? L("허용됨", "Allowed") : L("꺼짐", "Off"))
                    .foregroundStyle(.secondary)
                Button(model.preferences.youtubeAllowed ? L("동의 관리…", "Manage Consent…") : L("이용 안내…", "Review Terms…")) { youtube = true }
            }
            privacyNote(L("로컬 동영상과 GIF는 오프라인으로 재생됩니다. 웹 배경화면은 외부 사이트에 연결할 수 있습니다. 작품별 ‘웹 권한’에서 인터넷 연결을 끌 수 있습니다.",
                          "Local videos and GIFs play offline. Web wallpapers may contact other sites. You can turn off internet access in each wallpaper’s Web Permissions."))
            privacyNote(L("창작마당은 기본 브라우저에서 열립니다. 다운로드는 선택 사항이며 SteamCMD가 처리합니다.",
                          "The Workshop opens in your browser. Optional downloads go through SteamCMD."))
            if SteamCMD.local.hasClientFolder {
                LabeledContent("SteamCMD") {
                    Button(L("SteamCMD 제거…", "Remove SteamCMD…")) { removingSteam = true }
                        .disabled(model.isDownloading)
                }
            }
            if let steamNotice { privacyNote(steamNotice) }
        }
        Button(L("개인정보 처리방침 읽기", "Read Privacy Policy"), systemImage: "doc.text") {
            document = .privacy
        }.controlSize(.large).studioAction()
    }

    private func privacyNote(_ value: String) -> some View {
        Text(value).lineSpacing(2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var about: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 82, height: 82).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                WallplayerWordmark()
                Text(verbatim: AppIdentity.current.release + "   " + AppIdentity.current.copyright)
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        PreferenceGroup(AppIdentity.tagline) {
            LabeledContent(L("MIT 라이선스", "MIT License")) {
                Button(L("라이선스 보기…", "View License…")) { document = .license }
            }
            privacyNote(L("저작권과 라이선스 고지를 유지하면 앱을 자유롭게 사용하고 수정하거나 배포할 수 있습니다. 배경화면 저작권은 각 제작자에게 있습니다.",
                          "You can use, change, and share Wallplayer with its copyright and license notices. Wallpapers belong to their creators."))
        }
        PreferenceGroup(L("기술 스택", "Technology")) {
            LabeledContent(L("인터페이스", "Interface"), value: "SwiftUI · AppKit")
            LabeledContent(L("미디어", "Media"), value: "AVFoundation · Core Image · VideoToolbox")
            LabeledContent(L("웹", "Web"), value: "WebKit")
            LabeledContent(L("지원 환경", "Requirements"), value: "Apple silicon · macOS 14+")
        }
    }
}

private struct PreferenceRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 12)
            configuration.content
        }
    }
}

/// Layout only. The system supplies each group's background and every control.
private struct PreferenceGroup<Content: View>: View {
    let title: String
    let note: String?
    let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            GroupBox {
                VStack(alignment: .leading, spacing: 16) { content }
                    .labeledContentStyle(PreferenceRow())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 9)
            }
            if let note {
                Text(note).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct PermissionsGuide: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(L("손쉬운 사용 권한", "Accessibility access"), systemImage: "accessibility")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section(L("권한을 꺼 두셔도 됩니다", "You can leave this off"),
                            L("이 권한은 앱이 다른 앱을 제어할 때 쓰입니다. Wallplayer는 재생하거나 자동으로 일시 정지할 때 이 권한을 요청하지 않습니다.",
                              "Accessibility lets an app control other apps. Wallplayer doesn’t need it to play or pause your wallpaper."))
                    section(L("자동 일시 정지는 어떻게 작동하나요?", "How does auto-pause work?"),
                            L("macOS가 알려 주는 창의 위치와 크기로 배경화면이 가려진 정도를 계산합니다. 창 안의 문서나 메시지는 읽지 않습니다. 설정의 재생 탭에서 일시 정지 조건을 바꿀 수 있습니다.",
                              "macOS shares window positions and sizes. That’s enough to tell when the desktop is covered. Wallplayer doesn’t read your documents or messages. You can adjust the rules in Settings → Playback."))
                    section(L("권한을 확인하려면", "To review access"),
                            L("시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용으로 이동하세요. Wallplayer가 목록에 없어도 정상입니다. 이미 허용했다면 꺼도 계속 사용할 수 있습니다.",
                              "Open System Settings → Privacy & Security → Accessibility. It’s normal for Wallplayer to be absent. If it’s listed, you can switch it off and keep using the app."))
                    section(L("파일을 열 때 보이는 안내", "When you open a file"),
                            L("선택한 동영상이나 프로젝트의 위치에 따라 macOS가 해당 폴더에 대한 접근을 요청할 수 있습니다. 재생할 파일을 읽는 데 필요한 권한입니다.",
                              "Depending on the folder you choose, macOS may ask for file access. That lets Wallplayer read the video or project you selected."))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack {
                Link(L("Apple의 손쉬운 사용 권한 안내", "Apple’s guide to Accessibility access"),
                     destination: URL(string: L("https://support.apple.com/ko-kr/guide/mac-help/mh43185/mac",
                                                "https://support.apple.com/guide/mac-help/mh43185/mac"))!)
                Spacer()
                Button(L("완료", "Done")) { dismiss() }
                    .keyboardShortcut(.cancelAction).studioAction(primary: true)
            }
        }
        .padding(24)
        .frame(width: 520, height: 478)
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(text).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct LockScreenPreferences: View {
    @ObservedObject var model: AppModel
    @AppStorage("lockScreen.videoID") private var choice = ""

    private var movies: [Wallpaper] {
        model.items.filter { $0.kind == .video && $0.url.isFileURL }
    }

    var body: some View {
        let videos = movies
        let current = videos.first { $0.id.uuidString == choice }
            ?? videos.first { $0.id == model.currentID }
            ?? videos.first
        PreferenceGroup(L("잠금 화면에 동영상 표시", "Show a video on the Lock Screen")) {
            if let current {
                let label = L("로컬 동영상", "Local video")
                LabeledContent(label) {
                    Picker(label, selection: Binding(get: { current.id.uuidString }, set: { choice = $0 })) {
                        ForEach(videos) { video in
                            Text(verbatim: video.title).lineLimit(1).tag(video.id.uuidString)
                        }
                    }.labelsHidden().frame(maxWidth: 296)
                }
                if current.isMissing {
                    Text(L("보관함에서 원본 동영상을 다시 연결해 주세요.", "Relink the original video in your library to continue."))
                } else if model.isExporting {
                    ProgressView(L("화면 보호기 만드는 중…", "Creating screen saver…")).controlSize(.small)
                } else {
                    SaverExportButton(model: model, item: current).studioAction(primary: true)
                }
            } else {
                Text(L("먼저 보관함에 MP4, MOV 또는 M4V 파일을 추가하세요.",
                       "Add an MP4, MOV or M4V file to your library first."))
                Button(L("동영상 추가…", "Add Video…"), action: model.chooseFiles)
                    .studioAction(primary: true).disabled(model.isImporting)
            }
            Text(L("무음 사본을 저장한 뒤 Finder에서 .saver 파일을 열어 설치하세요. 시스템 설정에서 ‘화면 보호기’를 검색해 Wallplayer를 선택하세요.",
                   "Save the silent copy, then open the .saver file in Finder to install it. In System Settings, search for Screen Saver and select Wallplayer."))
                .fixedSize(horizontal: false, vertical: true)
            Text(L("잠금 화면과 사용하지 않는 동안 영상이 다른 사람에게 보일 수 있습니다. 시작 시점은 macOS가 관리합니다. 끄려면 다른 화면 보호기를 선택하세요.",
                   "People nearby may see the video when your Mac is locked or idle. macOS controls when it starts. Choose a different screen saver to stop showing it."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        PreferenceGroup(L("데스크탑 재생", "Desktop playback"), note: L(
            "잠금 화면 뒤에서 재생 중이던 로컬 동영상의 시간만 무음으로 계속 흐릅니다. 화면이 꺼지면 멈춥니다. 잠금 화면에 영상을 표시하려면 위의 화면 보호기를 사용하세요.",
            "Keeps a local video moving silently behind the Lock Screen until the display sleeps. To see the video while locked, use the screen saver above.")) {
            SwitchRow(L("잠금 중에도 로컬 동영상 계속 재생", "Keep local video playing while locked"),
                             isOn: $model.preferences.continueVideoWhenLocked)
        }
    }
}

private struct AppearancePreferences: View {
    @AppStorage(StudioTheme.key) private var theme = StudioTheme.initial

    var body: some View {
        let label = L("화면 모드", "Color mode")
        PreferenceGroup(L("Wallplayer 외관", "Wallplayer appearance"), note: L(
            "보관함과 설정 창에만 적용됩니다.",
            "Applies only to the library and settings windows.")) {
            LabeledContent(label) {
                Picker(label, selection: $theme) {
                    ForEach(StudioTheme.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.large)
                .fixedSize()
                .accessibilityLabel(label)
                .accessibilityIdentifier("settings.appearance.colorMode")
            }
        }
    }
}

private struct PlaybackPreferences: View {
    @ObservedObject var model: AppModel

    var body: some View {
        PreferenceGroup(L("자동 전환", "Rotation")) {
            SwitchRow(L("배경화면 자동 전환", "Rotate wallpapers"), isOn: $model.preferences.playlistEnabled)
            if model.preferences.playlistEnabled {
                let label = L("전환 간격", "Change every")
                LabeledContent(label) {
                    Picker(label, selection: $model.preferences.playlistMinutes) {
                        ForEach(Set([1, 5, 10, 15, 30, 60, 120, 240, 360, 720, 1440, model.preferences.playlistMinutes]).sorted(), id: \.self) { minutes in
                            Text(interval(minutes)).tag(minutes)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                SwitchRow(L("임의 재생", "Shuffle"), isOn: $model.preferences.shuffle)
            }
            LabeledContent(model.playlist.isEmpty ? L("보관함 전체", "All wallpapers") : L("재생목록", "Playlist")) {
                let count = model.playlist.isEmpty ? model.items.count : model.playlist.count
                Text(L("\(count)개", "\(count)")).foregroundStyle(.secondary).monospacedDigit()
                Button(L("보관함 열기", "Open Library"), action: model.showLibrary)
            }
        }
        PreferenceGroup(L("자동 일시 정지", "Pause automatically"), note: L(
            "디스플레이나 Mac이 잠자기에 들어가면 재생을 멈춥니다. 잠금 중 재생은 잠금 화면 탭에서 설정하세요.",
            "Playback stops when your Mac or display sleeps. For playback while locked, see Lock Screen.")) {
            SwitchRow(L("다른 앱이 전체 화면일 때", "When an app is in full screen"), isOn: $model.preferences.pauseFullscreen)
            SwitchRow(L("바탕화면이 완전히 가려질 때", "When the desktop is covered"), isOn: $model.preferences.pauseCovered)
            SwitchRow(L("저전력 모드일 때", "In Low Power Mode"), isOn: $model.preferences.pauseLowPower)
            PauseApplications(identifiers: $model.preferences.pauseApps)
        }
        PreferenceGroup(L("배터리", "Battery")) {
            SwitchRow(L("배터리 사용 시 최대 30fps", "Limit playback to 30 fps on battery"), isOn: $model.preferences.limitBattery)
        }
    }

    private func interval(_ minutes: Int) -> String {
        if minutes == 1440 { return L("1일", "1 day") }
        if minutes == 60 { return L("1시간", "1 hour") }
        if minutes.isMultiple(of: 60) { return L("\(minutes / 60)시간", "\(minutes / 60) hours") }
        return L("\(minutes)분", minutes == 1 ? "1 minute" : "\(minutes) minutes")
    }
}

private struct SoundPreferences: View {
    @Binding var preferences: Preferences
    let canMonitor: Bool

    var body: some View {
        PreferenceGroup(L("음량", "Volume")) {
            SwitchRow(L("모든 배경화면 음소거", "Mute all wallpapers"), isOn: $preferences.masterMuted)
            LabeledContent(L("전체 음량", "Master volume")) {
                Slider(value: $preferences.audibleMasterVolume, in: 0...1)
                    .frame(maxWidth: 215)
                    .accessibilityLabel(L("전체 음량", "Master volume"))
                Text(preferences.audibleMasterVolume, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().frame(width: 46, alignment: .trailing)
            }
        }
        PreferenceGroup(L("자동 음소거", "Mute automatically")) {
            SwitchRow(L("다른 앱이 소리를 재생할 때", "When another app plays audio"), isOn: $preferences.muteOtherAudio)
                .disabled(!canMonitor)
            if !canMonitor {
                Text(L("이 Mac에서는 다른 앱의 소리를 감지할 수 없습니다.", "Other apps’ audio activity is unavailable on this Mac."))
                    .foregroundStyle(.secondary)
            }
            SwitchRow(L("다른 앱이 전체 화면일 때", "When an app is in full screen"), isOn: $preferences.muteFullscreen)
        }
        PreferenceGroup(L("재생", "Playback")) {
            SwitchRow(L("주 디스플레이에서만 소리 재생", "Play audio on the main display only"), isOn: $preferences.mainAudioOnly)
            SwitchRow(L("전환 시 음량을 서서히 변경", "Fade audio during transitions"), isOn: $preferences.fadeAudio)
        }
    }
}

private struct MenuPreferences: View {
    @Binding var preferences: Preferences
    var body: some View {
        PreferenceGroup(L("메뉴 막대에 표시", "Show in the menu bar"), note: L(
            "Option 키를 누른 채 메뉴 막대 아이콘을 클릭하면 재생하거나 일시 정지합니다.",
            "Option-click the menu bar icon to play or pause.")) {
            SwitchRow(L("디스플레이", "Displays"), isOn: $preferences.showDisplays)
            SwitchRow(L("즐겨찾기", "Favorites"), isOn: $preferences.showFavorites)
            SwitchRow(L("최근 사용", "Recently used"), isOn: $preferences.showRecent)
            SwitchRow(L("이전·다음·무작위 배경화면", "Previous, next, and random wallpaper"), isOn: $preferences.showTransport)
        }
    }
}

private struct PauseApplications: View {
    @Binding var identifiers: [String]
    @ViewState private var error: String?

    var body: some View {
        LabeledContent(L("지정한 앱이 실행 중일 때", "While selected apps are running")) {
            Button(L("앱 추가…", "Add Apps…"), systemImage: "plus", action: chooseApplications)
        }
        ForEach(identifiers.sorted(), id: \.self) { identifier in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
            let name = url?.deletingPathExtension().lastPathComponent ?? identifier
            HStack {
                if let url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                }
                Text(name).lineLimit(1).help(identifier)
                Spacer()
                Button { identifiers.removeAll { $0 == identifier } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("\(name) 규칙 제거", "Remove \(name)"))
            }
        }
        if let error { Text(error).foregroundStyle(.secondary) }
    }

    private func chooseApplications() {
        let panel = NSOpenPanel()
        panel.title = L("배경화면을 일시 정지할 앱 선택", "Select Apps That Pause Playback")
        panel.prompt = L("추가", "Add")
        panel.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        error = nil
        var selected = Set(identifiers)
        for url in panel.urls {
            guard let identifier = Bundle(url: url)?.bundleIdentifier, !identifier.isEmpty else {
                error = L("식별자가 없는 앱은 제외했습니다.", "Skipped an app with no identifier.")
                continue
            }
            guard identifier != Bundle.main.bundleIdentifier else {
                error = L("재생이 계속 멈추지 않도록 Wallplayer를 제외했습니다.", "Skipped Wallplayer to avoid pausing it permanently.")
                continue
            }
            selected.insert(identifier)
        }
        identifiers = selected.sorted()
    }
}
