import Foundation
import Darwin
import os

/// Optional, local SteamCMD client. Valve supplies the program and handles sign-in.
/// The app ships no Steam binaries. Downloading never runs a Workshop payload.
struct SteamCMD: Sendable {
    enum Step: Sendable {
        case preparing, signIn, downloading
        var title: String {
            switch self {
            case .preparing: L("SteamCMD 준비 중…", "Preparing SteamCMD…")
            case .signIn: L("터미널에서 Steam 로그인을 마쳐 주세요.", "Finish signing in to Steam in Terminal.")
            case .downloading: L("Steam에서 다운로드 중…", "Downloading from Steam…")
            }
        }
    }

    enum Failure: Error, LocalizedError, Equatable {
        case item, installer, integrity, unavailable, signIn, terminal, declined, incomplete, busy, timeout
        var errorDescription: String? {
            switch self {
            case .item: L("개별 작품 링크나 숫자 ID를 입력하세요.", "Enter a single Workshop item link or ID.")
            case .installer: L("Valve에서 SteamCMD를 받을 수 없습니다. 연결을 확인한 뒤 다시 시도하세요.",
                               "Couldn’t download SteamCMD from Valve. Check your connection and try again.")
            case .integrity: L("SteamCMD 파일을 확인할 수 없어 실행을 중단했습니다. 개인정보 보호에서 SteamCMD를 제거한 뒤 다시 연결하세요.",
                               "SteamCMD could not be verified. Remove it in Privacy settings and connect again.")
            case .unavailable: L("SteamCMD 폴더를 사용할 수 없습니다. 로컬 폴더에서도 가져올 수 있습니다.",
                                 "SteamCMD storage is unavailable. You can still import a local folder.")
            case .signIn: L("Steam 로그인이 필요합니다. 터미널에서 다시 로그인하세요.",
                            "Steam needs you to sign in again. Use Terminal to reconnect.")
            case .terminal: L("터미널에서 로그인 도우미를 열 수 없습니다. 설치한 Wallplayer 앱에서 다시 시도하세요.",
                              "Couldn’t open the sign-in helper in Terminal. Try the installed Wallplayer app.")
            case .declined: L("Steam이 작품을 제공하지 않았습니다. Wallpaper Engine을 보유한 계정인지, 작품에 접근할 수 있는지 확인하세요.",
                              "Steam didn’t return the item. Check that your account owns Wallpaper Engine and has access to this item.")
            case .incomplete: L("다운로드한 폴더에 읽을 수 있는 프로젝트가 없습니다.",
                                "The downloaded folder doesn’t contain a readable project.")
            case .busy: L("진행 중인 Steam 작업이 끝난 뒤 다시 시도하세요.", "Wait for the current Steam operation to finish.")
            case .timeout: L("응답 시간이 초과됐습니다. 연결을 확인한 뒤 다시 시도하세요.", "The request timed out. Check your connection and try again.")
            }
        }
    }

    static let appID = "431960"
    static var local: Self {
        Self(base: URL.applicationSupportDirectory.appendingPathComponent(AppIdentity.storageName, isDirectory: true))
    }
    let base: URL
    var client: URL { base.appendingPathComponent("SteamCMD", isDirectory: true) }
    // Valve creates a sibling Frameworks link above its executable directory.
    var tool: URL { client.appendingPathComponent("MacOS", isDirectory: true) }
    var library: URL { base.appendingPathComponent("workshop", isDirectory: true) }
    var content: URL { library.appendingPathComponent("steamapps/workshop/content/" + Self.appID, isDirectory: true) }
    var account: URL { client.appendingPathComponent("account.txt") }
    var prompt: URL { client.appendingPathComponent("request.txt") }
    var program: URL { tool.appendingPathComponent("steamcmd") }
    var isInstalled: Bool { FileManager.default.fileExists(atPath: program.path) }
    var hasClientFolder: Bool { FileManager.default.fileExists(atPath: client.path) }
    var connected: Bool { isInstalled && accountName != nil }
    var accountName: String? {
        guard let name = try? Self.smallText(account), Self.validAccountName(name) else { return nil }
        return name
    }

