import Foundation

/// A URL stays intact in the library. Only a validated video ID and start time
/// cross the boundary into the generated page, including for pre-0.1.1 items.
struct YouTubeVideo: Equatable {
    let id: String
    let start: Int
    let privateEmbed: Bool

    private static let youtubeHosts: Set<String> = [
        "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
        "youtube-nocookie.com", "www.youtube-nocookie.com", "youtu.be", "www.youtu.be"
    ]

    static func isYouTube(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), ["http","https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return youtubeHosts.contains(host)
    }

    static var linkHint: String {
        L("YouTube 영상 주소를 입력하세요. 채널, 홈, 재생목록 주소만으로는 재생할 수 없습니다.",
          "Enter a link to a YouTube video. Channel, homepage, and playlist links alone won’t play.")
    }

    init?(url: URL) {
        guard Self.isYouTube(url), let host = url.host?.lowercased(),
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 || url.port == 80,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        let query = parts.queryItems ?? []
        let candidate: String?
        if host == "youtu.be" || host == "www.youtu.be" {
            candidate = path.count == 1 ? path[0] : nil
        } else if path == ["watch"] {
            candidate = query.first(where: { $0.name == "v" })?.value
        } else if path.count == 2 && ["shorts", "live", "embed", "v"].contains(path[0]) {
            candidate = path[1]
        } else { return nil }

        guard let value = candidate, value.utf8.count == 11, value.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        id = value
        privateEmbed = host.hasSuffix("youtube-nocookie.com")
        let time = query.first(where: { ["t","start","time_continue"].contains($0.name) })?.value
        let fragment = parts.fragment.flatMap { $0.hasPrefix("t=") ? String($0.dropFirst(2)) : nil }
        start = Self.seconds(time ?? fragment ?? "")
    }

    private static func seconds(_ text: String) -> Int {
        guard !text.isEmpty, text.utf8.count <= 16 else { return 0 }
        var number = 0, total = 0, hasDigits = false, previous = 3601
        for byte in text.lowercased().utf8 {
            if (48...57).contains(byte) {
                number = number * 10 + Int(byte - 48)
                if number > 2_147_483_647 { return 0 }
                hasDigits = true
            } else {
                let factor: Int
                switch byte {
                case 104: factor = 3600
                case 109: factor = 60
                case 115: factor = 1
                default: return 0
                }
                guard hasDigits, factor < previous else { return 0 }
                total += number * factor
                previous = factor
                number = 0
                hasDigits = false
            }
        }
        let result = total + number
        return result <= 2_147_483_647 && (!hasDigits || previous > 1) ? result : 0
    }

    // WebKit and the embedded page use the same pair of bridge names.
    static let eventHandler = "wallplayerEvents"
    static let controlFunction = "wallplayerControl"

