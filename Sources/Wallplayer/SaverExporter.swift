import AVFoundation
import Darwin
import Foundation

/// Makes a portable, silent screen saver without installing it or changing system settings.
enum SaverExporter {
    private static let fm = FileManager.default
    private static let movie = "Contents/Resources/Movie.mov"
    private static let identifier = AppIdentity.saverIdentifier

    private enum Failure: LocalizedError {
        case source, media, template, destination, overlap, sign, changed, save

        var errorDescription: String? {
            switch self {
            case .source:
                return L("이 Mac에 저장된 MP4, MOV 또는 M4V 동영상 파일을 선택하세요.",
                         "Choose an MP4, MOV, or M4V video file on this Mac.")
            case .media:
                return L("이 동영상을 재인코딩 없이 화면 보호기로 내보낼 수 없습니다. 호환되는 다른 동영상을 선택하세요.",
                         "This video requires conversion before it can be used as a screen saver. Choose another video.")
            case .template:
                return L("화면 보호기 템플릿을 확인할 수 없습니다. Wallplayer 앱을 다시 설치하세요.",
                         "Wallplayer couldn’t verify the screen saver template. Reinstall Wallplayer.")
            case .destination:
                return L("다른 파일이나 폴더를 덮어쓸 수 없습니다. 로컬 폴더에 새 .saver 이름을 지정하세요.",
                         "You can’t overwrite a file or folder. Choose a new .saver name in a local folder.")
            case .overlap:
                return L("원본 동영상, 앱 또는 템플릿과 겹치지 않는 위치에 저장하세요.",
                         "Choose a location separate from the original video, app, and template.")
            case .sign:
                return L("화면 보호기에 서명하거나 서명을 확인하지 못했습니다.",
                         "Wallplayer couldn’t sign the screen saver or verify its signature.")
            case .changed:
                return L("내보내는 동안 파일이나 저장 위치가 변경되었습니다. 다시 시도하세요.",
                         "The file or destination changed during export. Try again.")
            case .save:
                return L("화면 보호기를 저장하지 못했습니다. 저장 권한과 여유 공간을 확인하세요.",
                         "Couldn’t save the screen saver. Check write permissions and available disk space.")
            }
        }
    }

    static func export(video: URL, template: URL, destination: URL) async throws {
        let task = Task.detached(priority: .utility) {
            do { try await write(video, template, destination) }
            catch is CancellationError { throw CancellationError() }
            catch let error as Failure { throw error }
            catch { throw Failure.save }
        }
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static func write(_ video: URL, _ template: URL, _ destination: URL) async throws {
        try Task.checkCancellation()
        let input = try localPath(video, failure: .source)
        let base = try localPath(template, failure: .template)
        let output = try localPath(destination, failure: .destination)
        guard ["mov", "mp4", "m4v"].contains(input.pathExtension.lowercased()),
              let original = try status(input), original.type == S_IFREG, original.size > 8,
              original.available else { throw Failure.source }
        guard base.pathExtension.lowercased() == "saver" else { throw Failure.template }
        guard output.pathExtension.lowercased() == "saver" else { throw Failure.destination }
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard !overlap(output, base), !overlap(output, input), !overlap(base, input),
              !(app.pathExtension.lowercased() == "app" && overlap(output, app)) else { throw Failure.overlap }
        guard try status(output) == nil else { throw Failure.destination }
        guard (try? validateTemplate(base)) != nil else { throw Failure.template }

        let parent = output.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".wallplayer-" + UUID().uuidString, isDirectory: true)
        let bundle = staging.appendingPathComponent("Wallplayer.saver", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: base, to: bundle)
        guard (try? validateTemplate(bundle)) != nil else { throw Failure.template }
        try codesign(bundle, verify: true)
        let file = bundle.appendingPathComponent(movie, isDirectory: false)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try await remux(input, into: file) }
        catch is CancellationError { throw CancellationError() }
        catch { throw Failure.media }

