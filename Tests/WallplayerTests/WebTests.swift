import Foundation
import Testing
@testable import Wallplayer

/// Exercise the navigation policy without creating a WKWebView or sending requests.
struct WebTests {
    @Test func aFolderGrantAllowsNestedFramesButKeepsTheEntryPage() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let base = root.resolvingSymlinksInPath()
        let project = base.appendingPathComponent("local", isDirectory: true)
        let sibling = base.appendingPathComponent("local-escape", isDirectory: true)
        try fm.createDirectory(at: project, withIntermediateDirectories: false)
        try fm.createDirectory(at: sibling, withIntermediateDirectories: false)
        let entry = project.appendingPathComponent("index.html")
        let nested = project.appendingPathComponent("inner.html")
        let outside = sibling.appendingPathComponent("index.html")
        for file in [entry, nested, outside] { try Data().write(to: file) }

        let policy = WebSurfacePolicy(url: entry, readAccessRoot: project, allowNetwork: false)
        #expect(policy.permits(entry, mainFrame: true))
        #expect(policy.permits(nested, mainFrame: false))
        #expect(!policy.permits(nested, mainFrame: true))
        #expect(!policy.permits(outside, mainFrame: false))

        // Referenced projects can acquire new symlinks after their initial import.
        let link = project.appendingPathComponent("link.html")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        #expect(!policy.permits(link, mainFrame: false))

        try fm.moveItem(at: project, to: base.appendingPathComponent("moved"))
        try fm.createSymbolicLink(at: project, withDestinationURL: sibling)
        let replaced = WebSurfacePolicy(url: entry, readAccessRoot: project, allowNetwork: true)
        #expect(replaced.readRoot == nil)
        #expect(!replaced.permits(entry, mainFrame: true))
    }

    @Test(arguments: [false, true])
    func singleFileGrantNeverIncludesSiblings(allowNetwork: Bool) throws {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let entry = directory.appendingPathComponent("index.html")
        let sibling = directory.appendingPathComponent("inner.html")
        let remote = try #require(URL(string: "https://example.org/frame"))
        let policy = WebSurfacePolicy(url: entry, readAccessRoot: nil, allowNetwork: allowNetwork)
        #expect(policy.permits(entry, mainFrame: true))
        #expect(!policy.permits(sibling, mainFrame: false))
        #expect(!policy.permits(remote, mainFrame: true))
        #expect(policy.permits(remote, mainFrame: false) == allowNetwork)
        for address in ["about:blank", "about:srcdoc"] {
            let frame = try #require(URL(string: address))
            #expect(policy.permits(frame, mainFrame: false))
            #expect(!policy.permits(frame, mainFrame: true))
        }
    }

    @Test(arguments: [false, true])
    func remoteContentHasNoLocalGrant(allowNetwork: Bool) throws {
        let remote = try #require(URL(string: "https://example.org"))
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("index.html")
        let policy = WebSurfacePolicy(url: remote, readAccessRoot: local, allowNetwork: allowNetwork)
        #expect(policy.readRoot == nil)
        #expect(policy.permits(remote, mainFrame: true) == allowNetwork)
        let frame = try #require(URL(string: "https://example.com/frame"))
        #expect(policy.permits(frame, mainFrame: false) == allowNetwork)
        #expect(!policy.permits(local, mainFrame: true))
        #expect(!policy.permits(local, mainFrame: false))
    }

    @Test(arguments: [
        "https://user@example.org/", "mailto:hi@example.com",
        "data:text/html,foo", "customapp://foobar", "ftp://example.com/file"
    ])
    func rejectCredentialsAndExternalSchemes(_ address: String) throws {
        let remote = try #require(URL(string: "https://example.org"))
        let policy = WebSurfacePolicy(url: remote, readAccessRoot: nil, allowNetwork: true)
        let destination = try #require(URL(string: address))
        #expect(!policy.permits(destination, mainFrame: true))
        #expect(!policy.permits(destination, mainFrame: false))
    }
}
