import Foundation
import Testing
@testable import Wallplayer

struct AppIdentityTests {
    @Test func footerUsesReleaseMetadata() {
        let info = AppIdentity(info: [
            "CFBundleShortVersionString": "3.2.1",
            "CFBundleVersion": "42",
            "NSHumanReadableCopyright": "© Test Author"
        ])
        #expect(info.release == "3.2.1 (42)")
        #expect(info.copyright == "© Test Author")
        #expect(AppIdentity.name == "Wallplayer")
    }

    @Test func openSourceLabelIsSeparateFromTheName() {
        #expect(AppIdentity.tagline == "Free And OpenSource")
        #expect(!AppIdentity.name.contains(AppIdentity.tagline))
    }

    @Test func handlesUnbundledBuilds() {
        #expect(AppIdentity(info: [:]).release == L("개발 빌드", "Development build"))
        #expect(AppIdentity(info: ["CFBundleShortVersionString": "3.0"]).release == "3.0")
    }

    @Test func libraryUsesTheAppName() {
        #expect(AppIdentity.storageName == "Wallplayer")
        #expect(SteamCMD.local.base.lastPathComponent == AppIdentity.name)
    }

    @Test func appAndSaverMatchTheirRuntimeIdentifiersAndRelease() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        func read(_ file: String) throws -> [String: Any] {
            let data = try Data(contentsOf: sources.appendingPathComponent(file))
            return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        }
        let app = try read("Info.plist")
        let saver = try read("ScreenSaver/Info.plist")
        #expect(AppIdentity.identifier == "app.wallplayer.mac")
        #expect(app["CFBundleIdentifier"] as? String == AppIdentity.identifier)
        #expect(saver["CFBundleIdentifier"] as? String == AppIdentity.saverIdentifier)
        for info in [app, saver] {
            #expect(info["CFBundleName"] as? String == AppIdentity.name)
            #expect(info["CFBundleDisplayName"] as? String == AppIdentity.name)
        }
        #expect(AppIdentity(info: app).release == AppIdentity(info: saver).release)
    }

    @Test func webPlayerUsesMatchingNamesForEventsAndControl() throws {
        let url = try #require(URL(string: "https://youtu.be/M7lc1UVf-VE"))
        let video = try #require(YouTubeVideo(url: url))
        let page = video.html(volume: 0)
        #expect(page.contains("window.webkit.messageHandlers.wallplayerEvents.postMessage(code)"))
        #expect(page.contains("window.wallplayerControl = (play, level, fade)"))
    }
}
