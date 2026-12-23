import AppKit
import AVFoundation
import CoreImage
import ImageIO

/// A single decoder feeds the entire layer tree, including all repeated tiles.
/// This view is also used for the one active (muted) hover preview.
@MainActor
final class VideoSurface: NSView {
    var onError: ((String) -> Void)?
    var fadeAudio = true

    private var tileLayers: (rows: CAReplicatorLayer, columns: CAReplicatorLayer)?
    private var gifUnloaded = false
    private let url: URL
    private var picture: CALayer
    private let preview: Bool
    private var pixels = CGSize.zero
    private var settings = PlaybackSettings()
    private var playing = false
    private var stopped = false
    private var volume: Float = 0
    private var fps = 0

    private var loading: Task<Void, Never>?
    private var rendering: Task<Void, Never>?
    private var fade: Task<Void, Never>?
    private var movie: Movie?
    private var configuration: Movie.Configuration?
    private var player: AVPlayer?
    private var looper: AVPlayerLooper?
    private var looperFailed = false
    private var readyObservation: NSKeyValueObservation?
    private var outgoing: (layer: AVPlayerLayer, looper: AVPlayerLooper?)?
    private var activeRange: CMTimeRange?
    private var pendingPosition: Double?
    private var listeners = [NSObjectProtocol]()
    private var observation: NSKeyValueObservation?
    private var animation: GIFTimeline?
    private var position = 0.0
    private var lastFrame: Int?
    private var lastEffects: Effects?
    private var lastTick = CACurrentMediaTime()

    static func gifDuration(_ url: URL) async throws -> Double {
        try await GIFTimeline.load(url).duration
    }

    init(url: URL, preview: Bool = false) {
        self.preview = preview
        self.url = url
        let isGIF = url.pathExtension.lowercased() == "gif"
        picture = isGIF ? CALayer() : AVPlayerLayer()
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = (isGIF || preview) ? NSColor.black.cgColor : NSColor.clear.cgColor
        layer?.masksToBounds = true
        layer?.addSublayer(picture)
        (picture as? AVPlayerLayer)?.videoGravity = .resize
        loadMedia()
    }

