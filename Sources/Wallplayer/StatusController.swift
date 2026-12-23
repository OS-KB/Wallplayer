import AppKit

/// AppKit owns menu tracking, keyboard navigation, accessibility, and layout.
/// Only the icon needs refreshing while the menu is closed.
@MainActor
final class StatusController: NSObject, NSMenuDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private weak var model: AppModel?
    private weak var favoritesMenu: NSMenu?
    private weak var recentMenu: NSMenu?
    private var clickMonitor: Any?
    private var pendingCleanup: DispatchWorkItem?
    private var lastIconTitle: String?
    private typealias Command = @MainActor (AppModel) -> Void

    init(model: AppModel) {
        self.model = model
        super.init()
        let menu = NSMenu(title: "Wallplayer")
        menu.autoenablesItems = false
        menu.delegate = self
        status.menu = menu
        status.autosaveName = AppIdentity.storageName
        // Intercept the one shortcut locally. No global input monitoring required.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard event.modifierFlags.intersection([.command, .control, .option, .shift]) == .option,
                  let self, let button = self.status.button, let window = button.window,
                  event.window === window,
                  button.bounds.contains(button.convert(event.locationInWindow, from: nil)),
                  let model = self.model, self.hasWallpaper else { return event }
            model.togglePause()
            self.refresh()
            return nil
        }
        refresh()
    }

    deinit {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
    }

    private var hasWallpaper: Bool {
        guard let model else { return false }
        return model.displays.contains { model.assignments[$0.id] != nil }
    }

    func refresh() {
        guard let model, let button = status.button else { return }
        let active = hasWallpaper
        let paused = model.paused || model.automaticallyPaused
        let symbol = active ? (paused ? "pause.rectangle" : "play.rectangle") : "photo"
        let playback = model.paused
            ? L("일시 정지됨", "Paused")
            : (model.automaticallyPaused ? L("자동 일시 정지됨", "Paused Automatically") : L("재생 중", "Playing"))
        let state = active ? playback : L("기본 배경화면", "System Wallpaper")
        let title = "Wallplayer · \(state)"
        guard lastIconTitle != title else { return }
        lastIconTitle = title
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        image?.isTemplate = true
        button.image = image
        button.setAccessibilityLabel(title)
        button.toolTip = active
            ? L("\(title)\nOption 키를 누른 채 클릭하여 재생 또는 일시 정지", "\(title)\nOption-click to play or pause")
            : title
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let model else { return }
        // Build potentially large lists only when AppKit opens that submenu.
        if menu === favoritesMenu || menu === recentMenu {
            menu.removeAllItems()
            let items = model.items
            let indices = menu === favoritesMenu
                ? items.indices.filter { items[$0].favorite }.sorted {
                    items[$0].title.localizedStandardCompare(items[$1].title) == .orderedAscending
                }
                : Self.recentIndices(in: items)
            addChoices(indices, in: menu, model: model)
            return
        }
        guard menu === status.menu else { return }
        pendingCleanup?.cancel()
        pendingCleanup = nil
        menu.removeAllItems()
        refresh()
        let preferences = model.preferences
        menu.addItem(.sectionHeader(title: lastIconTitle ?? "Wallplayer"))
        command(L("관리 창 열기", "Open Library"), in: menu, key: "o", symbol: "rectangle.stack") { $0.showLibrary() }
        addPlayback(to: menu, model: model)
        command(L("음소거", "Mute"), in: menu, symbol: "speaker.slash", checked: preferences.masterMuted) { $0.toggleMute() }
        menu.addItem(.separator())

        addCurrentWallpapers(to: menu, model: model)
        if preferences.showDisplays { addDisplayPicker(to: menu, model: model) }
        if preferences.showFavorites {
            let enabled = !model.displays.isEmpty && model.items.contains(where: \.favorite)
            favoritesMenu = submenu(L("즐겨찾기", "Favorites"), symbol: "heart", in: menu, enabled: enabled)
            favoritesMenu?.delegate = self
        }
        if preferences.showRecent {
            let enabled = !model.displays.isEmpty && model.items.contains { $0.lastUsed != nil }
            recentMenu = submenu(L("최근 사용", "Recents"), symbol: "clock", in: menu, enabled: enabled)
            recentMenu?.delegate = self
        }
        let target = model.targetDisplayID
        let canClear = target.isEmpty ? hasWallpaper : model.assignments[target] != nil
        command(L("기본 배경화면 사용", "Use System Wallpaper"), in: menu, symbol: "desktopcomputer", enabled: canClear) {
            $0.clear(target)
        }
        menu.addItem(.separator())

        command(L("배경화면 추가…", "Add Wallpaper…"), in: menu, key: "n", symbol: "plus", enabled: !model.isImporting) { $0.chooseFiles() }
        command(L("웹 주소 추가…", "Add Web Address…"), in: menu, key: "l", symbol: "link", enabled: !model.isImporting) { $0.promptURL() }
        menu.addItem(.separator())
        command(L("설정…", "Settings…"), in: menu, key: ",", symbol: "gearshape") { $0.showSettings() }
        command(L("Wallplayer 종료", "Quit Wallplayer"), in: menu, key: "q") { _ in NSApp.terminate(nil) }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === status.menu else { return }
        // Let AppKit dispatch the selected item's action before releasing the
        // transient submenus. A quick reopen cancels the previous cleanup.
        let cleanup = DispatchWorkItem { [weak menu] in menu?.removeAllItems() }
        pendingCleanup = cleanup
        DispatchQueue.main.async(execute: cleanup)
    }

    private func addPlayback(to menu: NSMenu, model: AppModel) {
        let title = model.paused ? L("재생", "Play") : L("일시 정지", "Pause")
        let symbol = model.paused ? "play.fill" : "pause.fill"
        guard model.preferences.showTransport else {
            command(title, in: menu, symbol: symbol, enabled: hasWallpaper) { $0.togglePause() }
            return
        }
        // An AppKit palette lays out the four actions inline, preserving menu
        // navigation, VoiceOver names, tooltips and the system's icon sizing.
        let controls = submenu(L("재생 제어", "Playback Controls"), in: menu)
        controls.presentationStyle = .palette
        let available = !model.items.isEmpty && !model.displays.isEmpty
        command(L("이전 배경화면", "Previous Wallpaper"), in: controls, symbol: "backward.end.fill", enabled: available) { $0.previous() }
        command(title, in: controls, symbol: symbol, enabled: hasWallpaper) { $0.togglePause() }
        command(L("다음 배경화면", "Next Wallpaper"), in: controls, symbol: "forward.end.fill", enabled: available) { $0.next() }
        command(L("무작위 배경화면", "Random Wallpaper"), in: controls, symbol: "shuffle", enabled: available) { $0.randomize() }
        for row in controls.items {
            row.toolTip = row.title
            row.setAccessibilityLabel(row.title)
        }
    }

    private func addCurrentWallpapers(to menu: NSMenu, model: AppModel) {
        let current = submenu(L("현재 배경화면", "Current Wallpaper"), symbol: "photo", in: menu, enabled: !model.displays.isEmpty)
        for display in model.displays {
            let id = model.assignments[display.id]
            let wallpaper = id.flatMap { assigned in model.items.first { $0.id == assigned } }
            let title = wallpaper.map { Self.shortTitle($0.title) } ?? L("기본 배경화면", "System Wallpaper")
            let row = command(title, in: current, enabled: wallpaper != nil) {
                $0.targetDisplayID = display.id
                $0.selectedID = id
                $0.showLibrary()
            }
            if #available(macOS 14.4, *) { row.subtitle = display.name }
            else { row.title = "\(display.name) · \(title)" }
            if let wallpaper {
                row.toolTip = wallpaper.title
                row.setAccessibilityLabel("\(display.name), \(wallpaper.title)")
            }
        }
    }

    private func addDisplayPicker(to menu: NSMenu, model: AppModel) {
        let picker = submenu(L("디스플레이", "Displays"), symbol: "display.2", in: menu)
        picker.addItem(.sectionHeader(title: L("배경화면 적용 대상", "Apply Wallpaper To")))
        command(L("모든 디스플레이", "All Displays"), in: picker, checked: model.targetDisplayID.isEmpty) {
            $0.targetDisplayID = ""
        }
        for display in model.displays {
            let name = display.isMain ? L("\(display.name) (주 디스플레이)", "\(display.name) (Main)") : display.name
            command(name, in: picker, checked: model.targetDisplayID == display.id) {
                $0.targetDisplayID = display.id
            }
        }
    }

    /// Keep only the ten newest indices, preserving library order for ties.
    private static func recentIndices(in items: [Wallpaper]) -> [Int] {
        var recent = [Int]()
        recent.reserveCapacity(10)
        for index in items.indices {
            guard let date = items[index].lastUsed else { continue }
            let insertion = recent.firstIndex { (items[$0].lastUsed ?? .distantPast) < date } ?? recent.count
            guard insertion < 10 else { continue }
            if recent.count == 10 { recent.removeLast() }
            recent.insert(index, at: insertion)
        }
        return recent
    }

    private func addChoices(_ indices: [Int], in list: NSMenu, model: AppModel) {
        let target = model.targetDisplayID
        let affected = model.displays.filter { target.isEmpty || $0.id == target }
        if model.displays.count > 1 {
            let scope = target.isEmpty ? L("모든 디스플레이", "All Displays") : affected.first?.name ?? L("디스플레이", "Display")
            list.addItem(.sectionHeader(title: L("\(scope)에 적용", "Apply to \(scope)")))
        }
        for index in indices {
            let wallpaper = model.items[index]
            let id = wallpaper.id
            let selected = !affected.isEmpty && affected.allSatisfy { model.assignments[$0.id] == id }
            let row = command(Self.shortTitle(wallpaper.title), in: list, checked: selected) {
                $0.apply(id, to: target)
            }
            row.toolTip = wallpaper.title
            if row.title != wallpaper.title { row.setAccessibilityLabel(wallpaper.title) }
        }
    }

    private static func shortTitle(_ title: String) -> String {
        let clean = title.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        return clean.count > 32 ? clean.prefix(22) + "…" + clean.suffix(9) : clean
    }

    private func submenu(_ title: String, symbol: String? = nil, in menu: NSMenu, enabled: Bool = true) -> NSMenu {
        let row = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        if let symbol { row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        let child = NSMenu(title: title)
        child.autoenablesItems = false
        row.submenu = child
        row.isEnabled = enabled
        return child
    }

    @discardableResult
    private func command(_ title: String, in menu: NSMenu, key: String = "", symbol: String? = nil,
                         enabled: Bool = true, checked: Bool = false, action: @escaping Command) -> NSMenuItem {
        let row = menu.addItem(withTitle: title, action: #selector(invoke(_:)), keyEquivalent: key)
        row.target = self
        row.representedObject = action
        row.state = checked ? .on : .off
        row.isEnabled = enabled
        if let symbol { row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return row
    }

    @objc private func invoke(_ sender: NSMenuItem) {
        guard let model, let command = sender.representedObject as? Command else { return }
        command(model)
        refresh()
    }
}
