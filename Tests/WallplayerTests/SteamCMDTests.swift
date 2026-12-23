import Foundation
import Testing
@testable import Wallplayer

/// No network, Steam installation, account or real Workshop item is used by this suite.
struct SteamCMDTests {
    private let fm = FileManager.default

    private func fixture() throws -> SteamCMD {
        let dir = fm.temporaryDirectory.appendingPathComponent("Test Library " + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        return SteamCMD(base: dir.resolvingSymlinksInPath())
    }

    @Test func onlyAnExactNumericIDAndAccountReachSteamCMD() throws {
        let test = try fixture()
        defer { try? fm.removeItem(at: test.base) }
        let link = "https://steamcommunity.com/sharedfiles/filedetails/?id=123456&l=koreana"
        let id = try #require(SteamWorkshop.itemID(from: link))
        let command = try test.downloadArguments(id: id, user: "demo_1")
        #expect(command == ["+@ShutdownOnFailedCommand", "1", "+@NoPromptForPassword", "1",
                            "+@sSteamCmdForcePlatformType", "windows",
                            "+force_install_dir", "../../workshop", "+login", "demo_1",
                            "+workshop_download_item", "431960", "123456", "+quit"])
        let process = test.process(command)
        #expect(process.currentDirectoryURL == test.tool)
        #expect(process.environment?["HOME"] == test.client.path)
        let location = test.tool.appendingPathComponent(command[7], isDirectory: true).standardizedFileURL
        #expect(location == test.library)
        for invalid in [link, "", "0", "+1", "1\n", "1 +quit", "1/2", "001", "18446744073709551616"] {
            #expect(throws: SteamCMD.Failure.item) { try test.downloadArguments(id: invalid, user: "test") }
            #expect(throws: SteamCMD.Failure.item) { try test.downloadedProject(id: invalid) }
        }
        for invalid in ["", "anonymous", "-a", "a;quit", "a\nb", "+quit", "a b", "🧑", String(repeating: "a", count: 65)] {
            #expect(throws: SteamCMD.Failure.signIn) { try test.downloadArguments(id: id, user: invalid) }
        }
        #expect(!fm.fileExists(atPath: test.client.path))
    }

    @Test func librarySearchRecognizesOnlyItemLinksAndDropsTrackingFields() {
        #expect(WorkshopRequest.searchLink("steamcommunity.com/workshop/filedetails/?id=789&other=value")?.absoluteString ==
                "https://steamcommunity.com/sharedfiles/filedetails/?id=789")
        for input in ["123", "Steam", "Night", "https://example.com/sharedfiles/filedetails/?id=12"] {
            #expect(WorkshopRequest.searchLink(input) == nil)
        }
        #expect(SteamCMD.validAccountName("example.user@example.com"))
        #expect(!SteamCMD.validAccountName("@NoPromptForPassword"))
    }

    @Test func manifestIsBoundToTheExactBootstrapPackageAndDigest() throws {
        let test = try fixture()
        defer { try? fm.removeItem(at: test.base) }
        let hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let name = "steamcmd_osx.zip." + String(repeating: "a", count: 40)
        let manifest = """
        "osx"
        {
            "steamcmd_bins_osx"
            {
                "size" "999"
            }
            "steamcmd_osx"
            {
                "file" "\(name)"
                "size" "3"
                "sha2" "\(hash)"
                "zipvz" "ignored"
            }
        }
        """
        let package = try SteamCMD.Package(manifest: manifest)
        #expect(package.bytes == 3)
        #expect(package.file == name)
        let file = test.base.appendingPathComponent("fixture")
        try Data("abc".utf8).write(to: file)
        try package.validate(file)
        for invalid in ["abcd", "xyz"] {
            try Data(invalid.utf8).write(to: file)
            #expect(throws: SteamCMD.Failure.integrity) { try package.validate(file) }
        }
        for invalid in [manifest + "\n" + manifest,
                        manifest.replacingOccurrences(of: name, with: "../" + name),
                        manifest.replacingOccurrences(of: hash, with: "abc"),
                        manifest.replacingOccurrences(of: "\"3\"", with: "\"999999999\""),
                        manifest.replacingOccurrences(of: "steamcmd_osx", with: "steamcmd_bins_osx")] {
            #expect(throws: SteamCMD.Failure.installer) { try SteamCMD.Package(manifest: invalid) }
        }
    }

    @Test func loginNeedsAFreshSingleUseInvitation() throws {
        let test = try fixture()
        defer { try? fm.removeItem(at: test.base) }
        try test.createDirectories()
        #expect(throws: SteamCMD.Failure.terminal) { try test.pendingInvitation() }
        let first = try test.invite("example")
        #expect(try test.pendingInvitation() == first)
        #expect(throws: SteamCMD.Failure.busy) { try test.invite("other") }
        #expect(throws: SteamCMD.Failure.terminal) { try test.pendingInvitation(now: first.created.addingTimeInterval(901)) }
        #expect(throws: SteamCMD.Failure.terminal) { try test.pendingInvitation(now: first.created.addingTimeInterval(-5)) }
        test.endInvitation(first)
        let second = try test.invite("other")
        test.endInvitation(first)
        #expect(try test.pendingInvitation() == second)
        test.endInvitation(second)
        #expect(!fm.fileExists(atPath: test.prompt.path))
        #expect(!test.connected)
        #expect(test.accountName == nil)
    }

    @Test func aCancelledSignInCanBeRetriedImmediately() throws {
        let test = try fixture()
        defer { try? fm.removeItem(at: test.base) }
        try test.createDirectories()
        for _ in 0..<20 {
            let current = try test.invite("retry")
            #expect(try test.pendingInvitation().id == current.id)
            test.endInvitation(current)
            #expect(!fm.fileExists(atPath: test.prompt.path))
        }
    }

    @Test func localClientRejectsLinksAndConcurrentUse() throws {
        let test = try fixture()
        defer { try? fm.removeItem(at: test.base) }
        try test.createDirectories()
        let lock = try test.lockClient()
        defer { test.unlockClient(lock) }
        #expect(throws: SteamCMD.Failure.busy) { try test.lockClient() }
        let regular = test.base.appendingPathComponent("user")
        try Data("name".utf8).write(to: regular)
        try fm.createSymbolicLink(at: test.account, withDestinationURL: regular)
        #expect(test.accountName == nil)
        try fm.createSymbolicLink(at: test.program, withDestinationURL: regular)
        #expect(throws: SteamCMD.Failure.integrity) { try test.verify() }
    }

    @Test func invalidClientCannotRun() throws {
        let test = try fixture()
        defer { try? fm.removeItem(at: test.base) }
        try test.createDirectories()
        try Data("Not a Valve binary".utf8).write(to: test.program)
        #expect(throws: SteamCMD.Failure.integrity) { try test.verify() }
    }

    @Test func outputIsParsedAcrossChunksWithoutMatchingSuccessfulLogins() {
        var normal = SteamOutput()
        normal.record(Data("Logging in using cached credentials. OK".utf8))
        normal.record(Data("Success. Downloaded item 123".utf8))
        #expect(!normal.requiresLogin && !normal.failed)
        var auth = SteamOutput()
        auth.record(Data("FAILED (Invalid Pass".utf8))
        auth.record(Data("word)".utf8))
        #expect(auth.requiresLogin)
        var denied = SteamOutput()
        denied.record(Data("ERROR! Download item 123 failed (Access denied)".utf8))
        #expect(!denied.requiresLogin && denied.failed)
    }

    @Test func aLinkFindsTheRequestedDownloadWithoutAClientOrDesktopSteam() throws {
        let test = try fixture()
        defer { try? fm.removeItem(at: test.base) }
        let other = test.base.appendingPathComponent("Offline Library")
        let id = try #require(SteamWorkshop.itemID(from: "steamcommunity.com/sharedfiles/filedetails/?id=321"))
        #expect(throws: SteamCMD.Failure.incomplete) { try test.downloadedProject(id: id) }
        let folder = test.content.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"type":"video","file":"night.mp4","title":"Night"}"#.utf8)
            .write(to: folder.appendingPathComponent("project.json"))
        try Data("movie".utf8).write(to: folder.appendingPathComponent("night.mp4"))
        let project = try test.downloadedProject(id: id)
        #expect(project.title == "Night" && project.kind == .video)
        #expect(try test.localProjects(root: other, id: id) == [project])
        #expect(try test.localProjects(root: test.content, id: "777").isEmpty)
        #expect(!test.hasClientFolder)
        try Data(#"{"type":"scene","file":"scene.pkg"}"#.utf8).write(to: folder.appendingPathComponent("project.json"))
        #expect(try test.downloadedProject(id: id).source == nil)
    }

    @Test @MainActor func oneClickApplyPreservesDisplayAndSendsNoURLOrAccount() throws {
        let test = try fixture()
        defer { try? fm.removeItem(at: test.base) }
        let model = AppModel(root: test.base, manager: true)
        var actions = [ManagerAction]()
        model.sendAction = { actions.append($0) }
        model.applySteamMedia(id: "100 +quit", display: "one")
        #expect(actions.isEmpty)
        model.applySteamMedia(id: "100", display: "two")
        try #require(actions.count == 1)
        let bytes = try JSONEncoder().encode(actions[0])
        guard case .applySteamMedia(let id, let display) = try JSONDecoder().decode(ManagerAction.self, from: bytes)
        else { Issue.record("Expected a Steam media request"); return }
        #expect(id == "100" && display == "two")
        #expect(!String(decoding: bytes, as: UTF8.self).contains("/"))
    }

    @Test @MainActor func cancellingAJobReleasesTheManager() async throws {
        let test = try fixture()
        defer { try? fm.removeItem(at: test.base) }
        let model = AppModel(root: test.base, manager: true)
        var calls = 0
        var idles = 0
        model.onIdle = { idles += 1 }
        model.beginSteamTask {
            calls += 1
            try? await Task.sleep(for: .seconds(5))
        }
        model.beginSteamTask { calls += 10 }
        #expect(model.managerBusy && model.busy)
        let job = try #require(model.steamTask)
        job.cancel()
        await job.value
        #expect(calls == 1 && idles == 1)
        #expect(!model.managerBusy && !model.busy)
    }
}
