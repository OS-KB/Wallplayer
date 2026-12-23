import Foundation
import Testing
@testable import Wallplayer

struct StudioTests {
    @Test func appearanceHasItsOwnSettingsTab() throws {
        let panes = SettingsPane.allCases
        let general = try #require(panes.firstIndex(of: .general))
        #expect(panes.firstIndex(of: .appearance) == general + 1)
        #expect(SettingsPane.appearance.title == L("외관", "Appearance"))
        #expect(Set(panes.map(\.title)).count == panes.count)
        #expect(StudioTheme.allCases.map(\.title) == [L("라이트", "Light"), L("다크", "Dark")])
    }

    @Test func stableModes() {
        #expect(StudioTheme.allCases.map(\.rawValue) == ["light", "dark"])
        #expect(StudioTheme.initial == .dark)
        #expect(StudioTheme.light.background != StudioTheme.dark.background)
        let name = "test.wallplayer." + UUID().uuidString
        guard let store = UserDefaults(suiteName: name) else { Issue.record("Missing test defaults"); return }
        defer { store.removePersistentDomain(forName: name) }
        for (from, expected) in [("graphite","dark"), ("dark","dark"), ("light","light")] {
            store.set(from, forKey: StudioTheme.key)
            StudioTheme.restore(store)
            #expect(store.string(forKey: StudioTheme.key) == expected)
        }
    }

    @Test func englishIsTheDefaultEvenOnAKoreanMac() throws {
        let name = "test.wallplayer." + UUID().uuidString
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set(["ko-KR", "en"], forKey: "AppleLanguages")
        #expect(AppLanguage.read(store) == .english)
        #expect(AppLanguage.allCases.map(\.title) == ["English", "한국어"])
        for language in AppLanguage.allCases {
            store.set(language.rawValue, forKey: AppLanguage.key)
            #expect(AppLanguage.read(store) == language)
            let data = try JSONEncoder().encode(ManagerAction.language(language))
            guard case .language(let decoded) = try JSONDecoder().decode(ManagerAction.self, from: data)
                else { Issue.record("Language action was lost"); return }
            #expect(decoded == language)
        }
        store.set("invalid", forKey: AppLanguage.key)
        #expect(AppLanguage.read(store) == .english)
    }

    @Test @MainActor func languageCanChangeInBothDirections() {
        let selection = LanguageSelection(.english)
        selection.set(.korean)
        #expect(selection.value == .korean)
        selection.set(.english)
        #expect(selection.value == .english)
    }

    @Test func legacyLibrariesDoNotImplyConsent() throws {
        var settings = Preferences()
        settings.showFavorites = false
        let previous = try JSONEncoder().encode(settings)
        #expect(!String(decoding: previous, as: UTF8.self).contains("youtubeConsentVersion"))
        var decoded = try JSONDecoder().decode(Preferences.self, from: previous)
        #expect(!decoded.youtubeAllowed && !decoded.showFavorites)
        decoded.youtubeConsentVersion = 99
        #expect(!decoded.youtubeAllowed)
    }

    @Test @MainActor func consentIsAppliedBeforeAssignmentAndCanBeRevoked() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let host = AppModel(root: root)
        let window = AppModel(root: root, manager: true)
        let clip = Wallpaper(title: "Remote", kind: .web, url: URL(string: "https://youtu.be/abcdefghijk")!)
        let web = Wallpaper(title: "Web", kind: .web, url: URL(string: "https://example.org/")!)
        host.items = [clip, web]
        host.displays = [DesktopDisplay(id: "A", name: "Display", isMain: true,
                                        frame: CGRect(x: 0, y: 0, width: 960, height: 540))]
        window.sendAction = { host.process($0) }
        window.receive(host.snapshot(0))
        #expect(!window.needsConsent(web))
        window.apply(clip.id, to: "A")
        #expect(host.assignments.isEmpty)
        let request = try #require(window.pendingYouTube)
        window.acceptYouTube(request)
        #expect(host.preferences.youtubeAllowed)
        #expect(host.assignments["A"] == clip.id)
        window.receive(host.snapshot(2))
        #expect(!window.waitingForConsent)
        window.preferences.youtubeAllowed = false
        #expect(host.waitingForConsent)
        #expect(host.needsConsent(clip))
        host.stop()
        let saved = try LibraryStorage(root: root).load()
        #expect(!saved.preferences.youtubeAllowed)
        #expect(saved.assignments["A"] == clip.id)
    }

    @Test @MainActor func menuConsentKeepsWallpaperAndTargetUntilApproval() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let host = AppModel(root: root)
        defer { host.stop() }
        let item = Wallpaper(title: "Remote", kind: .web, url: URL(string: "https://youtu.be/abcdefghijk")!)
        host.items = [item]
        var request: ShowPanel?
        host.openPanel = { request = $0 }
        host.apply(item.id, to: "secondary")
        #expect(!host.preferences.youtubeAllowed)
        #expect(host.assignments.isEmpty)
        let data = try JSONEncoder().encode(try #require(request))
        guard case let .youTube(id, display) = try JSONDecoder().decode(ShowPanel.self, from: data) else {
            Issue.record("Missing consent request from menu")
            return
        }
        #expect(id == item.id)
        #expect(display == "secondary")
    }
}
