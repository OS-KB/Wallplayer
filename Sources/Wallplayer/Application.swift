import AppKit
import SwiftUI

@main
@MainActor
enum WallplayerApplication {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--steam-sign-in" {
            exit(SteamCMD.local.terminalSignIn())
        }
        StudioTheme.restore(.standard)
        let app = NSApplication.shared
        let delegate = ApplicationDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var model: AppModel!
    private var status: StatusController?
    private var library: NSWindow?
    private var preferences: NSWindow?
    private var loginLaunch = false
    private var started = false
    private var session: ManagerSession?
    private var client: ManagerClient?
    private var closingChild = false
    private var fallback = false
    private var pendingQuit = false
    private let managerMode = CommandLine.arguments.contains("--manager")

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        loginLaunch = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let root = URL.applicationSupportDirectory.appendingPathComponent(AppIdentity.storageName, isDirectory: true)
        let first = !FileManager.default.fileExists(atPath: root.appendingPathComponent("Library.json").path)
        model = AppModel(root: root, manager: managerMode)
        if managerMode { configureMenu() }
        model.onShowLibrary = { [weak self] in self?.showLibrary() }
        model.onShowSettings = { [weak self] in self?.showSettings() }
        model.onLanguageChange = { [weak self] in
            guard let self else { return }
            if self.managerMode || self.fallback { self.configureMenu() }
            self.status?.refresh()
        }
        model.onDockChange = { [weak self] in self?.updateDock() }
        started = true
        if managerMode {
            do {
                let pipe = try ManagerClient(model: model)
                client = pipe
                model.onIdle = { [weak self] in
                    guard let self, !self.model.managerBusy else { return }
                    if self.pendingQuit {
                        self.pendingQuit = false
                        NSApp.reply(toApplicationShouldTerminate: true)
                    } else if self.library == nil && self.preferences == nil {
                        self.client?.finish()
                    }
                }
                pipe.onShow = { [weak self] panel in self?.showLocal(panel) }
                pipe.onExit = { [weak self] in
                    self?.closingChild = true
                    NSApp.terminate(nil)
                }
            } catch {
                closingChild = true
                NSApp.terminate(nil)
            }
            return
        }
        model.openPanel = { [weak self] panel in self?.present(panel) }
        status = StatusController(model: model)
        model.onStatus = { [weak self] in self?.status?.refresh() }
        model.onIdle = { [weak self] in
            guard let self, self.pendingQuit, !self.model.busy else { return }
            self.pendingQuit = false
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        model.start()
        let background = loginLaunch || CommandLine.arguments.contains("--background")
        if model.safeMode || !background {
            present(first && !background ? .firstRun : .library)
        } else { updateDock() }
    }

    private func present(_ panel: ShowPanel) {
        if managerMode || fallback { showLocal(panel); return }
        if session == nil {
            do {
                let controller = try ManagerSession(model: model)
                session = controller
                controller.onClosed = { [weak self] in
                    guard let self else { return }
                    self.session = nil
                    ThumbnailCache.clear()
                    self.updateDock()
                }
                updateDock()
            } catch {
                // A restricted launcher may not allow spawning a helper.
                fallback = true
                configureMenu()
                ThumbnailCache.acceptsPosters = true
                model.openPanel = nil
                showLocal(panel)
                return
            }
        }
        session?.present(panel)
    }

    private func showLocal(_ panel: ShowPanel) {
        switch panel {
        case .library: showLibrary()
        case .firstRun: showLibrary(); offerLogin()
        case .settings: showSettings()
        case .files: model.chooseFiles()
        case .address: model.promptURL()
        case .youTube(let id, let display):
            showLibrary()
            model.pendingYouTube = .init(itemID: id, display: display)
        }
    }

    private func offerLogin() {
        guard let library else { return }
        let alert = NSAlert()
        alert.messageText = L("로그인할 때 Wallplayer를 시작할까요?", "Open Wallplayer at login?")
        alert.informativeText = L(
            "관리 창을 열지 않고 메뉴 막대에서 마지막 배경화면을 복원합니다. 나중에 설정에서 변경할 수 있습니다.",
            "Wallplayer restores your last wallpaper and runs in the menu bar. You can change this later in Settings."
        )
        alert.addButton(withTitle: L("지금 안 함", "Not Now"))
        alert.addButton(withTitle: L("자동 실행", "Open at Login"))
        alert.beginSheetModal(for: library) { [weak self] response in
            guard let self else { return }
            if response == .alertSecondButtonReturn { self.model.setLogin(true) }
            self.model.markOnboarded()
        }
    }

    private func updateDock() {
        let mode = model.preferences.dockMode
        let show = (mode == .always && session == nil) || (mode == .automatic && library != nil)
        if show && NSApp.mainMenu == nil { configureMenu() }
        let policy: NSApplication.ActivationPolicy = show ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    private func makeWindow<Content: View>(_ view: Content, title: String, id: String,
                                           size: CGSize, minimum: CGSize) -> NSWindow {
        let controller = NSHostingController(rootView: StudioRoot { view })
        controller.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: true)
        let style = UserDefaults.standard.string(forKey: StudioTheme.key)
            .flatMap(StudioTheme.init(rawValue:)) ?? StudioTheme.initial
        window.appearance = style.native
        window.backgroundColor = style.background
        window.title = title
        window.toolbarStyle = .unified
        window.contentViewController = controller
        window.setContentSize(size)
        window.contentMinSize = minimum
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName(AppIdentity.storageName + "." + id)
        return window
    }

    @objc private func showLibrary() {
        guard started else { return }
        if !managerMode && !fallback { present(.library); return }
        if library == nil {
            client?.libraryOpened()
            library = makeWindow(LibraryView(model: model), title: "Wallplayer", id: "Library",
                                 size: CGSize(width: 1120, height: 740), minimum: CGSize(width: 760, height: 495))
        }
        updateDock()
        library?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showSettings() {
        if !managerMode && !fallback { present(.settings); return }
        model.refreshLogin()
        updateDock()
        if preferences == nil {
            let settings = SettingsView(model: model) { [weak self] in
                self?.preferences?.performClose(nil)
            }
            preferences = makeWindow(settings, title: L("설정", "Settings"), id: "Settings.Split",
                                     size: CGSize(width: 840, height: 606), minimum: CGSize(width: 740, height: 516))
        }
        preferences?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let closingLibrary = window === library
        if closingLibrary { library = nil; model.steamTask?.cancel() }
        if window === preferences { preferences = nil }
        // Do not retain the SwiftUI tree, NSImages or hover player in menu-bar mode.
        DispatchQueue.main.async { [weak self, window] in
            window.delegate = nil
            window.contentViewController = nil
            window.contentView = nil
            guard let self else { return }
            if closingLibrary && self.library == nil {
                self.client?.libraryClosed()
                ThumbnailCache.clear()
                self.updateDock()
            }
            if self.library == nil && self.preferences == nil && self.managerMode && !self.model.managerBusy {
                self.client?.finish()
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if preferences != nil { model.refreshLogin() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showLibrary()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model?.steamTask?.cancel()
        if managerMode {
            if closingChild {
                guard model?.managerBusy == true else { return .terminateNow }
                pendingQuit = true
                return .terminateLater
            }
            client?.send(.quit)
            return .terminateCancel
        }
        if model?.busy == true {
            pendingQuit = true
            return .terminateLater
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !managerMode {
            session?.stop()
            model?.stop()
        }
    }

    @objc private func showAbout() {
        NSApp.orderFrontStandardAboutPanel(options: [:])
    }

    @objc private func addFiles() { model.chooseFiles() }
    @objc private func addURL() { model.promptURL() }
    @objc private func pausePlayback() { model.togglePause() }
    @objc private func mute() { model.toggleMute() }

    private func configureMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let row = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            row.submenu = menu
            return menu
        }
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", target: AnyObject? = nil) {
            let row = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            row.target = target
        }
        let app = submenu("Wallplayer")
        add(app, L("Wallplayer에 관하여", "About Wallplayer"), #selector(showAbout), target: self)
        add(app, L("설정…", "Settings…"), #selector(showSettings), ",", target: self)
        app.addItem(.separator())
        add(app, L("Wallplayer 가리기", "Hide Wallplayer"), #selector(NSApplication.hide(_:)), "h", target: NSApp)
        add(app, L("Wallplayer 종료", "Quit Wallplayer"), #selector(NSApplication.terminate(_:)), "q", target: NSApp)
        let file = submenu(L("파일", "File"))
        add(file, L("관리 창 열기", "Open Library"), #selector(showLibrary), "o", target: self)
        add(file, L("배경화면 추가…", "Add Wallpaper…"), #selector(addFiles), "n", target: self)
        add(file, L("웹 주소 추가…", "Add Web Address…"), #selector(addURL), "l", target: self)
        file.addItem(.separator())
        add(file, L("창 닫기", "Close Window"), #selector(NSWindow.performClose(_:)), "w")
        let edit = submenu(L("편집", "Edit"))
        add(edit, L("실행 취소", "Undo"), Selector(("undo:")), "z")
        add(edit, L("다시 실행", "Redo"), Selector(("redo:")), "Z")
        edit.addItem(.separator())
        add(edit, L("오려두기", "Cut"), #selector(NSText.cut(_:)), "x")
        add(edit, L("복사하기", "Copy"), #selector(NSText.copy(_:)), "c")
        add(edit, L("붙여넣기", "Paste"), #selector(NSText.paste(_:)), "v")
        add(edit, L("모두 선택", "Select All"), #selector(NSText.selectAll(_:)), "a")
        let play = submenu(L("재생", "Playback"))
        add(play, L("재생 또는 일시 정지", "Play or Pause"), #selector(pausePlayback), "p", target: self)
        add(play, L("음소거 전환", "Toggle Mute"), #selector(mute), target: self)
        let windows = submenu(L("윈도우", "Window"))
        add(windows, L("최소화", "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m")
        add(windows, L("확대/축소", "Zoom"), #selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = windows
        NSApp.mainMenu = main
    }
}