    private func loadMedia() {
        gifUnloaded = false
        let isGIF = !(picture is AVPlayerLayer)
        loading = Task { [weak self, url] in
            do {
                try Task.checkCancellation()
                guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
                if isGIF {
                    let gif = try await GIFTimeline.load(url)
                    try Task.checkCancellation()
                    guard let self, !self.stopped else { return }
                    self.animation = gif
                    self.pixels = gif.size
                    self.position = self.pendingPosition ?? 0
                    self.pendingPosition = nil
                    self.lastTick = CACurrentMediaTime()
                    self.updateGeometry()
                    self.startAnimation(gif)
                } else {
                    let movie = try await Movie.load(url)
                    try Task.checkCancellation()
                    guard let self, !self.stopped else { return }
                    self.movie = movie
                    self.pixels = movie.size
                    self.updateGeometry()
                    self.configure(movie)
                }
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loading?.cancel()
        rendering?.cancel()
        fade?.cancel()
        for token in listeners { NotificationCenter.default.removeObserver(token) }
    }

    var playingPosition: Double? {
        if let pendingPosition { return pendingPosition }
        if animation != nil { return position }
        if let time = player?.currentTime(), time.isNumeric { return time.seconds }
        return nil
    }

    /// Restoration may be requested before the asset finishes loading.
    func resumeAt(seconds: Double) {
        guard !stopped, seconds.isFinite, seconds >= 0 else { return }
        if gifUnloaded {
            pendingPosition = seconds
            loadMedia()
        } else if let animation {
            position = seconds
            lastTick = CACurrentMediaTime()
            startAnimation(animation)
        } else if let player, let range = activeRange {
            let target = CMTime(seconds: seconds, preferredTimescale: 60_000)
            seek(player, to: CMTimeRangeContainsTime(range, time: target) ? target : range.start)
        } else {
            pendingPosition = seconds
        }
    }

    func apply(_ settings: PlaybackSettings, playing: Bool, volume: Double, fpsCap: Int) {
        guard !stopped else { return }
        let previous = self.settings
        let changedFrame = previous.startTime != settings.startTime || previous.endTime != settings.endTime
            || Effects(previous) != Effects(settings)
        let changedRate = previous.speed != settings.speed || playing != self.playing
        let updateAnimation = changedFrame || changedRate || fps != fpsCap
        if updateAnimation, animation != nil { advanceClock() }
        self.settings = settings
        self.playing = playing
        fps = min(120, max(0, fpsCap))
        let target = Float(min(1, max(0, volume)))
        if previous.fit != settings.fit || previous.zoom != settings.zoom ||
           previous.offsetX != settings.offsetX || previous.offsetY != settings.offsetY ||
           previous.flipX != settings.flipX || previous.flipY != settings.flipY {
            updateGeometry()
        }
        if gifUnloaded && (playing || changedFrame) { loadMedia() }
        if let movie, changedFrame || (playing && updateAnimation) { configure(movie) }
        if let player {
            if volumeChanged(target, player) { setVolume(target, player) }
            if changedRate { setRate(player) }
        }
        self.volume = target
        if let animation, updateAnimation {
            // A pause keeps the exact last frame. Moving the image or changing
            // volume must not run the decoder again.
            if !playing && !changedFrame && lastFrame != nil && lastEffects == Effects(settings) {
                rendering?.cancel()
                rendering = nil
            } else {
                startAnimation(animation)
            }
        }
    }

    /// A paused GIF needs only its current image. A paused AVPlayer keeps its
    /// existing frame without allocating a second bitmap or a rendering context.
    func reclaimPausedMedia() {
        guard !playing, !stopped, animation != nil, lastFrame != nil else { return }
        pendingPosition = position
        gifUnloaded = true
        animation = nil
        rendering?.cancel()
        rendering = nil
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        loading?.cancel()
        rendering?.cancel()
        animation = nil
        pendingPosition = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if picture is AVPlayerLayer { releasePlayer() }
        else { picture.contents = nil }
        CATransaction.commit()
    }

    private func clearObservers() {
        fade?.cancel()
        readyObservation = nil
        observation = nil
        for token in listeners { NotificationCenter.default.removeObserver(token) }
        listeners.removeAll()
    }

    private static func drain(_ player: AVPlayer, looper: AVPlayerLooper?) {
        player.pause()
        looper?.disableLooping()
        if let queue = player as? AVQueuePlayer { queue.removeAllItems() }
        else { player.replaceCurrentItem(with: nil) }
    }

    private func removeOutgoing() {
        guard let outgoing else { return }
        self.outgoing = nil
        let player = outgoing.layer.player
        outgoing.layer.player = nil
        outgoing.layer.removeFromSuperlayer()
        if let player { Self.drain(player, looper: outgoing.looper) }
    }

    private func releasePlayer() {
        clearObservers()
        removeOutgoing()
        movie = nil
        configuration = nil
        activeRange = nil
        (picture as? AVPlayerLayer)?.player = nil
        guard let player else { return }
        self.player = nil
        let oldLoop = looper
        looper = nil
        if fadeAudio, player.rate > 0, player.volume > 0 {
            Task {
                await Self.ramp(player, to: 0)
                Self.drain(player, looper: oldLoop)
            }
        } else {
            Self.drain(player, looper: oldLoop)
        }
    }

    // Switching loop strategies is uncommon. Hold the old paused layer just
    // until the replacement can show a frame; never copy 4K frames into RAM.
    private func prepareReplacement() {
        guard let player, let old = picture as? AVPlayerLayer else { return }
        clearObservers()
        player.pause()
        player.isMuted = true
        if old.isReadyForDisplay && old.superlayer != nil {
            removeOutgoing()
            outgoing = (old, looper)
            let next = AVPlayerLayer()
            next.videoGravity = .resize
            old.superlayer?.insertSublayer(next, above: old)
            picture = next
            updateGeometry()
        } else {
            old.player = nil
            Self.drain(player, looper: looper)
        }
        self.player = nil
        looper = nil
    }

    private func attach(_ player: AVPlayer) {
        guard let video = picture as? AVPlayerLayer else { return }
        video.player = player
        guard !preview else { return }
        readyObservation = video.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] video, _ in
            guard video.isReadyForDisplay else { return }
            Task { @MainActor in
                guard let self, !self.stopped, self.picture === video, video.isReadyForDisplay else { return }
                self.readyObservation = nil
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.layer?.backgroundColor = NSColor.black.cgColor
                self.removeOutgoing()
                CATransaction.commit()
            }
        }
    }

    override func layout() {
        super.layout()
        updateGeometry()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateGeometry()
    }

