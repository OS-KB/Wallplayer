import Foundation
import Testing
@testable import Wallplayer

struct SteamWorkshopTests {
    private let fm = FileManager.default

    private func fixture(_ body: (URL) throws -> Void) throws {
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try body(base.resolvingSymlinksInPath())
    }

    @discardableResult
    private func write(_ value: String, in folder: URL, named name: String = "project.json") throws -> URL {
        let file = folder.appendingPathComponent(name, isDirectory: false)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(value.utf8).write(to: file)
        return file
    }

    @Test func parsesOnlyUnambiguousSteamWorkshopIDs() {
        for input in [" 12345678901\n", "https://steamcommunity.com/sharedfiles/filedetails/?id=12345678901&l=koreana",
                      "https://www.steamcommunity.com/workshop/filedetails?searchtext=test&id=12345678901",
                      "steamcommunity.com/workshop/filedetails/?id=12345678901"] {
            #expect(SteamWorkshop.itemID(from: input) == "12345678901")
        }
        for invalid in ["", "0", "-123", "+123", "../123", "１２３", "18446744073709551616",
                        "https://steamcommunity.com.example.org/sharedfiles/filedetails/?id=1",
                        "https://user@steamcommunity.com/sharedfiles/filedetails/?id=1",
                        "https://steamcommunity.com/workshop/browse/?appid=431960",
                        "https://steamcommunity.com/sharedfiles/filedetails/?id=1&id=2",
                        "https://steamcommunity.com/workshop/filedetails/?id=1%2F2"] {
            #expect(SteamWorkshop.itemID(from: invalid) == nil)
        }
    }

    @Test func scansOnlyImmediateProjectDirectoriesAndFiltersByID() throws {
        try fixture { base in
            let library = base.appendingPathComponent("steamapps/workshop/content/431960", isDirectory: true)
            let first = library.appendingPathComponent("100", isDirectory: true)
            let second = library.appendingPathComponent("200", isDirectory: true)
            let json = try write(#"{"title":" Night ","type":"Video","file":"clips\\sky.MP4","workshopid":"200"}"#, in: first)
            let clip = try write("video", in: first, named: "clips/sky.MP4")
            try write(#"{"title":"Day","type":"video","file":"loop.gif"}"#, in: second)
            try write("gif", in: second, named: "loop.gif")
            for relative in ["misc/300", "100/400", "../999/500"] {
                let other = library.appendingPathComponent(relative, isDirectory: true).standardizedFileURL
                try write(#"{"type":"scene","file":"scene.pkg"}"#, in: other)
            }
            try write("{", in: library.appendingPathComponent("600", isDirectory: true))

            let items = try SteamWorkshop.scan(base)
            #expect(items.map(\.id) == ["200", "100"])
            #expect(items.map(\.kind) == [.gif, .video])
            #expect(items.last?.title == "Night")
            #expect(items.last?.source == clip)
            #expect(try SteamWorkshop.scan(library) == items)
            let expected = try #require(items.last)
            #expect(try SteamWorkshop.scan(first) == [expected])
            #expect(try SteamWorkshop.scan(json) == SteamWorkshop.scan(library, matching: "100"))
            #expect(try SteamWorkshop.scan(base, matching: "https://steamcommunity.com/workshop/filedetails/?id=200").first == items.first)
            #expect(try SteamWorkshop.scan(base, matching: "500").isEmpty)
            #expect(try SteamWorkshop.scan(first, matching: "200").isEmpty)
            #expect(throws: (any Error).self) { try SteamWorkshop.scan(base, matching: "../999") }
        }
    }

    @Test func onlyDeclaredRootIndexGrantsWebFolderAccess() throws {
        try fixture { folder in
            try write("html", in: folder, named: "index.html")
            try write(#"{"type":"web","file":"index.html","workshopid":654321}"#, in: folder)
            let web = try SteamWorkshop.project(in: folder)
            #expect(web.id == "654321")
            #expect(web.kind == .web)
            #expect(web.source == folder)
            #expect(web.reason == nil)
            try write(#"{"type":"web","file":"other.html"}"#, in: folder)
            try write("html", in: folder, named: "other.html")
            #expect(try SteamWorkshop.project(in: folder).source == nil)
        }
    }

    @Test func neverFallsBackToPreviewsOrApplications() throws {
        try fixture { folder in
            try write("video", in: folder, named: "movie.mp4")
            try write("gif", in: folder, named: "preview.gif")
            for json in [#"{"type":"scene","file":"scene.pkg","preview":"preview.gif"}"#,
                         #"{"type":"application","file":"movie.mp4"}"#,
                         #"{"type":"video","file":"movie.mp4","preview":"./movie.mp4"}"#,
                         #"{"type":"video","file":"preview.gif"}"#,
                         #"{"type":"video","file":"missing.mov"}"#,
                         #"{"type":"video","file":"scene.pkg"}"#] {
                try write(json, in: folder)
                let item = try SteamWorkshop.project(in: folder)
                #expect(item.source == nil)
                #expect(item.kind == nil)
                #expect(item.reason?.isEmpty == false)
            }
        }
    }

    @Test func rejectsTraversalSymlinksAndOversizedManifests() throws {
        try fixture { base in
            let library = base.appendingPathComponent("431960", isDirectory: true)
            let folder = library.appendingPathComponent("123", isDirectory: true)
            let outside = try write("video", in: library, named: "outside.mp4")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: folder.appendingPathComponent("link.mp4"), withDestinationURL: outside)
            try fm.createSymbolicLink(at: folder.appendingPathComponent("assets"), withDestinationURL: library)
            for file in ["../outside.mp4", "..\\outside.mp4", outside.path, "assets/outside.mp4", "link.mp4",
                         "C:\\video.mp4", "https://example.org/video.mp4", "outside\0.mp4"] {
                let data = try JSONEncoder().encode(["type": "video", "file": file])
                try data.write(to: folder.appendingPathComponent("project.json"))
                #expect(try SteamWorkshop.project(in: folder).source == nil)
            }
            let linked = library.appendingPathComponent("456", isDirectory: true)
            try fm.createSymbolicLink(at: linked, withDestinationURL: folder)
            #expect(throws: (any Error).self) { try SteamWorkshop.project(in: linked) }
            #expect(try SteamWorkshop.scan(library).map(\.id) == ["123"])
            let target = try write(#"{"type":"video","file":"outside.mp4"}"#, in: base, named: "other.json")
            let manifest = folder.appendingPathComponent("project.json")
            try fm.removeItem(at: manifest)
            try fm.createSymbolicLink(at: manifest, withDestinationURL: target)
            #expect(throws: (any Error).self) { try SteamWorkshop.project(in: folder) }
            #expect(try SteamWorkshop.scan(library).isEmpty)
            try fm.removeItem(at: manifest)
            try write(#"{"type":"video","file":"outside.mp4"}"# + String(repeating: " ", count: 1_048_576), in: folder)
            #expect(throws: (any Error).self) { try SteamWorkshop.project(in: folder) }
        }
    }
}