    // Apple desktop clients identify themselves with their own bundle ID.
    static let baseURL: URL = {
        let identifier = Bundle.main.bundleIdentifier?.lowercased() ?? AppIdentity.identifier
        let host = identifier.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }
            ? identifier : AppIdentity.identifier
        return URL(string: "https://\(host)/")!
    }()

    static func allowsMainDocument(_ url: URL) -> Bool {
        url == Self.baseURL || url.absoluteString == "about:blank"
    }

    /// The embedded player owns its entire viewport. No CSS, scripts, or event
    /// handlers are added to the YouTube frame itself.
    func html(volume: Int, resumeAt: Int = 0) -> String {
        let origin = String(Self.baseURL.absoluteString.dropLast())
        let host = privateEmbed ? "www.youtube-nocookie.com" : "www.youtube.com"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body,#player{width:100%;height:100%;margin:0;border:0;display:block;background:#000;overflow:hidden}</style>
        </head><body><div id="player"></div>
        <script>
        (() => {
          'use strict';
          let player, ready = false, playing = true, gain = \(min(100, max(0, volume)));
          let timer, notified = false;
          const position = \(max(0, min(2_147_483_647, resumeAt)));
          let restore = position > 0;
          const report = code => window.webkit.messageHandlers.\(Self.eventHandler).postMessage(code);
          const deadline = setTimeout(() => report(-1), 30000);
          function volume(fade) {
            clearInterval(timer);
            if (!ready) return;
            if (gain === 0) { player.mute(); return; }
            const first = player.isMuted() ? 0 : (player.getVolume() || 0);
            player.setVolume(fade ? first : gain);
            player.unMute();
            if (!fade || first === gain) return;
            let step = 0;
            timer = setInterval(() => {
              player.setVolume(Math.round(first + (gain - first) * ++step / 8));
              if (step === 8) clearInterval(timer);
            }, 30);
          }
          window.\(Self.controlFunction) = (play, level, fade) => {
            const changed = play !== playing;
            playing = play;
            gain = level;
            if (!ready) return;
            volume(fade);
            if (changed) {
              if (playing) player.playVideo();
              else player.pauseVideo();
            }
            if (!playing) return player.getCurrentTime();
          };
          document.addEventListener('visibilitychange', () => {
            if (!document.hidden && ready && playing && player.getPlayerState() === YT.PlayerState.PAUSED)
              player.playVideo();
          });
          window.onYouTubeIframeAPIReady = () => {
            player = new YT.Player('player', {
              host:'https://\(host)', width:'100%',height:'100%', videoId:'\(id)',
              playerVars:{origin:'\(origin)',controls:0,fs:0,disablekb:1,playsinline:1,
                          loop:1,playlist:'\(id)',start:\(start),rel:0,autoplay:0},
              events:{
                onReady(event) {
                  player = event.target;
                  ready = true;
                  if (restore) player.mute();
                  else volume(false);
                  if (playing) player.playVideo();
                },
                onStateChange(event) {
                  if (event.data === YT.PlayerState.PLAYING) {
                    // Some WebKit players stall if asked to seek before the first frame.
                    if (restore) {
                      restore = false;
                      player.seekTo(position, true);
                      volume(false);
                    }
                    clearTimeout(deadline);
                    if (!notified) { notified = true; report(0); }
                  }
                },
                onError(event) { clearTimeout(deadline); report(event.data); },
                onAutoplayBlocked() { clearTimeout(deadline); report(-2); }
              }
            });
          };
          const api = document.createElement('script');
          api.src = 'https://www.youtube.com/iframe_api';
          api.onerror = () => { clearTimeout(deadline); report(-1); };
          document.head.appendChild(api);
        })();
        </script></body></html>
        """
    }

    static func errorDescription(_ code: Int) -> String {
        switch code {
        case 2: return linkHint
        case 100:
            return L("삭제되었거나 비공개인 YouTube 영상입니다.",
                     "This YouTube video is private or has been removed.")
        case 101, 150:
            return L("이 영상은 YouTube에서 외부 재생을 허용하지 않습니다. 다른 영상을 선택하세요.",
                     "This video can only play on YouTube. Choose another video.")
        case 153:
            return L("YouTube에서 앱을 확인하지 못했습니다. 네트워크 설정을 확인하고 다시 적용하세요.",
                     "YouTube couldn’t verify Wallplayer. Check your network settings and reapply the wallpaper.")
        case -1:
            return L("YouTube에 연결하지 못했습니다. 인터넷 연결을 확인한 뒤 다시 적용하세요.",
                     "Couldn’t connect to YouTube. Check your internet connection and reapply the wallpaper.")
        case -2:
            return L("YouTube 자동 재생이 차단되었습니다. 음소거를 켠 뒤 다시 적용하세요.",
                     "YouTube blocked autoplay. Mute the wallpaper and apply it again.")
        default:
            return L("YouTube 영상을 재생할 수 없습니다. 다른 영상을 선택하세요. (오류 \(code))",
                     "Can’t play this YouTube video. Choose another video. (Error \(code))")
        }
    }
}