    private func updateGeometry() {
        let w = bounds.width, h = bounds.height
        guard w > 0, h > 0, pixels.width > 0, pixels.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? 1
        let sx = w / pixels.width, sy = h / pixels.height
        let zoom = min(4, max(0.25, settings.zoom))
        let factor: CGFloat
        switch settings.fit {
        case .fill: factor = max(sx, sy)
        case .fit: factor = min(sx, sy)
        case .original, .tile: factor = 1 / scale
        case .stretch: factor = 1
        }
        var width = (settings.fit == .stretch ? w : pixels.width * factor) * zoom
        var height = (settings.fit == .stretch ? h : pixels.height * factor) * zoom
        let tile = settings.fit == .tile
        if tile {
            // Keep the instance count bounded even with a tiny source image.
            let increase = max(1, w / (128 * width), h / (128 * height))
            width = ceil(width * increase * scale) / scale
            height = ceil(height * increase * scale) / scale
        }
        var x = (w - width) * 0.5 + min(1, max(-1, settings.offsetX)) * w
        var y = (h - height) * 0.5 - min(1, max(-1, settings.offsetY)) * h
        if tile {
            x -= ceil(x / width) * width
            y -= ceil(y / height) * height
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The usual path uses just one sublayer. Replicators only exist in tile mode.
        if tile {
            if tileLayers == nil {
                let rows = CAReplicatorLayer(), columns = CAReplicatorLayer()
                layer?.addSublayer(rows)
                rows.addSublayer(columns)
                columns.addSublayer(picture)
                tileLayers = (rows, columns)
            }
            if let (rows, columns) = tileLayers {
                rows.frame = bounds
                columns.frame = rows.bounds
                rows.instanceCount = Int(ceil((h - y) / height))
                columns.instanceCount = Int(ceil((w - x) / width))
                rows.instanceTransform = CATransform3DMakeTranslation(0, height, 0)
                columns.instanceTransform = CATransform3DMakeTranslation(width, 0, 0)
            }
        } else if let pair = tileLayers {
            layer?.addSublayer(picture)
            pair.rows.removeFromSuperlayer()
            tileLayers = nil
        }
        picture.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        picture.position = CGPoint(x: x + width * 0.5, y: y + height * 0.5)
        picture.transform = CATransform3DMakeScale(settings.flipX ? -1 : 1, settings.flipY ? -1 : 1, 1)
        CATransaction.commit()
    }

    private var speed: Double { min(2, max(0.25, settings.speed)) }

    private func configure(_ movie: Movie) {
        // Cold paused starts only need a single frame. Keep an existing queue
        // intact across pauses to avoid a layer change on every resume.
        let config = movie.configuration(settings, speed: speed, fps: fps,
                                         allowLooper: !preview && !looperFailed && (playing || looper != nil))
        guard config != configuration else { return }
        if let installed = configuration, rendering == nil, looper == nil, !config.nativeLoop,
           let player, let item = player.currentItem,
           installed.cadence == config.cadence, installed.effects == config.effects {
            // Editing a loop boundary does not change the compositor.
            configuration = config
            activeRange = config.range
            item.forwardPlaybackEndTime = config.range.end
            if !CMTimeRangeContainsTime(config.range, time: player.currentTime()) {
                seek(player, to: config.range.start)
            }
            return
        }
        configuration = config
        rendering?.cancel()
        let editing = player != nil
        rendering = Task { [weak self] in
            do {
                // Coalesce changes made while dragging a slider.
                if editing { try await Task.sleep(nanoseconds: 130_000_000) }
                try Task.checkCancellation()
                let composition = try await movie.composition(for: config)
                try Task.checkCancellation()
                guard let self, !self.stopped else { return }
                self.rendering = nil
                self.install(movie, composition: composition, config: config)
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    private func install(_ movie: Movie, composition: AVVideoComposition?, config: Movie.Configuration) {
        let range = config.range
        activeRange = range
        if !config.nativeLoop, looper == nil, let player, let item = player.currentItem {
            let time = player.currentTime()
            item.forwardPlaybackEndTime = range.end
            item.videoComposition = composition
            // A paused player needs an explicit seek to display adjusted colors.
            if !CMTimeRangeContainsTime(range, time: time) {
                seek(player, to: range.start)
            } else if !playing {
                seek(player, to: time)
            }
            return
        }

        let position = playingPosition
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        prepareReplacement()
        let item = AVPlayerItem(asset: movie.asset)
        item.preferredForwardBufferDuration = 0.5
        let player: AVPlayer
        if config.nativeLoop {
            // Let AVFoundation pre-roll the next item before the final video
            // sample. Never seek, detach layers or adjust the rate at a seam.
            let queue = AVQueuePlayer()
            let loop = AVPlayerLooper(player: queue, templateItem: item, timeRange: range)
            looper = loop
            player = queue
            observation = loop.observe(\.status, options: [.initial, .new]) { [weak self] current, _ in
                guard current.status == .failed else { return }
                Task { @MainActor in
                    guard let self, self.looper === current, !self.stopped, let movie = self.movie else { return }
                    self.looperFailed = true
                    self.configure(movie)
                }
            }
        } else {
            // Keep one editable item for previews, custom segments and compositing.
            if preview { item.preferredMaximumResolution = CGSize(width: 448, height: 448) }
            item.forwardPlaybackEndTime = range.end
            item.videoComposition = composition
            player = AVPlayer(playerItem: item)
            player.actionAtItemEnd = .pause
            observeSingleItem(item)
        }
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.volume = 0
        player.allowsExternalPlayback = false
        self.player = player
        attach(player)
        setVolume(volume, player)
        pendingPosition = nil
        if let position {
            resumeAt(seconds: position)
        } else if range.start > .zero && !config.nativeLoop {
            seek(player, to: range.start)
        } else {
            setRate(player)
        }
    }

    private func observeSingleItem(_ item: AVPlayerItem) {
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self] object, _ in
            guard object.status == .failed else { return }
            Task { @MainActor in
                guard let self, self.player?.currentItem === object else { return }
                self.fail(object.error ?? CocoaError(.fileReadCorruptFile))
            }
        }
        let center = NotificationCenter.default
        listeners.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                            object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, let player = self.player, player.currentItem === item,
                      let range = self.activeRange else { return }
                self.seek(player, to: range.start)
            }
        })
        listeners.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                                            object: item, queue: .main) { [weak self, weak item] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                guard let self, let item, self.player?.currentItem === item else { return }
                self.fail(error ?? CocoaError(.fileReadCorruptFile))
            }
        })
    }

    private func seek(_ player: AVPlayer, to target: CMTime) {
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] success in
            guard success else { return }
            Task { @MainActor in
                guard let self, let player, self.player === player else { return }
                self.setRate(player)
            }
        }
    }

    private func setRate(_ queue: AVPlayer) {
        let target = playing ? Float(speed) : 0
        if queue.rate != target { queue.rate = target }
    }

    private func volumeChanged(_ target: Float, _ queue: AVPlayer) -> Bool {
        volume != target || (!fadeAudio && queue.volume != target)
    }

    private func setVolume(_ target: Float, _ queue: AVPlayer) {
        fade?.cancel()
        queue.isMuted = target == 0
        if fadeAudio && playing && target > 0 && queue.volume != target {
            fade = Task { await Self.ramp(queue, to: target) }
        } else {
            queue.volume = target
        }
    }

    private static func ramp(_ queue: AVPlayer, to end: Float) async {
        let start = queue.volume
        for n in 1...12 {
            do { try await Task.sleep(nanoseconds: 20_000_000) } catch { return }
            queue.volume = start + (end - start) * Float(n) / 12
        }
    }

    private func advanceClock() {
        let now = CACurrentMediaTime()
        if playing { position += (now - lastTick) * speed }
        lastTick = now
    }

    private func startAnimation(_ gif: GIFTimeline) {
        rendering?.cancel()
        let effects = Effects(settings)
        let segment = segmentBounds(settings, duration: gif.duration)
        let minimumInterval = 1 / Double(fps > 0 ? min(120, fps) : 120)
        let animated = gif.index(at: segment.lowerBound) != gif.index(at: segment.upperBound.nextDown)
        rendering = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    guard let self, !self.stopped else { return }
                    self.advanceClock()
                    self.position = max(0, self.position - segment.lowerBound)
                        .truncatingRemainder(dividingBy: segment.upperBound - segment.lowerBound) + segment.lowerBound
                    let index = gif.index(at: self.position)
                    let frameEnd = min(segment.upperBound, gif.ends[index])
                    let wait = max(minimumInterval, (frameEnd - self.position) / self.speed)
                    if index != self.lastFrame || effects != self.lastEffects {
                        let image = try await gif.decoder.frame(index, effects: effects, preview: self.preview)
                        try Task.checkCancellation()
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.picture.contents = image
                        CATransaction.commit()
                        self.lastFrame = index
                        self.lastEffects = effects
                    }
                    guard self.playing, animated else { return }
                    let delay = max(0.001, wait - (CACurrentMediaTime() - self.lastTick))
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                }
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    private func fail(_ error: Error) {
        guard !stopped else { return }
        stop()
        onError?(error.localizedDescription)
    }
}

