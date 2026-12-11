#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
QA=$(mktemp -d "${TMPDIR:-/tmp}/MisakaQA.XXXXXX")
APP="$QA/MisakaValidation.app"
BUILD="${MISAKA_BUILD_DIR:-$PWD/Build}"
ditto "$BUILD/Misaka.app" "$APP"
plutil -replace CFBundleIdentifier -string local.misaka.validation "$APP/Contents/Info.plist"
swiftc -O -target arm64-apple-macos13.0 -module-cache-path "$BUILD/swift-cache" -lsqlite3 Sources/{TextScore,Dialogue,Bubble,Face,Companion,Speech,Appearance,ClipCodec,Interaction,SystemWatch,Character,FlickEffect,PetView,ImportedModel,Storage,Reminders,Settings,Wardrobe,WardrobeView,Garment,Spring}.swift Tests/CompanionChecks.swift Tests/WardrobeChecks.swift Tests/GarmentChecks.swift Tests/SpringChecks.swift Tests/main.swift -o "$APP/Contents/MacOS/Misaka"
codesign --force --sign - "$APP"
"$APP/Contents/MacOS/Misaka" "$@"
