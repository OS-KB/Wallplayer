import Foundation
import Testing
@testable import Wallplayer

struct MediaTests {
    /// Each invocation has an independent root, even for parallel parameterized tests.
    private func fixture(_ body: (URL, URL, MediaStore) async throws -> Void) async throws {
        let fm = FileManager.default
        let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = temporary.appendingPathComponent("Source", isDirectory: true)
        let support = temporary.appendingPathComponent("Support", isDirectory: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporary) }
        try await body(source.resolvingSymlinksInPath(), support, MediaStore(root: support))
    }

    @Test func remoteURLsNeverBecomeManagedCopies() async throws {
        try await fixture { _, support, store in
            let address = try #require(URL(string: "https://example.org/test/page?a=42#place"))
            let remote = try await store.prepare(address, copy: true, id: UUID())
            #expect(!remote.copied)
            #expect(remote.kind == .web)
            #expect(remote.title == "example.org")
            #expect(remote.url == address)
            #expect(remote.readAccessRoot == nil)
            #expect(!FileManager.default.fileExists(atPath: support.path))
            for input in ["data:text/plain,hello", "https://user:pass@example.org", "ftp://example.org"] {
                let invalid = try #require(URL(string: input))
                await #expect(throws: (any Error).self) {
                    _ = try await store.prepare(invalid, copy: false, id: UUID())
                }
            }
        }
    }

    @Test(arguments: ["mP4", "mov", "M4V", "GIF"])
    func referenceAndCopyLifecycles(_ ext: String) async throws {
        try await fixture { source, _, store in
            let file = source.appendingPathComponent("비 오는 날." + ext)
            let data = Data("test payload".utf8)
            try data.write(to: file)
            let id = UUID()
            let reference = try await store.prepare(file, copy: false, id: id)
            #expect(!reference.copied)
            #expect(reference.kind == (ext == "GIF" ? .gif : .video))
            #expect(reference.title == "비 오는 날")
            #expect(reference.url.path == file.path)
            #expect(reference.readAccessRoot == nil)
            try await store.removeCopy(id: id)
            #expect(try Data(contentsOf: file) == data)
            let copy = try await store.prepare(file, copy: true, id: id)
            #expect(copy.copied)
            #expect(copy.url != file)
            let marker = copy.url.deletingLastPathComponent().appendingPathComponent(".wallplayer-copy")
            #expect(try String(contentsOf: marker, encoding: .utf8) == id.uuidString)
            #expect(try Data(contentsOf: copy.url) == data)
            #expect(await store.managedBytes() == Int64(data.count))
            await #expect(throws: (any Error).self) {
                _ = try await store.prepare(file, copy: true, id: id)
            }
            await #expect(throws: (any Error).self) {
                _ = try await store.prepare(copy.url, copy: false, id: UUID())
            }
            try await store.removeCopy(id: id)
            try await store.removeCopy(id: id)
            #expect(await store.managedBytes() == 0)
            #expect(!FileManager.default.fileExists(atPath: copy.url.path))
            #expect(try Data(contentsOf: file) == data)
        }
    }

    @Test func siteImportsChooseAnEntryAndLimitReadScope() async throws {
        try await fixture { source, _, store in
            let only = source.appendingPathComponent("start.htm")
            let other = source.appendingPathComponent("other.html")
            let entry = source.appendingPathComponent("Index.html")
            let data = Data("abc".utf8)
            try data.write(to: only)
            let site = try await store.prepare(source, copy: false, id: UUID())
            #expect(site.url == only)
            #expect(site.readAccessRoot?.path == source.path)
            try data.write(to: other)
            await #expect(throws: (any Error).self) {
                _ = try await store.prepare(source, copy: true, id: UUID())
            }
            try data.write(to: entry)
            let singleID = UUID()
            let single = try await store.prepare(entry, copy: true, id: singleID)
            #expect(single.kind == .web)
            #expect(single.readAccessRoot == single.url)
            #expect(await store.managedBytes() == 3)
            try await store.removeCopy(id: singleID)
            let copy = try await store.prepare(source, copy: true, id: UUID())
            #expect(copy.title == "Source")
            #expect(copy.url.lastPathComponent == entry.lastPathComponent)
            let folder = try #require(copy.readAccessRoot)
            #expect(copy.url.deletingLastPathComponent().path == folder.path)
            #expect(folder.path != source.path)
            #expect(try Data(contentsOf: folder.appendingPathComponent("start.htm")) == data)
            #expect(await store.managedBytes() == 9)
        }
    }

    @Test func rejectRecursiveCopiesAndLinkedResources() async throws {
        try await fixture { source, _, store in
            let entry = source.appendingPathComponent("index.html")
            try Data("ok".utf8).write(to: entry)
            let recursive = MediaStore(root: source.appendingPathComponent("Support"))
            await #expect(throws: (any Error).self) {
                _ = try await recursive.prepare(source, copy: true, id: UUID())
            }
            let link = source.appendingPathComponent("linked")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source.deletingLastPathComponent())
            for copy in [true, false] {
                await #expect(throws: (any Error).self) {
                    _ = try await store.prepare(source, copy: copy, id: UUID())
                }
            }
            #expect(await store.managedBytes() == 0)
        }
    }

    @Test func deletionRequiresAnOwnedDirectoryAndMatchingMarker() async throws {
        try await fixture { source, support, store in
            let fm = FileManager.default
            let original = source.appendingPathComponent("original.mp4")
            let data = Data("keep me".utf8)
            try data.write(to: original)
            let id = UUID()
            let directory = support.appendingPathComponent("Media").appendingPathComponent(id.uuidString)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            await #expect(throws: (any Error).self) { try await store.removeCopy(id: id) }
            let marker = directory.appendingPathComponent(".wallplayer-copy")
            try Data(UUID().uuidString.utf8).write(to: marker)
            await #expect(throws: (any Error).self) { try await store.removeCopy(id: id) }
            try fm.removeItem(at: directory)
            try fm.createSymbolicLink(at: directory, withDestinationURL: source)
            await #expect(throws: (any Error).self) { try await store.removeCopy(id: id) }
            #expect(try Data(contentsOf: original) == data)
            #expect(await store.managedBytes() == 0)
        }
    }

    @Test func anUnexpectedSiblingIsNeverDeleted() async throws {
        try await fixture { source, _, store in
            let id = UUID()
            let original = source.appendingPathComponent("sample.mov")
            let data = Data("do not delete".utf8)
            try data.write(to: original)
            let copy = try await store.prepare(original, copy: true, id: id)
            let unrelated = copy.url.deletingLastPathComponent().appendingPathComponent("notes.txt")
            try data.write(to: unrelated)
            await #expect(throws: (any Error).self) { try await store.removeCopy(id: id) }
            #expect(try Data(contentsOf: unrelated) == data)
            #expect(try Data(contentsOf: original) == data)
        }
    }
}
