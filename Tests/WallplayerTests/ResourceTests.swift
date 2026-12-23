import Foundation
import Testing
@testable import Wallplayer

struct ResourceTests {
    @Test @MainActor func cachedLookupsSurviveReorderRemovalAndIDReuse() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(root: root, manager: true)
        let items = (0..<40).map { i in
            Wallpaper(id: UUID(), title: "영상 \(i)", kind: .video,
                      url: root.appendingPathComponent("\(i).mp4"), readAccessRoot: nil)
        }
        model.items = items
        for item in items { #expect(model.wallpaper(for: item.id) == item) }
        let last = try #require(items.last)
        model.currentID = last.id
        model.items.reverse()
        #expect(model.current == last)
        model.items.removeFirst()
        #expect(model.current == nil)
        model.items = [last]
        model.items[0].title = "이름 변경"
        #expect(model.current?.title == "이름 변경")
        model.items.removeAll()
        #expect(model.current == nil)
    }

    @Test func restoredYouTubeTimeDoesNotOverwriteLoopStart() throws {
        let url = try #require(URL(string: "https://youtu.be/M7lc1UVf-VE?t=20"))
        let video = try #require(YouTubeVideo(url: url))
        let page = video.html(volume: 0, resumeAt: 123)
        #expect(page.contains("start:20,"))
        #expect(page.contains("const position = 123;"))
        #expect(page.components(separatedBy: "player.seekTo(").count == 2)
        #expect(video.html(volume: 0, resumeAt: -3).contains("const position = 0;"))
    }

    @Test @MainActor func exportKeepsTheManagerAliveUntilCompletion() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(root: root, manager: true)
        var completed = false
        model.onIdle = { completed = true }
        model.beginExport()
        #expect(model.busy && model.isExporting)
        #expect(!completed)
        model.endExport()
        #expect(!model.busy && !model.isExporting)
        #expect(completed)
    }
}
