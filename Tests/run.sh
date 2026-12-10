#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
QA=$(mktemp -d "${TMPDIR:-/tmp}/MisakaQA.XXXXXX")
APP="$QA/MisakaValidation.app"
BUILD="${DESKMATE_BUILD_DIR:-$PWD/Build}"
ditto "$BUILD/Misaka.app" "$APP"
plutil -replace CFBundleIdentifier -string local.deskmate.validation "$APP/Contents/Info.plist"
swiftc -O -target arm64-apple-macos13.0 -module-cache-path "$BUILD/swift-cache" -lsqlite3 Sources/{TextScore,Dialogue,Bubble,Face,Companion,Speech,Appearance,Character,FlickEffect,PetView,ImportedModel,Storage,Reminders,Settings}.swift Tests/CompanionChecks.swift Tests/main.swift -o "$APP/Contents/MacOS/Misaka"
codesign --force --sign - "$APP"
"$APP/Contents/MacOS/Misaka" "$@"
