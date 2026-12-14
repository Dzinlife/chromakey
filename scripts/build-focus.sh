#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app='build/Chromakey Focus.app'
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp assets/AppIcon.icns "$app/Contents/Resources/"
cp packaging/focus/Info.plist "$app/Contents/"
xcrun swiftc -Osize -target "$(uname -m)-apple-macos14.0" main.swift \
  -o "$app/Contents/MacOS/VerificationCodeShortcut" \
  -framework Cocoa -framework ApplicationServices -framework Carbon
codesign --force --sign - --options runtime "$app"
codesign --verify --strict "$app"
