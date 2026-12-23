import AppKit
import WebKit

/// Navigation and local file grants are independent of the JavaScript running on the page.
struct WebSurfacePolicy {
    let entry: URL
    let readRoot: URL?
    let allowNetwork: Bool

    init(url: URL, readAccessRoot: URL?, allowNetwork: Bool) {
        self.entry = url.isFileURL ? Self.canonical(url) : url
        let grant = readAccessRoot ?? url
        // MediaStore imports canonical paths. Do not follow a grant replaced by a symlink.
        self.readRoot = url.isFileURL && grant.isFileURL &&
            grant.pathComponents == Self.canonical(grant).pathComponents ? grant : nil
        self.allowNetwork = allowNetwork
    }

    func permits(_ destination: URL, mainFrame: Bool) -> Bool {
        if destination.isFileURL {
            guard let root = readRoot, root.isFileURL, root.path != "/",
                  ["", "localhost"].contains(destination.host?.lowercased() ?? "") else { return false }
            let file = Self.canonical(destination)
            guard file.pathComponents.starts(with: root.pathComponents) else { return false }
            // Single-file imports grant only the entry itself.
            if root.path == entry.path || mainFrame { return file.path == entry.path }
            return true
        }
        if !mainFrame, ["about:blank", "about:srcdoc"].contains(destination.absoluteString) {
            return true
        }
        guard allowNetwork, !(mainFrame && entry.isFileURL),
              ["https", "http"].contains(destination.scheme?.lowercased() ?? ""),
              let host = destination.host, !host.isEmpty,
              destination.user == nil, destination.password == nil else { return false }
        return true
    }

    private static func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }
}

@MainActor
private final class PlayerEvents: NSObject, WKScriptMessageHandler {
    weak var target: WebSurface?
    init(_ target: WebSurface) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let web = message.webView,
              message.frameInfo.securityOrigin.protocol == "https",
              message.frameInfo.securityOrigin.host == YouTubeVideo.baseURL.host,
              let code = message.body as? Int else { return }
        target?.playerEvent(code, in: web)
    }
}

@MainActor
final class WebSurface: NSView, WKNavigationDelegate, WKUIDelegate {
    var onError: ((String) -> Void)?
    var fadeAudio = true

    private let youtube: YouTubeVideo?
    private let url: URL
    private let readAccessRoot: URL?
    private let id: UUID
    private let controlKey = "__wallplayer_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private var settings = PlaybackSettings()
    private var browser: WKWebView?
    private var policy: WebSurfacePolicy?
    // Store a bounded layer bitmap. An NSImageView would allocate an additional
    // backing store at the full desktop resolution.
    private var still: CALayer?
    private var takingPoster = false
    private var pageUpdate: Task<Void, Never>?
    private var pendingPosition: Int = 0
    var skipStill = false

    var playingPosition: Double? { pendingPosition > 0 ? Double(pendingPosition) : nil }
    func resumeAt(seconds: Double) {
        guard youtube != nil, seconds.isFinite, seconds >= 0, seconds < 2_147_483_647,
              !url.path.hasPrefix("/live/") else { return }
        pendingPosition = Int(seconds)
    }
    private var eviction: Task<Void, Never>?
    private var playing = false
    private var stopped = false
    private var failed = false
    private var ready = false
    private var suspended = false
    private var freezeID = 0
    private var volume = 0.0
    private var fps = 0
    private var followMouse = false
    private var pointerTimer: Timer?
    private var lastPoint: NSPoint?
    private var sendingPoint = false
    private var watchdog: Timer?
    private var pendingPing = false

