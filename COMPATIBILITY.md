# Wallplayer for Mac · Compatibility and testing

**English** · [한국어](COMPATIBILITY.ko.md) · [Getting started](README.md) · [Privacy](PRIVACY.md)

Wallplayer targets **Apple silicon Macs with an M1 or later M-series chip running macOS 14 or newer**. Both the app and screen saver use baseline `arm64`. Intel Macs are outside the release target. The architecture check covers the binary format. Physical testing covers only the machines listed below.

## Wallplayer 1.0.1 (build 11)

This release updates the version and developer credit. The Swift source is unchanged from 1.0.0. All 98 tests in 19 suites passed again on one M5 Mac. The app and screen saver passed ad hoc signature, architecture and minimum OS checks. The [disk image](Distribution/README.md) was mounted read-only and its contents matched the staged app.

The [playback check](Scripts/benchmark.sh) passed twice, starting with playback active and then paused. It detected no stalls or loss of readiness across four loops and no gaps on two simulated reveals. It used a detached test view.

The device checks and memory figures below were recorded for 1.0.0.

## Wallplayer 1.0.0 (build 10)

Tested on one Apple M5 Mac with 16 GB of memory, macOS 27.3 (26C62). M1 through M4 and other chip variants were not tested in person.

- **98 tests passed in 19 suites.** Coverage includes settings migration, first-run mute, live language changes, consent, display selection, lock behavior, Workshop searches, account-name validation, installer hashes, expiring sign-in requests, duplicate imports and web permissions.
- **Native switches.** All 25 switches in Settings, the inspector and the playlist were identified as AppKit `NSSwitch` controls with accessibility labels. With sample data, 24 were exercised in both directions. The test leaves the system login item unchanged.
- **App and screen saver passed seven arm64 type checks.** SDK 26.5 targeted macOS 14, 15 and 26. SDK 27.3 targeted those versions plus 27. Targeting 26 or later reports deprecation warnings for `AVMutableVideoComposition` on the optional filter and frame-limit path. The default player bypasses composition.
- **Release checks passed.** Both binaries use baseline arm64, require macOS 14.0 and passed ad hoc signature verification. The read-only DMG matched the staged app. Exporting a six-second sample produced a signed screen saver with one video track and no audio. The saver was not installed.
- **Workshop import.** A pasted link resolved to a six-second MP4 in a temporary SteamCMD-style library. Download and Apply copied it to the test library and assigned it to the selected simulated display. The copy remained playable after removal of the source. The playback process rejected a web project sent through the immediate media action.
- **Optional SteamCMD.** In an earlier integration test, a fresh download from Valve passed checksum, signing-team and arm64 checks in an isolated directory with spaces. Initialization, the relative install path, Workshop command help, timeouts and cancellation were tested. A terminal test substituted Valve’s help command for login to check the completion signal. No live account, Steam Guard, session reuse or protected Workshop item download was tested.
- **Interface and Lock Screen.** English and Korean were switched in open preview windows with sample data. Screens were checked in dark and light modes. A standalone test host played, looped, stopped, restarted and released the exported saver in normal and preview modes. A simulated lock kept an active video moving silently and simulated sleep released it. The Mac was not locked during testing.
- **VideoToolbox** reported hardware decoding for H.264, HEVC, AV1 and ProRes 422, but did not report VP9 on this Mac.

### Playback sample

The isolated playback process used a 420 × 236-point view and a silent 1080p H.264 clip at 30 fps. Across four loop boundaries and two simulated reveals, the probe detected no stalls, lost readiness or reveal gaps. Mean physical footprint was **13.17 MiB** during immediate playback and **13.91 MiB** after starting paused. Brightness filters raised the mean to **113.67–125.59 MiB**. After disabling them, the mean was **19.06 MiB**.

These are short samples from the playback probe. They exclude the library window, SteamCMD, WebKit services and separate GPU work. They cannot rule out occasional flicker on a physical screen. Multi-display endurance, sleep and wake, automatic login and the installed screen saver still need physical testing.

