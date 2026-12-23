import CryptoKit
import Foundation

extension SteamCMD {
    /// The bootstrap archive contains a universal executable and a wrapper.
    /// Only the executable is extracted. The URL, hash and signer are all checked.
    struct Package: Equatable {
        let file: String
        let bytes: Int
        let sha256: String

        init(manifest: String) throws {
            guard manifest.utf8.count <= 256 * 1024 else { throw Failure.installer }
            func field(_ pattern: String, in text: String) throws -> String {
                let expression = try NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
                let matches = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
                guard matches.count == 1, let match = matches.first,
                      let range = Range(match.range(at: 1), in: text) else { throw Failure.installer }
                return String(text[range])
            }
            let block = try field(#"^[ \t]*"steamcmd_osx"\s*\{([^{}]*)\}"#, in: manifest)
            file = try field(#"^[ \t]*"file"\s+"(steamcmd_osx\.zip\.[0-9a-f]{40})"[ \t\r]*$"#, in: block)
            sha256 = try field(#"^[ \t]*"sha2"\s+"([0-9a-f]{64})"[ \t\r]*$"#, in: block)
            let size = try field(#"^[ \t]*"size"\s+"([0-9]{1,9})"[ \t\r]*$"#, in: block)
            guard let number = Int(size), (1...32 * 1024 * 1024).contains(number) else { throw Failure.installer }
            bytes = number
        }

        func validate(_ archive: URL) throws {
            guard try archive.resourceValues(forKeys: [.fileSizeKey]).fileSize == bytes else { throw Failure.integrity }
            let file = try FileHandle(forReadingFrom: archive)
            defer { try? file.close() }
            var hash = SHA256()
            while let data = try file.read(upToCount: 256 * 1024), !data.isEmpty {
                try Task.checkCancellation()
                hash.update(data: data)
            }
            guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else { throw Failure.integrity }
        }
    }

    private func fetch(_ name: String, limit: Int, into file: URL) async throws {
        let endpoint = URL(string: "https://steamcdn-a.akamaihd.net/client/")!.appendingPathComponent(name)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 35
        configuration.timeoutIntervalForResource = 180
        let session = URLSession(configuration: configuration, delegate: ValveDownload(limit: limit), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (temporary, response) = try await session.download(from: endpoint)
            guard response.url == endpoint, (response as? HTTPURLResponse)?.statusCode == 200,
                  let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...limit).contains(size) else { throw Failure.installer }
            try FileManager.default.moveItem(at: temporary, to: file)
        } catch {
            try Task.checkCancellation()
            throw Failure.installer
        }
    }

    private func bootstrap() async throws {
        let fm = FileManager.default
        let staging = client.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let manifest = staging.appendingPathComponent("manifest")
        try await fetch("steam_cmd_osx", limit: 256 * 1024, into: manifest)
        let package = try Package(manifest: String(contentsOf: manifest, encoding: .utf8))
        let archive = staging.appendingPathComponent("bootstrap.zip")
        try await fetch(package.file, limit: package.bytes, into: archive)
        try package.validate(archive)
        let binary = staging.appendingPathComponent("steamcmd")
        guard fm.createFile(atPath: binary.path, contents: nil, attributes: [.posixPermissions: 0o700])
        else { throw Failure.unavailable }
        let output = try FileHandle(forWritingTo: binary)
        let extract = Process()
        extract.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        extract.arguments = ["-p", archive.path, "steamcmd"]
        extract.standardInput = FileHandle.nullDevice
        extract.standardError = FileHandle.nullDevice
        extract.standardOutput = output
        try extract.run()
        extract.waitUntilExit()
        try output.close()
        guard extract.terminationStatus == 0,
              let bytes = try binary.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...64 * 1024 * 1024).contains(bytes) else { throw Failure.integrity }
        try Self.checkValveFile(binary)
        try Task.checkCancellation()
        try fm.moveItem(at: binary, to: program)
    }

    /// Only used after the user confirms the first connection or a new sign-in.
    func prepare() async throws {
        try createDirectories()
        let lock = try lockClient()
        defer { unlockClient(lock) }
        if !isInstalled { try await bootstrap() }
        try await run(["+quit"], timeout: 300)
    }
}

private final class ValveDownload: NSObject, URLSessionDownloadDelegate {
    let limit: Int64
    init(limit: Int) { self.limit = Int64(limit) }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
}
