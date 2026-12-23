import AppKit
import AVFoundation
import ScreenSaver

/// The system hosts this class in its own process. The exported bundle is
/// self-contained and has no dependency on Wallplayer or the original file.
@objc(WallplayerSaverView)
public final class WallplayerSaverView: ScreenSaverView {
    private var loading: Task<Void, Never>?
    private var movie: Movie?
    private var message: NSTextField?
    private var requested = false

    public override func startAnimation() {
        requested = true
        // AVPlayerLayer drives playback. Keep the required inherited timer idle.
        if !isAnimating {
            animationTimeInterval = 3_600
            super.startAnimation()
        }
        beginPlayback()
    }

    public override func stopAnimation() {
        requested = false
        tearDown()
        super.stopAnimation()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            tearDown()
            if isAnimating { super.stopAnimation() }
        } else if requested {
            startAnimation()
        }
    }

    private func beginPlayback() {
        guard movie == nil, loading == nil, message == nil else { return }
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        guard let url = Bundle(for: WallplayerSaverView.self).url(forResource: "Movie", withExtension: "mov"),
              url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            showUnavailable()
            return
        }

        // Reject QuickTime reference movies that rely on external files or URLs.
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
            AVURLAssetShouldSupportAliasDataReferencesKey: false
        ])
        loading = Task { @MainActor [weak self] in
            do {
                let (playable, duration) = try await asset.load(.isPlayable, .duration)
                guard !Task.isCancelled else { return }
                guard playable, duration.isNumeric, duration.seconds > 0,
                      try await !asset.loadTracks(withMediaType: .video).isEmpty else {
                    if !Task.isCancelled { self?.showUnavailable() }
                    return
                }
                guard !Task.isCancelled, let self, self.requested, let layer = self.layer else { return }
                self.loading = nil
                self.movie = Movie(asset: asset, parent: layer)
            } catch {
                if !Task.isCancelled { self?.showUnavailable() }
            }
        }
    }

    private func showUnavailable() {
        loading = nil
        // The system loads this module outside the Wallplayer app.
        let language = Bundle(for: WallplayerSaverView.self).object(forInfoDictionaryKey: "WallplayerLanguage") as? String
        let text = language == "ko"
            ? "동영상을 재생할 수 없습니다.\nWallplayer에서 화면 보호기를 다시 내보내세요."
            : "This video can’t play.\nExport the screen saver again in Wallplayer."
        let label = NSTextField(wrappingLabelWithString: text)
        label.textColor = .white
        label.alignment = .center
        label.font = .systemFont(ofSize: isPreview ? 11 : 17)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.90)
        ])
        message = label
    }

    private func tearDown() {
        loading?.cancel()
        loading = nil
        movie = nil
        message?.removeFromSuperview()
        message = nil
    }

    deinit {
        loading?.cancel()
        // Movie is released here even when the host skips stopAnimation().
    }
}

/// Own the entire playback graph for one screen. Both system previews and
/// full-screen playback use the same muted, native video path.
private final class Movie {
    private let player: AVQueuePlayer
    private let looper: AVPlayerLooper
    private let video: AVPlayerLayer

    @MainActor
    init(asset: AVURLAsset, parent: CALayer) {
        player = AVQueuePlayer()
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
        video = AVPlayerLayer(player: player)
        video.videoGravity = .resizeAspectFill
        video.backgroundColor = NSColor.black.cgColor
        video.frame = parent.bounds
        video.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        parent.addSublayer(video)
        player.play()
    }

    deinit {
        player.pause()
        looper.disableLooping()
        video.player = nil
        video.removeFromSuperlayer()
        player.removeAllItems()
    }
}
