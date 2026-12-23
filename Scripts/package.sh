#!/bin/bash
# Package an existing release. Nothing is installed, launched or uploaded.
set -euo pipefail
unset CDPATH
cd -P "$(dirname "$0")/.."

fail() { printf 'Packaging failed: %s\n' "$*" >&2; exit 1; }
if (( $# )); then printf 'Usage: %s\n' "$0" >&2; exit 2; fi
dist="$PWD/dist"
app="$dist/Wallplayer.app"
[[ -d "$dist" && ! -L "$dist" && -d "$app" && ! -L "$app" ]] ||
  fail 'Run Scripts/build.sh first. A local dist/Wallplayer.app is required.'
Scripts/verify-release.sh "$app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+([.][0-9]+){0,2}$ ]] || fail 'Invalid bundle version'
output="$dist/Wallplayer-$version-Mac.dmg"
[[ ! -e "$output" && ! -L "$output" ]] || fail "Destination already exists: $output"

stage="$(mktemp -d "$dist/.package.XXXXXXXX")"
identity="$(stat -f '%d:%i' "$stage")"
items="$stage/items"
image="$stage/Wallplayer.dmg"
mountPoint="$stage/mount"
mounted=0

cleanup() {
  local status=$?
  trap - EXIT
  trap '' HUP INT TERM
  # Never traverse a substituted directory, a mounted image, or the Applications link.
  if [[ -L "$stage" || "$(stat -f '%d:%i' "$stage")" != "$identity" || -L "$mountPoint" ]]; then
    fail "Staging path changed. Leaving $stage untouched."
  fi
  if (( mounted )); then
    hdiutil detach "$mountPoint" >/dev/null || fail "Could not detach $mountPoint. Keeping $stage."
  fi
  if [[ -e "$mountPoint" ]]; then
    rmdir "$mountPoint" || fail "Mount point still in use. Keeping $stage."
  fi
  find -P -x "$stage" -depth -delete
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir "$items" "$mountPoint"
ditto --norsrc "$app" "$items/Wallplayer.app"
ln -s /Applications "$items/Applications"
cp "$app/Contents/Resources/AppIcon.icns" "$items/.VolumeIcon.icns"
if command -v SetFile >/dev/null; then SetFile -a C "$items"; fi

hdiutil create -fs HFS+ -volname Wallplayer -format UDZO -imagekey zlib-level=9 \
  -srcfolder "$items" "$image"
hdiutil verify "$image"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mountPoint" "$image" >/dev/null
mounted=1
[[ "$(readlink "$mountPoint/Applications")" == /Applications ]] || fail 'Applications shortcut is missing'
cmp "$items/.VolumeIcon.icns" "$mountPoint/.VolumeIcon.icns"
Scripts/verify-release.sh "$mountPoint/Wallplayer.app"
diff -qr "$app" "$mountPoint/Wallplayer.app"
hdiutil detach "$mountPoint"
mounted=0

[[ ! -e "$output" && ! -L "$output" ]] || fail "Destination already exists: $output"
mv -n "$image" "$output"
[[ ! -e "$image" && -f "$output" ]] || fail 'Could not move the verified disk image'
printf 'Packaged %s\n' "$output"