### Cover demo

On the same Mac, two local files went through the app’s playback engine in a detached view for 43.5 seconds each. The probe counted loop transitions and watched for stalls and loss of display readiness.

| Local file | Video | Loops observed | Stalls | Lost readiness |
| --- | --- | ---: | ---: | ---: |
| [Aurora](Examples/README.md) | H.264 · 1920 × 1080 · 30 fps | 4 | 0 | 0 |
| Cat in the Swamp | AV1 · 3840 × 2160 · 60 fps | 2 | 0 | 0 |

The second video is a local playback example only. It is not distributed here. This test did not exercise YouTube streaming, measure the output frame rate or verify all displays.

## What works on your Mac

| Component | Behavior and limits |
| --- | --- |
| Interface | SwiftUI and AppKit use native controls. Liquid Glass is available on macOS 26 and later. macOS 14 and 15 use standard system controls and materials. |
| Local media | AVFoundation plays compatible MP4, MOV and M4V files. Image I/O decodes GIF frames on demand. VideoToolbox reports hardware support by codec family. A specific file can still depend on profile, bit depth, resolution and frame rate. |
| Effects and power | Core Image filters can increase memory use. Start with filters off. Playback can pause when a display is covered, and low power or high thermal pressure can suppress moving previews. |
| Web and YouTube | WebKit uses a nonpersistent data store. Linked pages and embedded players still contact external services. YouTube requires consent and permission to embed the video. See **Settings → Privacy**. |
| Steam Workshop | A link searches local projects. Optional SteamCMD downloads require an eligible Steam account with Wallpaper Engine. Supported projects have `project.json` with a video, GIF or top-level `index.html`. Scene projects, applications, collections and `.pkg` archives are unsupported. |
| Lock Screen | A local video can continue silently behind the Lock Screen while the display is awake. For visible video, install and select the exported screen saver. macOS controls when it appears. |

## Reproduce the checks

Run from the source directory on an Apple silicon Mac with Apple development tools and the macOS 26 or newer SDK.

```sh
swift Scripts/codec-check.swift
./Scripts/check-compatibility.sh
swift test
./Scripts/benchmark.sh
./Scripts/build.sh
./Scripts/verify-release.sh
./Scripts/package.sh
```

The benchmark generates a temporary video and runs the playback engine in a detached view. It checks looping, simulated coverage and recovery, pause, speed, filters and frame limiting without touching the desktop library. SteamCMD is optional and is neither bundled with the app nor used by the automated tests. The release scripts check binary architecture, minimum OS, library paths, signatures and the mounted DMG.

For a device test, try a local video on each display, cover and reveal it, then check sleep and wake, display reconnection, login and long playback. Record the chip, OS, displays, codec, frame rate and filter settings with any issues. The build uses a local ad hoc signature. [Developer ID signing and notarization](https://developer.apple.com/macos/distribution/) are separate steps for distribution.

## Historical measurements · 0.2.0

The table compares two earlier builds on an M5 Mac with 16 GB of memory and macOS 27.3. Each scenario ran twice with a silent six-second 1080p H.264 clip at 30 fps. Values are the mean physical memory footprint of the playback test process in MiB.

| Scenario | 0.1.3 | 0.2.0 |
| --- | ---: | ---: |
| Immediate playback | 12.81 | 12.83 |
| Start paused | 11.72 | 11.04 |
| Resume after paused start | 13.22 | 13.55 |
| Simulated coverage | 12.98 | 13.35 |
| Manual pause | 13.07 | 13.45 |
| Three brightness levels | 120.22 | 120.35 |
| Immediately after disabling filters | 18.18 | 18.42 |

In 0.2.0, sampling detected no stalls or lost display readiness across eight loop boundaries and four simulated reveals. The test used a detached 420 × 236-point view. It excludes the management window, WebKit services and external GPU work. It cannot establish visible flicker on a physical display or predict 1.0.0 memory use. [Older performance notes in Korean](PERFORMANCE.md) cover additional scenarios.
