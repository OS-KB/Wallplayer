import AppKit
import IOKit.ps
import notify

/// Computes coverage without counting overlapping rectangles twice. Only window
/// bounds are inspected. A translucent or non-rectangular window can still report
/// an opaque rectangular frame, so these are intentionally best-effort hints.
struct DisplayCoverage: Equatable {
    let frame: CGRect
    let fullscreen: Bool
    let covered: Bool
    let moreThanHalfVisible: Bool

    init(frame: CGRect, visibleFrame: CGRect, windows: [CGRect], measureVisibility: Bool = false) {
        self.frame = frame
        fullscreen = !frame.isEmpty && windows.contains { $0.contains(frame) }
        guard !fullscreen else {
            covered = true
            moreThanHalfVisible = false
            return
        }
        // The player spans the full screen. Regions reserved for the Dock and
        // menu bar never count toward the strict majority needed for autoplay.
        let threshold = measureVisibility ? frame.width * frame.height / 2 : nil
        (covered, moreThanHalfVisible) = Self.measure(
            frame.intersection(visibleFrame), windows: windows, threshold: threshold
        )
    }

    private static func measure(
        _ target: CGRect, windows: [CGRect], threshold: CGFloat?
    ) -> (covered: Bool, moreThanHalfVisible: Bool) {
        guard !target.isEmpty else { return (false, false) }
        var rects: [CGRect] = []
        var bounds = CGRect.null
        var summedArea: CGFloat = 0
        for window in windows {
            let rect = window.intersection(target)
            if rect.isEmpty { continue }
            if rect == target { return (true, false) }
            if threshold != nil {
                summedArea += rect.width * rect.height
            } else {
                bounds = bounds.union(rect)
            }
            rects.append(rect)
        }
        // Skip the sweep for ordinary partial coverage, or when even the sum of
        // all rectangles before deduplication leaves enough area visible.
        if let threshold {
            if target.width * target.height - summedArea > threshold { return (false, true) }
        } else if !bounds.contains(target) {
            return (false, false)
        }
        guard rects.count > 1 else { return (false, false) }

        // Union sorted vertical intervals within each strip. Without an autoplay
        // request the first gap decides coverage and no area is accumulated.
        rects.sort { $0.minY < $1.minY }
        var edges: [CGFloat] = []
        edges.reserveCapacity(2 + rects.count * 2)
        edges.append(target.minX)
        edges.append(target.maxX)
        for rect in rects {
            edges.append(rect.minX)
            edges.append(rect.maxX)
        }
        edges.sort()
        var complete = true
        var hiddenArea: CGFloat = 0
        for (left, right) in zip(edges, edges.dropFirst()) where left < right {
            var top = target.minY
            for rect in rects where rect.minX <= left && rect.maxX >= right && rect.maxY > top {
                if rect.minY > top {
                    guard threshold != nil else { return (false, false) }
                    complete = false
                }
                if threshold != nil {
                    hiddenArea += (right - left) * (rect.maxY - max(top, rect.minY))
                }
                top = rect.maxY
                if top >= target.maxY { break }
            }
            if top < target.maxY {
                guard threshold != nil else { return (false, false) }
                complete = false
            }
        }
        guard !complete, let threshold else { return (complete, false) }
        return (false, target.width * target.height - hiddenArea > threshold)
    }
}

@MainActor
final class EnergyMonitor {
    var onChange: (() -> Void)?
    private(set) var onBattery = false
    private(set) var lowPower = false
    private(set) var activeApps: Set<String> = []
    var lockedOrAsleep: Bool { suspended || shielded }
    var awakeBehindShield: Bool { shielded && !suspended }

    /// The playback engine reads activeApps immediately after setting this list.
    /// No process enumeration is needed when there are no app-specific rules.
    var monitoredApps: [String] = [] {
        didSet {
            if running, oldValue != monitoredApps { refreshApps() }
        }
    }

    /// Disable sampling when there is no wallpaper to render.
    var windowMonitoringEnabled = true {
        didSet {
            if oldValue != windowMonitoringEnabled { configureSampling() }
        }
    }

    /// Enable only while a wallpaper requires a visibility threshold.
    var measureVisibility = false {
        didSet {
            if oldValue != measureVisibility { configureSampling() }
        }
    }

    private var running = false
    private var systemAsleep = false
    private var screensAsleep = false
    private var sessionInactive = false
    private var shielded = false
    private var suspended: Bool { systemAsleep || screensAsleep || sessionInactive }
    private var coverage: [DisplayCoverage] = []
    private var visibilitySampleReady = false
    private typealias Event = (name: Notification.Name, app: NSRunningApplication?)
    private final class Observations {
        var tokens: [(NotificationCenter, NSObjectProtocol)] = []
        func clear() {
            for (center, token) in tokens { center.removeObserver(token) }
            tokens.removeAll()
        }
        deinit { clear() }
    }
    private let observers = Observations()
    private var powerToken: Int32 = -1
    private var timer: DispatchSourceTimer?
    private var deadline: DispatchTime?
    private var sampleInFlight = false
    private var needsAnotherSample = false
    private var stableSamples = 0
    private var generation = 0

