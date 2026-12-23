import Foundation
import Testing
@testable import Wallplayer

struct StabilityTests {
    private func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    @Test func readsPreConsentLibraryWithoutResettingUserChoices() throws {
        // Frozen keys from the pre-consent schema. Encoding current Preferences
        // here would mask a future break in backwards compatibility.
        let root = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let storage = LibraryStorage(root: root)
        let legacy = Data("""
            {
              "preferences": {
                "dockMode": "hidden", "copyOnImport": true,
                "pauseFullscreen": true, "pauseCovered": false,
                "limitBattery": true, "pauseLowPower": true, "pauseApps": ["example.player"],
                "muted": false, "masterVolume": 0.35, "muteOtherAudio": true,
                "muteFullscreen": false, "mainAudioOnly": true, "fadeAudio": false,
                "playlistEnabled": false, "playlistMinutes": 90, "shuffle": true,
                "showFavorites": true, "showRecent": false, "showTransport": true, "showDisplays": true
              },
              "items": [], "assignments": {}, "playlist": [], "paused": true
            }
            """.utf8)
        try legacy.write(to: storage.file)
        let state = try storage.load()
        #expect(state.paused && !state.preferences.youtubeAllowed)
        #expect(state.preferences.dockMode == .hidden)
        #expect(state.preferences.pauseApps == ["example.player"])
        #expect(state.preferences.masterVolume == 0.35)
        #expect(!state.preferences.pauseCovered && !state.preferences.showRecent)
        #expect(try Data(contentsOf: storage.file) == legacy)
        try storage.save(state)
        #expect(try storage.load() == state)
    }

    @Test @MainActor func immediateQuitPersistsEditsAndKeepsDisconnectedDisplayOverrides() throws {
        let root = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = LibraryStorage(root: root)
        var item = Wallpaper(title: "Original", kind: .video, url: root.appendingPathComponent("clip.mp4"))
        var external = PlaybackSettings()
        external.fit = .original
        external.volume = 0.2
        item.displaySettings["external"] = external
        let assigned = ["internal": item.id, "external": item.id]
        try storage.save(LibraryState(items: [item], assignments: assigned, paused: true))

        let model = AppModel(root: root)
        model.displays = [DesktopDisplay(id: "internal", name: "Display", isMain: true,
                                         frame: CGRect(x: 0, y: 0, width: 960, height: 540))]
        var local = PlaybackSettings()
        local.zoom = 1.25
        model.updateSettings(local, for: item.id, displayID: "internal")
        model.rename(item.id, to: "Renamed")
        // Close synchronously, before the delayed save or render can run.
        model.stop()

        let saved = try storage.load()
        let restored = try #require(saved.items.first)
        #expect(restored.title == "Renamed")
        #expect(saved.paused && saved.assignments == assigned)
        #expect(restored.displaySettings == ["internal": local, "external": external])
        #expect(restored.settings == PlaybackSettings())
    }

    @Test @MainActor func brokenLibraryRemainsUntouchedAfterSettingsEditsAndQuit() throws {
        let root = scratchDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = LibraryStorage(root: root).file
        let damaged = Data("{\"items\":[".utf8)
        try damaged.write(to: file)
        let model = AppModel(root: root)
        #expect(!model.statusText.isEmpty)
        model.toggleMute()
        model.markOnboarded()
        model.stop()
        #expect(try Data(contentsOf: file) == damaged)
    }

    @Test @MainActor func acceptingConsentAfterUnplugDoesNotApplyToAnotherScreen() throws {
        let model = AppModel(root: scratchDirectory(), manager: true)
        let clip = Wallpaper(title: "Clip", kind: .web, url: URL(string: "https://youtu.be/abcdefghijk")!)
        model.items = [clip]
        let internalScreen = DesktopDisplay(id: "internal", name: "Display", isMain: true,
                                            frame: CGRect(x: 0, y: 0, width: 960, height: 540))
        let external = DesktopDisplay(id: "external", name: "Display", isMain: false,
                                      frame: CGRect(x: 960, y: 0, width: 960, height: 540))
        model.displays = [internalScreen, external]
        var commands: [ManagerAction] = []
        model.sendAction = { commands.append($0) }
        model.apply(clip.id, to: external.id)
        let request = try #require(model.pendingYouTube)
        model.displays = [internalScreen]
        model.acceptYouTube(request)
        #expect(model.pendingYouTube == nil)
        #expect(model.preferences.youtubeAllowed)
        #expect(commands.count == 1)
        guard case .preferences = commands.first else {
            Issue.record("Only the privacy preference should be sent when the destination disappears.")
            return
        }
    }
}
