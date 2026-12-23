import AppKit

@MainActor
private protocol Surface: NSView {
    var onError: ((String) -> Void)? { get set }
    var fadeAudio: Bool { get set }
    func apply(_ settings: PlaybackSettings, playing: Bool, volume: Double, fpsCap: Int)
    func stop()
}
extension VideoSurface: Surface {}
extension WebSurface: Surface {}

/// The cache is strictly bounded by connected displays. There is no preloaded next entry.
@MainActor
final class PlaybackEngine {
    private struct Slot {
        let id: UUID
        let url: URL
        let root: URL?
        let surface: any Surface
        var decision: PlaybackDecision?
        var settings: PlaybackSettings?
    }
    private var slots: [String: Slot] = [:]
    private var suspended: [String: (UUID, Double)] = [:]
    private var retiring: [String: Task<Void, Never>] = [:]
    private var failed: [String:UUID] = [:]
    let host = DesktopHost()
    let power = EnergyMonitor()
    private var audio: OtherAudioMonitor?
    private var monitoring = false
    private var videoReclaim: Task<Void, Never>?
    private var droppedDuringPause: [String: UUID] = [:]
    private var pressure: DispatchSourceMemoryPressure?
    var onChange: (() -> Void)?
    var report: ((String) -> Void)?
    private(set) var audioSupported = true
    var hasFailure: Bool { !failed.isEmpty }
    func canRotate(_ key: String) -> Bool {
        !power.lockedOrAsleep && !host.isSleeping && (slots[key]?.decision?.playing == true || failed[key] != nil)
    }
    private(set) var liveCount = 0
    private(set) var playingCount = 0
    func start() {
        power.windowMonitoringEnabled = false
        power.onChange = { [weak self] in self?.onChange?() }
        host.onSleepChanged = { [weak self] _ in self?.onChange?() }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                ThumbnailCache.clear()
                guard let self else { return }
                for key in Array(self.retiring.keys) { self.release(key, remember: true) }
                // Under memory pressure, reclaim even the paused coverage slots.
                let coveredKeys = self.slots.compactMap { key, slot in
                    slot.decision?.pausedOnlyByCoverage == true ? key : nil
                }
                for key in coveredKeys { self.release(key, remember: true) }
                self.reclaimPaused()
                if self.pressure?.data.contains(.critical) == true {
                    for (key, slot) in self.slots where slot.decision?.playing == false {
                        self.droppedDuringPause[key] = slot.id
                        self.release(key, remember: true)
                    }
                }
            }
        }
        source.resume()
        pressure = source
    }

    private func reclaimPaused() {
        for slot in slots.values where slot.decision?.playing == false {
            (slot.surface as? VideoSurface)?.reclaimPausedMedia()
            (slot.surface as? WebSurface)?.reclaimPausedPage()
        }
    }

    func retry(_ key: String) {
        if key.isEmpty { failed.removeAll() } else { failed[key] = nil }
    }

    func update(_ model: AppModel) {
        let p = model.preferences
        let screens = model.displays
        let keys = Set(screens.map(\.id))
        for key in Array(slots.keys) where !keys.contains(key) { release(key) }
        failed = failed.filter { model.assignments[$0.key] == $0.value }
        suspended = suspended.filter { model.assignments[$0.key] == $0.value.0 }
        let ids = Set(screens.compactMap { model.assignments[$0.id] })
        let active = ids.compactMap { model.wallpaper(for: $0) }.filter { !model.needsConsent($0) }
        let youtubeIDs = Set(active.compactMap { item in
            item.kind == .web && YouTubeVideo.isYouTube(item.url) ? item.id : nil
        })
        let needsMonitoring = !active.isEmpty && !model.safeMode
        if !needsMonitoring && monitoring {
            power.stop()
            monitoring = false
        }
        power.monitoredApps = needsMonitoring && !model.paused ? p.pauseApps : []
        if needsMonitoring && !monitoring {
            power.windowMonitoringEnabled = false
            power.start()
            monitoring = true
        }
        let busy = !power.activeApps.isEmpty
        let scanWindows = needsMonitoring && !model.paused && !busy && !(p.pauseLowPower && power.lowPower)
        if !scanWindows { power.windowMonitoringEnabled = false }
        power.measureVisibility = scanWindows && !youtubeIDs.isEmpty
        if scanWindows { power.windowMonitoringEnabled = true }
        let sleep = power.lockedOrAsleep || host.isSleeping || model.safeMode
        if !model.paused {
            droppedDuringPause.removeAll()
            videoReclaim?.cancel()
            videoReclaim = nil
        }
        var scheduleReclaim = false

        // Listen to other output streams only while this app could actually be audible.
        let shouldMonitor = scanWindows && !sleep && !p.muted && p.muteOtherAudio && p.masterVolume > 0
            && screens.contains { display in
                let key = display.id
                guard !p.mainAudioOnly || display.isMain, let id = model.assignments[key],
                      let item = active.first(where: { $0.id == id }), item.kind != .gif,
                      failed[key] == nil, (item.displaySettings[key] ?? item.settings).volume > 0
                else { return false }
                if (p.pauseFullscreen || p.muteFullscreen) && power.isCovered(display.frame, fullscreenOnly: true) { return false }
                if p.pauseCovered && power.isCovered(display.frame, fullscreenOnly: false) { return false }
                if youtubeIDs.contains(id) && slots[key]?.decision?.playing != true && !power.moreThanHalfVisible(display.frame) { return false }
                return true
            }
        if shouldMonitor {
            if audio == nil {
                let m = OtherAudioMonitor()
                m.onChange = { [weak self] in self?.onChange?() }
                audio = m
                m.start()
                audioSupported = m.supported
            }
            audio?.hasWebWallpaper = active.contains { $0.kind == .web }
        } else if let monitor = audio {
            monitor.onChange = nil
            monitor.stop()
            audio = nil
        }

        playingCount = 0
        for display in screens {
            let key = display.id
            if sleep, !model.safeMode, model.paused, let slot = slots[key],
               slot.id == model.assignments[key], active.contains(where: { $0.id == slot.id }), slot.decision?.playing == false,
               let page = slot.surface as? WebSurface {
                page.reclaimPausedPage()
                continue
            }
            guard let id = model.assignments[key], let item = active.first(where: { $0.id == id }),
                  failed[key] != id else {
                release(key, remember: sleep)
                continue
            }
            let behindLock = sleep && PlaybackDecision.canContinueBehindLock(
                item, prefs: p,
                awake: power.awakeBehindShield && !host.isSleeping && !model.safeMode && !model.paused,
                alreadyPlaying: slots[key]?.id == id && slots[key]?.url == item.url && slots[key]?.decision?.playing == true
            )
            guard !sleep || behindLock else {
                release(key, remember: true)
                continue
            }
            if let old = slots[key], old.id != id || old.url != item.url || old.root != item.readAccessRoot {
                release(key)
            }
            let settings = item.displaySettings[key] ?? item.settings
            // One player per display. Defer automatic starts and resumes until the
            // majority of the desktop is visible. Don't interrupt partial visibility
            // during playback, but never continue a fully covered YouTube video.
            let isYouTube = youtubeIDs.contains(id)
            let covered = power.isCovered(display.frame, fullscreenOnly: false)
            let waitForDesktop = isYouTube && (covered || (slots[key]?.decision?.playing != true
                                                         && !power.moreThanHalfVisible(display.frame)))
            let decision = PlaybackDecision(settings, prefs: p, manualPause: model.paused,
                sleeping: sleep && !behindLock, battery: power.onBattery, lowPower: power.lowPower, busy: busy || waitForDesktop,
                fullscreen: power.isCovered(display.frame, fullscreenOnly: true),
                covered: covered,
                otherAudio: audio?.otherAudioPlaying ?? false, primary: display.isMain, behindLock: behindLock)
            // Don't allocate a new player under a covering window. For a running
            // movie, pause in place so uncovering it never exposes a blank layer.
            let autoPaused = decision.unload && !model.paused
            if autoPaused && slots[key] == nil { continue }
            if autoPaused && !decision.keepsLastFrame(for: item.kind) {
                if retiring[key] == nil {
                    let grace = item.kind == .web ? 2 : 3
                    retiring[key] = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(grace)) } catch { return }
                        self?.release(key, remember: true)
                    }
                }
            } else {
                retiring.removeValue(forKey: key)?.cancel()
            }
            if slots[key] == nil {
                // In particular, do not recreate a decoder discarded by critical memory pressure.
                guard !model.paused || (item.kind != .web && !decision.unload && droppedDuringPause[key] != id)
                else { continue }
                if item.isMissing {
                    report?(L("‘\(item.title)’ 원본을 찾을 수 없습니다. 파일을 다시 연결해 주세요.",
                              "Wallplayer can’t find the original file for “\(item.title)”. Relink the file to continue."))
                    failed[key] = id
                    continue
                }
                let surface: any Surface
                switch item.kind {
                case .video, .gif: surface = VideoSurface(url: item.url)
                case .web: surface = WebSurface(url: item.url, readAccessRoot: item.readAccessRoot, id: item.id)
                }
                surface.onError = { [weak self, weak surface] message in
                    Task { @MainActor in
                        guard let self, let surface, self.slots[key]?.surface === surface else { return }
                        self.failed[key] = id
                        self.report?("‘\(item.title)’ · \(message)")
                        self.release(key)
                        self.onChange?()
                    }
                }
                host.setContent(surface, for: key)
                slots[key] = Slot(id: id, url: item.url, root: item.readAccessRoot, surface: surface)
            }
            guard var slot = slots[key] else { continue }
            if decision.playing { playingCount += 1 }
            let fade = p.fadeAudio && !behindLock
            if slot.decision != decision || slot.settings != settings || slot.surface.fadeAudio != fade {
                slot.surface.fadeAudio = fade
                if let (savedID, time) = suspended.removeValue(forKey: key), id == savedID {
                    (slot.surface as? VideoSurface)?.resumeAt(seconds: time)
                    (slot.surface as? WebSurface)?.resumeAt(seconds: time)
                }
                if let page = slot.surface as? WebSurface {
                    page.skipStill = decision.unload && covered && !model.paused
                }
                if model.paused && item.kind != .video { scheduleReclaim = true }
                slot.surface.apply(settings, playing: decision.playing, volume: decision.volume, fpsCap: decision.fps)
                slot.settings = settings
                slot.decision = decision
                slots[key] = slot
            }
        }
        if scheduleReclaim {
            videoReclaim?.cancel()
            videoReclaim = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                self?.reclaimPaused()
            }
        }
        liveCount = slots.count
    }

    private func release(_ key: String, remember: Bool = false) {
        retiring.removeValue(forKey: key)?.cancel()
        guard let slot = slots.removeValue(forKey: key) else { return }
        if remember, let time = (slot.surface as? VideoSurface)?.playingPosition
            ?? (slot.surface as? WebSurface)?.playingPosition {
            suspended[key] = (slot.id, time)
        }
        slot.surface.onError = nil
        if remember { slot.surface.fadeAudio = false }
        slot.surface.stop()
        host.setContent(nil, for: key)
        liveCount = slots.count
    }

    func capturePosters() {
        var captured = Set<UUID>()
        for slot in slots.values where captured.insert(slot.id).inserted {
            (slot.surface as? WebSurface)?.capturePoster()
        }
    }

    func stop() {
        videoReclaim?.cancel()
        pressure?.cancel()
        pressure = nil
        power.stop()
        audio?.onChange = nil
        audio?.stop()
        audio = nil
        for key in Array(slots.keys) { release(key) }
        host.closeAll()
    }
}
