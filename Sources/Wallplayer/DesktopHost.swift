import AppKit
import ColorSync

struct DesktopDisplay: Identifiable, Equatable, Codable {
    let id: String
    let name: String
    let isMain: Bool
    /// Global AppKit coordinates, including the areas behind the Dock and menu bar.
    let frame: CGRect
}

/// Each connected desktop has at most one host. Assignments live in the library
/// so unplugging a screen can release all its rendering resources immediately.
@MainActor
final class DesktopHost: NSObject, NSWindowDelegate {
    private(set) var displays: [DesktopDisplay] = []
    var onScreensChanged: (() -> Void)?
    var onVisibilityChanged: ((_ displayID: String, _ isVisible: Bool) -> Void)?
    var onSleepChanged: ((_ asleep: Bool) -> Void)?

    private var windows: [String: WallpaperWindow] = [:]
    private var visibility: [String: Bool] = [:]
    private var visibilityUpdate: Task<Void, Never>?
    private enum Suspension { case system, screens, session }
    private var suspensions: Set<Suspension> = []
    var isSleeping: Bool { !suspensions.isEmpty }

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenParametersChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ] {
            workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: name, object: nil)
        }
        refreshScreenSleep()
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?[kCGSessionOnConsoleKey as String] as? Bool == false {
            suspensions.insert(.session)
        }
        refreshScreens()
    }

    private func refreshScreenSleep() {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            suspensions.insert(.screens)
        } else {
            suspensions.remove(.screens)
        }
    }

    @objc private func screenParametersChanged(_ notification: Notification) {
        refreshScreens()
    }

    @objc private func workspaceChanged(_ notification: Notification) {
        let wasSleeping = isSleeping
        switch notification.name {
        case NSWorkspace.willSleepNotification: suspensions.insert(.system)
        case NSWorkspace.didWakeNotification:
            suspensions.remove(.system)
            refreshScreenSleep()
        case NSWorkspace.screensDidSleepNotification: suspensions.insert(.screens)
        case NSWorkspace.screensDidWakeNotification: suspensions.remove(.screens)
        case NSWorkspace.sessionDidResignActiveNotification: suspensions.insert(.session)
        case NSWorkspace.sessionDidBecomeActiveNotification: suspensions.remove(.session)
        case NSWorkspace.activeSpaceDidChangeNotification:
            if !isSleeping { refreshScreens() }
            return
        default: return
        }
        // Display sleep, system sleep and fast user switching can overlap.
        guard wasSleeping != isSleeping else { return }
        if !isSleeping { refreshScreens() }
        onSleepChanged?(isSleeping)
        scheduleVisibilityUpdate()
    }

    func refreshScreens() {
        // NSScreen.main follows keyboard focus. The first screen is the primary
        // desktop, which must stay stable when the user moves the manager window.
        let screens = NSScreen.screens
        var next: [DesktopDisplay] = []
        var identifiers = Set<String>()
        for screen in screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  !screen.frame.isEmpty else { continue }
            let displayID = number.uint32Value
            let base = Self.identifier(for: displayID)
            // Some virtual/identical displays may report the same hardware UUID.
            let id = identifiers.contains(base) ? "\(base)-\(displayID)" : base
            guard identifiers.insert(id).inserted else { continue }
            next.append(DesktopDisplay(id: id, name: screen.localizedName,
                                       isMain: next.isEmpty, frame: screen.frame))
        }
        let duplicates = Dictionary(grouping: next, by: \.name)
        for i in next.indices {
            let old = next[i]
            guard let group = duplicates[old.name], group.count > 1,
                  let rank = group.sorted(by: { $0.id < $1.id }).firstIndex(of: old) else { continue }
            next[i] = DesktopDisplay(id: old.id, name: "\(old.name) (\(rank + 1))",
                                     isMain: old.isMain, frame: old.frame)
        }
        let changed = next != displays
        displays = next
        for id in windows.keys.filter({ !identifiers.contains($0) }) {
            removeWindow(for: id)
        }
        for display in next {
            guard let window = windows[display.id] else { continue }
            if window.frame != display.frame {
                window.setFrame(display.frame, display: true)
            }
            if !isSleeping && !window.isVisible { window.orderFrontRegardless() }
        }
        if changed { onScreensChanged?() }
        scheduleVisibilityUpdate()
    }

    private static func identifier(for displayID: CGDirectDisplayID) -> String {
        if let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        let vendor = CGDisplayVendorNumber(displayID)
        let model = CGDisplayModelNumber(displayID)
        let serial = CGDisplaySerialNumber(displayID)
        if serial != 0 { return "hardware-\(vendor)-\(model)-\(serial)" }
        return "display-\(displayID)"
    }

    /// Pass nil to reveal macOS's current wallpaper without writing preferences.
    func setContent(_ view: NSView?, for displayID: String) {
        guard let view, let display = displays.first(where: { $0.id == displayID }) else {
            removeWindow(for: displayID)
            return
        }
        let window = windows[displayID] ?? WallpaperWindow(frame: display.frame)
        if window.contentView !== view {
            view.frame = CGRect(origin: .zero, size: display.frame.size)
            view.autoresizingMask = [.width, .height]
            window.contentView = view
        }
        windows[displayID] = window
        window.delegate = self
        if !isSleeping && !window.isVisible { window.orderFrontRegardless() }
        scheduleVisibilityUpdate()
    }

    func isVisible(on displayID: String) -> Bool {
        guard !isSleeping, let window = windows[displayID] else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        scheduleVisibilityUpdate()
    }

    private func scheduleVisibilityUpdate() {
        guard onVisibilityChanged != nil, !windows.isEmpty, visibilityUpdate == nil else { return }
        // AppKit emits intermediate occlusion states during Space transitions.
        visibilityUpdate = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled else { return }
            self.visibilityUpdate = nil
            for id in Array(self.windows.keys) {
                let visible = self.isVisible(on: id)
                guard self.visibility[id] != visible else { continue }
                self.visibility[id] = visible
                self.onVisibilityChanged?(id, visible)
            }
        }
    }

    private func removeWindow(for id: String) {
        visibility.removeValue(forKey: id)
        guard let window = windows.removeValue(forKey: id) else { return }
        window.delegate = nil
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    func closeAll() {
        visibilityUpdate?.cancel()
        visibilityUpdate = nil
        for id in Array(windows.keys) { removeWindow(for: id) }
    }
}

@MainActor
private final class WallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Preserve the full frame even on screens with a notch or a visible Dock.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        // Just above the wallpaper and below Finder's desktop icon layer.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle,
                              .fullScreenNone, .fullScreenDisallowsTiling, .canJoinAllApplications]
        ignoresMouseEvents = true
        isMovable = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        canHide = false
        hidesOnDeactivate = false
        animationBehavior = .none
        tabbingMode = .disallowed
        isExcludedFromWindowsMenu = true
        isRestorable = false
        isReleasedWhenClosed = false
        setAccessibilityElement(false)
        setFrame(frame, display: false)
    }
}
