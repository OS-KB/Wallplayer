import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

private extension View {
    func inspectorNote() -> some View {
        font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(2)
    }
}

/// A wallpaper can have shared playback settings and individual display overrides.
struct InspectorView: View {
    @Environment(\.studioTheme) private var theme
    @ObservedObject var model: AppModel
    let item: Wallpaper

    private enum Pane { case playback, layout, filters, information }
    private enum Change: String, Identifiable {
        case unify, reset
        var id: String { rawValue }
    }
    @ViewState private var pane = Pane.playback
    @ViewState private var pending: Change?
    @ViewState private var measured: (url: URL, seconds: Double)?

    private var duration: Double? { measured?.url == item.url ? measured?.seconds : nil }
    private var onlineSource: OnlineWallpaperSource? { OnlineWallpaperSource(item) }
    private var youTube: Bool { onlineSource == .youTube }
    private var allDisplays: Bool { model.targetDisplayID.isEmpty }
    private var needsUnification: Bool { allDisplays && !item.displaySettings.isEmpty }
    private var canReset: Bool {
        allDisplays ? item.settings != PlaybackSettings() : item.displaySettings[model.targetDisplayID] != nil
    }
    private var mediaLabel: String {
        switch item.kind {
        case .web: onlineSource?.title ?? "HTML"
        case .gif: "GIF"
        case .video: item.url.pathExtension.isEmpty ? L("동영상", "Video") : item.url.pathExtension.uppercased()
        }
    }

    private var applied: Bool {
        if allDisplays {
            return !model.displays.isEmpty &&
                model.displays.allSatisfy { model.assignments[$0.id] == item.id }
        }
        return model.assignments[model.targetDisplayID] == item.id
    }