    static func validAccountName(_ value: String) -> Bool {
        guard (1...64).contains(value.utf8.count), let first = value.first, !"-@.".contains(first),
              value.lowercased() != "anonymous" else { return false }
        return value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
            (97...122).contains($0) || $0 == 95 || $0 == 45 || $0 == 64 || $0 == 46 }
    }

    static func smallText(_ file: URL) throws -> String {
        let values = try file.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
        guard values.isSymbolicLink == false, values.isRegularFile == true, (values.fileSize ?? 1025) <= 1024
        else { throw Failure.unavailable }
        return try String(contentsOf: file, encoding: .utf8)
    }

    func createDirectories() throws {
        for url in [base, client, tool, library] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let attrs = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard attrs.isDirectory == true, attrs.isSymbolicLink == false else { throw Failure.unavailable }
        }
    }

    // Exclude a second Wallplayer process or a still-running Terminal sign-in.
    func lockClient() throws -> Int32 {
        let file = base.appendingPathComponent(".steamcmd.lock").path
        let descriptor = open(file, O_WRONLY | O_CREAT | O_CLOEXEC | O_NONBLOCK | O_EXLOCK | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw errno == EWOULDBLOCK ? Failure.busy : Failure.unavailable }
        return descriptor
    }

    func unlockClient(_ descriptor: Int32) {
        // Release immediately even if another child briefly inherited this
        // file descriptor while launching a system helper.
        _ = flock(descriptor, LOCK_UN)
        close(descriptor)
    }

    func downloadArguments(id: String, user: String) throws -> [String] {
        guard SteamWorkshop.itemID(from: id) == id else { throw Failure.item }
        guard Self.validAccountName(user) else { throw Failure.signIn }
        return ["+@ShutdownOnFailedCommand", "1", "+@NoPromptForPassword", "1",
                "+@sSteamCmdForcePlatformType", "windows",
                // SteamCMD lowercases this argument and can split absolute paths at spaces.
                "+force_install_dir", "../../workshop", "+login", user,
                "+workshop_download_item", Self.appID, id, "+quit"]
    }

    // Launch only Apple's verification tool and the checked Valve binary, never a shell command.
    func verify() throws {
        for name in ["steamcmd", "steamclient.dylib", "steamconsole.dylib", "libtier0_s.dylib",
                     "libvstdlib_s.dylib", "crashhandler.dylib", "libaudio.dylib"] {
            let file = tool.appendingPathComponent(name)
            if name != "steamcmd" && !FileManager.default.fileExists(atPath: file.path) { continue }
            try Self.checkValveFile(file)
        }
    }

    static func checkValveFile(_ file: URL) throws {
        let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink == false else { throw Failure.integrity }
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        check.arguments = ["--verify", "--strict", "--arch", "arm64",
                           "-R=anchor apple generic and certificate leaf[subject.OU] = \"MXGJJ98X76\"", file.path]
        check.standardInput = FileHandle.nullDevice
        check.standardOutput = FileHandle.nullDevice
        check.standardError = FileHandle.nullDevice
        try check.run()
        check.waitUntilExit()
        guard check.terminationStatus == 0 else { throw Failure.integrity }
    }

    func process(_ arguments: [String]) -> Process {
        let proc = Process()
        proc.currentDirectoryURL = tool
        proc.executableURL = program
        proc.arguments = arguments
        // Keep SteamCMD's own configuration, logs and login state separate from desktop Steam.
        proc.environment = ["HOME": client.path, "USER": NSUserName(), "LANG": "en_US.UTF-8",
                            "TMPDIR": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        return proc
    }

    /// SteamCMD returns 42 when its self-update needs a verified restart.
    func run(_ arguments: [String], timeout: TimeInterval) async throws {
        for _ in 0..<3 {
            try Task.checkCancellation()
            try verify()
            let proc = process(arguments)
            proc.standardInput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            let pipe = Pipe()
            proc.standardOutput = pipe
            var progress = SteamOutput()
            let output = pipe.fileHandleForReading.fileDescriptor
            guard fcntl(output, F_SETFL, O_NONBLOCK) != -1 else { throw Failure.unavailable }
            defer { try? pipe.fileHandleForReading.close() }
            let result = OSAllocatedUnfairLock<Int32?>(initialState: nil)
            proc.terminationHandler = { ended in
                result.withLock { $0 = ended.terminationStatus }
            }
            try proc.run()
            let end = ProcessInfo.processInfo.systemUptime + timeout
            // A suspended task may resume on another thread. waitUntilExit() can
            // wait on the wrong run loop even after the child has finished.
            while result.withLock({ $0 == nil }) {
                progress.drain(output)
                if Task.isCancelled || ProcessInfo.processInfo.systemUptime > end {
                    if proc.isRunning { proc.terminate() }
                    for _ in 0..<25 where proc.isRunning {
                        await Task.detached { try? await Task.sleep(for: .milliseconds(80)) }.value
                    }
                    if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
                    try Task.checkCancellation()
                    throw Failure.timeout
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            progress.drain(output)
            try Task.checkCancellation()
            let status = result.withLock { $0 }
            if status == 42 { continue }
            if progress.requiresLogin { throw Failure.signIn }
            guard status == 0, !progress.failed else { throw Failure.declined }
            return
        }
        throw Failure.installer
    }

    func download(id: String) async throws -> WorkshopItem {
        try createDirectories()
        let lock = try lockClient()
        defer { unlockClient(lock) }
        guard let user = accountName else { throw Failure.signIn }
        let arguments = try downloadArguments(id: id, user: user)
        try await run(arguments, timeout: 1800)
        try Task.checkCancellation()
        return try downloadedProject(id: id)
    }

    func downloadedProject(id: String) throws -> WorkshopItem {
        guard SteamWorkshop.itemID(from: id) == id else { throw Failure.item }
        let folder = content.appendingPathComponent(id, isDirectory: true)
        guard let item = try? SteamWorkshop.project(in: folder), item.id == id else { throw Failure.incomplete }
        return item
    }

    /// No Steam APIs or network calls during a search. A pasted link also
    /// checks Wallplayer's previous downloads, even if desktop Steam is absent.
    func localProjects(root: URL, id: String?) throws -> [WorkshopItem] {
        let isDefault = root == SteamWorkshop.defaultRoot
        var items = [WorkshopItem]()
        var problem: Error?
        if !isDefault || FileManager.default.fileExists(atPath: root.path) {
            do { items = try SteamWorkshop.scan(root, matching: id) }
            catch { problem = error }
        }
        try Task.checkCancellation()
        if (isDefault || (id != nil && items.isEmpty)), root != content,
           FileManager.default.fileExists(atPath: content.path) {
            let seen = Set(items.map(\.id))
            let previous = try SteamWorkshop.scan(content, matching: id)
            items.append(contentsOf: previous.filter { !seen.contains($0.id) })
        }
        if items.isEmpty, let problem { throw problem }
        return items
    }
}

/// Read bounded chunks, including the last write before exit. Never save a transcript.
struct SteamOutput {
    private var pending = Data()
    private(set) var requiresLogin = false
    private(set) var failed = false

    mutating func drain(_ fd: Int32) {
        var bytes = [UInt8](repeating: 0, count: 4096)
        for _ in 0..<64 {
            let length = read(fd, &bytes, 4096)
            guard length > 0 else { return }
            record(Data(bytes.prefix(length)))
        }
    }

    mutating func record(_ bytes: Data) {
        pending.append(bytes)
        let line = String(decoding: pending, as: UTF8.self).lowercased()
        if ["invalid password", "login failure", "steam guard", "account logon denied", "not logged on",
            "login failed", "no password", "password:", "failed to log on", "invalid login auth code",
            "cached credentials not found", "no cached credentials"]
            .contains(where: line.contains) { requiresLogin = true }
        if line.contains("error! download item") || line.contains("failed to download item") { failed = true }
        pending = Data(pending.suffix(64))
    }
}
