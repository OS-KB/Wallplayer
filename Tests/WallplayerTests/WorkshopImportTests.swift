import Foundation
import Testing
@testable import Wallplayer

@MainActor
struct WorkshopImportTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.resolvingSymlinksInPath()
    }

    private func makeProject(in root: URL, id: String = "1234") throws -> WorkshopItem {
        let folder = root.appendingPathComponent("steamapps/workshop/content/431960/" + id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"type":"web","title":"Moon","file":"index.html"}"#.utf8)
            .write(to: folder.appendingPathComponent("project.json"))
        try Data("<p>Moon</p>".utf8).write(to: folder.appendingPathComponent("index.html"))
        return try SteamWorkshop.project(in: folder)
    }

    private func waitForImport(_ model: AppModel) async throws {
        for _ in 0..<500 {
            if !model.isImporting { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Import did not finish")
    }

    @Test func routesWorkshopDropsLocallyAndSendsOnlySelectedFoldersAndDisplay() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try makeProject(in: root)
        let link = try #require(URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=1234"))
        let manager = AppModel(root: root, manager: true)
        manager.targetDisplayID = "right"
        var actions: [ManagerAction] = []
        manager.sendAction = { actions.append($0) }
        for drop in [link, item.folder, item.folder.deletingLastPathComponent()] {
            manager.importURLs([drop])
            #expect(manager.workshopRequest?.url == drop)
        }
        manager.importURLs([item.folder.appendingPathComponent("project.json")])
        #expect(manager.workshopRequest?.url == item.folder)
        #expect(actions.isEmpty)
        manager.importWorkshop([item, item], applyFirst: true)
        #expect(manager.workshopRequest == nil)
        try #require(actions.count == 1)
        let encoded = try JSONEncoder().encode(actions[0])
        guard case .importWorkshop(let folders, let display) = try JSONDecoder().decode(ManagerAction.self, from: encoded) else {
            Issue.record("Expected a Workshop import")
            return
        }
        #expect(folders == [item.folder])
        #expect(display == "right")
        #expect(!String(decoding: encoded, as: UTF8.self).contains(item.title))
    }

    @Test func downloadAndApplyChecksTheActualFileTypeAgainInThePlayer() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let client = SteamCMD(base: root)
        let project = try makeProject(in: client.library)
        let host = AppModel(root: root)
        host.displays = [DesktopDisplay(id: "main", name: "Mac", isMain: true, frame: .zero)]
        host.process(.applySteamMedia(project.id, "main"))
        try await waitForImport(host)
        #expect(host.items.isEmpty)
        #expect(host.assignments.isEmpty)
        #expect(!host.statusText.isEmpty)
        // Explicit review is a different action. Its web permissions start off.
        host.process(.importWorkshop([project.folder], nil))
        try await waitForImport(host)
        #expect(host.items.count == 1 && host.items[0].settings.allowNetwork == false)
        #expect(host.assignments.isEmpty)
        host.stop()
    }

    @Test func copiedWebProjectIsOfflineAndDeduplicatedAcrossRelaunches() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let item = try makeProject(in: root)
        var state = LibraryState()
        state.preferences.copyOnImport = true
        try LibraryStorage(root: library).save(state)
        let host = AppModel(root: library)
        host.importWorkshop([item], applyFirst: false)
        try await waitForImport(host)
        let wallpaper = try #require(host.items.first)
        #expect(wallpaper.title == "Moon")
        #expect(wallpaper.workshopID == "1234")
        #expect(wallpaper.copied && !wallpaper.settings.allowNetwork)
        #expect(wallpaper.readAccessRoot != item.folder)
        #expect(!wallpaper.isMissing)
        let restored = AppModel(root: library)
        restored.process(.importWorkshop([item.folder], nil))
        try await waitForImport(restored)
        #expect(restored.items == [wallpaper])
        #expect(restored.selectedID == wallpaper.id)
        #expect(restored.assignments.isEmpty)
        restored.resetSettings(for: wallpaper.id, displayID: "")
        #expect(restored.items.first?.settings.allowNetwork == false)
        restored.stop()
    }

    @Test func changedManifestNeverTriggersApplyOfAnotherProject() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let stale = try makeProject(in: root)
        let valid = try makeProject(in: root, id: "5678")
        try Data(#"{"type":"scene","file":"scene.pkg"}"#.utf8).write(to: stale.folder.appendingPathComponent("project.json"))
        let host = AppModel(root: root.appendingPathComponent("Library"))
        host.displays = [DesktopDisplay(id: "main", name: "Mac", isMain: true, frame: .zero)]
        host.importWorkshop([stale, valid], applyFirst: true)
        try await waitForImport(host)
        #expect(host.items.map(\.workshopID) == ["5678"])
        #expect(host.items.first?.copied == false)
        #expect(!host.statusText.isEmpty)
        #expect(host.assignments.isEmpty)
        host.process(.importWorkshop([valid.folder], "unplugged"))
        try await waitForImport(host)
        #expect(host.assignments.isEmpty)
        #expect(host.items.count == 1)
        // Stop before the next run-loop pass so this test never creates playback windows.
        host.onIdle = { [weak host] in host?.stop() }
        host.process(.importWorkshop([valid.folder], "main"))
        host.targetDisplayID = "other"
        try await waitForImport(host)
        #expect(host.assignments["main"] == host.items.first?.id)
        #expect(host.assignments.count == 1)
    }

    @Test func mixedDropDoesNotTurnWorkshopLinkIntoWebWallpaper() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let host = AppModel(root: root)
        let workshop = try #require(URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=1234"))
        let ordinary = try #require(URL(string: "https://example.com/"))
        host.importURLs([workshop, ordinary])
        try await waitForImport(host)
        #expect(host.items.map(\.url) == [ordinary])
        #expect(!host.statusText.isEmpty)
    }

    private func namedFolder(_ name: String, under root: URL, manifest: String) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(manifest.utf8).write(to: folder.appendingPathComponent("project.json"))
        try Data("<p>Example</p>".utf8).write(to: folder.appendingPathComponent("index.html"))
        return folder
    }

    @Test func renamedFoldersRouteByManifestAndNeverBecomeOrdinaryWebsitesInMixedDrops() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let web = try namedFolder("Night Sky", under: root, manifest: #"{"type":"web","file":"index.html"}"#)
        let video = try namedFolder("Ocean", under: root, manifest: #"{"type":"video","file":"ocean.mp4"}"#)
        try Data("movie".utf8).write(to: video.appendingPathComponent("ocean.mp4"))
        let scene = try namedFolder("Snow", under: root, manifest: #"{"type":"scene","file":"scene.pkg"}"#)
        let site = try namedFolder("Website", under: root, manifest: #"{"type":"website","file":"index.html"}"#)
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let manager = AppModel(root: library, manager: true)
        var actions: [ManagerAction] = []
        manager.sendAction = { actions.append($0) }
        for project in [web, video, scene] {
            manager.importURLs([project])
            try await waitForImport(manager)
            #expect(manager.workshopRequest?.url == project)
            manager.workshopRequest = nil
        }
        #expect(actions.isEmpty)
        manager.importURLs([site])
        try await waitForImport(manager)
        #expect(manager.workshopRequest == nil)
        #expect(actions.count == 1)

        let host = AppModel(root: library)
        host.importURLs([web, site, video, scene])
        try await waitForImport(host)
        #expect(host.items.map(\.readAccessRoot) == [site])
        #expect(host.items.first?.settings.allowNetwork == true)
        #expect(!host.statusText.isEmpty)
    }

    @Test func renamedWorkshopDoesNotInheritOrdinaryWebsitePermissionsAndKeepsExplicitChoices() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try namedFolder("Moon", under: root, manifest: #"{"type":"web","file":"index.html"}"#)
        let entry = folder.appendingPathComponent("index.html")
        let project = try SteamWorkshop.project(in: folder)
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let website = Wallpaper(title: "Existing online folder", kind: .web, url: entry, readAccessRoot: folder)
        var single = Wallpaper(title: "Only this file", kind: .web, url: entry, readAccessRoot: entry)
        single.settings.allowNetwork = false
        try LibraryStorage(root: library).save(LibraryState(items: [website, single]))
        let host = AppModel(root: library)
        host.importWorkshop([project], applyFirst: false)
        try await waitForImport(host)
        try #require(host.items.count == 3)
        #expect(Array(host.items.prefix(2)) == [website, single])
        let imported = host.items[2]
        #expect(imported.workshopID == nil)
        #expect(imported.isWorkshopProject)
        #expect(imported.readAccessRoot == folder)
        #expect(!imported.settings.allowNetwork)

        host.items[2].settings.allowNetwork = true
        host.markOnboarded()
        let restored = AppModel(root: library)
        restored.importWorkshop([project], applyFirst: false)
        try await waitForImport(restored)
        try #require(restored.items.count == 3)
        #expect(restored.selectedID == imported.id)
        #expect(restored.items[2].settings.allowNetwork)
        restored.resetSettings(for: imported.id, displayID: "")
        #expect(!restored.items[2].settings.allowNetwork)
        #expect(Array(restored.items.prefix(2)) == [website, single])
        restored.stop()
    }
}