private func segmentBounds(_ settings: PlaybackSettings, duration: Double) -> Range<Double> {
    let end = settings.endTime > 0 ? min(settings.endTime, duration) : duration
    let start = max(0, settings.startTime)
    return start + 0.01 < end ? start..<end : 0..<duration
}

private struct Movie {
    let asset: AVURLAsset
    let size: CGSize
    let duration: CMTime
    let videoRange: CMTimeRange
    let frameRate: Double

    static func load(_ url: URL) async throws -> Movie {
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
        let (duration, playable) = try await asset.load(.duration, .isPlayable)
        try Task.checkCancellation()
        guard playable, duration.isNumeric, duration.seconds > 0,
              let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try Task.checkCancellation()
        let (size, transform, rate, trackRange) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .timeRange
        )
        let oriented = CGRect(origin: .zero, size: size).applying(transform)
        guard oriented.width.isFinite, oriented.height.isFinite,
              oriented.width > 0, oriented.height > 0 else { throw CocoaError(.fileReadCorruptFile) }
        // A longer audio track or container edit can outlast the final video
        // frame. Retain exact source timescales when trimming this blank tail.
        let full = CMTimeRange(start: .zero, duration: duration)
        let overlap = CMTimeRangeGetIntersection(full, otherRange: trackRange)
        let usable = overlap.start.isNumeric && overlap.duration.isNumeric && overlap.duration > .zero
            && overlap.start >= .zero && overlap.end <= duration
        return Movie(asset: asset, size: oriented.size, duration: duration,
                     videoRange: usable ? overlap : full, frameRate: Double(rate))
    }

    struct Configuration: Equatable {
        let range: CMTimeRange
        let cadence: CMTime?
        let effects: Effects?
        let nativeLoop: Bool
    }

    func configuration(_ settings: PlaybackSettings, speed: Double, fps: Int,
                       allowLooper: Bool) -> Configuration {
        let segment = segmentBounds(settings, duration: duration.seconds)
        let start = CMTime(seconds: segment.lowerBound, preferredTimescale: 60000)
        let end = min(duration, CMTime(seconds: segment.upperBound, preferredTimescale: 60000))
        let range = end > start ? CMTimeRange(start: start, end: end) : CMTimeRange(start: .zero, duration: duration)
        let cap = fps > 0 && (frameRate == 0 || frameRate * speed > Double(fps))
        let cadence = cap ? CMTime(seconds: speed / Double(fps), preferredTimescale: 60000) : nil
        let effects = Effects(settings)
        let fullVideo = settings.startTime <= 0 && (settings.endTime <= 0 || settings.endTime >= duration.seconds)
        let native = allowLooper && fullVideo && cadence == nil && effects == nil
        // Use the last real video sample in previews and capped/filtered
        // playback too, even when the audio stream or container runs longer.
        return Configuration(range: fullVideo ? videoRange : range, cadence: cadence,
                             effects: effects, nativeLoop: native)
    }

    func composition(for config: Configuration) async throws -> AVVideoComposition? {
        let result: AVMutableVideoComposition
        if let effects = config.effects {
            result = try await AVMutableVideoComposition.videoComposition(with: asset, applyingCIFiltersWithHandler: { request in
                // Let AVFoundation manage the rendering context and intermediate buffers.
                request.finish(with: effects.apply(to: request.sourceImage), context: nil)
            })
        } else if config.cadence != nil {
            result = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        } else {
            return nil // Direct AVPlayerLayer output by default.
        }
        if let cadence = config.cadence {
            result.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
            result.frameDuration = cadence
        }
        return result
    }
}

