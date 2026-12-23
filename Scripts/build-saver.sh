#!/bin/bash
# Create a movie-free export template. No system or user screen saver is installed.
set -euo pipefail
unset CDPATH
if [[ $# != 2 || "$1" != *.saver || ( "$2" != release && "$2" != debug ) ]]; then
  printf 'Usage: %s output.saver release|debug\n' "$0" >&2
  exit 2
fi
saver="$1"
mode="$2"
if [[ "$saver" != /* ]]; then saver="$PWD/$saver"; fi
if [[ -e "$saver" || -L "$saver" ]]; then
  printf 'Screen saver destination already exists: %s\n' "$saver" >&2
  exit 1
fi
cd "$(dirname "$0")/.."

plist="$saver/Contents/Info.plist"
mkdir -p "$saver/Contents/MacOS" "$saver/Contents/Resources"
install -m 644 ScreenSaver/Info.plist "$plist"
for key in CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion; do
  value="$(plutil -extract "$key" raw Info.plist)"
  plutil -replace "$key" -string "$value" "$plist"
done
# Exported savers run independently. Keep their MIT notice inside the existing
# signed plist so the movie-free template still has exactly three files.
plutil -insert WallplayerLicense -string "$(< LICENSE)" "$plist"
plutil -lint "$plist"

# ScreenSaver loads a Mach-O bundle through NSPrincipalClass.
arch="$(uname -m)"
optimization=-Onone
if [[ "$mode" == release ]]; then arch=arm64; optimization=-O; fi
target="$arch-apple-macosx$(plutil -extract LSMinimumSystemVersion raw "$plist")"
xcrun swiftc -swift-version 5 -target "$target" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  "$optimization" -parse-as-library \
  -module-name WallplayerSaver -Xlinker -bundle -framework ScreenSaver \
  ScreenSaver/WallplayerSaver.swift -o "$saver/Contents/MacOS/WallplayerSaver"
codesign --force --sign - --timestamp=none "$saver"
codesign --verify --strict --verbose=2 "$saver"
