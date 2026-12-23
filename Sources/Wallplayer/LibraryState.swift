import Foundation

/// Only metadata goes into this file. Renderers, UI state and frame data are transient.
struct LibraryState: Codable, Equatable {
    var preferences = Preferences()
    var items: [Wallpaper] = []
    var assignments: [String:UUID] = [:]
    var defaultWallpaper: UUID?
    var playlist: [UUID] = []
    var paused = false

    mutating func normalize() {
        var seen = Set<UUID>()
        items = items.filter { seen.insert($0.id).inserted }
        assignments = assignments.filter { seen.contains($0.value) }
        if let id = defaultWallpaper, !seen.contains(id) { defaultWallpaper = nil }
        var used = Set<UUID>()
        playlist = playlist.filter { seen.contains($0) && used.insert($0).inserted }
        preferences.masterVolume = min(1, max(0, preferences.masterVolume))
        preferences.playlistMinutes = min(1440, max(1, preferences.playlistMinutes))
    }
}

struct LibraryStorage {
    let root: URL
    var file: URL { root.appendingPathComponent("Library.json") }
    var marker: URL { root.appendingPathComponent(".starting") }

    func load() throws -> LibraryState {
        guard FileManager.default.fileExists(atPath: file.path) else { return LibraryState() }
        var state = try JSONDecoder().decode(LibraryState.self, from: Data(contentsOf: file))
        state.normalize()
        return state
    }

    func save(_ state: LibraryState) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(state)
        try data.write(to: file, options: .atomic)
    }

    // A successful launch (including restoration of media) clears the marker.
    func beginSession() throws -> Bool {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let count = (try? String(contentsOf: marker, encoding: .utf8)).flatMap(Int.init) ?? 0
        try String(min(1, max(0, count)) + 1).write(to: marker, atomically: true, encoding: .utf8)
        return count >= 2
    }

    func stable() { try? FileManager.default.removeItem(at: marker) }
}

struct PlaybackDecision: Equatable {
    // Never override display sleep, fast user switching or the user's pause.
    // This only continues a local movie in the existing desktop window.
    static func canContinueBehindLock(_ item: Wallpaper, prefs: Preferences,
                                      awake: Bool, alreadyPlaying: Bool) -> Bool {
        prefs.continueVideoWhenLocked && awake && alreadyPlaying
            && item.kind == .video && item.url.isFileURL
    }
    let playing: Bool
    let unload: Bool
    // A window can cover the usable desktop while the menu bar or Dock still
    // shows part of it. Keep only an already loaded local movie in that case.
    let pausedOnlyByCoverage: Bool
    func keepsLastFrame(for kind: WallpaperKind) -> Bool {
        pausedOnlyByCoverage && kind == .video
    }
    let volume: Double
    let fps: Int

    init(_ item: PlaybackSettings, prefs: Preferences, manualPause: Bool, sleeping: Bool,
         battery: Bool, lowPower: Bool, busy: Bool, fullscreen: Bool, covered: Bool,
         otherAudio: Bool, primary: Bool, behindLock: Bool = false) {
        let hidden = !behindLock && ((fullscreen && prefs.pauseFullscreen) || (covered && prefs.pauseCovered))
        let suspended = sleeping || busy || (lowPower && prefs.pauseLowPower)
        pausedOnlyByCoverage = hidden && !manualPause && !suspended
        unload = suspended || hidden
        playing = !manualPause && !unload
        let mute = behindLock || prefs.muted || (prefs.muteOtherAudio && otherAudio)
            || (prefs.muteFullscreen && fullscreen) || (prefs.mainAudioOnly && !primary)
        volume = playing && !mute ? min(1, max(0, prefs.masterVolume * item.volume)) : 0
        fps = battery && prefs.limitBattery ? (item.fps == 0 ? 30 : min(30, item.fps)) : item.fps
    }
}

enum Rotation {
    static func choose(_ ids: [UUID], current: UUID?, backwards: Bool, random: Bool) -> UUID? {
        guard !ids.isEmpty else { return nil }
        if random && ids.count > 1 { return ids.filter { $0 != current }.randomElement() ?? ids.first }
        guard let current, let index = ids.firstIndex(of: current) else {
            return backwards ? ids.last : ids.first
        }
        return ids[(index + (backwards ? ids.count - 1 : 1)) % ids.count]
    }
}
