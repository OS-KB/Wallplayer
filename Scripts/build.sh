#!/bin/bash
# Build a self-contained .app for local use. Works with Apple's Command Line Tools.
set -euo pipefail
unset CDPATH
cd "$(dirname "$0")/.."

usage() { printf 'Usage: %s [--debug|--release]\n' "$0"; }
if (( $# > 1 )); then usage >&2; exit 2; fi
case "${1:-}" in
  --debug) mode=debug ;;
  --release|"") mode=release ;;
  --help|-h) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

app="$PWD/dist/Wallplayer.app"
plist="$PWD/Info.plist"
plutil -lint "$plist"
if [[ -L "$app" || -e "$app" ]]; then
  oldID="$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
  if [[ -L "$app" || "$oldID" != "$(plutil -extract CFBundleIdentifier raw "$plist")" ]]; then
    printf 'Refusing to replace an unrelated bundle at %s\n' "$app" >&2
    exit 1
  fi
fi

mkdir -p .build dist
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/.build/ModuleCache}"
export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-$CLANG_MODULE_CACHE_PATH}"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
sdkVersion="$(xcrun --sdk macosx --show-sdk-version)"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$plist")"
arch="$(uname -m)"
if [[ "$mode" == release ]]; then arch=arm64; fi
# SwiftPM can otherwise report the deployment target as the SDK version.
buildFlags=(--configuration "$mode" --triple "$arch-apple-macosx$minimum" --sdk "$sdk"
            -Xlinker -platform_version -Xlinker macos -Xlinker "$minimum" -Xlinker "$sdkVersion")
xcrun swift build "${buildFlags[@]}" --product Wallplayer
bin="$(xcrun swift build "${buildFlags[@]}" --show-bin-path)"
staging="$(mktemp -d "$PWD/.build/Wallplayer.XXXXXXXX")"
bundle="$staging/Wallplayer.app"
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"

executable="$contents/MacOS/Wallplayer"
install -m 755 "$bin/Wallplayer" "$executable"
# Keep the SwiftPM binary intact for debugging. Strip only the release copy.
if [[ "$mode" == release ]]; then
  xcrun strip -S -x "$executable"
  # Some SwiftPM versions add the building machine's Swift toolchain directory.
  # The release uses only system libraries, so discard that search path.
  xcrun otool -l "$executable" | awk '
    $1 == "path" && /\/usr\/lib\/swift[^\/]*\/macosx \(offset/ {
      sub(/^[[:space:]]*path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print
    }' | while IFS= read -r path; do
      xcrun install_name_tool -delete_rpath "$path" "$executable"
    done
fi
install -m 644 "$plist" "$contents/Info.plist"
install -m 644 LICENSE "$contents/Resources/LICENSE.txt"
install -m 644 PRIVACY.md PRIVACY.ko.md "$contents/Resources/"
install -m 755 Scripts/SteamSignIn.command "$contents/Resources/"
xcrun swift Scripts/AppIcon.swift "$contents/Resources/AppIcon.icns"
Scripts/build-saver.sh "$contents/Resources/Wallplayer.saver" "$mode"
codesign --force --sign - --timestamp=none "$bundle"
if [[ "$mode" == release ]]; then
  WALLPLAYER_BUILD_SDK="$sdkVersion" Scripts/verify-release.sh "$bundle"
else
  codesign --verify --strict --verbose=2 "$bundle"
fi

# Only retire an existing local build after verification.
if [[ -e "$app" ]]; then mv "$app" "$staging/previous.app"; fi
if ! mv "$bundle" "$app"; then
  if [[ -e "$staging/previous.app" ]]; then mv "$staging/previous.app" "$app"; fi
  exit 1
fi
rm -rf "$staging"
printf 'Built %s (%s)\n' "$app" "$mode"
