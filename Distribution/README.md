# Wallplayer 1.0.1 for Mac

[한국어](README.ko.md) · [Project overview](../README.md) · [Read the installer script](../Scripts/package.sh)

[**Download the disk image**](https://github.com/OS-KB/Wallplayer/raw/refs/heads/main/Distribution/Wallplayer-1.0.1-Mac.dmg) · Build 11 · Apple silicon · macOS 14+

**macOS may block the first launch.** Wallplayer is ad hoc signed, without a Developer ID signature or Apple notarization. Signing this way does not establish the publisher’s identity. Read [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445). If you’re unsure, stop and [review the source](../Sources/Wallplayer) or [build your own copy](../GUIDE.md#build-from-source).

## Check your download

If you saved it to Downloads, run this command in Terminal before opening it.

```sh
shasum -a 256 ~/Downloads/Wallplayer-1.0.1-Mac.dmg
```

Compare all 64 characters with the [published digest](SHA256SUMS.txt).

```text
03eff5689216474af6167f42e49e613b3469e5e124f192e6276b7330589eb714
```

If it differs, don’t open that copy. A match checks the file against this repository. Anyone able to replace both the file and the digest could change them together. This check cannot establish that a program is safe.

## What was checked

- The disk image passed `hdiutil verify`. The app inside the read-only disk image matched the staged release bundle.
- The [release verifier](../Scripts/verify-release.sh) checked the app and its screen saver template for local signature integrity, minimum OS, arm64 architecture, expected resources and system library paths.
- The Swift source is unchanged from 1.0.0. Both executables matched the previous local release build outside their signature regions. The bundle version, copyright credit and license notice changed.
- [98 automated tests and the playback checks](../COMPATIBILITY.md) ran on one M5 Mac. These checks do not provide Apple notarization or an independent security assessment.

Once you’ve decided to install, open the disk image, drag Wallplayer to Applications, eject the disk image and [set up your first wallpaper](../GUIDE.md#install-and-play).
