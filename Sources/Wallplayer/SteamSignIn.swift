import AppKit
import Darwin

extension SteamCMD {
    struct Invitation: Codable, Equatable {
        let id: UUID
        let username: String
        let created: Date
        init(username: String) {
            id = UUID()
            self.username = username
            created = Date()
        }
    }

    private func resultFile(for invitation: Invitation) -> URL {
        client.appendingPathComponent("result-" + invitation.id.uuidString)
    }

    func pendingInvitation(now: Date = Date()) throws -> Invitation {
        guard let body = try? Self.smallText(prompt),
              let request = try? JSONDecoder().decode(Invitation.self, from: Data(body.utf8)),
              Self.validAccountName(request.username),
              (0..<900).contains(now.timeIntervalSince(request.created)) else { throw Failure.terminal }
        return request
    }

    func invite(_ username: String) throws -> Invitation {
        guard Self.validAccountName(username) else { throw Failure.signIn }
        let lock = try lockClient()
        defer { unlockClient(lock) }
        guard (try? pendingInvitation()) == nil else { throw Failure.busy }
        let request = Invitation(username: username)
        try JSONEncoder().encode(request).write(to: prompt, options: .atomic)
        return request
    }

    func endInvitation(_ invitation: Invitation) {
        let fm = FileManager.default
        if let contents = try? Self.smallText(prompt),
           let request = try? JSONDecoder().decode(Invitation.self, from: Data(contents.utf8)),
           request.id == invitation.id { try? fm.removeItem(at: prompt) }
        try? fm.removeItem(at: resultFile(for: invitation))
    }

    @MainActor
    func signIn(as username: String) async throws {
        try Task.checkCancellation()
        guard let script = Bundle.main.url(forResource: "SteamSignIn", withExtension: "command"),
              let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        else { throw Failure.terminal }
        let invitation = try invite(username)
        defer { endInvitation(invitation) }
        do {
            _ = try await NSWorkspace.shared.open([script], withApplicationAt: terminal,
                                                  configuration: NSWorkspace.OpenConfiguration())
        } catch { throw Failure.terminal }
        let file = resultFile(for: invitation)
        let deadline = ContinuousClock.now + .seconds(900)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if let result = try? Self.smallText(file) {
                guard result == "ok" else { throw Failure.signIn }
                try Data(username.utf8).write(to: account, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: account.path)
                return
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw Failure.timeout
    }

    /// Launched from the signed app's fixed .command file. The terminal belongs
    /// directly to SteamCMD during login. Wallplayer does not read its stdin.
    func terminalSignIn() -> Int32 {
        do {
            guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else { throw Failure.terminal }
            let request = try pendingInvitation()
            let lock = try lockClient()
            defer { unlockClient(lock) }
            var success = false
            defer {
                if (try? pendingInvitation()) == request {
                    try? Data((success ? "ok" : "failed").utf8).write(to: resultFile(for: request), options: .atomic)
                }
            }
            print(L("SteamCMD에서 Steam에 로그인합니다. 암호를 입력해도 글자가 표시되지 않습니다.",
                    "Sign in directly to SteamCMD. Your password won’t appear as you type."))
            for _ in 0..<3 {
                try verify()
                guard try pendingInvitation() == request else { throw Failure.terminal }
                let status = try foregroundLogin(user: request.username)
                if status == 42 { continue }
                guard status == 0 else { throw Failure.signIn }
                success = true
                print(L("Wallplayer로 돌아가세요. 이 창은 닫아도 됩니다.",
                        "Return to Wallplayer. You can close this window."))
                return 0
            }
            throw Failure.signIn
        } catch {
            print(error.localizedDescription)
            return 1
        }
    }

    private func foregroundLogin(user: String) throws -> Int32 {
        // Keep SteamCMD in Terminal's foreground process group for password
        // and Steam Guard prompts. No shell interpolation or output capture.
        guard Self.validAccountName(user), chdir(tool.path) == 0 else { throw Failure.terminal }
        let command = process(["+@ShutdownOnFailedCommand", "1", "+login", user, "+quit"])
        let argv = [program.path] + (command.arguments ?? [])
        let environment = (command.environment ?? [:]).map { $0.key + "=" + $0.value }
        var args = argv.map { strdup($0) } + [nil]
        var env = environment.map { strdup($0) } + [nil]
        defer { for pointer in args + env { free(pointer) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, program.path, nil, nil, &args, &env) == 0 else { throw Failure.terminal }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno != EINTR { throw Failure.terminal }
        }
        guard status & 0x7f == 0 else { throw Failure.signIn }
        return (status >> 8) & 0xff
    }

    /// Move only the isolated tool and its sign-in data. Keep imported files,
    /// the Workshop library and the user's regular Steam installation untouched.
    func removeClient() throws {
        let lock = try lockClient()
        defer { unlockClient(lock) }
        guard (try? pendingInvitation()) == nil else { throw Failure.busy }
        let values = try client.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw Failure.unavailable }
        try FileManager.default.trashItem(at: client, resultingItemURL: nil)
    }
}
