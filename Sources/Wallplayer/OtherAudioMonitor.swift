import CoreAudio
import Foundation

/// Monitors active output streams via HAL properties. No audio buffers are read.
/// A client sending silence can still have an active output stream.
@MainActor
final class OtherAudioMonitor {
    var onChange: (() -> Void)?
    private(set) var otherAudioPlaying = false
    private(set) lazy var supported = AudioProcesses.available

    /// A generic WebKit service may not identify its host. Ignore these services
    /// only when a web wallpaper could otherwise repeatedly mute itself.
    var hasWebWallpaper = false {
        didSet {
            if hasWebWallpaper != oldValue { updatePlayback() }
        }
    }

    private var processList: AudioObservation?
    private var serviceReset: AudioObservation?
    private var streams: [AudioObjectID: AudioObservation] = [:]
    private var pendingResume: Task<Void, Never>?

    func start() {
        guard processList == nil else { return }
        guard AudioProcesses.available else { supported = false; return }
        processList = AudioObservation(AudioProcesses.system, kAudioHardwarePropertyProcessObjectList) { [weak self] in
            self?.refreshProcesses()
        }
        supported = processList != nil
        guard supported else { return }
        serviceReset = AudioObservation(AudioProcesses.system, kAudioHardwarePropertyServiceRestarted) { [weak self] in
            guard let self, self.processList != nil else { return }
            self.clearObservers()
            self.start()
            if !self.supported { self.setPlaying(false) }
        }
        refreshProcesses()
    }

    func stop() {
        clearObservers()
        setPlaying(false)
    }

    private func clearObservers() {
        processList = nil
        serviceReset = nil
        streams.removeAll()
        pendingResume?.cancel()
        pendingResume = nil
    }

    private func refreshProcesses() {
        guard processList != nil, let ids = AudioProcesses.ids() else { return }
        streams = streams.filter { ids.contains($0.key) }
        for id in ids where streams[id] == nil {
            // Some HAL clients notify only IsRunning when output starts/stops.
            // Listen to the process and always read IsRunningOutput for classification.
            streams[id] = AudioObservation(id, kAudioObjectPropertySelectorWildcard) { [weak self] in
                self?.updatePlayback(changed: id)
            }
        }
        updatePlayback()
    }

    private func updatePlayback(changed id: AudioObjectID? = nil) {
        guard processList != nil else { return }
        // While all external outputs are idle, only the notifying process can
        // start one. Avoid querying every HAL client for each unrelated event.
        let active: Bool
        if let id, !otherAudioPlaying || pendingResume != nil {
            active = streams[id] != nil && AudioProcesses.isOtherOutput(id, ignoreWebKit: hasWebWallpaper)
        } else {
            active = streams.keys.contains { AudioProcesses.isOtherOutput($0, ignoreWebKit: hasWebWallpaper) }
        }
        if active {
            pendingResume?.cancel()
            pendingResume = nil
            setPlaying(true)
        } else if otherAudioPlaying, pendingResume == nil {
            // Avoid bringing the wallpaper back between tracks or device changes.
            pendingResume = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let self else { return }
                self.pendingResume = nil
                self.setPlaying(false)
            }
        }
    }

    private func setPlaying(_ playing: Bool) {
        guard playing != otherAudioPlaying else { return }
        otherAudioPlaying = playing
        onChange?()
    }
}

private final class AudioObservation {
    private let object: AudioObjectID
    private var property: AudioObjectPropertyAddress
    private let listener: AudioObjectPropertyListenerBlock

    init?(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, action: @escaping @MainActor () -> Void) {
        self.object = object
        property = AudioProcesses.address(selector)
        listener = { _, _ in MainActor.assumeIsolated { action() } }
        guard AudioObjectAddPropertyListenerBlock(object, &property, .main, listener) == noErr else { return nil }
    }

    deinit {
        AudioObjectRemovePropertyListenerBlock(object, &property, .main, listener)
    }
}

private enum AudioProcesses {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static var available: Bool {
        var property = address(kAudioHardwarePropertyProcessObjectList)
        return AudioObjectHasProperty(system, &property)
    }

    static func ids() -> Set<AudioObjectID>? {
        var property = address(kAudioHardwarePropertyProcessObjectList)
        let stride = UInt32(MemoryLayout<AudioObjectID>.stride)
        // A process may connect between the size query and the read.
        for _ in 0..<2 {
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return nil }
            if size == 0 { return [] }
            guard size.isMultiple(of: stride) else { return nil }
            var ids = [AudioObjectID](repeating: 0, count: Int(size / stride))
            let status = ids.withUnsafeMutableBytes {
                AudioObjectGetPropertyData(system, &property, 0, nil, &size, $0.baseAddress!)
            }
            if status == noErr { return Set(ids.prefix(Int(size / stride))) }
        }
        return nil
    }

    static func isOtherOutput(_ id: AudioObjectID, ignoreWebKit: Bool) -> Bool {
        guard number(id, kAudioProcessPropertyIsRunningOutput) == 1,
              let pid = number(id, kAudioProcessPropertyPID), pid > 0, pid != UInt32(getpid()) else { return false }
        guard let bundle = bundleID(id) else { return true }
        if let own = Bundle.main.bundleIdentifier, !own.isEmpty,
           bundle == own || bundle.hasPrefix(own + ".") { return false }
        return !(ignoreWebKit && bundle.hasPrefix("com.apple.WebKit."))
    }

    private static func number(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var property = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        return AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func bundleID(_ id: AudioObjectID) -> String? {
        var property = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
