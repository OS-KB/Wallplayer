<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="Docs/Images/en/aurora.jpg">
  <img width="100%" src="Docs/Images/en/aurora.webp" alt="Wallplayer for Mac. The library closes to reveal a green and crimson aurora moving over Earth.">
</picture>

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="Docs/Images/en/desktop.jpg">
  <img width="100%" src="Docs/Images/en/desktop.webp" alt="Simulated macOS desktop. With the library closed, the aurora moves behind the Finder menu bar, a folder, a video file and the Dock.">
</picture>

**Wallplayer** is a free, open-source macOS alternative to Wallpaper Engine for live video wallpapers. Give each display its own video or GIF, or turn a video into a screen saver. Local playback works offline without ads, subscriptions, or sign-ups. Wallplayer [pauses when windows cover your desktop](Sources/Wallplayer/EnergyMonitor.swift) without recording your screen.

**[Download Wallplayer 1.0.1 for Mac](https://github.com/OS-KB/Wallplayer/releases/download/v1.0.1/Wallplayer-1.0.1-Mac.dmg)** · Apple silicon · macOS 14 or later · [Build from source](#build-from-source)

<p align="center">
  <strong>English</strong> · <a href="README.ko.md">한국어</a>　│　<a href="GUIDE.md">User guide</a> · <a href="PRIVACY.md">Privacy</a> · <a href="COMPATIBILITY.md">Test results</a> · <a href="LICENSE">MIT license</a>
</p>

> [!IMPORTANT]
> **First launch** — The app is ad hoc signed. It has no Developer ID signature or Apple notarization, so macOS may block it. [Verify the download](Distribution/README.md) and review [Apple’s guidance](https://support.apple.com/en-us/102445) before opening it. If you’re unsure, leave the warning in place.

[**Try the interactive Mac desktop**](https://os-kb.github.io/Wallplayer/#try) · [Watch the video](Docs/Images/en/desktop.mp4)

Click Wallplayer in the simulated Dock to explore real screenshots of the library and settings. The demo runs in your browser without installing anything or changing your Mac. To try it offline, unzip the [project](https://github.com/OS-KB/Wallplayer/archive/refs/heads/main.zip) and open `Docs/index.html`.

## Try the wallpaper on the cover

1. Open the disk image, drag **Wallplayer** to **Applications**, and launch it.
2. Save [Aurora · 10 seconds · 1080p MP4](https://github.com/OS-KB/Wallplayer/raw/refs/heads/main/Examples/Aurora.mp4) or use your own video or GIF. Drag the file into the library.
3. Choose a display and click **Apply**. Close the library. **Option-click** the menu bar icon to pause or resume.

Choose **Use System Wallpaper** or quit Wallplayer to see your original desktop again. Files play from their original location by default, so keep the clip somewhere permanent.

<details>
<summary><strong>Do I need to own Wallpaper Engine?</strong></summary>

You can use your own videos and GIFs without buying Wallpaper Engine or signing in to Steam. Only direct [Steam Workshop downloads](GUIDE.md#from-a-steam-workshop-link) require a Steam account that owns Wallpaper Engine. Wallplayer can import supported video, GIF and web projects. It can’t run Wallpaper Engine scenes, applications or `.pkg` archives.

</details>

<details>
<summary><strong>Try a YouTube link instead</strong> · Cat in the Swamp by Walliverse</summary>

Copy the link to [Cat in the Swamp](https://www.youtube.com/watch?v=ZXHY-EnWPGw). In Wallplayer, choose **+ → Add Web Address…**, paste the link and apply it. Review the YouTube privacy prompt. Leave more than half of your desktop visible so playback can begin.

This example streams through YouTube’s player if the uploader permits embedding. It’s separate from the offline sample. The original video belongs to its creator and is not included here.

</details>

## When does the wallpaper pause?

| When you… | What Wallplayer does |
| --- | --- |
| Take **Safari** or **Chrome** full screen | Pauses the wallpaper on the covered display by default. The last frame of a local video can stay ready for your return. |
| Play music in **Spotify** | If you’ve enabled wallpaper sound, **Settings → Sound → When another app plays audio** can mute it while your music plays. New libraries start silent. |
| Work in **Canva** or **Notion** | Pick the installed Mac app in **Settings → Playback → Add Apps…**. Your wallpaper pauses while the app is running, even when minimized. A browser tab alone won’t trigger this rule. |

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/en/inspector.png">
  <img width="100%" src="Docs/Images/en/inspector-light.png" alt="Wallplayer inspector showing the display selector, playback speed, frame rate, volume, loop points and screen saver export.">
</picture>

Set the loop points for a favorite scene, change the crop on a second display, or [export a silent screen saver](GUIDE.md#lock-screen-and-sound) from a local video. The exported saver includes a copy of the video.

## What can Wallplayer see?

Local videos and GIFs work offline. Wallplayer has no account system, usage analytics or developer-operated backend. You can leave Accessibility access off.

| Question | What happens on your Mac | Inspect the code |
| --- | --- | --- |
| How does it know the desktop is covered? | It checks window bounds, layers and opacity. It doesn’t record your screen. | [Window coverage](Sources/Wallplayer/EnergyMonitor.swift) · [Tests](Tests/WallplayerTests/CoverageTests.swift) |
| Does it listen to music? | Core Audio reports which processes have active output. No microphone or audio samples are needed. | [Audio monitor](Sources/Wallplayer/OtherAudioMonitor.swift) |
| What does it save? | A readable local file holds paths, URLs, settings and display choices. Keep private tokens out of links. | [Library storage](Sources/Wallplayer/LibraryState.swift) |
| What goes online? | Ordinary web wallpapers have internet access by default and can run scripts. Wallplayer asks before loading its YouTube player, which may show ads. Optional Workshop downloads connect to Steam. | [Web access](Sources/Wallplayer/WebSurface.swift) · [Consent](Sources/Wallplayer/RemoteDisclosure.swift) · [Steam installer](Sources/Wallplayer/SteamInstall.swift) |

[See example pause rules](Docs/Images/en/playback.png) · [See the privacy controls](Docs/Images/en/privacy.png) · [Read the full privacy guide](PRIVACY.md)

## Build from source

The [Swift package](Package.swift) uses Apple frameworks and has no third-party package dependencies. On an Apple silicon Mac with Apple developer tools and the macOS 26 SDK or newer, run these commands from the project folder.

```sh
swift test
./Scripts/build.sh
./Scripts/verify-release.sh dist/Wallplayer.app
```

The app appears in `dist/Wallplayer.app`. To test looping and pausing without changing your desktop, run `./Scripts/benchmark.sh` in Terminal.

**Version 1.0.1, build 11** passed 98 tests across 19 suites on one M5 Mac. The [test report](COMPATIBILITY.md) covers the playback probe, supported hardware and remaining real-world checks. An independent security audit has not been performed.

## Open source

The [MIT license](LICENSE) lets you use, study, change, share and sell copies of Wallplayer. Keep the copyright and license notices with copies or substantial portions. Third-party videos, app names and services keep their own terms.

[Read the playback engine](Sources/Wallplayer/PlaybackEngine.swift) · [Explore the tests](Tests/WallplayerTests) · [Report a bug](https://github.com/OS-KB/Wallplayer/issues)

[Demo credits and usage](Examples/README.md)

[Video](https://science.nasa.gov/svs/iss-views-aurora-from-the-november-11-13-2025-geomagnetic-storm/) courtesy of the Earth Science and Remote Sensing Unit, NASA Johnson Space Center. The cover uses a cropped and color-adjusted excerpt.
