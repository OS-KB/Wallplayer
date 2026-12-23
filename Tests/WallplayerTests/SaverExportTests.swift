import Foundation
import Testing
@testable import Wallplayer

struct SaverExportTests {
    /// These checks must fail before AVFoundation or codesign can be invoked.
    private func fixture(_ body: (URL, URL, URL) async throws -> Void) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let template = root.appendingPathComponent("Template.saver", isDirectory: true)
        try fm.createDirectory(at: template, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let input = root.appendingPathComponent("input.mov")
        let bytes = Data("unchanged video".utf8)
        try bytes.write(to: input)
        try await body(input, template, root.appendingPathComponent("Output.saver"))
        #expect(try Data(contentsOf: input) == bytes)
        let files = try fm.contentsOfDirectory(atPath: root.path)
        #expect(!files.contains { $0.hasPrefix(".wallplayer-") })
    }

    private func rejected(_ video: URL, _ template: URL, _ output: URL, message: String) async {
        do {
            try await SaverExporter.export(video: video, template: template, destination: output)
            Issue.record("A rejected export unexpectedly succeeded")
        } catch {
            #expect(error.localizedDescription.contains(message))
        }
    }

    @Test func rejectsRemoteGIFAndLinkedSources() async throws {
        try await fixture { input, template, output in
            let remote = try #require(URL(string: "https://example.invalid/sample.mp4"))
            let gif = input.deletingPathExtension().appendingPathExtension("gif")
            let link = input.deletingPathExtension().appendingPathExtension("mp4")
            try FileManager.default.copyItem(at: input, to: gif)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: input)
            for url in [remote, gif, link] {
                await rejected(url, template, output, message: L("동영상 파일", "video file"))
            }
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    @Test func neverReplacesAnExistingSaverOrFollowsALink() async throws {
        try await fixture { input, template, output in
            let fm = FileManager.default
            try fm.createDirectory(at: output, withIntermediateDirectories: false)
            let note = output.appendingPathComponent("note.txt")
            let bytes = Data("keep me".utf8)
            try bytes.write(to: note)
            await rejected(input, template, output, message: L("덮어쓸 수 없습니다", "overwrite"))
            let link = output.deletingLastPathComponent().appendingPathComponent("Link.saver")
            try fm.createSymbolicLink(at: link, withDestinationURL: output)
            await rejected(input, template, link, message: L("덮어쓸 수 없습니다", "overwrite"))
            #expect(try Data(contentsOf: note) == bytes)
        }
    }

    @Test func neverExportsIntoItsOwnTemplate() async throws {
        try await fixture { input, template, _ in
            await rejected(input, template, template, message: L("겹치지 않는", "separate from"))
            await rejected(input, template, template.appendingPathComponent("Nested.saver"), message: L("겹치지 않는", "separate from"))
            let contents = try FileManager.default.contentsOfDirectory(atPath: template.path)
            #expect(contents.isEmpty)
        }
    }
}