    init(url: URL, readAccessRoot: URL?, id: UUID) {
        self.url = url
        youtube = YouTubeVideo(url: url)
        self.id = id
        self.readAccessRoot = readAccessRoot
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func apply(_ settings: PlaybackSettings, playing: Bool, volume: Double, fpsCap: Int) {
        guard !stopped else { return }
        let policyChanged = policy?.allowNetwork != settings.allowNetwork
        let wasPlaying = self.playing
        let levelChanged = self.volume != volume
        let changed = youtube == nil ? (self.settings != settings || levelChanged || self.fps != fpsCap) : levelChanged
        self.settings = settings
        self.volume = min(1, max(volume, 0))
        self.fps = min(240, max(0, fpsCap))
        self.playing = playing
        self.followMouse = youtube == nil && settings.mouseMovement
        if policyChanged {
            discardBrowser()
            policy = WebSurfacePolicy(url: url, readAccessRoot: readAccessRoot, allowNetwork: settings.allowNetwork)
            failed = false
        }
        guard !failed, let policy else { return }
        guard playing else {
            if wasPlaying, let browser { freeze(browser) }
            return
        }
        eviction?.cancel()
        eviction = nil
        guard let browser else {
            start(policy)
            return
        }
        if !wasPlaying {
            still?.removeFromSuperlayer()
            still = nil
            attach(browser)
            if suspended {
                browser.setAllMediaPlaybackSuspended(false)
                suspended = false
            }
        }
        if !wasPlaying { updatePage(browser) }
        else if changed && pageUpdate == nil {
            // Collapse slider drags to at most one JS update per display interval.
            pageUpdate = Task { [weak self, weak browser] in
                do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                guard let self else { return }
                self.pageUpdate = nil
                guard self.playing, let browser, browser === self.browser else { return }
                self.updatePage(browser)
            }
        }
        updateTimers()
    }

    func stop() {
        stopped = true
        discardBrowser()
    }

    private func start(_ policy: WebSurfacePolicy) {
        guard policy.permits(policy.entry, mainFrame: true) else {
            if policy.entry.isFileURL {
                fail(L("허용된 폴더 안의 HTML 파일을 선택하세요.", "Choose an HTML file in the allowed folder."))
            } else if policy.allowNetwork {
                fail(L("올바른 웹 주소를 입력하세요.", "Enter a valid web address."))
            } else {
                fail(L("이 배경화면은 인터넷 연결이 필요합니다.", "This wallpaper needs internet access."))
            }
            return
        }
        if YouTubeVideo.isYouTube(url) && youtube == nil {
            fail(YouTubeVideo.linkHint)
            return
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.inactiveSchedulingPolicy = .suspend
        config.preferences.isTextInteractionEnabled = false
        config.preferences.isElementFullscreenEnabled = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.allowsAirPlayForMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = []
        let controller = WKUserContentController()
        if youtube != nil {
            controller.add(PlayerEvents(self), name: YouTubeVideo.eventHandler)
        } else {
            controller.addUserScript(WKUserScript(source: pageScript,
                                                  injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        config.userContentController = controller
        let web = WKWebView(frame: bounds, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
        web.allowsMagnification = false
        browser = web
        still?.removeFromSuperlayer()
        still = nil
        attach(web)
        if youtube == nil { web.pageZoom = CGFloat(min(3, max(0.5, settings.webZoom))) }
        updateTimers()

        if policy.allowNetwork {
            load(web, policy: policy)
        } else {
            // Install the subresource rules before the first document can run.
            let rules = #"""
            [
              {"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}},
              {"trigger":{"url-filter":"^wss?:"},"action":{"type":"block"}},
              {"trigger":{"url-filter":"^ftp:"},"action":{"type":"block"}}
            ]
            """#
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "Wallplayer.Offline.1", encodedContentRuleList: rules
            ) { [weak self, weak web] list, _ in
                guard let self, let web, self.browser === web else { return }
                guard let list else {
                    self.fail(L("인터넷 차단 규칙을 불러오지 못해 재생을 중단했습니다.",
                                "Playback stopped because Wallplayer couldn’t load the rules for blocking internet access."))
                    return
                }
                controller.add(list)
                self.load(web, policy: policy)
            }
        }
    }

    private func load(_ web: WKWebView, policy: WebSurfacePolicy) {
        if let youtube {
            web.loadHTMLString(youtube.html(volume: playerVolume, resumeAt: pendingPosition), baseURL: YouTubeVideo.baseURL)
        } else if let root = policy.readRoot {
            web.loadFileURL(policy.entry, allowingReadAccessTo: root)
        } else {
            web.load(URLRequest(url: policy.entry, timeoutInterval: 30))
        }
    }

    private func attach(_ web: WKWebView) {
        web.frame = bounds
        web.autoresizingMask = [.width, .height]
        if web.superview == nil { addSubview(web) }
    }

    // Suspend both the media timeline and WebKit's detached-page scheduler.
    private func freeze(_ web: WKWebView) {
        stopTimers()
        if !ready || web.bounds.isEmpty {
            discardBrowser()
            return
        }
        freezeID &+= 1
        let ticket = freezeID
        suspended = true
        if youtube != nil { controlPlayer(web, play: false) }
        web.setAllMediaPlaybackSuspended(true)
        // Never capture a full desktop while another window completely covers it.
        // PlaybackEngine detaches and releases these slots after its brief grace period.
        if skipStill {
            web.removeFromSuperview()
            return
        }
        let config = snapshotConfiguration(web, longestEdge: 1280)
        web.takeSnapshot(with: config) { [weak self, weak web] image, _ in
            guard let self, let web, self.freezeID == ticket, self.browser === web, !self.playing else { return }
            guard let frame = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let parent = self.layer else {
                self.discardBrowser()
                return
            }
            let still = CALayer()
            still.frame = parent.bounds
            still.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            still.contentsGravity = .resize
            still.contents = frame
            parent.addSublayer(still)
            self.still = still
            web.removeFromSuperview()
            self.eviction = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.reclaimPausedPage()
            }
        }
        // A failed or stalled snapshot must never pin the hidden WebContent process.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak web] in
            guard let self, let web, self.freezeID == ticket, self.browser === web,
                  !self.playing, self.still == nil else { return }
            self.discardBrowser()
        }
    }

    private func snapshotConfiguration(_ web: WKWebView, longestEdge: CGFloat) -> WKSnapshotConfiguration {
        let config = WKSnapshotConfiguration()
        let scale = window?.backingScaleFactor ?? 2
        let maxPixels = max(web.bounds.width, web.bounds.height) * scale
        config.snapshotWidth = NSNumber(value: max(1, web.bounds.width * min(1, longestEdge / maxPixels)))
        return config
    }

    func reclaimPausedPage() {
        guard !playing, browser != nil else { return }
        discardBrowser(keepStill: true)
    }

    private func discardBrowser(keepStill: Bool = false) {
        eviction?.cancel()
        eviction = nil
        stopTimers()
        if !keepStill {
            still?.removeFromSuperlayer()
            still = nil
        }
        if youtube != nil {
            browser?.configuration.userContentController.removeScriptMessageHandler(forName: YouTubeVideo.eventHandler)
        }
        takingPoster = false
        browser?.navigationDelegate = nil
        browser?.uiDelegate = nil
        browser?.stopLoading()
        browser?.removeFromSuperview()
        browser = nil
        ready = false
        suspended = false
    }

    private func fail(_ message: String) {
        failed = true
        discardBrowser()
        onError?(message)
    }

    private func updateTimers() {
        guard playing, browser != nil else { return }
        if watchdog == nil {
            watchdog = Timer.scheduledTimer(withTimeInterval: 12, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, let web = self.browser else { timer.invalidate(); return }
                    if self.pendingPing {
                        self.fail(L("웹 배경화면이 응답하지 않아 재생을 중단했습니다.",
                                    "The web wallpaper became unresponsive. Playback stopped."))
                        return
                    }
                    self.pendingPing = true
                    web.evaluateJavaScript("void 0") { [weak self, weak web] _, _ in
                        if self?.browser === web { self?.pendingPing = false }
                    }
                }
            }
            watchdog?.tolerance = 2
        }
        if followMouse && ready {
            if pointerTimer == nil {
                pointerTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
                    MainActor.assumeIsolated {
                        guard let self else { timer.invalidate(); return }
                        self.forwardPointer()
                    }
                }
            }
        } else {
            pointerTimer?.invalidate()
            pointerTimer = nil
            lastPoint = nil
        }
    }

    private func stopTimers() {
        pageUpdate?.cancel()
        pageUpdate = nil
        watchdog?.invalidate()
        watchdog = nil
        pendingPing = false
        pointerTimer?.invalidate()
        pointerTimer = nil
        lastPoint = nil
        sendingPoint = false
    }

    private func forwardPointer() {
        guard let window, let web = browser, playing, followMouse, !pendingPing, !sendingPoint else { return }
        let point = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        guard bounds.contains(point), point != lastPoint else { return }
        lastPoint = point
        sendingPoint = true
        let x = (settings.flipX ? bounds.width - point.x : point.x) / web.pageZoom
        let y = (settings.flipY ? point.y : bounds.height - point.y) / web.pageZoom
        web.evaluateJavaScript("""
            (() => {
                const p = {clientX: \(x), clientY: \(y), bubbles: true, pointerType: 'mouse'};
                const t = document.elementFromPoint(p.clientX, p.clientY) || document;
                t.dispatchEvent(new PointerEvent('pointermove', p));
                t.dispatchEvent(new MouseEvent('mousemove', p));
            })();
            """) { [weak self, weak web] _, _ in
                if self?.browser === web { self?.sendingPoint = false }
            }
    }

    // MARK: - WebKit permissions and navigation

    private func allows(_ destination: URL, mainFrame: Bool) -> Bool {
        if youtube != nil && mainFrame {
            return policy?.allowNetwork == true && YouTubeVideo.allowsMainDocument(destination)
        }
        return policy?.permits(destination, mainFrame: mainFrame) == true
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === browser, let target = action.targetFrame, let destination = action.request.url,
              !action.shouldPerformDownload, action.navigationType != .formSubmitted,
              allows(destination, mainFrame: target.isMainFrame) else { return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard webView === browser, let destination = response.response.url,
              allows(destination, mainFrame: response.isForMainFrame),
              response.canShowMIMEType else { return .cancel }
        if let http = response.response as? HTTPURLResponse,
           http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().contains("attachment") == true {
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        .deny
    }

    @available(macOS 27.0, *)
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo) async -> WKPermissionDecision {
        .deny
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === browser else { return }
        ready = true
        guard playing else { return }
        updatePage(webView)
        updateTimers()
        guard youtube == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.capturePoster() }
    }

    func capturePoster() {
        guard !takingPoster, ThumbnailCache.acceptsPosters, ready, playing,
              let browser, !browser.bounds.isEmpty else { return }
        takingPoster = true
        let config = snapshotConfiguration(browser, longestEdge: 448)
        browser.takeSnapshot(with: config) { [weak self, weak browser] image, _ in
            guard let self, let browser, self.browser === browser else { return }
            self.takingPoster = false
            guard !self.stopped, self.playing, let image, ThumbnailCache.acceptsPosters else { return }
            ThumbnailCache.storeWebSnapshot(image, for: self.id)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === browser else { return }
        fail(L("웹 배경화면 프로세스가 종료되었습니다. 다시 적용해 주세요.",
               "The web wallpaper process ended. Apply the wallpaper again."))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === browser, (error as? URLError)?.code != .cancelled else { return }
        fail(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    // MARK: - Wallpaper controls

    private var pageOptions: String {
        let options: [String: Any] = [
            "network": settings.allowNetwork, "gain": volume, "fade": fadeAudio, "fps": fps,
            "flipX": settings.flipX, "flipY": settings.flipY, "filters": settings.filtersEnabled,
            "brightness": settings.brightness, "contrast": settings.contrast,
            "saturation": settings.saturation, "temperature": settings.temperature, "blur": settings.blur
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: options) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    fileprivate func playerEvent(_ code: Int, in web: WKWebView) {
        guard youtube != nil, web === browser, !stopped else { return }
        if code == 0 {
            if ThumbnailCache.acceptsPosters {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.capturePoster() }
            }
        } else if playing {
            fail(YouTubeVideo.errorDescription(code))
        }
    }

    private var playerVolume: Int { Int((100 * volume).rounded()) }

    private func controlPlayer(_ web: WKWebView, play: Bool) {
        let command = "window.\(YouTubeVideo.controlFunction)?.(\(play),\(playerVolume),\(fadeAudio))"
        if play { web.evaluateJavaScript(command); return }
        let ticket = freezeID
        web.evaluateJavaScript(command) { [weak self, weak web] value, _ in
            guard let self, let web, self.browser === web, self.freezeID == ticket, !self.playing,
                  let seconds = value as? Double else { return }
            self.resumeAt(seconds: seconds)
        }
    }

    private func updatePage(_ web: WKWebView) {
        if youtube != nil {
            if ready { controlPlayer(web, play: playing) }
            return
        }
        let zoom = CGFloat(min(3, max(0.5, settings.webZoom)))
        if web.pageZoom != zoom { web.pageZoom = zoom }
        if ready { web.evaluateJavaScript("window.\(controlKey)?.(\(pageOptions))") }
    }

    /// One-way page controls. No script handler exposing native objects to HTML.
    /// WebKit enforces the read grant, network rules and navigation decisions independently.
    private var pageScript: String {
        #"""
        (() => {
          'use strict';
          let opt = \#(pageOptions);
          const deny = (object, key) => {
            try { Object.defineProperty(object, key, {value: undefined, configurable: false}); } catch {}
          };
          deny(Navigator.prototype, 'geolocation');
          deny(window, 'Notification');
          deny(window, 'speechSynthesis');
          deny(Navigator.prototype, 'mediaDevices');
          if (!opt.network) {
            for (const k of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'WebSocket', 'WebTransport', 'EventSource'])
              deny(window, k);
          }

          // Group requests by rendering frame, so callbacks in one frame share a timestamp.
          const raf = requestAnimationFrame.bind(window);
          const queue = new Map();
          let next = 0, queued = false, last = -Infinity;
          function schedule() {
            if (!queued && queue.size) { queued = true; raf(tick); }
          }
          function tick(t) {
            if (!opt.fps || t - last >= 1000 / opt.fps - 0.75) {
              last = t;
              for (const id of Array.from(queue.keys())) {
                const cb = queue.get(id);
                queue.delete(id);
                try { if (cb) cb(t); } catch (e) { console.error(e); }
              }
            }
            queued = false;
            schedule();
          }
          window.requestAnimationFrame = cb => { queue.set(++next, cb); schedule(); return next; };
          window.cancelAnimationFrame = id => queue.delete(id);

          // Silence child frames. A cross-origin frame cannot receive desktop control updates.
          let volume = window === top ? (opt.gain || 0) : 0;
          const players = new WeakSet(), refs = new Set();
          const cleanup = new FinalizationRegistry(ref => refs.delete(ref));
          function track(player) {
            if (!players.has(player)) {
              const ref = new WeakRef(player);
              players.add(player);
              refs.add(ref);
              cleanup.register(player, ref);
            }
            if (player instanceof HTMLMediaElement) {
              if (Math.abs(player.volume - volume) > 0.0001) player.volume = volume;
            } else {
              player.gain.value = volume;
            }
          }
          const play = HTMLMediaElement.prototype.play;
          HTMLMediaElement.prototype.play = function() { track(this); return play.call(this); };
          for (const event of ['play', 'loadstart', 'volumechange']) {
            document.addEventListener(event, e => {
              if (e.target instanceof HTMLMediaElement) track(e.target);
            }, true);
          }
          if (window.AudioContext) {
            const Original = AudioContext;
            window.AudioContext = class extends Original {
              constructor(...args) {
                super(...args);
                this.master = this.createGain();
                this.master.connect(super.destination);
                track(this.master);
              }
              get destination() { return this.master || super.destination; }
            };
            if (window.webkitAudioContext) window.webkitAudioContext = window.AudioContext;
          }
          if (window !== top) return;
          let serial = 0;
          function adjustVolume(value, fade) {
            const token = ++serial, start = performance.now(), original = volume;
            function step(t) {
              if (token !== serial) return;
              const p = fade ? Math.max(0, Math.min(1, (t - start) / 240)) : 1;
              volume = original + (value - original) * p;
              for (const ref of refs) {
                const player = ref.deref();
                if (player) track(player); else refs.delete(ref);
              }
              if (p < 1) raf(step);
            }
            step(start);
          }

          const matrixID = '\#(controlKey)_temperature';
          const saved = new Map();
          function style(root, key, value) {
            if (value) {
              if (!saved.has(key)) saved.set(key, root.style[key]);
              root.style[key] = value;
            } else if (saved.has(key)) {
              root.style[key] = saved.get(key);
              saved.delete(key);
            }
          }
          function visuals() {
            const root = document.documentElement;
            if (!root) return;
            style(root, 'scale', opt.flipX || opt.flipY ? [opt.flipX ? -1 : 1, opt.flipY ? -1 : 1].join(' ') : null);
            if (!opt.filters) {
              style(root, 'filter', null);
              return;
            }
            const filters = ['brightness(' + (1 + opt.brightness) + ')', 'contrast(' + opt.contrast + ')',
                             'saturate(' + opt.saturation + ')', 'blur(' + opt.blur + 'px)'];
            if (opt.temperature !== 6500) {
              let filter = document.getElementById(matrixID);
              if (!filter) {
                const element = tag => document.createElementNS('http://www.w3.org/2000/svg', tag);
                const svg = element('svg');
                svg.style.cssText = 'width:0;height:0;position:absolute;pointer-events:none';
                filter = element('filter');
                filter.id = matrixID;
                filter.setAttribute('color-interpolation-filters', 'sRGB');
                const matrix = element('feColorMatrix');
                matrix.setAttribute('type','matrix');
                filter.append(matrix);
                svg.append(filter);
                root.append(svg);
              }
              const heat = (6500 - opt.temperature) / 10000;
              filter.firstElementChild.setAttribute('values', [1+heat,0,0,0,0, 0,1,0,0,0, 0,0,1-heat,0,0, 0,0,0,1,0].join(' '));
              filters.push('url(#' + matrixID + ')');
            }
            style(root, 'filter', filters.join(' '));
          }
          document.addEventListener('DOMContentLoaded', visuals, {once:true});
          Object.defineProperty(window, '\#(controlKey)', {value: settings => {
            if (opt.gain !== settings.gain) adjustVolume(settings.gain, settings.fade);
            opt = settings;
            visuals();
          }});
        })();
        """#
    }
}
