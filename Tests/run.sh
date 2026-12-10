#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
QA=$(mktemp -d "${TMPDIR:-/tmp}/DeskMateQA.XXXXXX")
APP="$QA/DeskMateValidation.app"
ditto Build/桌伴.app "$APP"
plutil -replace CFBundleIdentifier -string local.deskmate.validation "$APP/Contents/Info.plist"
swiftc -O -target arm64-apple-macos13.0 -module-cache-path Build/swift-cache -lsqlite3 Sources/{Appearance,Character,PetView,ImportedModel,Storage,Reminders,Settings}.swift Tests/main.swift -o "$APP/Contents/MacOS/MisakaPet"
codesign --force --sign - "$APP"
"$APP/Contents/MacOS/MisakaPet" "$@"