private struct Effects: Equatable, Sendable {
    let brightness, contrast, saturation, temperature, blur: Double

    init?(_ settings: PlaybackSettings) {
        guard settings.filtersEnabled else { return nil }
        brightness = min(1, max(-1, settings.brightness))
        contrast = min(2, max(0, settings.contrast))
        saturation = min(2, max(0, settings.saturation))
        temperature = min(10_000, max(2500, settings.temperature))
        blur = min(30, max(0, settings.blur))
        if brightness == 0 && contrast == 1 && saturation == 1 && temperature == 6500 && blur == 0 { return nil }
    }

    func apply(to image: CIImage) -> CIImage {
        var output = image
        if brightness != 0 || contrast != 1 || saturation != 1 {
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: brightness, kCIInputContrastKey: contrast, kCIInputSaturationKey: saturation
            ])
        }
        if temperature != 6500 {
            output = output.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: temperature, y: 0)
            ])
        }
        if blur > 0 {
            output = output.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: image.extent)
        }
        return output
    }
}

private struct GIFTimeline {
    let decoder: GIFDecoder
    let size: CGSize
    let ends: [Double]
    var duration: Double { ends.last ?? 0 }

    static func load(_ url: URL) async throws -> GIFTimeline {
        let decoder = GIFDecoder()
        return try await decoder.open(url)
    }

