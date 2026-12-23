import Foundation
import Testing
@testable import Wallplayer

struct ManagerTests {
    @Test @MainActor func windowCanReopenWithoutStartingASecondPlaybackEngine() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let item = Wallpaper(id: id, title: "밤바다", kind: .web,
                             url: URL(string: "https://example.com")!, readAccessRoot: nil)
        let disk = LibraryStorage(root: root)
        try disk.save(LibraryState(items: [item]))
        let host = AppModel(root: root)
        let manager = AppModel(root: root, manager: true)
        var actions: [ManagerAction] = []
        manager.sendAction = { actions.append($0) }
        host.displays = [
            DesktopDisplay(id: "a", name: "Mac", isMain: true, frame: CGRect(x: 0, y: 0, width: 960, height: 540)),
            DesktopDisplay(id: "b", name: "외부", isMain: false, frame: CGRect(x: 960, y: 0, width: 960, height: 540))
        ]
        let packet = try JSONEncoder().encode(HostMessage.sync(host.snapshot(0)))
        guard case .sync(let snapshot) = try JSONDecoder().decode(HostMessage.self, from: packet) else {
            Issue.record("Initial sync should contain the library")
            return
        }
        manager.receive(snapshot)
        #expect(manager.items == [item])
        #expect(actions.isEmpty)
        manager.selectedID = id
        manager.targetDisplayID = "b"
        manager.toggleFavorite(id)
        manager.togglePlaylist(id)
        manager.preferences.masterVolume = 0.25
        manager.apply(id, to: "b")
        var settings = PlaybackSettings()
        settings.webZoom = 2
        manager.updateSettings(settings, for: id, displayID: "b")
        #expect(actions.count == 7)
        for (index, action) in actions.enumerated() {
            let packet = try JSONEncoder().encode(ManagerMessage(serial: index + 1, action: action))
            host.process(try JSONDecoder().decode(ManagerMessage.self, from: packet).action)
        }
        manager.receive(host.snapshot(7))
        #expect(actions.count == 7)
        #expect(manager.preferences.masterVolume == 0.25)
        #expect(manager.items.first?.favorite == true)
        #expect(manager.currentID == id)
        #expect(manager.assignments == ["b": id])
        #expect(manager.playlist == [id])
        #expect(manager.settings(for: id, displayID: "a").webZoom == 1)
        #expect(manager.settings(for: id, displayID: "b").webZoom == 2)
        let reopened = AppModel(root: root, manager: true)
        reopened.sendAction = { actions.append($0) }
        reopened.receive(host.snapshot(7))
        #expect(reopened.items == manager.items)
        #expect(actions.count == 7)
        // No await before stop, so the coalesced render is never submitted in this test.
        host.stop()
        let saved = try disk.load()
        #expect(saved.items == manager.items)
        #expect(saved.assignments == ["b": id])
    }

    @Test @MainActor func nextSkipsMissingFileAndPreservesOtherDisplays() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let host = AppModel(root: root)
        let missing = Wallpaper(title: "누락", kind: .video,
                                url: root.appendingPathComponent("no.mp4"), readAccessRoot: nil)
        let site = Wallpaper(title: "별", kind: .web, url: URL(string: "https://example.org")!, readAccessRoot: nil)
        host.items = [missing, site]
        host.targetDisplayID = "external"
        host.assignments = ["other":missing.id]
        host.next()
        #expect(host.assignments == ["other":missing.id, "external":site.id])
        host.clear("external")
        #expect(host.assignments == ["other": missing.id])
        host.stop()
    }
}