        try Task.checkCancellation()
        // The separate screen saver host has no access to app preferences.
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        guard var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
            as? [String: Any] else { throw Failure.template }
        info["WallplayerLanguage"] = AppLanguage.current.rawValue
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: plist, options: .atomic)
        try codesign(bundle, verify: false)
        try codesign(bundle, verify: true)
        try Task.checkCancellation()
        guard try status(input) == original else { throw Failure.changed }

        // A concurrent save, even of another Wallplayer saver, must never be overwritten.
        guard renamex_np(bundle.path, output.path, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0 else {
            throw errno == EEXIST ? Failure.destination : Failure.save
        }
    }

    private static func remux(_ source: URL, into destination: URL) async throws {
        let asset = AVURLAsset(url: source, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
            AVURLAssetShouldSupportAliasDataReferencesKey: false,
            AVURLAssetAllowsCellularAccessKey: false,
            AVURLAssetAllowsExpensiveNetworkAccessKey: false,
            AVURLAssetAllowsConstrainedNetworkAccessKey: false
        ])
        let (playable, exportable, protected) = try await asset.load(.isPlayable, .isExportable, .hasProtectedContent)
        guard playable, exportable, !protected,
              let video = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.media }
        let (range, transform, size) = try await video.load(.timeRange, .preferredTransform, .naturalSize)
        let composition = AVMutableComposition()
        guard range.duration.isNumeric, range.duration.seconds > 0, size.width > 0, size.height > 0,
              let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Failure.media }
        try track.insertTimeRange(range, of: video, at: .zero)
        track.preferredTransform = transform
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough),
              session.supportedFileTypes.contains(.mov) else { throw Failure.media }
        try Task.checkCancellation()
        try await session.export(to: destination, as: .mov)
    }

    private static func codesign(_ url: URL, verify: Bool) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        task.arguments = verify ? ["--verify", "--strict", url.path]
                                : ["--force", "--sign", "-", "--timestamp=none", url.path]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { throw Failure.sign }
        task.waitUntilExit()
        guard task.terminationReason == .exit, task.terminationStatus == 0 else { throw Failure.sign }
    }

    private static func localPath(_ url: URL, failure: Failure) throws -> URL {
        guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.query == nil, url.fragment == nil, !url.path.utf8.contains(0) else { throw failure }
        let path = url.standardizedFileURL
        let parent = path.deletingLastPathComponent()
        guard !path.lastPathComponent.isEmpty,
              let resolved = realpath(parent.path, nil) else { throw failure }
        defer { free(resolved) }
        let canonical = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        guard canonical.standardizedFileURL.pathComponents == parent.pathComponents,
              (try? canonical.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true else {
            throw failure
        }
        return canonical.appendingPathComponent(path.lastPathComponent, isDirectory: url.hasDirectoryPath)
    }

    private static func overlap(_ a: URL, _ b: URL) -> Bool {
        let equal: (String, String) -> Bool = { $0.caseInsensitiveCompare($1) == .orderedSame }
        return a.pathComponents.starts(with: b.pathComponents, by: equal) ||
               b.pathComponents.starts(with: a.pathComponents, by: equal)
    }

    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let type: mode_t
        let size: off_t
        let seconds: Int
        let nanoseconds: Int
        let available: Bool
    }

    private static func status(_ url: URL) throws -> Identity? {
        var value = stat()
        guard lstat(url.path, &value) == 0 else {
            if errno == ENOENT { return nil }
            throw Failure.save
        }
        return Identity(device: value.st_dev, inode: value.st_ino, type: value.st_mode & S_IFMT,
                        size: value.st_size, seconds: value.st_mtimespec.tv_sec,
                        nanoseconds: value.st_mtimespec.tv_nsec, available: value.st_flags & UInt32(SF_DATALESS) == 0)
    }

    /// Require a movie-free signed template without symlinks or nested volumes.
    private static func validateTemplate(_ bundle: URL) throws {
        guard let root = try status(bundle), root.type == S_IFDIR else { throw Failure.template }
        let directories = ["Contents", "Contents/MacOS", "Contents/Resources", "Contents/_CodeSignature"]
        var files = Set<String>()
        for directory in [""] + directories {
            let folder = directory.isEmpty ? bundle : bundle.appendingPathComponent(directory, isDirectory: true)
            guard let info = try status(folder) else { continue }
            guard info.type == S_IFDIR, info.device == root.device else { throw Failure.template }
            for child in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: []) {
                let name = directory.isEmpty ? child.lastPathComponent : directory + "/" + child.lastPathComponent
                guard let value = try status(child), value.device == root.device, value.available else {
                    throw Failure.template
                }
                if directories.contains(name) && value.type == S_IFDIR { continue }
                guard value.type == S_IFREG, files.count < 5 else { throw Failure.template }
                files.insert(name)
            }
        }
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        guard files.contains("Contents/Info.plist"), let info = try status(plist), info.size < 1_048_576,
              let properties = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any],
              properties["CFBundleIdentifier"] as? String == identifier,
              let executable = properties["CFBundleExecutable"] as? String,
              !executable.isEmpty, !executable.contains("/") else { throw Failure.template }
        guard files == ["Contents/Info.plist", "Contents/MacOS/" + executable, "Contents/_CodeSignature/CodeResources"]
        else { throw Failure.template }
    }
}
