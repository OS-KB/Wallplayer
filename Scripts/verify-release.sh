#!/bin/bash
# Read-only preflight for a staged app or the copy on a mounted distribution image.
# Verifying the local signature does not check notarization or Gatekeeper policy.
set -euo pipefail
unset CDPATH
export LC_ALL=C
usage() { printf 'Usage: %s [path/to/Wallplayer.app]\n' "$0"; }
fail() { printf 'Release verification failed: %s\n' "$*" >&2; exit 1; }
if (( $# > 1 )); then usage >&2; exit 2; fi
case "${1:-}" in --help|-h) usage; exit 0 ;; esac
app="${1:-$(dirname "$0")/../dist/Wallplayer.app}"
if [[ "$app" != /* ]]; then app="$PWD/$app"; fi
resources="$app/Contents/Resources"
saver="$resources/Wallplayer.saver"
minimum=14.0

# A non-system install name would depend on files outside this self-contained app.
check_links() {
  local binary="$1"
  xcrun otool -L "$binary" | awk '
    NR == 1 { next }
    {
      sub(/^[[:space:]]+/, "")
      sub(/ \(compatibility version .*/, "")
      if (/\/PrivateFrameworks\// || /\/\.\.\// ||
          !/^\/(System\/Library\/Frameworks|usr\/lib)\//) {
        print "Unexpected dependency: " $0 > "/dev/stderr"; bad=1
      }
    }
    END { exit bad || NR < 2 }
  ' || fail "Check linked libraries in $binary"
  xcrun otool -l "$binary" | awk '
    $1 == "path" && $2 != "/usr/lib/swift" && $2 !~ /^@(executable|loader)_path\// {
      print "Unexpected runtime search path: " $0 > "/dev/stderr"; bad=1
    }
    END { exit bad }
  ' || fail "Check runtime search paths in $binary"
}

check_bundle() {
  local bundle="$1" executable="$2" identifier="$3" type="$4"
  local plist="$bundle/Contents/Info.plist" binary="$bundle/Contents/MacOS/$executable"
  local buildInfo sdk
  [[ -x "$binary" && -f "$binary" ]] || fail "Missing executable $binary"
  plutil -lint "$plist"
  [[ "$(plutil -extract CFBundleDevelopmentRegion raw "$plist")" == en &&
     "$(plutil -extract CFBundleLocalizations.0 raw "$plist")" == en &&
     "$(plutil -extract CFBundleLocalizations.1 raw "$plist")" == ko ]] || fail "$bundle language list"
  [[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "$identifier" ]] || fail "$bundle identifier"
  [[ "$(plutil -extract CFBundleName raw "$plist")" == Wallplayer &&
     "$(plutil -extract CFBundleDisplayName raw "$plist")" == Wallplayer ]] || fail "$bundle name"
  [[ "$(plutil -extract CFBundleExecutable raw "$plist")" == "$executable" ]] || fail "$bundle executable"
  [[ "$(plutil -extract LSMinimumSystemVersion raw "$plist")" == "$minimum" ]] || fail "$bundle deployment target"
  codesign --verify --strict --verbose=2 "$bundle"
  [[ "$(xcrun lipo -archs "$binary")" == arm64 ]] || fail "$binary requires an arm64-only build"
  xcrun otool -hv "$binary" | awk -v type="$type" '
    $1=="MH_MAGIC_64" && $2=="ARM64" && $3=="ALL" && $5==type { ok=1 }
    END { exit !ok }
  ' || fail "$binary must be a baseline ARM64 $type"
  buildInfo="$(xcrun vtool -show-build "$binary")"
  [[ "$(awk '$1=="platform" {print $2}' <<< "$buildInfo")" == MACOS ]] || fail "$binary platform"
  [[ "$(awk '$1=="minos" {print $2}' <<< "$buildInfo")" == "$minimum" ]] || fail "$binary minimum OS"
  sdk="$(awk '$1=="sdk" {print $2}' <<< "$buildInfo")"
  [[ -n "$sdk" ]] || fail "$binary missing SDK version"
  expectedSDK="${expectedSDK:-$sdk}"
  [[ "$sdk" == "$expectedSDK" ]] || fail "$binary SDK $sdk, expected $expectedSDK"
  check_links "$binary"
  printf '%s · arm64 · macOS %s · SDK %s\n' "$identifier" "$minimum" "$sdk"
}

expectedSDK="${WALLPLAYER_BUILD_SDK:-}"
check_bundle "$app" Wallplayer app.wallplayer.mac EXECUTE
check_bundle "$saver" WallplayerSaver app.wallplayer.mac.saver BUNDLE
for file in AppIcon.icns LICENSE.txt PRIVACY.md PRIVACY.ko.md SteamSignIn.command; do
  [[ -f "$resources/$file" && -s "$resources/$file" && ! -L "$resources/$file" ]] || fail "Missing or invalid resource $file"
done
[[ -x "$resources/SteamSignIn.command" ]] || fail "Steam sign-in launcher must be executable"
if [[ -e "$resources/steamcmd" ]]; then fail "Do not bundle SteamCMD"; fi
grep -Fxq 'MIT License' "$resources/LICENSE.txt" || fail 'MIT notice is missing'
[[ "$(plutil -extract WallplayerLicense raw "$saver/Contents/Info.plist")" == "$(< "$resources/LICENSE.txt")" ]] ||
  fail "App and screen saver MIT notices differ"
[[ "$(plutil -extract NSPrincipalClass raw "$saver/Contents/Info.plist")" == WallplayerSaverView ]] ||
  fail "Incorrect screen saver principal class"
xcrun nm -gU "$saver/Contents/MacOS/WallplayerSaver" | grep -F '_OBJC_CLASS_$_WallplayerSaverView' >/dev/null ||
  fail "Screen saver class is missing from the executable"
# The app's SaverExporter accepts exactly these files in the empty template.
files="$(cd "$saver" && find Contents ! -type d -print | sort)"
[[ "$files" == 'Contents/Info.plist
Contents/MacOS/WallplayerSaver
Contents/_CodeSignature/CodeResources' ]] || fail "Incorrect screen saver template contents"
for key in CFBundleShortVersionString CFBundleVersion; do
  value="$(plutil -extract "$key" raw "$app/Contents/Info.plist")"
  [[ -n "$value" && "$value" == "$(plutil -extract "$key" raw "$saver/Contents/Info.plist")" ]] ||
    fail "App and screen saver must have matching $key"
  printf '%s %s\n' "$key" "$value"
done
