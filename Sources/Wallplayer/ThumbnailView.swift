import AVFoundation
import Combine
import ImageIO
import SwiftUI

/// Memory only. In particular, a captured web page never becomes a file on disk.
@MainActor
enum ThumbnailCache {
    // NSCache limits are advisory. A small LRU gives the manager a fixed decoded
    // pixel budget. Visible cells keep their own reference until they disappear.
    private static let budget = 4 * 1024 * 1024
    private static var images: [(id: UUID, source: URL?, image: NSImage, cost: Int, large: Bool)] = []
    private static var bytes = 0
    // The library can run in its own process without a PlaybackEngine monitor.
    private static let pressure: DispatchSourceMemoryPressure = {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                clear()
                HoverPreview.stopActive()
            }
        }
        source.resume()
        return source
    }()

    fileprivate static let updates = PassthroughSubject<UUID, Never>()
    private static var generation = 0

    static func clear() {
        // A window can close before the active decode finishes.
        generation &+= 1
        images.removeAll()
        bytes = 0
    }

    static func invalidate(_ id: UUID) {
        generation &+= 1
        remove(id)
        updates.send(id)
    }

    static var forwardPoster: ((NSImage,UUID) -> Void)?
    static var acceptsPosters = false
    static func storeWebSnapshot(_ image: NSImage, for id: UUID) {
        if let forwardPoster { forwardPoster(image,id); return }
        store(image, for: id)
        updates.send(id)
    }

    private static func remove(_ id: UUID) {
        if let index = images.firstIndex(where: { $0.id == id }) {
            bytes -= images.remove(at: index).cost
        }
    }

    private static func store(_ image: NSImage, for id: UUID, source: URL? = nil,
                              large: Bool = false, decodedBytes: Int? = nil) {
        _ = pressure
        remove(id)
        // NSImage's synthesized representation reports double the source dimensions
        // on Retina displays. Charge the original CGImage's actual row stride.
        let cost = decodedBytes ?? image.representations.reduce(0) { total, rep in
            let stride = max(rep.pixelsWide * 4, (rep as? NSBitmapImageRep)?.bytesPerRow ?? 0)
            return total + stride * rep.pixelsHigh
        }
        guard cost > 0, cost <= budget else { return }
        while images.count >= 16 || bytes + cost > budget {
            bytes -= images.removeFirst().cost
        }
        images.append((id, source, image, cost, large))
        bytes += cost
    }

    static func image(for item: Wallpaper, large: Bool = false) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        let large = large && item.kind != .web
        if let index = images.firstIndex(where: { $0.id == item.id }) {
            let entry = images.remove(at: index)
            // The manager can receive a relinked source under the original ID.
            if entry.large == large && (entry.source == nil || entry.source == item.url) {
                images.append((item.id, item.url, entry.image, entry.cost, large))
                return entry.image
            }
            bytes -= entry.cost
        }
        // The web renderer can supply a snapshot. Never launch a browser for a thumbnail.
        let requestedGeneration = generation
        guard item.kind != .web, PreviewPolicy.local(item.url) else { return nil }
        // Skip decode work for cells that immediately scroll out of view.
        do { try await Task.sleep(for: .milliseconds(55)) } catch { return nil }
        guard let frame = await PosterGenerator.shared.image(at: item.url, gif: item.kind == .gif, large: large),
              !Task.isCancelled else { return nil }
        let image = NSImage(cgImage: frame, size: .zero)
        if requestedGeneration == generation {
            store(image, for: item.id, source: item.url, large: large, decodedBytes: frame.bytesPerRow * frame.height)
        }
        return image
    }
}

