# Wallplayer for Mac · Privacy

English · [한국어](PRIVACY.ko.md)

**No Wallplayer account, usage analytics, or developer-operated backend.** Videos and GIFs stored on your Mac can play offline. Wallplayer keeps your library on your Mac. Web pages and YouTube can connect to third parties, including while the library window is closed.

Open **Settings → Privacy** to review permissions, manage YouTube consent or remove an optional SteamCMD connection. For individual web wallpapers, open **Web Permissions** in the wallpaper’s details.

## What stays on your Mac

| Data | Purpose and storage |
| --- | --- |
| Library | `~/Library/Application Support/Wallplayer/Library.json` stores file paths, web addresses, titles, collections, favorites, playlists, dates added and last used, display assignments, playback settings, selected apps for pause rules, and YouTube consent. The app identifier is `app.wallplayer.mac`. |
| Imported files | By default, Wallplayer reads originals in place. If you enable copying on import, it stores a copy of the selected file or folder in `Media/` alongside the library file. An imported web address remains a link. |
| Preferences | macOS app preferences store your language, appearance, sort order, preview size, last video choice for screen saver export and window placement. macOS manages login items. |
| Previews | Wallplayer uses in-memory thumbnails and stills from wallpaper content. Its playback and library processes exchange settings, library data, and previews locally. |
| Screen savers | An exported `.saver` contains a separate, silent copy of the video. Sharing the screen saver also shares the video. |

Library entries stay on your Mac until you remove them. The library file is readable JSON. **Avoid links containing passwords, private sharing keys, or access tokens.** The address, including its query string, can be saved in full.

### Accessibility, automatic playback and sound

**You can leave Accessibility off.** Wallplayer has no need to read the contents of other apps or control their buttons. You can review this in **System Settings → Privacy & Security → Accessibility**. It’s fine if Wallplayer isn’t listed. In the app, **Settings → Privacy → How it works…** explains how automatic pausing works.

To decide when to pause or mute, Wallplayer checks power and session state, display layout, window bounds, opacity and layer, and whether selected apps are running. It checks the window owner to identify the lock screen and screen saver. These checks use metadata and do not record the screen. When configured to mute for other audio, Wallplayer checks which processes have active audio output without reading audio samples or using the microphone.

**Lock Screen playback is optional.** If enabled, a local video that is already playing can continue silently behind the Lock Screen while the display stays awake. A screen saver you export and select separately may be visible to anyone nearby when your Mac is idle or locked. Choose a video you’re comfortable showing and select a different screen saver in System Settings to stop displaying it.

## Web wallpapers

**Internet access is on by default for web wallpapers, except those imported from Steam Workshop.** Web pages can run JavaScript, load advertising and other external content, and make requests while playing. This includes local HTML that references remote resources. When you import a web project, WebKit receives read access to the selected folder. A standalone HTML file receives access to that file only. Choose a trusted project folder without unrelated private files.

- Sites and content providers may receive your IP address, browser and device information, and requested URLs. They may use cookies or similar technologies. Wallplayer uses a [nonpersistent WebKit data store](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/nonpersistent%28%29). Providers handle server records under their own policies.
- **Share pointer position** is off by default. Enabling it sends movement coordinates within the wallpaper to the page while it plays, even when another window partly covers it. Page scripts can use or transmit those coordinates. Wallplayer does not forward clicks or send these movement events to its dedicated YouTube player.
- Turn off **Allow internet access** to prevent a remote wallpaper from loading and apply WebKit content-blocking rules to local pages. These rules have limits. Use trusted local videos or GIFs for offline playback.

## Steam Workshop

**Browsing and local import.** Browse Workshop opens the official Steam website in your browser. Pasting an item link into Workshop or submitting it in library search checks local folders. No request to Steam is needed for that lookup. Wallplayer reads project metadata and stores the imported title, path and numeric item ID when available to avoid duplicates. Internet access starts off for imported Workshop web projects.

**Optional downloads.** Choose Download or Download and Apply to connect. With your confirmation, Wallplayer retrieves SteamCMD from Valve’s distribution service. It checks the bootstrap archive digest and the executable’s Valve signature. SteamCMD can update itself. Valve and its service providers receive connection data, sign-in information and the requested Workshop item ID. Read the [Valve Privacy Policy](https://store.steampowered.com/privacy_agreement/).

**Signing in.** Wallplayer asks only for the Steam account name. Enter passwords and Steam Guard codes directly into SteamCMD in Terminal. Wallplayer does not receive or save them. A short-lived local request contains the name and a random identifier. The account name can appear in local process arguments. Wallplayer remembers it as plain text in `SteamCMD/account.txt` after a successful sign-in. SteamCMD manages its own saved session, configuration and logs. Close the Terminal window when finished.

**Stored files.** Wallplayer keeps its private SteamCMD folder under `~/Library/Application Support/Wallplayer/SteamCMD/`. Workshop files go in the separate `workshop/steamapps/workshop/content/431960/` folder under Wallplayer. Downloads may use disk space even if the item is unsupported or you do not import it. Only explicit Download and Apply can start a newly downloaded video or GIF immediately. Web projects require separate review.

**Disconnecting.** Under **Settings → Privacy → Remove SteamCMD…**, move this copy of the tool and its sign-in data to the Trash. The data remains there until you empty it. Your regular Steam app, imported wallpapers and downloaded projects stay in place. After removing an entry from the library you can delete its downloaded folder in Finder if no other item uses it. To revoke sessions on other devices or manage data held by Valve, use your Steam account settings.

## YouTube playback and terms

Wallplayer uses [YouTube API Services](https://developers.google.com/youtube/iframe_api_reference). Before loading its dedicated player for the first time, Wallplayer asks for consent. **By enabling YouTube playback you agree to this privacy policy and the [YouTube Terms of Service](https://www.youtube.com/t/terms).** Local video and GIF playback are available without consent.

The embedded player receives the video ID, an app identifier, the start or resume time, and playback commands. Google may collect your IP address, device and browser data, and viewing activity, use cookies or similar technologies, and serve ads. See the [Google Privacy Policy](https://policies.google.com/privacy?hl=en). Wallplayer does not ask for access to your Google account or save an offline copy of the YouTube video. It handles playback position and player status in memory to resume playback or report errors.

Consent applies to the dedicated YouTube player. An ordinary web page can embed YouTube or other third-party content independently when it has internet access.

## Change your choices or remove data

1. Under **Settings → Privacy**, open the YouTube terms and choose **Withdraw Consent**. This stops the dedicated player. Saved links and display assignments remain until you remove or change them.
2. **Remove from Library** deletes the item’s saved entry and assignments. Wallplayer asks before deleting a managed copy. Original files and separately exported screen savers remain. Clearing the preview cache leaves the library intact.
3. **Manage third-party records** with the service that collected them. Deleting an item locally or withdrawing consent does not delete those records. Review Google activity in [My Activity](https://myactivity.google.com/) and connected apps in [Google account permissions](https://security.google.com/settings/security/permissions).
