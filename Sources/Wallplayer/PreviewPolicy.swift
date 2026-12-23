import AVFoundation
import VideoToolbox

/// Policies for transient library views only. Desktop playback has independent preferences.
enum PreviewPolicy {
    static let debounce = Duration.milliseconds(180)
    static let largeBudget = 3 * 1024 * 1024 + 768 * 1024

    static func delay(hardwareSupported: Bool) -> Duration {
        hardwareSupported ? debounce : .milliseconds(500)
    }

    static func powerAllowsMotion(lowPower: Bool, thermal: ProcessInfo.ThermalState) -> Bool {
        !lowPower && (thermal == .nominal || thermal == .fair)
    }

    static func local(_ url: URL) -> Bool {
        url.isFileURL && (url.host?.isEmpty != false || url.host?.lowercased() == "localhost")
    }

    static func symbol(for item: Wallpaper) -> String {
        switch item.kind {
        case .video: return "film"
        case .gif: return "photo.stack"
        case .web:
            if item.url.isFileURL { return "chevron.left.forwardslash.chevron.right" }
            return YouTubeVideo.isYouTube(item.url) ? "play.rectangle.fill" : "globe"
        }
    }

    // Reserve room for a 64-byte row stride in either orientation.
    static func largeEdge(_ size: CGSize) -> Int {
        let longest = max(size.width, size.height)
        let shortest = min(size.width, size.height)
        guard longest.isFinite, shortest.isFinite, shortest > 0 else { return 976 }
        let ratio = shortest / longest
        let edge = Int(min(1280, sqrt(Double(largeBudget / 4) / ratio))) / 16 * 16
        let alignedShort = Int(ceil(Double(edge) * ratio / 16)) * 16
        return edge * alignedShort * 4 <= largeBudget ? edge : edge - 16
    }

    static func asset(_ url: URL) -> AVURLAsset {
        AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
    }
}

/// The single-item poster needs track dimensions. Reuse the same metadata for its
/// first hover. Grid entries are probed only after the pointer settles.
actor PreviewProbe {
    static let shared = PreviewProbe()

    private struct Key: Hashable {
        let url: URL
        let modified: Date?
        let size: Int?
    }

    private struct Info {
        let size: CGSize
        let codec: CMVideoCodecType?
    }

    private var recent: [(Key, Info)] = []
    private var loading: [Key: Task<Info?, Never>] = [:]

    func largeEdge(for asset: AVURLAsset) async -> Int {
        let info = await metadata(asset.url, using: asset)
        return PreviewPolicy.largeEdge(info?.size ?? .zero)
    }

    func delay(for url: URL) async -> Duration {
        guard let codec = await metadata(url)?.codec else {
            return PreviewPolicy.delay(hardwareSupported: false)
        }
        return PreviewPolicy.delay(hardwareSupported: VTIsHardwareDecodeSupported(codec))
    }

    private func metadata(_ url: URL, using existing: AVURLAsset? = nil) async -> Info? {
        guard PreviewPolicy.local(url), !Task.isCancelled else { return nil }
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let key = Key(url: url, modified: values?.contentModificationDate, size: values?.fileSize)
        if let match = recent.first(where: { $0.0 == key }) { return match.1 }
        if let job = loading[key] { return await job.value }
        guard loading.count < 2 else { return nil }
        let job = Task<Info?, Never>(priority: .utility) {
            let asset = existing ?? PreviewPolicy.asset(url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let (size, formats) = try? await track.load(.naturalSize, .formatDescriptions) else { return nil }
            return Info(size: size, codec: formats.first.map(CMFormatDescriptionGetMediaSubType))
        }
        loading[key] = job
        let result = await job.value
        loading[key] = nil
        if let result {
            if recent.count >= 32 { recent.removeFirst() }
            recent.append((key, result))
        }
        return result
    }
}
