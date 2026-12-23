#!/bin/bash
# Desktop-free AVFoundation regression check. Never opens a real media library.
set -euo pipefail
unset CDPATH
cd -P "$(dirname "$0")/.."
mkdir -p .build
work="$(mktemp -d "$PWD/.build/benchmark.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
src="$PWD/Sources/Wallplayer"
probe="$PWD/Scripts/Benchmark"
flags=(-O -whole-module-optimization -swift-version 5 -target arm64-apple-macosx14.0
       -sdk "$(xcrun --sdk macosx --show-sdk-path)" -parse-as-library)
cd "$work"
xcrun swiftc "${flags[@]}" "$probe/Generate.swift" -o Generate
xcrun swiftc "${flags[@]}" "$src"/{VideoSurface,PlaybackEngine,LibraryState,Models,Localization}.swift \
    "$probe/TestHost.swift" "$probe/PlaybackProbe.swift" -o PlaybackProbe
./Generate
./PlaybackProbe --direct
./PlaybackProbe
