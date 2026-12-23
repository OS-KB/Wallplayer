import Foundation

enum WallpaperKind: String, Codable, CaseIterable { case video, gif, web }
enum FitMode: String, Codable, CaseIterable { case fill, fit, stretch, original, tile }
struct PlaybackSettings: Codable, Equatable {
    var fit: FitMode = .fill
    var offsetX = 0.0  // normalized -1...1 fraction of width
    var offsetY = 0.0  // normalized -1...1 fraction of height
    var zoom = 1.0 // 0.25...4
    var speed = 1.0
    var startTime = 0.0
    var endTime = 0.0 // seconds, 0 means end of file
    var filtersEnabled = false
    var brightness = 0.0  // -1...1
    var contrast = 1.0    // 0...2
    var saturation = 1.0  // 0...2
    var temperature = 6500.0 // Kelvin 2500...10000
    var blur = 0.0 // 0...30
    var flipX = false
    var flipY = false
    var fps = 0 // native
    var volume = 1.0
    var webZoom = 1.0 // 0.5...3
    var allowNetwork = true
    var mouseMovement = false
}

struct Wallpaper: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var kind: WallpaperKind
    var url: URL
    var readAccessRoot: URL?
    var copied = false
    var favorite = false
    var collection = "" // single editable collection
    var addedAt = Date()
    var lastUsed: Date?
    var settings = PlaybackSettings()
    var displaySettings: [String:PlaybackSettings] = [:]
    var workshopID: String?
    // Remember offline defaults even for renamed projects with no numeric Workshop ID.
    var importedFromWorkshop: Bool?
    var isWorkshopProject: Bool { workshopID != nil || importedFromWorkshop == true }
    var isMissing: Bool { url.isFileURL && !FileManager.default.fileExists(atPath: url.path) }
}

enum DockMode: String, Codable, CaseIterable { case automatic, always, hidden }
struct Preferences: Codable, Equatable {
    var dockMode = DockMode.automatic
    var copyOnImport = false
    var pauseFullscreen = true
    var pauseCovered = true
    var limitBattery = true
    var pauseLowPower = true
    private var lockedVideo: Bool? = nil
    var continueVideoWhenLocked: Bool {
        get { lockedVideo == true }
        set { lockedVideo = newValue ? true : nil }
    }
    var pauseApps: [String] = [] // bundle IDs
    var muted = true
    var masterVolume = 0.0
    // Keep the last audible value when the mute switch is used. A fresh
    // library only gets a nonzero level after an explicit unmute or drag.
    var masterMuted: Bool {
        get { muted || masterVolume == 0 }
        set {
            if !newValue && masterVolume == 0 { masterVolume = 0.2 }
            muted = newValue
        }
    }
    var audibleMasterVolume: Double {
        get { masterMuted ? 0 : masterVolume }
        set {
            guard newValue.isFinite else { return }
            let level = (min(1, max(0, newValue)) * 100).rounded() / 100
            if level == 0 && masterMuted { return }
            masterVolume = level
            muted = level == 0
        }
    }
    var muteOtherAudio = true
    var muteFullscreen = true
    var mainAudioOnly = true
    var fadeAudio = true
    var playlistEnabled = false
    var playlistMinutes = 15
    var shuffle = false
    var showFavorites = true
    var showRecent = true
    var showTransport = true
    var showDisplays = true

    // An absent value in a pre-0.2 library has never been accepted.
    var youtubeConsentVersion: Int?
    var youtubeAllowed: Bool {
        get { youtubeConsentVersion == 1 }
        set { youtubeConsentVersion = newValue ? 1 : nil }
    }
}
