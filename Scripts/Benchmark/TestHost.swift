import AppKit

let fixturePath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  .appendingPathComponent("motion.mp4").path

// Detached in-memory surrogate only. No NSWindow, NSScreen or desktop APIs.
struct DesktopDisplay {
  var id = "fake-primary"
  var frame = CGRect(x: 0, y: 0, width: 420, height: 236)
  var isMain = true
}
@MainActor final class DesktopHost {
  let displays = [DesktopDisplay()]
  var isSleeping = false
  var onSleepChanged: ((Bool) -> Void)?
  private(set) var content: NSView?
  func setContent(_ view: NSView?, for displayID: String) {
    precondition(displayID == displays[0].id)
    content = view
    if let view {
      view.frame = displays[0].frame
      view.layoutSubtreeIfNeeded()
      precondition(view.window == nil && view.layer != nil)
    }
  }
  func closeAll() { content = nil }
}
@MainActor final class AppModel {
  let engine = PlaybackEngine()
  var preferences = Preferences()
  var displays: [DesktopDisplay] = []
  var items: [Wallpaper] = []
  var assignments: [String: UUID] = [:]
  var paused = false
  var safeMode = false
  func needsConsent(_ item: Wallpaper) -> Bool {
    item.kind != .video || item.url.path != fixturePath
  }
  func wallpaper(for id: UUID) -> Wallpaper? { items.first { $0.id == id } }
}
@MainActor final class EnergyMonitor {
  var onChange: (() -> Void)?
  var simulatedCover = false
  var activeApps: Set<String> = []
  var monitoredApps: [String] = []
  var windowMonitoringEnabled = false
  var measureVisibility = false
  var lockedOrAsleep = false
  var awakeBehindShield = false
  var lowPower = false
  var onBattery = false
  func isCovered(_ frame: CGRect, fullscreenOnly: Bool) -> Bool {
    windowMonitoringEnabled && simulatedCover
  }
  func moreThanHalfVisible(_ frame: CGRect) -> Bool { !simulatedCover }
  func start() {}
  func stop() {}
}
@MainActor final class OtherAudioMonitor {
  var onChange: (() -> Void)?
  var otherAudioPlaying = false
  var supported = false
  var hasWebWallpaper = false
  func start() { fatalError("Audio monitor should never run in this muted fixture") }
  func stop() {}
}
enum ThumbnailCache { static func clear() {} }
enum YouTubeVideo { static func isYouTube(_ url: URL) -> Bool { false } }
@MainActor final class WebSurface: NSView {
  var onError: ((String) -> Void)?
  var fadeAudio = false
  var skipStill = false
  var playingPosition: Double?
  init(url: URL, readAccessRoot: URL?, id: UUID) { fatalError("No web sources permitted") }
  required init?(coder: NSCoder) { fatalError() }
  func apply(_ settings: PlaybackSettings, playing: Bool, volume: Double, fpsCap: Int) {}
  func stop() {}
  func resumeAt(seconds: Double) {}
  func capturePoster() {}
  func reclaimPausedPage() {}
}
