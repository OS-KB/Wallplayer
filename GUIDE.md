# Wallplayer for Mac · User guide

**English** · [한국어](GUIDE.ko.md) · [Overview](README.md)　|　[MIT License](LICENSE) · [Privacy](PRIVACY.md) · [Compatibility and testing](COMPATIBILITY.md)

Turn a video, GIF, HTML project, website or YouTube clip into a live wallpaper. Pick one for each display and control playback from the menu bar.

1.0.1 (build 11) · Apple silicon (M1 or later) · macOS 14+

![Wallplayer library with wallpaper previews and playback controls](Docs/Images/en/library.png)

**Your library stays on your Mac.** You can use Wallplayer without signing up. It sends no usage analytics. Steam sign-in is optional and only needed for Workshop downloads. Local videos and GIFs work offline. Web pages and YouTube connect to external servers. See [Privacy](PRIVACY.md) or open **Settings → Privacy**.

## Install and play

[Get the Mac installer and check its SHA-256 digest](Distribution/README.md) · [Try the sample wallpaper](Examples/README.md)

The app in this DMG is ad hoc signed for local testing. Without a Developer ID signature and Apple notarization, macOS may block a downloaded copy. You can [build from source](#build-from-source).

1. Quit any previous copy. Open `Wallplayer-1.0.1-Mac.dmg`, drag **Wallplayer** into **Applications**, then eject the disk image.
2. Open Wallplayer from Applications. English is the default. Choose **Settings → General → App language** to switch to 한국어. You can also set whether Wallplayer opens at login.
3. Drag your own file, folder or link into the library, or choose **Add Web Address…**. The wallpapers shown here are examples.
4. Click a preview, choose a display and click **Apply**. Double-click a preview to apply it to the current target.
5. Playback continues after you close the library. **Option-click the menu bar icon** to pause or resume. Choose **Use System Wallpaper** or quit the app to reveal your original desktop.

**Upgrading from 0.x?** Versions 1.0 and later use a dedicated app identifier and store your library in `~/Library/Application Support/Wallplayer/`. Back up your existing library before replacing the app. Check your login setting in **Settings → General** after upgrading.

## Choose a wallpaper

| Source | What to add | Network use |
| --- | --- | --- |
| Video or GIF | MP4, MOV, M4V or an animated GIF. Video codecs must be playable by AVFoundation. | Local files work offline. |
| HTML project | A folder with `index.html` or `index.htm` and its assets. Importing a single HTML file grants local read access only to that file. | Include all assets locally and turn off **Allow internet access** to test offline. |
| Web page | A trusted HTTP or HTTPS URL. | Wallplayer saves the address. The page can run scripts and request remote content. |
| YouTube | A video link, including Shorts, live streams and short URLs. | The official player streams one video after consent. Videos with embedding disabled cannot play. |

**YouTube won’t start?** Move the library aside so more than half the desktop is visible. Playback pauses when fully covered. YouTube can show branding or ads. Withdraw consent in **Settings → Privacy** to stop playback. Saved links stay in the library until you remove them.

### From a Steam Workshop link

1. Copy one item’s link from the [Wallpaper Engine Workshop](https://steamcommunity.com/workshop/browse/?appid=431960). **Steam Workshop → Browse Workshop** opens the official site in your default browser.
2. Paste the link into **library search** and press Return. You can also drop it onto the library or paste a link or numeric ID in **Steam Workshop**. Wallplayer checks this Mac first.
3. Choose **Import and Apply** for a local project or **Download and Apply** to get a video or GIF from Steam. Choose **Download** if you want to inspect it first. Web projects always wait for your review.

![Paste a Workshop link to find a project or request a download](Docs/Images/en/steam.png)

**First download.** Use a Steam account that owns Wallpaper Engine. Enter your Steam account name and choose **Continue in Terminal**. Wallplayer retrieves Valve’s SteamCMD, verifies its signature and opens Terminal. Enter your password and complete any Steam Guard challenge there. No terminal commands or API key are needed. SteamCMD can reuse its sign-in until Steam asks again. You can disconnect in **Settings → Privacy → Remove SteamCMD…**. This keeps your downloaded projects.

**Already downloaded?** Drag a folder or `project.json` onto Wallplayer. For an external drive, select a Steam library or its `steamapps/workshop/content/431960` folder. Command-click or Shift-click multiple items and choose **Import**. Enable **Settings → General → Copy files on import** before importing to keep a separate copy. Local import requires no sign-in.

| First connection | Import a saved project |
| --- | --- |
| [![SteamCMD sign-in instructions](Docs/Images/en/connect.png)](Docs/Images/en/connect.png) | [![Import and Apply with a sample project](Docs/Images/en/workshop.png)](Docs/Images/en/workshop.png) |

**Supported items** contain an MP4, MOV, M4V, GIF or top-level `index.html` and a readable `project.json`. Workshop web projects start with internet access off. Scenes, applications, `.pkg` archives and collections are unsupported. Steam may restrict access to individual items. Downloads use disk space even for unsupported formats. See [where files and login data are stored](PRIVACY.md#steam-workshop).

## Make it yours

Choose **Settings → Appearance** for **Dark** (graphite, the default) or **Light**. Both use system blue. This setting applies to the library and settings windows.

| App language and startup | Appearance |
| --- | --- |
| [![General settings with language and startup options](Docs/Images/en/general.png)](Docs/Images/en/general.png) | [![Appearance tab with native Dark and Light options](Docs/Images/en/appearance.png)](Docs/Images/en/appearance.png) |

**Accessibility access can stay off.** Auto-pause uses window positions and sizes. Auto-mute checks audio activity. Wallplayer does not record your screen or microphone. Open **Settings → Privacy → How it works…** for details.

| Privacy | Accessibility guide |
| --- | --- |
| [![Privacy settings and consent controls](Docs/Images/en/privacy.png)](Docs/Images/en/privacy.png) | [![Why Wallplayer works without Accessibility access](Docs/Images/en/guide.png)](Docs/Images/en/guide.png) |

- Adjust framing, speed, loop points and filters **per display**. Each screen plays independently. A single video cannot span displays.
- Right-click a preview to manage favorites, collections and **playlists**. With rotation on, an empty playlist draws from every eligible item in the library.
- New libraries **start muted** with master volume at 0%. Existing sound settings are preserved. The default playback limit on battery is 30 fps. By default, playback pauses for full-screen apps, a fully covered desktop and Low Power Mode. You can add pause rules for specific apps.

![Wallpaper inspector with display and playback controls](Docs/Images/en/inspector.png)

<details>
<summary><strong>Files, web access and playback limits</strong></summary>

- Imports reference the original location by default. If you move a file, relink it in the library. The copy option applies to future local imports and saves them under `Media/` in the library folder. Copying a URL never creates an offline copy.
- `Library.json` stores paths, URLs and settings. Avoid links containing credentials or tokens. WebKit uses a nonpersistent data store. Network controls rely on WebKit rules and cannot guarantee complete isolation.
- A paused web page can reload when resumed. Web frame limits affect `requestAnimationFrame` and may leave CSS animations untouched. A site's media and effects can increase memory and GPU use.
- Covered videos can keep their last frame in memory. Custom loops, filters and frame limits may introduce a brief gap when playback wraps. Irregular windows can affect coverage detection. Silent audio streams can trigger automatic muting.

</details>

## Lock Screen and sound

**To see a video when your Mac is locked**, go to **Settings → Lock Screen**, select a local video and choose **Create Screen Saver…**. Save the `.saver` under an unused name. Open it in Finder to install it, then select Wallplayer as your screen saver in System Settings. Set the screen saver to start before your display sleeps. [macOS controls when the screen saver appears](https://support.apple.com/guide/mac-help/mchl4b68853d/mac). People nearby may see it while the Mac is idle or locked.

**Keep local video playing while locked** is a separate option, off by default. It lets an already playing local video advance silently behind the Lock Screen while the display is awake and the session is active. Manual pause and energy-saving rules still apply. The switch alone cannot place the desktop over the system Lock Screen.

| Lock Screen | Sound |
| --- | --- |
| [![Local video and screen saver options](Docs/Images/en/lock.png)](Docs/Images/en/lock.png) | [![Muted master volume and sound options](Docs/Images/en/sound.png)](Docs/Images/en/sound.png) |

The screen saver contains a silent copy of the entire first video track. **Sharing the saver shares the video.** The image fills the display and may crop at the edges. Filters, speed and loop points do not carry over. GIFs, websites, protected videos and tracks incompatible with MOV export are excluded.

## Built with Apple frameworks

| Component | Implementation |
| --- | --- |
| Interface | Every switch uses AppKit’s `NSSwitch`. SwiftUI provides native pickers and toolbars. On macOS 26 and later, the system provides [Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) as you press or drag a switch. Earlier versions use their standard controls. |
| Media | AVFoundation for video playback and looping, Core Image for filters, Image I/O for GIFs and VideoToolbox for hardware decode queries. |
| Web | WebKit for HTML and web pages, with the [YouTube IFrame Player](https://developers.google.com/youtube/iframe_api_reference) for video links. |
| System | Core Audio for output activity, Service Management for login items and ScreenSaver for local video exports. |

[Playback settings](Docs/Images/en/playback.png) · [Playlist](Docs/Images/en/playlist.png) · [Menu Bar settings](Docs/Images/en/menu.png) · [About](Docs/Images/en/about.png)

## Build from source

Use an Apple silicon Mac and Apple developer tools with the macOS 26 SDK or newer. The Swift package has no external dependencies. Run these commands from the repository root.

```sh
swift test
./Scripts/build.sh
./Scripts/verify-release.sh dist/Wallplayer.app
./Scripts/package.sh
```

The app and DMG appear in `dist/`. Packaging stops if a DMG of the same version already exists. For a development build, run `./Scripts/build.sh --debug`.

Check hardware decoding with `swift Scripts/codec-check.swift`. Run `./Scripts/benchmark.sh` for an isolated test of looping, pauses, simulated coverage and filters using a generated clip. See [test results and hardware coverage](COMPATIBILITY.md) for tested devices and remaining checks.

## License

Wallplayer is free to use, modify and share under the [MIT License](LICENSE). Third-party media, websites and services retain their own terms.

© 2026 OS-KB and Wallplayer contributors