    func index(at position: Double) -> Int {
        var lower = 0, upper = ends.count - 1
        while lower < upper {
            let mid = lower + (upper - lower) / 2
            if ends[mid] > position { upper = mid } else { lower = mid + 1 }
        }
        return lower
    }
}

/// Decode on demand, off the UI thread. Never expand a whole animation into RAM.
private actor GIFDecoder {
    private static let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    private var source: CGImageSource?
    private var context: CIContext?
    private var sourceExtent = 0
    private var frameOptions: CFDictionary?
    private var isPreview = false

    func open(_ url: URL) throws -> GIFTimeline {
        let options = Self.sourceOptions
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let count = CGImageSourceGetCount(source)
        let metadata = CGImageSourceCopyProperties(source, options) as NSDictionary?
        let gif = metadata?[kCGImagePropertyGIFDictionary] as? NSDictionary
        let frames = gif?[kCGImagePropertyGIFFrameInfoArray] as? NSArray
        let width = gif?[kCGImagePropertyGIFCanvasPixelWidth] as? Int
        let height = gif?[kCGImagePropertyGIFCanvasPixelHeight] as? Int
        // Some single-frame GIFs only expose dimensions on the frame itself.
        let first = (width == nil || height == nil) && count > 0
            ? CGImageSourceCopyPropertiesAtIndex(source, 0, options) as NSDictionary?
            : nil
        guard count > 0,
              let w = width ?? first?[kCGImagePropertyPixelWidth] as? Int,
              let h = height ?? first?[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 16384, h <= 16384, w * h <= 16_777_216 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        sourceExtent = max(w, h)
        var ends = [Double]()
        ends.reserveCapacity(count)
        var time = 0.0
        for i in 0..<count {
            try Task.checkCancellation()
            // ImageIO usually supplies the entire timing table in one metadata read.
            let timing: NSDictionary?
            if let frames, frames.count == count {
                timing = frames[i] as? NSDictionary
            } else {
                let frame = CGImageSourceCopyPropertiesAtIndex(source, i, options) as NSDictionary?
                timing = frame?[kCGImagePropertyGIFDictionary] as? NSDictionary
            }
            let delay = (timing?[kCGImagePropertyGIFUnclampedDelayTime] ?? timing?[kCGImagePropertyGIFDelayTime]) as? Double ?? 0.1
            time += delay >= 0.01 ? delay : 0.1
            ends.append(time)
        }
        self.source = source
        return GIFTimeline(decoder: self, size: CGSize(width: w, height: h), ends: ends)
    }

    func frame(_ index: Int, effects: Effects?, preview: Bool) throws -> CGImage {
        try Task.checkCancellation()
        guard let source else { throw CocoaError(.fileReadCorruptFile) }
        let limit = preview ? 448 : 4096
        if frameOptions == nil || preview != isPreview {
            isPreview = preview
            frameOptions = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: limit,
                kCGImageSourceShouldCache: false,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary
        }
        let decoded = sourceExtent > limit
            ? CGImageSourceCreateThumbnailAtIndex(source, index, frameOptions)
            : CGImageSourceCreateImageAtIndex(source, index, frameOptions)
        guard let image = decoded else { throw CocoaError(.fileReadCorruptFile) }
        defer { CGImageSourceRemoveCacheAtIndex(source, index) }
        guard let effects else {
            context = nil
            return image
        }
        let renderer = context ?? CIContext(options: [.cacheIntermediates: false])
        context = renderer
        let filtered = effects.apply(to: CIImage(cgImage: image))
        return renderer.createCGImage(filtered, from: filtered.extent) ?? image
    }
}
