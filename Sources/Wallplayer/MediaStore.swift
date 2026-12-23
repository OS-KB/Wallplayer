import Darwin
import Foundation

struct ImportedMedia {
    let url: URL
    let readAccessRoot: URL?
    let kind: WallpaperKind
    let title: String
    let copied: Bool
}

/// All disk operations run outside the UI actor. Only this store creates or removes managed copies.
actor MediaStore {
    private let root: URL
    private let fm = FileManager.default
    private let marker = ".wallplayer-copy"
    private var media: URL { root.appendingPathComponent("Media", isDirectory: true) }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    init(root: URL) {
        self.root = root.standardizedFileURL
    }

    func prepare(_ url: URL, copy: Bool, id: UUID) throws -> ImportedMedia {
        // A batch import may process many files on the same executor thread.
        try autoreleasepool { try prepareItem(url, copy: copy, id: id) }
    }

    private func prepareItem(_ url: URL, copy: Bool, id: UUID) throws -> ImportedMedia {
        try Task.checkCancellation()
        if !url.isFileURL {
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
                  let host = parts.host, !host.isEmpty,
                  parts.user == nil, parts.password == nil,
                  (1...65535).contains(parts.port ?? 443) else {
                throw Failure(L("사용자 이름과 암호가 없는 HTTP 또는 HTTPS 주소를 입력하세요.",
                                "Enter an HTTP or HTTPS URL without a username or password."))
            }
            let title: String
            if YouTubeVideo.isYouTube(url) {
                guard let video = YouTubeVideo(url: url) else { throw Failure(YouTubeVideo.linkHint) }
                title = "YouTube · \(video.id)"
            } else { title = host }
            return ImportedMedia(url: url, readAccessRoot: nil, kind: .web, title: title, copied: false)
        }
        guard ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              !url.path.utf8.contains(0) else {
            throw Failure(L("로컬 파일을 선택하세요.", "Choose a file on this Mac."))
        }
        let source = url.resolvingSymlinksInPath().standardizedFileURL
        let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isReadableKey])
        guard values.isReadable == true else {
            throw Failure(L("이 파일을 읽을 수 없습니다.", "Wallplayer can’t read this file."))
        }
        let folder = values.isDirectory == true
        guard folder || values.isRegularFile == true else {
            throw Failure(L("파일 또는 웹 폴더를 선택하세요.", "Choose a file or a web folder."))
        }

        // Avoid scanning a whole web project if the target is already occupied.
        // The final move still checks the destination in case it changes mid-import.
        if copy, folder, try isDirectory(root), try isDirectory(media) {
            try requireVacant(media.appendingPathComponent(id.uuidString, isDirectory: true))
        }
        let entry = folder ? try webEntry(in: source) : source
        let kind: WallpaperKind
        switch entry.pathExtension.lowercased() {
        case "mp4", "mov", "m4v": kind = .video
        case "gif": kind = .gif
        case "html", "htm": kind = .web
        default:
            throw Failure(L("MP4, MOV, M4V, GIF, HTML 파일 또는 웹 폴더를 선택하세요.",
                            "Choose an MP4, MOV, M4V, GIF, or HTML file, or a web folder."))
        }
        // A reference to another managed item would break when the owner is removed.
        let managedPath = media.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let sourcePath = source.pathComponents
        let equal: (String, String) -> Bool = { $0.caseInsensitiveCompare($1) == .orderedSame }
        guard !sourcePath.starts(with: managedPath, by: equal),
              !folder || !managedPath.starts(with: sourcePath, by: equal) else {
            throw Failure(L("앱 저장 공간이 포함된 폴더나 앱 내부 사본은 가져올 수 없습니다.",
                            "You can’t import a copy managed by Wallplayer or a folder that contains its storage folder."))
        }
        if folder { _ = try inspectTree(source) }

        let payload = copy ? try copyItem(source, folder: folder, id: id) : source
        let playbackURL = folder ? payload.appendingPathComponent(entry.lastPathComponent) : payload
        return ImportedMedia(
            url: playbackURL,
            // Standalone HTML never implicitly grants WebKit access to the parent directory.
            readAccessRoot: kind == .web ? payload : nil,
            kind: kind,
            title: folder ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent,
            copied: copy
        )
    }

    private func webEntry(in folder: URL) throws -> URL {
        // Keep only the best candidate, preserving the old priority and name tie-break.
        var best: URL?
        var rank = Int.max
        var count = 0
        try visit(folder, keys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) { child in
            let ext = child.pathExtension.lowercased()
            guard ext == "html" || ext == "htm",
                  (try? child.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return }
            count += 1
            let name = child.lastPathComponent
            let priority: Int
            switch name.lowercased() {
            case "index.html": priority = 0
            case "index.htm": priority = 1
            default: priority = 2
            }
            if priority < rank || (priority == rank && name < (best?.lastPathComponent ?? "")) {
                best = child
                rank = priority
            }
        }
        guard let entry = best, rank < 2 || count == 1 else {
            throw Failure(L("폴더의 최상위에 index.html 또는 HTML 파일 하나를 두세요.",
                            "Place index.html or a single HTML file at the top level of the folder."))
        }
        return entry
    }

    /// Stream one URL at a time. Release FileManager's autoreleased metadata after each
    /// entry, including ownership checks and nested directory walks in managedBytes().
    private func visit(_ directory: URL, keys: [URLResourceKey] = [],
                       options: FileManager.DirectoryEnumerationOptions = [],
                       _ body: (URL) throws -> Void) throws {
        var failure: Error?
        guard let items = fm.enumerator(at: directory, includingPropertiesForKeys: keys, options: options,
                                        errorHandler: { _, error in failure = error; return false }) else {
            throw Failure(L("폴더 내용을 읽을 수 없습니다.",
                            "Wallplayer can’t read the contents of this folder."))
        }
        while let child = autoreleasepool(invoking: { items.nextObject() as? URL }) {
            try Task.checkCancellation()
            try autoreleasepool { try body(child) }
        }
        if let failure { throw failure }
    }

    /// Reject linked resources and special files rather than expanding access outside a web folder.
    private func inspectTree(_ directory: URL) throws -> Int64 {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey,
                                         .isVolumeKey, .fileSizeKey]
        var bytes: Int64 = 0
        try visit(directory, keys: Array(keys)) { child in
            let values = try child.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true, values.isVolume != true,
                  values.isDirectory == true || values.isRegularFile == true else {
                throw Failure(L("심볼릭 링크, 별도 볼륨 또는 특수 파일이 포함된 폴더를 사용할 수 없습니다.",
                                "Choose a folder without symbolic links, mounted volumes, or special files."))
            }
            if values.isRegularFile == true { bytes += Int64(values.fileSize ?? 0) }
        }
        return bytes
    }

    // Read only file type and size for each ownership check. lstat never follows
    // the final symlink or builds a full FileAttributeKey dictionary.
    private func metadata(_ url: URL) throws -> stat? {
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else {
                throw Failure(L("앱 저장 폴더의 위치를 확인하세요.",
                                "Check the location of the Wallplayer storage folder."))
            }
            var info = stat()
            if lstat(path, &info) == 0 { return info }
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private func isDirectory(_ url: URL) throws -> Bool {
        guard let info = try metadata(url) else { return false }
        guard info.st_mode & S_IFMT == S_IFDIR else {
            throw Failure(L("앱 저장 폴더의 위치를 확인하세요.",
                            "Check the location of the Wallplayer storage folder."))
        }
        return true
    }

    private func requireVacant(_ destination: URL) throws {
        guard try !isDirectory(destination) else {
            throw Failure(L("저장된 사본을 덮어쓸 수 없습니다.", "Wallplayer can’t overwrite a saved copy."))
        }
    }

    private func copyItem(_ source: URL, folder: Bool, id: UUID) throws -> URL {
        for directory in [root, media] where try !isDirectory(directory) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        if folder {
            // Recheck after creation. A previously missing destination can have aliased parents.
            var relationship = FileManager.URLRelationship.other
            try fm.getRelationship(&relationship, ofDirectoryAt: source, toItemAt: media)
            guard relationship == .other else {
                throw Failure(L("저장 공간의 상위 폴더는 복사할 수 없습니다.",
                                "You can’t copy a folder that contains the Wallplayer storage folder."))
            }
        }
        let destination = media.appendingPathComponent(id.uuidString, isDirectory: true)
        try requireVacant(destination)
        let staging = media.appendingPathComponent(".import-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            let name = folder ? "Site" : "Wallpaper." + source.pathExtension.lowercased()
            let payload = staging.appendingPathComponent(name, isDirectory: folder)
            try fm.copyItem(at: source, to: payload)
            guard let info = try metadata(payload), info.st_mode & S_IFMT == (folder ? S_IFDIR : S_IFREG) else {
                throw Failure(L("가져오는 동안 원본이 변경되었습니다.",
                                "The source changed during import. Try again."))
            }
            if folder { _ = try inspectTree(payload) }
            try Task.checkCancellation()
            try Data(id.uuidString.utf8).write(to: staging.appendingPathComponent(marker))
            try fm.moveItem(at: staging, to: destination)
            return destination.appendingPathComponent(name, isDirectory: folder)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// Never delete a URL from a saved wallpaper, even if its metadata is corrupt.
    private func ownedDirectory(id: UUID) throws -> URL? {
        let directory = media.appendingPathComponent(id.uuidString, isDirectory: true)
        guard try isDirectory(root), try isDirectory(media), try isDirectory(directory) else { return nil }
        let token = directory.appendingPathComponent(marker)
        guard let info = try metadata(token), info.st_mode & S_IFMT == S_IFREG,
              info.st_size == id.uuidString.utf8.count,
              try Data(contentsOf: token) == Data(id.uuidString.utf8) else {
            throw Failure(L("앱에서 만든 사본인지 확인할 수 없습니다.",
                            "Wallplayer couldn’t verify that it created this copy."))
        }
        return directory
    }

    func removeCopy(id: UUID) throws {
        guard let directory = try ownedDirectory(id: id) else { return }
        let allowed = ["Site", "Wallpaper.mp4", "Wallpaper.mov", "Wallpaper.m4v",
                       "Wallpaper.gif", "Wallpaper.htm", "Wallpaper.html"]
        var foundPayload = false
        try visit(directory, options: [.skipsSubdirectoryDescendants]) { child in
            let name = child.lastPathComponent
            guard name != marker, name != ".DS_Store" else { return }
            guard !foundPayload, allowed.contains(name) else {
                throw Failure(L("앱 외부에서 추가한 파일이 있어 사본 폴더를 삭제하지 않았습니다.",
                                "Wallplayer kept the folder because it contains files added outside the app."))
            }
            foundPayload = true
        }
        _ = try inspectTree(directory)
        try fm.removeItem(at: directory)
    }

    func managedBytes() -> Int64 {
        guard (try? isDirectory(root)) == true, (try? isDirectory(media)) == true else { return 0 }
        var total: Int64 = 0
        do {
            try visit(media, options: [.skipsSubdirectoryDescendants]) { child in
                let name = child.lastPathComponent
                guard let id = UUID(uuidString: name), id.uuidString == name,
                      let directory = try? ownedDirectory(id: id),
                      let size = try? inspectTree(directory) else { return }
                total += max(0, size - Int64(id.uuidString.utf8.count))
            }
        } catch { return 0 }
        return total
    }
}