    func start() {
        guard !running else { return }
        running = true
        screensAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        sessionInactive = session?[kCGSessionOnConsoleKey as String] as? Bool == false
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, [
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification
        ]) { monitor, event in
            monitor.handleSleep(event.name)
        }
        observe(workspace, [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification
        ]) { monitor, event in
            monitor.appChanged(event)
            monitor.requestSample()
        }
        observe(workspace, [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification
        ]) { monitor, _ in
            monitor.requestSample()
        }
        // Window occlusion changes include same-app moves and minimization,
        // for which NSWorkspace does not send an activation notification.
        observe(.default, [NSWindow.didChangeOcclusionStateNotification]) { monitor, _ in
            monitor.requestSample()
        }
        observe(.default, [NSApplication.didChangeScreenParametersNotification]) { monitor, _ in
            monitor.configureSampling(deferred: true)
        }
        observe(.default, [.NSProcessInfoPowerStateDidChange]) { monitor, _ in
            monitor.refreshPower()
        }
        // Unlike per-battery notifications this wakes us only when the *source* changes.
        let result = notify_register_dispatch(kIOPSNotifyPowerSource, &powerToken, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPower() }
        }
        if result != NOTIFY_STATUS_OK { powerToken = -1 }
        refreshApps()
        refreshPower()
        configureSampling()
    }

    func stop() {
        running = false
        configureSampling()
        observers.clear()
        if powerToken >= 0 {
            notify_cancel(powerToken)
            powerToken = -1
        }
        systemAsleep = false
        screensAsleep = false
        sessionInactive = false
        activeApps = []
    }

    deinit {
        timer?.cancel()
        if powerToken >= 0 { notify_cancel(powerToken) }
    }

    /// The host supplies an AppKit frame in points, including negative origins.
    func isCovered(_ frame: CGRect, fullscreenOnly: Bool) -> Bool {
        guard let status = coverage.first(where: { $0.frame == frame }) else { return false }
        return fullscreenOnly ? status.fullscreen : status.covered
    }

    func moreThanHalfVisible(_ frame: CGRect) -> Bool {
        guard visibilitySampleReady, !lockedOrAsleep else { return false }
        return coverage.first(where: { $0.frame == frame })?.moreThanHalfVisible ?? false
    }

    private func observe(
        _ center: NotificationCenter, _ names: [Notification.Name],
        perform action: @escaping @MainActor @Sendable (EnergyMonitor, Event) -> Void
    ) {
        for name in names {
            let needsApp = name == NSWorkspace.didLaunchApplicationNotification ||
                name == NSWorkspace.didTerminateApplicationNotification
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] event in
                let app = needsApp ? event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication : nil
                MainActor.assumeIsolated {
                    guard let self, self.running else { return }
                    action(self, (name, app))
                }
            }
            observers.tokens.append((center, token))
        }
    }

    private func handleSleep(_ event: Notification.Name) {
        let wasSuspended = suspended
        switch event {
        case NSWorkspace.willSleepNotification: systemAsleep = true
        case NSWorkspace.didWakeNotification:
            systemAsleep = false
            screensAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        case NSWorkspace.screensDidSleepNotification: screensAsleep = true
        case NSWorkspace.screensDidWakeNotification: screensAsleep = false
        case NSWorkspace.sessionDidResignActiveNotification: sessionInactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionInactive = false
        default: return
        }
        guard wasSuspended != suspended else { return }
        configureSampling()
        if !suspended {
            refreshApps()
            refreshPower()
        }
        onChange?()
    }

    private func refreshPower() {
        guard running else { return }
        let battery = IOPSGetTimeRemainingEstimate() != kIOPSTimeRemainingUnlimited
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard battery != onBattery || low != lowPower else { return }
        onBattery = battery
        lowPower = low
        onChange?()
    }

    private func refreshApps() {
        activeApps.removeAll(keepingCapacity: !monitoredApps.isEmpty)
        for id in monitoredApps where NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains(where: { !$0.isTerminated }) {
            activeApps.insert(id)
        }
    }

    private func appChanged(_ event: Event) {
        guard !monitoredApps.isEmpty, !suspended else { return }
        guard let app = event.app, let id = app.bundleIdentifier else {
            let previous = activeApps
            refreshApps()
            if previous != activeApps { onChange?() }
            return
        }
        guard monitoredApps.contains(id) else { return }
        if event.name == NSWorkspace.didLaunchApplicationNotification {
            if activeApps.insert(id).inserted { onChange?() }
        } else if activeApps.contains(id) {
            // Several instances of the same application may be running.
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .contains(where: { $0.processIdentifier != app.processIdentifier && !$0.isTerminated })
            else { return }
            activeApps.remove(id)
            onChange?()
        }
    }

    private func configureSampling(deferred: Bool = false) {
        generation &+= 1
        visibilitySampleReady = false
        stableSamples = 0
        guard running, windowMonitoringEnabled, !suspended else {
            timer?.cancel()
            timer = nil
            deadline = nil
            needsAnotherSample = false
            coverage = []
            shielded = false
            return
        }
        if timer == nil {
            let source = DispatchSource.makeTimerSource(queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.sample() }
            }
            timer = source
            source.activate()
        }
        if deferred { requestSample() } else { schedule(after: 0) }
    }

    private func requestSample() {
        // A single app switch often triggers launch, activation, occlusion and
        // Space changes. Sample once after the initial burst, without starvation.
        stableSamples = 0
        schedule(after: 150, leeway: 30)
    }

    private func schedule(after milliseconds: Int, leeway: Int = 0) {
        guard let timer else { return }
        let next = DispatchTime.now() + .milliseconds(milliseconds)
        if let deadline, deadline <= next { return }
        deadline = next
        timer.schedule(deadline: next, leeway: .milliseconds(leeway))
    }

    private func sample() {
        guard timer != nil else { return }
        deadline = nil
        guard !sampleInFlight else {
            needsAnotherSample = true
            return
        }
        if powerToken < 0 { refreshPower() }
        let displays = NSScreen.screens.map { ($0.frame, $0.visibleFrame) }
        guard let primaryTop = displays.first?.0.maxY else {
            schedule(after: 2500, leeway: 500)
            return
        }
        let current = generation
        let requested = measureVisibility
        sampleInFlight = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let bounds = autoreleasepool { Self.windowBounds(primaryTop: primaryTop) }
            let (windows, shields) = bounds ?? ([], [])
            let valid = bounds != nil
            let measured = requested && valid
            let coverage = displays.map {
                DisplayCoverage(frame: $0.0, visibleFrame: $0.1, windows: windows, measureVisibility: measured)
            }
            let locked = displays.contains { display in shields.contains { $0.contains(display.0) } }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sampleInFlight = false
                guard current == self.generation, !self.needsAnotherSample else {
                    self.needsAnotherSample = false
                    self.schedule(after: 0)
                    return
                }
                // A transient WindowServer failure is not proof the desktop has
                // become visible. Keep the last good sample until the next poll.
                guard valid else {
                    self.stableSamples = 0
                    self.schedule(after: 1000, leeway: 150)
                    if self.visibilitySampleReady {
                        self.visibilitySampleReady = false
                        self.onChange?()
                    }
                    return
                }
                let changed = coverage != self.coverage || locked != self.shielded ||
                    measured != self.visibilitySampleReady
                // Back off only on stable, already exposed desktops. Keep the
                // normal reveal interval for obscured displays and autoplay.
                let idle = !changed && !locked && !requested && !coverage.contains { $0.covered }
                self.stableSamples = idle ? min(self.stableSamples + 1, 6) : 0
                let delay = self.stableSamples >= 6 ? 10000 : self.stableSamples >= 3 ? 5000 : 2500
                self.schedule(after: delay, leeway: delay / 5)
                guard changed else { return }
                self.visibilitySampleReady = measured
                self.coverage = coverage
                self.shielded = locked
                self.onChange?()
            }
        }
    }

    /// Read metadata only. No window image, title, or Accessibility access.
    private nonisolated static func windowBounds(primaryTop: CGFloat) -> ([CGRect], [CGRect])? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) else { return nil }
        let normal = Int(CGWindowLevelForKey(.normalWindow))
        var windows: [CGRect] = []
        var shields: [CGRect] = []
        // Keep the Foundation dictionaries bridged lazily, avoiding Swift
        // dictionary copies of every property of every window on each sample.
        for case let item as NSDictionary in list as NSArray {
            guard let layer = item[kCGWindowLayer] as? Int, layer >= normal,
                  let alpha = item[kCGWindowAlpha] as? Double, alpha >= 0.999 else { continue }
            let owner = item[kCGWindowOwnerName] as? String
            let shield = owner == "loginwindow" || owner == "ScreenSaverEngine"
            guard layer == normal || shield,
                  let info = item[kCGWindowBounds] as? NSDictionary,
                  var rect = CGRect(dictionaryRepresentation: info), !rect.isEmpty else { continue }
            rect.origin.y = primaryTop - rect.maxY
            // Locking without switching users does not always resign the session.
            // Recognize the system's full-screen shield when its bounds are visible.
            if shield {
                shields.append(rect)
            } else {
                windows.append(rect)
            }
        }
        return (windows, shields)
    }
}
