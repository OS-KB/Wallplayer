import Darwin
import Foundation

struct WorkshopItem: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let title: String
    let folder: URL
    let source: URL?
    let reason: String?
    let kind: WallpaperKind?
}

/// Read explicitly selected, already downloaded projects. No Steam client or account is needed.
enum SteamWorkshop {
    static let browseURL = URL(string: "https://steamcommunity.com/workshop/browse/?appid=431960")!
    static var defaultRoot: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Application Support/Steam/steamapps/workshop/content/431960", isDirectory: true)
    }

    private enum Failure: LocalizedError {
        case chooseFolder, invalidID, missing, invalidProject

        var errorDescription: String? {
            switch self {
            case .chooseFolder:
                return L("Steam 보관함, 431960 폴더 또는 내려받은 프로젝트를 선택하세요.",
                         "Choose your Steam library, the 431960 folder, or a downloaded project.")
            case .invalidID:
                return L("Steam 창작마당 항목의 링크나 숫자 ID를 입력하세요.",
                         "Enter a Steam Workshop item link or numeric ID.")
            case .missing, .invalidProject:
                return L("project.json을 읽을 수 없습니다. 내려받은 프로젝트 폴더를 확인하세요.",
                         "Can’t read project.json. Check the downloaded project folder.")
            }
        }
    }

    private static func numericID(_ text: String) -> String? {
        guard (1...20).contains(text.utf8.count), text.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = UInt64(text), number > 0, String(number) == text else { return nil }
        return text
    }

    static func itemID(from text: String) -> String? {
        guard text.utf8.count <= 4096 else { return nil }
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = numericID(input) { return number }
        let address = input.contains("://") ? input : "https://" + input
        guard let parts = URLComponents(string: address, encodingInvalidCharacters: false),
              ["http", "https"].contains(parts.scheme?.lowercased()),
              ["steamcommunity.com", "www.steamcommunity.com"].contains(parts.host?.lowercased()),
              parts.user == nil, parts.password == nil, parts.port == nil,
              ["/sharedfiles/filedetails", "/sharedfiles/filedetails/",
               "/workshop/filedetails", "/workshop/filedetails/"].contains(parts.percentEncodedPath),
              let ids = parts.queryItems?.filter({ $0.name == "id" }), ids.count == 1,
              let value = ids.first?.value else { return nil }
        return numericID(value)
    }

    private static func localFolder(_ url: URL) throws -> URL {
        guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.path.hasPrefix("/"), !url.path.utf8.contains(0),
              !url.pathComponents.contains("..") else { throw Failure.chooseFolder }
        return URL(fileURLWithPath: url.path, isDirectory: true)
    }

    static func scan(_ root: URL, matching id: String? = nil) throws -> [WorkshopItem] {
        try Task.checkCancellation()
        let wanted = id.flatMap(itemID(from:))
        if id != nil && wanted == nil { throw Failure.invalidID }
        let manifest = root.lastPathComponent.lowercased() == "project.json"
        let folder = try localFolder(manifest ? root.deletingLastPathComponent() : root)
        do {
            let item = try project(in: folder)
            return wanted == nil || wanted == item.id ? [item] : []
        } catch Failure.missing where !manifest {
            // Only a missing manifest may indicate a collection instead of a single project.
        }

        let suffix: String
        switch folder.lastPathComponent.lowercased() {
        case "431960": suffix = ""
        case "content": suffix = "431960"
        case "workshop": suffix = "content/431960"
        case "steamapps": suffix = "workshop/content/431960"
        default: suffix = "steamapps/workshop/content/431960"
        }
        let library = suffix.isEmpty ? folder : folder.appendingPathComponent(suffix, isDirectory: true)
        let fd = try openDirectory(library)
        guard let directory = fdopendir(fd) else {
            close(fd)
            throw Failure.chooseFolder
        }
        defer { closedir(directory) }
        if let wanted {
            let path = library.appendingPathComponent(wanted, isDirectory: true)
            do { return [try project(in: path)] }
            catch Failure.missing { return [] }
        }

        // Walk exactly one level. A partial Steam download must not hide healthy siblings.
        var items: [WorkshopItem] = []
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 { throw Failure.chooseFolder }
                break
            }
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            guard let number = numericID(name) else { continue }
            let child = library.appendingPathComponent(number, isDirectory: true)
            if let item = autoreleasepool(invoking: { try? project(in: child) }) { items.append(item) }
        }
        return items.sorted { $0.title == $1.title ? $0.id < $1.id : $0.title < $1.title }
    }

    private static func filesystemPath(_ url: URL) -> String {
        // Expand only macOS's known aliases for kernel checks. Keep picker URLs unchanged.
        let path = url.path
        return path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
    }

    private static func openDirectory(_ folder: URL) throws -> Int32 {
        let fd = open(filesystemPath(folder), O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw Failure.chooseFolder }
        return fd
    }

    private static func regularFile(_ url: URL) throws -> (Int32, Int64) {
        let fd = open(filesystemPath(url), O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw errno == ENOENT ? Failure.missing : Failure.invalidProject }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            close(fd)
            throw Failure.invalidProject
        }
        return (fd, info.st_size)
    }

    private struct Manifest: Decodable {
        let type: String?
        let file: String?
        let title: String?
        let preview: String?
        let workshopid: ID?

        struct ID: Decodable {
            let value: String?
            init(from decoder: Decoder) throws {
                let data = try decoder.singleValueContainer()
                value = (try? data.decode(String.self)) ?? (try? data.decode(UInt64.self)).map(String.init)
            }
        }
    }

    private static func readManifest(in folder: URL) throws -> Manifest {
        let limit = 1_048_576
        let (fd, size) = try regularFile(folder.appendingPathComponent("project.json", isDirectory: false))
        defer { close(fd) }
        guard size > 0, size <= limit,
              let bytes = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: limit + 1),
              bytes.count <= limit, let project = try? JSONDecoder().decode(Manifest.self, from: bytes) else {
            throw Failure.invalidProject
        }
        return project
    }

    /// Windows exports may use backslashes. Never interpret a filename as a URL.
    private static func relativePath(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.utf8.count < Int(PATH_MAX),
              !raw.contains(":"), !raw.utf8.contains(0) else { return nil }
        let parts = raw.replacingOccurrences(of: "\\", with: "/").split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(".."), !parts.contains(""), parts.last != "." else { return nil }
        return parts.filter { $0 != "." }.joined(separator: "/")
    }

    /// Called again by the importing process. Only this fresh manifest determines the entry.
    static func project(in folder: URL) throws -> WorkshopItem {
        try Task.checkCancellation()
        let folder = try localFolder(folder)
        let manifest = try readManifest(in: folder)
        let type = manifest.type?.lowercased()
        let declaredID = (manifest.workshopid?.value).flatMap(numericID)
        // A generic website may also ship project.json. Require a Workshop ID or
        // a recognized wallpaper type and file, even for unsupported projects.
        guard declaredID != nil || (manifest.file != nil &&
            ["video", "gif", "web", "scene", "application", "app"].contains(type ?? "")) else {
            throw Failure.invalidProject
        }
        let id = numericID(folder.lastPathComponent) ?? declaredID ?? folder.path
        let title = manifest.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        func item(_ reason: String? = nil, source: URL? = nil, kind: WallpaperKind? = nil) -> WorkshopItem {
            WorkshopItem(id: id, title: title.isEmpty ? folder.lastPathComponent : String(title.prefix(256)),
                         folder: folder, source: source, reason: reason, kind: kind)
        }
        switch type {
        case "scene":
            return item(L("장면 및 PKG 프로젝트는 지원하지 않습니다.", "Scene and PKG projects aren’t supported."))
        case "application", "app":
            return item(L("실행 파일은 지원하지 않습니다.", "Application wallpapers aren’t supported."))
        case "video", "gif", "web": break
        default:
            return item(L("지원하지 않는 프로젝트 유형입니다.", "Unsupported project type."))
        }
        guard let file = relativePath(manifest.file) else {
            return item(L("프로젝트 내부의 파일이 필요합니다.", "The file must be inside this project."))
        }
        let url = folder.appendingPathComponent(file, isDirectory: false)
        guard url.deletingPathExtension().lastPathComponent.lowercased() != "preview",
              file.lowercased() != relativePath(manifest.preview)?.lowercased() else {
            return item(L("미리보기 파일은 가져올 수 없습니다.", "Preview files can’t be imported."))
        }
        let kind: WallpaperKind
        switch (type, url.pathExtension.lowercased()) {
        case ("video", "mp4"), ("video", "mov"), ("video", "m4v"): kind = .video
        case ("video", "gif"), ("gif", "gif"): kind = .gif
        case ("web", _) where file.lowercased() == "index.html": kind = .web
        case ("web", _):
            return item(L("웹 프로젝트 최상위에 index.html이 필요합니다.", "Web projects need index.html at the top level."))
        default:
            return item(L("MP4, MOV, M4V, GIF 파일을 지원합니다.", "Supported files are MP4, MOV, M4V, and GIF."))
        }
        guard let (fd, _) = try? regularFile(url) else {
            return item(L("원본 파일이 없거나 안전하게 열 수 없습니다.", "The source is missing or can’t be opened safely."))
        }
        close(fd)
        // MediaStore checks the entire web resource tree before granting WebKit access.
        return item(source: kind == .web ? folder : url, kind: kind)
    }
}