    private var settings: Binding<PlaybackSettings> {
        // Keep the original target through any delayed edits when switching displays.
        let display = model.targetDisplayID
        return Binding(
            get: { model.settings(for: item.id, displayID: display) },
            set: { model.updateSettings($0, for: item.id, displayID: display) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                if pane == .information {
                    WallpaperInformation(model: model, item: item).id(item.id)
                } else {
                    if needsUnification {
                        Section(L("디스플레이별 설정", "Display Settings")) {
                            Text(L("화면마다 설정이 다릅니다. 위에서 편집할 디스플레이를 선택하세요.", "Each display has its own settings. Select a display above to edit them."))
                                .foregroundStyle(.secondary)
                                .listRowSeparator(.hidden)
                            Button(L("모두 공통 설정으로 변경…", "Use Shared Settings…")) { pending = .unify }
                                .studioAction()
                        }
                    } else {
                        switch pane {
                        case .playback: playback
                        case .layout: layout
                        case .filters: filters
                        case .information: EmptyView()
                        }
                    }
                    if pane == .playback, item.kind == .video, item.url.isFileURL {
                        SaverExportSection(model: model, item: item)
                    }
                }
            }
            .formStyle(.grouped)
            .environment(\.defaultMinListRowHeight, 40)
            .scrollContentBackground(.hidden)
            .id(pane)
            if pane != .information && !needsUnification { resetBar }
        }
        .background(theme.canvas)
        .onChange(of: model.targetDisplayID) { pending = nil }
        .onChange(of: item.id) { pending = nil }
        .alert(item: $pending) { action in
            let unify = action == .unify
            let message = unify
                ? L("이 배경화면의 디스플레이별 설정을 모두 지웁니다. 모든 화면에 공통 설정을 사용합니다.", "This removes all display overrides for this wallpaper. Every display will use its shared settings.")
                : allDisplays
                    ? L("이 배경화면의 모든 설정을 기본값으로 되돌립니다.", "All settings for this wallpaper will return to their default values.")
                    : L("선택한 디스플레이에서 이 배경화면의 개별 설정을 지웁니다.", "This removes the settings specific to this wallpaper on the selected display.")
            return Alert(
                title: Text(unify ? L("모든 화면에 공통 설정을 사용할까요?", "Use shared settings on all displays?") :
                                allDisplays ? L("기본값으로 복원할까요?", "Restore default settings?") : L("공통 설정으로 복원할까요?", "Restore shared settings?")),
                message: Text(message),
                primaryButton: .destructive(Text(unify ? L("변경", "Use Shared Settings") : L("복원", "Restore"))) {
                    if unify {
                        model.updateSettings(item.settings, for: item.id, displayID: "")
                    } else {
                        model.resetSettings(for: item.id, displayID: model.targetDisplayID)
                    }
                },
                secondaryButton: .cancel(Text(L("취소", "Cancel")))
            )
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(item.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                        .help(item.title)
                    Spacer(minLength: 0)
                    Text(mediaLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                if let source = onlineSource {
                    Text(source.playbackNote).inspectorNote()
                }
            }

            HStack(spacing: 10) {
                Picker(L("대상 디스플레이", "Target display"), selection: $model.targetDisplayID) {
                    Text(L("모든 디스플레이", "All Displays")).tag("")
                    ForEach(model.displays) { display in
                        Text(display.name + (display.isMain ? L(" (주 화면)", " (Main)") : "")).tag(display.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .lineLimit(1)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .help(L("배경화면을 적용하거나 설정을 편집할 디스플레이", "Choose a display to apply or edit this wallpaper"))
                applyButton.fixedSize()
            }
            .controlSize(.large)

            Picker(L("배경화면 설정", "Wallpaper Settings"), selection: $pane) {
                Text(item.kind == .web && !youTube ? L("웹", "Web") : L("재생", "Playback"))
                    .tag(Pane.playback)
                if !youTube {
                    Text(L("화면", "Layout")).tag(Pane.layout)
                    Text(L("필터", "Filters")).tag(Pane.filters)
                }
                Text(L("정보", "Info")).tag(Pane.information)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.regular)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var applyButton: some View {
        if item.isMissing {
            Button(L("다시 연결…", "Relink…")) { model.relink(item.id) }
                .studioAction(primary: true)
        } else {
            let canRetry = model.safeMode || !model.statusText.isEmpty || model.needsConsent(item)
            let current = applied && !canRetry
            Button {
                model.apply(item.id, to: model.targetDisplayID)
            } label: {
                if current {
                    Label(L("적용됨", "Applied"), systemImage: "checkmark")
                } else {
                    Text(applied ? L("다시 적용", "Reapply") : L("적용", "Apply"))
                        .frame(minWidth: 46)
                }
            }
            .studioAction(primary: !current)
            .disabled(current || model.displays.isEmpty)
        }
    }

    private var resetBar: some View {
        HStack(spacing: 8) {
            Text(allDisplays ? L("공통 설정", "Shared settings")
                 : canReset ? L("개별 설정", "Custom settings") : L("공통 설정 사용 중", "Using shared settings"))
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(allDisplays ? L("기본값 복원…", "Restore Defaults…") : L("공통 설정 복원…", "Reset to Shared…")) {
                pending = .reset
            }
            .studioAction()
            .disabled(!canReset)
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var playback: some View {
        Section {
            if item.kind != .web {
                adjustment(L("재생 속도", "Playback speed"), \.speed, 0.25...2, step: 0.05) {
                    $0.formatted(.number.precision(.fractionLength(0...2))) + "×"
                }
            }
            if !youTube {
                Picker(L("프레임 제한", "Frame rate limit"), selection: settings.fps) {
                    Text(L("원본", "Original")).tag(0)
                    ForEach([15, 24, 30, 60], id: \.self) { Text("\($0) FPS").tag($0) }
                }
                .pickerStyle(.menu)
                .listRowSeparator(.hidden)
            }
            if item.kind != .gif {
                adjustment(L("음량", "Volume"), \.volume, 0...1,
                           note: model.preferences.masterMuted ? L("전체 음소거 중", "All muted") : nil)
            }
        } footer: {
            if item.kind == .web && !youTube {
                Text(L("프레임 제한과 음량은 이를 지원하는 웹 콘텐츠에만 적용됩니다.", "Frame rate and volume controls depend on support from the web page."))
                    .inspectorNote()
            }
        }
        if item.kind == .web {
            Section {
                SwitchRow(L("인터넷 연결 허용", "Allow internet access"), isOn: settings.allowNetwork)
                    .listRowSeparator(.hidden)
                if !youTube {
                    SwitchRow(L("포인터 위치 공유", "Share pointer position"), isOn: settings.mouseMovement)
                        .listRowSeparator(.hidden)
                }
            } header: {
                Text(L("웹 권한", "Web Permissions"))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if onlineSource != nil && !settings.wrappedValue.allowNetwork {
                        Text(L("온라인 배경화면을 재생하려면 인터넷 연결을 허용하세요.", "Allow internet access to play this online wallpaper."))
                    }
                    if item.url.isFileURL {
                        if item.readAccessRoot == nil || item.readAccessRoot == item.url {
                            Text(L("이 HTML 파일만 읽을 수 있습니다. 다른 파일도 필요하면 웹 폴더를 추가하세요.", "Only this HTML file is accessible. Add its folder if the page needs other files."))
                        } else {
                            Text(L("등록한 웹 폴더 안의 파일만 읽을 수 있습니다.", "The page can only read files in the selected folder."))
                        }
                        Text(L("외부 이미지와 스크립트에는 인터넷 연결이 필요합니다.", "Remote images and scripts require internet access."))
                    }
                    if !youTube {
                        Text(L("공유를 켜면 페이지에 포인터 위치가 전달됩니다. 클릭은 전달되지 않습니다.", "When enabled, the page receives the pointer’s position. Clicks stay on the desktop."))
                    }
                }
                .inspectorNote()
            }
        } else {
            Section {
                loopField(L("시작", "Start"), key: \.startTime)
                    .task(id: item.url) {
                        let seconds = await InspectorDurations.shared.read(item.url, kind: item.kind)
                        guard !Task.isCancelled else { return }
                        measured = seconds.map { (item.url, $0) }
                    }
                loopField(L("종료", "End"), key: \.endTime)
                HStack {
                    if let duration {
                        let seconds = duration.formatted(.number.precision(.fractionLength(0...2)))
                        Text(L("길이 \(seconds)초", "Length \(seconds) s"))
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Button(L("전체 구간 사용", "Use Full Length")) {
                        var value = settings.wrappedValue
                        value.startTime = 0
                        value.endTime = 0
                        settings.wrappedValue = value
                    }
                    .studioAction()
                    .disabled(settings.wrappedValue.startTime == 0 && settings.wrappedValue.endTime == 0)
                    .fixedSize()
                }
            } header: {
                Text(L("구간 반복", "Loop Range"))
            } footer: {
                Text(L("종료 시간을 0초로 두면 끝까지 재생합니다.", "Set End to 0 to play to the end."))
                    .inspectorNote()
            }
        }
    }

    // Wait for the complete time value before seeking.
    private static let secondsFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        formatter.usesGroupingSeparator = false
        return formatter
    }()

    private func loopField(_ title: String, key: WritableKeyPath<PlaybackSettings, Double>) -> some View {
        let current = settings
        let time = Binding<Double>(
            get: { current.wrappedValue[keyPath: key] },
            set: { new in
                guard new.isFinite else { return }
                var value = current.wrappedValue
                let limit = duration ?? Double.greatestFiniteMagnitude
                let seconds = min(limit, max(0, new))
                if key == \.startTime {
                    value.startTime = min(seconds, max(0, limit - 0.02))
                    if value.startTime + 0.01 >= value.endTime { value.endTime = 0 }
                } else {
                    value.endTime = seconds > value.startTime + 0.01 ? seconds : 0
                }
                current.wrappedValue = value
            }
        )
        return LabeledContent(title) {
            TextField(title, value: time, formatter: Self.secondsFormatter)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .textFieldStyle(.roundedBorder)
                .frame(width: 88)
            Text(L("초", "s")).foregroundStyle(.secondary)
        }
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private var layout: some View {
        Section {
            if item.kind == .web {
                adjustment(L("페이지 확대 비율", "Page zoom"), \.webZoom, 0.5...3)
            } else {
                Picker(L("화면 맞춤", "Scaling"), selection: settings.fit) {
                    Text(L("채우기", "Fill")).tag(FitMode.fill)
                    Text(L("맞추기", "Fit")).tag(FitMode.fit)
                    Text(L("늘이기", "Stretch")).tag(FitMode.stretch)
                    Text(L("원본 크기", "Actual Size")).tag(FitMode.original)
                    Text(L("반복", "Tile")).tag(FitMode.tile)
                }
                .pickerStyle(.menu)
                .listRowSeparator(.hidden)
                adjustment(L("확대 비율", "Zoom"), \.zoom, 0.25...4)
                adjustment(L("가로 위치", "Horizontal position"), \.offsetX, -1...1)
                adjustment(L("세로 위치", "Vertical position"), \.offsetY, -1...1)
            }
        }
        Section {
            SwitchRow(L("좌우 반전", "Flip horizontally"), isOn: settings.flipX)
                .listRowSeparator(.hidden)
            SwitchRow(L("상하 반전", "Flip vertically"), isOn: settings.flipY)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private var filters: some View {
        Section {
            SwitchRow(L("필터 사용", "Enable filters"), isOn: settings.filtersEnabled)
                .listRowSeparator(.hidden)
        }
        Section {
            adjustment(L("밝기", "Brightness"), \.brightness, -1...1)
            adjustment(L("대비", "Contrast"), \.contrast, 0...2)
            adjustment(L("채도", "Saturation"), \.saturation, 0...2)
            adjustment(L("색온도", "Color temperature"), \.temperature, 2500...10000, step: 50) {
                $0.formatted(.number.precision(.fractionLength(0)).grouping(.never)) + " K"
            }
            adjustment(L("흐림 효과", "Blur"), \.blur, 0...30, step: 0.5) {
                $0.formatted(.number.precision(.fractionLength(0...1)))
            }
        }
        .disabled(!settings.wrappedValue.filtersEnabled)
    }

    private func adjustment(
        _ title: String, _ key: WritableKeyPath<PlaybackSettings, Double>,
        _ range: ClosedRange<Double>, step: Double = 0.01,
        note: String? = nil,
        format: (Double) -> String = { $0.formatted(.percent.precision(.fractionLength(0))) }
    ) -> some View {
        let value = settings[dynamicMember: key]
        let standard = PlaybackSettings()[keyPath: key]
        // Older libraries can contain values outside the current slider limits.
        // Keep the displayed value and control in sync, without writing on read.
        let slider = Binding<Double>(
            get: {
                let raw = value.wrappedValue
                return raw.isFinite ? min(range.upperBound, max(range.lowerBound, raw)) : standard
            },
            set: { raw in
                guard raw.isFinite else { return }
                let rounded = min(range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
                if rounded != value.wrappedValue { value.wrappedValue = rounded }
            }
        )
        let description = format(slider.wrappedValue)
        let standardDescription = format(standard)
        return VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(description)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Button { value.wrappedValue = standard } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help(L("\(title) 기본값 복원 (\(standardDescription))", "Reset \(title) to \(standardDescription)"))
                .accessibilityLabel(L("\(title) 기본값 복원", "Reset \(title)"))
                .disabled(abs(value.wrappedValue - standard) < 0.00001)
            }
            Slider(value: slider, in: range) { Text(title) }
                .labelsHidden()
                .accessibilityValue(description)
        }
        .padding(.vertical, 5)
        .listRowSeparator(.hidden)
    }
}

private struct SaverExportSection: View {
    @ObservedObject var model: AppModel
    let item: Wallpaper

    var body: some View {
        Section {
            if model.isExporting {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(L("화면 보호기 만드는 중…", "Creating screen saver…"))
                }
            } else {
                SaverExportButton(model: model, item: item).studioAction()
            }
        } footer: {
            Text(L("설정한 시간이 지나 화면 보호기가 시작되면 원본 영상이 무음으로 반복됩니다. Mac을 잠그지 않아도 실행될 수 있습니다.",
                   "The screen saver loops the original video without sound after the set delay. It can also play when your Mac is unlocked."))
                .inspectorNote()
        }
    }
}

struct SaverExportButton: View {
    @ObservedObject var model: AppModel
    let item: Wallpaper

    var body: some View {
        Button(L("화면 보호기 만들기…", "Create Screen Saver…"), systemImage: "display", action: chooseDestination)
            .disabled(model.isExporting || item.isMissing)
    }

    private func chooseDestination() {
        guard !model.isExporting, item.kind == .video, item.url.isFileURL else { return }
        guard let template = Bundle.main.url(forResource: "Wallplayer", withExtension: "saver") else {
            Self.reportFailure(L("앱에 화면 보호기 템플릿이 없습니다. 템플릿이 포함된 Wallplayer 앱에서 다시 시도하세요.", "The screen saver template is missing. Reinstall Wallplayer and try again."))
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Wallplayer.saver"
        panel.isExtensionHidden = false
        panel.showsTagField = false
        panel.allowsOtherFileTypes = false
        if let type = UTType(filenameExtension: "saver") { panel.allowedContentTypes = [type] }
        panel.message = L(
            "원본 영상 전체를 소리 없이 복사하므로 추가 저장 공간이 필요합니다. 설치 후 Mac이 잠겨 있거나 사용 중이 아닐 때 화면 보호기로 재생됩니다.",
            "The screen saver includes a silent copy of the entire video and requires additional storage. Once installed, it can play when your Mac is locked or idle."
        )
        let validator = SaverDestinationValidator()
        panel.delegate = validator
        let result = withExtendedLifetime(validator) { panel.runModal() }
        guard result == .OK, let destination = panel.url, !model.isExporting else { return }

        // The manager owns the export even if the inspector or its window closes.
        model.beginExport()
        Task { @MainActor [model, video = item.url] in
            defer { model.endExport() }
            do {
                try await SaverExporter.export(video: video, template: template, destination: destination)
                let alert = NSAlert()
                alert.messageText = L("화면 보호기를 저장했습니다", "Screen saver saved")
                alert.informativeText = L(
                    "Finder에서 ‘\(destination.lastPathComponent)’ 파일을 이중 클릭해 설치한 다음 시스템 설정에서 화면 보호기로 선택하세요.",
                    "Double-click “\(destination.lastPathComponent)” in Finder to install it, then choose it as your screen saver in System Settings."
                )
                alert.addButton(withTitle: L("Finder에서 보기", "Show in Finder"))
                alert.addButton(withTitle: L("닫기", "Close")).keyEquivalent = "\u{1b}"
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                }
            } catch {
                Self.reportFailure(error.localizedDescription)
            }
        }
    }

    private static func reportFailure(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("화면 보호기를 만들 수 없습니다", "Can’t create screen saver")
        alert.informativeText = message
        alert.addButton(withTitle: L("확인", "OK"))
        alert.runModal()
    }
}

private final class SaverDestinationValidator: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, validate url: URL) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "saver" else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [
                NSLocalizedDescriptionKey: L("파일 이름에 .saver 확장자를 사용하세요.", "Use the .saver extension for the file name.")
            ])
        }
        if FileManager.default.fileExists(atPath: url.path) {
            throw CocoaError(.fileWriteFileExists, userInfo: [
                NSLocalizedDescriptionKey: L("같은 이름의 항목이 있습니다. 다른 이름이나 위치를 선택하세요.", "An item with that name already exists. Choose another name or location.")
            ])
        }
    }
}

/// Cache only timing metadata, never an AVAsset, GIF decoder, or image buffer.
private actor InspectorDurations {
    static let shared = InspectorDurations()
    private struct Entry {
        let modified: Date
        let size: Int
        let seconds: Double
    }
    private var entries: [URL: Entry] = [:]

    func read(_ url: URL, kind: WallpaperKind) async -> Double? {
        guard url.isFileURL, kind != .web, !Task.isCancelled else { return nil }
        var file = url
        file.removeAllCachedResourceValues()
        let info = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        if let entry = entries[url], entry.modified == info?.contentModificationDate,
           entry.size == info?.fileSize { return entry.seconds }

        // Skip selections passed over while navigating quickly in the library.
        do {
            try await Task.sleep(for: .milliseconds(160))
            let seconds: Double
            if kind == .gif {
                seconds = try await VideoSurface.gifDuration(url)
            } else {
                let asset = AVURLAsset(url: url, options: [
                    AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
                ])
                seconds = try await asset.load(.duration).seconds
            }
            guard seconds.isFinite, seconds > 0, !Task.isCancelled else { return nil }
            if let modified = info?.contentModificationDate, let size = info?.fileSize {
                if entries.count >= 32, let key = entries.keys.first { entries[key] = nil }
                entries[url] = Entry(modified: modified, size: size, seconds: seconds)
            }
            return seconds
        } catch {
            return nil
        }
    }
}

private struct WallpaperInformation: View {
    @ObservedObject var model: AppModel
    let item: Wallpaper

    var body: some View {
        Section {
            InformationField(label: L("이름", "Name"), value: item.title, allowsEmpty: false) {
                model.rename(item.id, to: $0)
            }
            InformationField(label: L("컬렉션", "Collection"), value: item.collection, allowsEmpty: true) {
                model.setCollection($0, for: item.id)
            }
        }
        Section {
            LabeledContent(L("추가한 날짜", "Date added"), value: item.addedAt.formatted(date: .abbreviated, time: .omitted))
                .listRowSeparator(.hidden)
            if let date = item.lastUsed {
                LabeledContent(L("최근 사용", "Last used"), value: date.formatted(date: .abbreviated, time: .omitted))
            }
        }
        Section {
            if item.url.isFileURL {
                LabeledContent(item.copied ? L("앱에 저장한 복사본", "Library copy") : L("원본 파일", "Original file")) {
                    if item.isMissing {
                        Button(L("다시 연결…", "Relink…")) { model.relink(item.id) }
                            .studioAction()
                    } else {
                        Button(L("Finder에서 보기", "Show in Finder")) { model.reveal(item.id) }
                            .studioAction()
                    }
                }
                .listRowSeparator(.hidden)
            }
            Text(item.url.isFileURL ? item.url.path : item.url.absoluteString)
                .textSelection(.enabled)
                .font(.callout)
                .lineSpacing(2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text(item.url.isFileURL ? L("저장 위치", "Location") : L("웹 주소", "Web Address"))
        }
    }
}

private struct InformationField: View {
    let label: String
    let value: String
    let allowsEmpty: Bool
    let save: (String) -> Void
    @ViewState private var draft = ""
    @FocusState private var editing: Bool

    var body: some View {
        TextField(label, text: $draft, prompt: Text(allowsEmpty ? L("없음", "None") : label))
            .multilineTextAlignment(.trailing)
            .listRowSeparator(.hidden)
            .focused($editing)
            .onSubmit { editing = false }
            .onChange(of: value, initial: true) { _, name in draft = name }
            .onChange(of: editing) { _, focused in
                guard !focused else { return }
                let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                draft = trimmed.isEmpty && !allowsEmpty ? value : trimmed
                if draft != value { save(draft) }
            }
    }
}