/// Only one asset can hold a decoder. Scrolling cancels both queued and active jobs.
private actor PosterGenerator {
    static let shared = PosterGenerator()
    private var active: UUID?
    private var generator: AVAssetImageGenerator?
    private var waiting: [(id: UUID, turn: CheckedContinuation<Void, Never>)] = []

    func image(at url: URL, gif: Bool, large: Bool) async -> CGImage? {
        let id = UUID()
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }
            if active == nil { active = id }
            else { await withCheckedContinuation { waiting.append((id, $0)) } }
            guard active == id else { return nil }
            defer {
                generator = nil
                active = waiting.first?.id
                if active != nil { waiting.removeFirst().turn.resume() }
            }
            guard !Task.isCancelled else { return nil }
            return await decode(url, gif: gif, large: large)
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        if active == id {
            generator?.cancelAllCGImageGeneration()
        } else if let index = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: index).turn.resume()
        }
    }

    private func decode(_ url: URL, gif: Bool, large: Bool) async -> CGImage? {
        var edge = 448
        if gif {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
            if large {
                let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any]
                edge = PreviewPolicy.largeEdge(CGSize(width: info?[kCGImagePropertyPixelWidth] as? Int ?? 0,
                                                     height: info?[kCGImagePropertyPixelHeight] as? Int ?? 0))
            }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: edge
            ] as CFDictionary)
        }
        let asset = PreviewPolicy.asset(url)
        if large { edge = await PreviewProbe.shared.largeEdge(for: asset) }
        guard !Task.isCancelled else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        self.generator = generator
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: edge, height: edge)
        guard let frame = try? await generator.image(at: .zero).image else { return nil }
        // Anamorphic tracks can have a different display aspect from their coded size.
        if large && !Task.isCancelled && frame.bytesPerRow * frame.height > PreviewPolicy.largeBudget {
            let adjusted = PreviewPolicy.largeEdge(CGSize(width: frame.width, height: frame.height))
            generator.maximumSize = CGSize(width: adjusted, height: adjusted)
            return try? await generator.image(at: .zero).image
        }
        return frame
    }
}

struct ThumbnailView: View {
    let item: Wallpaper
    let hovered: Bool
    var large: Bool = false

    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.studioTheme) private var theme
    @ViewState private var image: NSImage?
    @ViewState private var revision = 0

    private struct Request: Hashable {
        let id: UUID
        let url: URL
        let revision: Int
        let large: Bool
    }

    private var canPreview: Bool {
        active && hovered && !reduced && item.kind != .web && PreviewPolicy.local(item.url) && image != nil
    }

    var body: some View {
        theme.canvas
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    theme.divider.opacity(0.38)
                    Image(systemName: PreviewPolicy.symbol(for: item))
                        .font(.system(size: large ? 54 : 30, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(theme.secondary)
                }
            }
            .overlay {
                if canPreview {
                    HoverGate(url: item.url, settings: item.settings, gif: item.kind == .gif)
                        .id(item.url)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .onReceive(ThumbnailCache.updates) { id in
                if id == item.id { revision &+= 1 }
            }
            .onDisappear { image = nil }
            .task(id: Request(id: item.id, url: item.url, revision: revision, large: large), priority: .utility) {
                image = nil
                let result = await ThumbnailCache.image(for: item, large: large)
                if !Task.isCancelled { image = result }
            }
    }
}

/// Only a hovered, local, non-playing card subscribes to system power changes.
private struct HoverGate: View {
    let url: URL
    let settings: PlaybackSettings
    let gif: Bool
    @ViewState private var ready = false
    @ViewState private var permitted = false

    private var powerAllowsMotion: Bool {
        let process = ProcessInfo.processInfo
        return PreviewPolicy.powerAllowsMotion(lowPower: process.isLowPowerModeEnabled, thermal: process.thermalState)
    }

    var body: some View {
        Color.clear
            .overlay {
                if permitted && ready {
                    HoverPreview(url: url, settings: settings).equatable()
                }
            }
            .onAppear { permitted = powerAllowsMotion }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .merge(with: NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification))
                .receive(on: DispatchQueue.main)) { _ in permitted = powerAllowsMotion }
            .task(id: permitted) {
                ready = false
                guard permitted else { return }
                let clock = ContinuousClock()
                let start = clock.now
                do {
                    try await clock.sleep(until: start + PreviewPolicy.debounce)
                    if !gif {
                        let delay = await PreviewProbe.shared.delay(for: url)
                        try await clock.sleep(until: start + delay)
                    }
                    if !Task.isCancelled && powerAllowsMotion { ready = true }
                } catch { return }
            }
    }
}

/// SwiftUI can insert the next preview before dismantling the previous one.
private struct HoverPreview: NSViewRepresentable, Equatable {
    let url: URL
    let settings: PlaybackSettings
    @MainActor private static weak var current: VideoSurface?

    @MainActor static func stopActive() {
        current?.isHidden = true
        current?.stop()
        current = nil
    }

    func makeNSView(context: Context) -> VideoSurface {
        Self.stopActive()
        let view = VideoSurface(url: url, preview: true)
        view.onError = { [weak view] _ in view?.isHidden = true }
        Self.current = view
        return view
    }

    func updateNSView(_ view: VideoSurface, context: Context) {
        guard view === Self.current else { return }
        // Native cadence keeps movie previews on the direct player layer.
        view.apply(settings, playing: true, volume: 0, fpsCap: url.pathExtension.lowercased() == "gif" ? 24 : 0)
    }

    static func dismantleNSView(_ view: VideoSurface, coordinator: ()) {
        if view === current { stopActive() }
    }
}
