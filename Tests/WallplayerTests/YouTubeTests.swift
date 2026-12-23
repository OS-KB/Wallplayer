import Foundation
import Testing
@testable import Wallplayer

struct YouTubeTests {
    @Test(arguments: [
        "https://www.youtube.com/watch?v=M7lc1UVf-VE&list=PL123&index=2",
        "https://youtu.be/M7lc1UVf-VE?si=abc",
        "https://m.youtube.com/watch?foo=1&v=M7lc1UVf-VE",
        "https://music.youtube.com/watch?v=M7lc1UVf-VE",
        "https://youtube.com/shorts/M7lc1UVf-VE",
        "https://www.youtube.com/live/M7lc1UVf-VE?feature=share",
        "https://www.youtube.com/embed/M7lc1UVf-VE",
        "https://www.youtube-nocookie.com/embed/M7lc1UVf-VE"
    ])
    func acceptsSingleVideoLinks(_ address: String) throws {
        let input = try #require(URL(string: address))
        let parsed = try #require(YouTubeVideo(url: input))
        #expect(parsed.id == "M7lc1UVf-VE")
        #expect(parsed.start == 0)
        #expect(parsed.privateEmbed == address.contains("youtube-nocookie"))
        let page = parsed.html(volume: 0)
        #expect(page.contains("controls:0"))
        #expect(page.contains("loop:1,playlist:'M7lc1UVf-VE'"))
        #expect(!page.contains("PL123"))
        #expect(!page.contains("/watch?"))
        #expect(!page.contains("si=abc"))
    }

    @Test(arguments: [
        "https://www.youtube.com/", "https://youtube.com/playlist?list=PL123",
        "https://youtube.com/watch?v=short", "https://youtube.com/watch?v=a%27b%3C%3EABC123",
        "https://youtube.com.evil.example/watch?v=M7lc1UVf-VE",
        "https://example.org/embed/M7lc1UVf-VE",
        "https://user:pass@youtu.be/M7lc1UVf-VE", "file:///tmp/watch?v=M7lc1UVf-VE",
        "https://youtu.be/M7lc1UVf-VE/extra", "https://youtube.com/@example"
    ])
    func rejectsUnrelatedPagesAndMalformedIDs(_ address: String) throws {
        let url = try #require(URL(string: address))
        #expect(YouTubeVideo(url: url) == nil)
        #expect(!YouTubeVideo.allowsMainDocument(url))
    }

    @Test func acceptsStartTimesAndIgnoresUnsafeInput() throws {
        for (suffix, seconds) in [("?t=65", 65), ("?start=65", 65), ("#t=1m5s", 65),
                                 ("?t=1h2m3s", 3723), ("?t=-30", 0), ("?t=9999999999999999999999", 0),
                                 ("?t=5%27",0), ("?t=1m99h",0)] {
            let url = try #require(URL(string: "https://youtu.be/M7lc1UVf-VE" + suffix))
            #expect(YouTubeVideo(url: url)?.start == seconds)
        }
        #expect(YouTubeVideo.allowsMainDocument(YouTubeVideo.baseURL))
    }

    @Test func importsStayOnlineAndOldLibraryEntriesResolveAtPlayback() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storage = MediaStore(root: root)
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=M7lc1UVf-VE"))
        let imported = try await storage.prepare(url, copy: true, id: UUID())
        #expect(imported.kind == .web)
        #expect(imported.url == url)
        #expect(!imported.copied)
        #expect(imported.readAccessRoot == nil)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        let legacy = Wallpaper(title: "www.youtube.com", kind: .web, url: url)
        let item = try JSONDecoder().decode(Wallpaper.self, from: JSONEncoder().encode(legacy))
        #expect(OnlineWallpaperSource(item) == .youTube)
        let offline = WebSurfacePolicy(url: item.url, readAccessRoot: nil, allowNetwork: false)
        #expect(!offline.permits(item.url, mainFrame: true))
        let invalid = try #require(URL(string: "https://www.youtube.com/playlist?list=PL123"))
        await #expect(throws: (any Error).self) { try await storage.prepare(invalid, copy: false, id: UUID()) }
    }
}
