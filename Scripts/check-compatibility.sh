#!/bin/bash
# Type-check both targets against each supplied macOS SDK. This is not a device test.
set -euo pipefail
unset CDPATH
cd -P "$(dirname "$0")/.."
if (( $# == 0 )); then set -- "$(xcrun --sdk macosx --show-sdk-path)"; fi
cache="${CLANG_MODULE_CACHE_PATH:-$PWD/.build/ModuleCache}"
mkdir -p "$cache"
for sdk in "$@"; do
  version="$(xcrun --sdk "$sdk" --show-sdk-version)"
  major="${version%%.*}"
  if [[ ! "$major" =~ ^[0-9]+$ ]] || (( major < 26 )); then
    echo "Use a macOS 26 SDK or newer." >&2
    exit 1
  fi
  for target in 14 15 26 27; do
    if (( target > major )); then continue; fi
    flags=(-swift-version 5 -typecheck -sdk "$sdk" -target "arm64-apple-macosx$target.0" -module-cache-path "$cache")
    xcrun swiftc "${flags[@]}" Sources/Wallplayer/*.swift
    xcrun swiftc "${flags[@]}" ScreenSaver/WallplayerSaver.swift
    echo "SDK $version -> arm64 $target.0 OK (app and screen saver)"
  done
done
