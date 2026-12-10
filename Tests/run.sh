#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
QA=$(mktemp -d "${TMPDIR:-/tmp}/DeskMateQA.XXXXXX")
APP="$QA/DeskMateValidation.app"
ditto Build/DeskMate.app "$APP"
plutil -replace CFBundleIdentifier -string local.deskmate.validation "$APP/Contents/Info.plist"
swiftc -O -target arm64-apple-macos13.0 -module-cache-path Build/swift-cache -lsqlite3 Sources/{Appearance,Character,PetView,ImportedModel,Storage,Reminders,Settings}.swift Tests/main.swift -o "$APP/Contents/MacOS/DeskMate"
codesign --force --sign - "$APP"
"$APP/Contents/MacOS/DeskMate" "$@"
