#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
BUILD="${MISAKA_BUILD_DIR:-$PWD/Build}"
APP="$BUILD/Misaka.app"
CONTENTS="$APP/Contents"
mkdir -p "$CONTENTS"/{MacOS,Resources,Frameworks} "$BUILD/swift-cache"
clang -mmacosx-version-min=13 -O2 -c Vendor/ufbx/ufbx.c -o "$BUILD/ufbx.o"
clang++ -mmacosx-version-min=13 -std=c++17 -fobjc-arc -O2 -IVendor/ufbx Native/import.mm "$BUILD/ufbx.o" -framework Foundation -o "$CONTENTS/MacOS/import-fbx"
ditto Vendor/Sparkle/Sparkle.framework "$CONTENTS/Frameworks/Sparkle.framework"
swiftc -O -target arm64-apple-macos13.0 -module-cache-path "$BUILD/swift-cache" -F Vendor/Sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks -lsqlite3 Sources/*.swift -o "$CONTENTS/MacOS/Misaka"
if [[ -f Assets/pet.json ]]; then
    ditto Assets "$CONTENTS/Resources"
else
    # A fresh checkout uses the same embedded model and motions as the released app.
    archive="${MISAKA_ASSET_ZIP:-$BUILD/DeskMate-2.0.0.zip}"
    if [[ ! -f "$archive" ]]; then
        tmp=$(mktemp "$BUILD/assets.XXXXXX")
        trap 'rm -f "$tmp"' EXIT
        curl -fL --retry 3 https://github.com/Conlin-Git/Misaka/releases/download/v2.0.0/DeskMate-2.0.0.zip -o "$tmp"
        echo "94c7242e65f5ef2bac3607fc1656c18d9747805b3bf2d358a098beee378cf0f5  $tmp" | shasum -a 256 -c -
        mv "$tmp" "$archive"
    else
        echo "94c7242e65f5ef2bac3607fc1656c18d9747805b3bf2d358a098beee378cf0f5  $archive" | shasum -a 256 -c -
    fi
    extracted=$(mktemp -d "$BUILD/resources.XXXXXX")
    ditto -x -k "$archive" "$extracted"
    resources="$extracted/桌伴.app/Contents/Resources"
    cp "$resources"/{*.bone,*.tri,*.vertex,*.weight,motion.bin,pet.json,uniform.jpg} "$CONTENTS/Resources/"
    ditto "$resources/Motions" "$CONTENTS/Resources/Motions"
    cp Assets/catalog.json "$CONTENTS/Resources/"
    rm -r "$extracted"
fi
unzip -qo Assets/MisakaModel.zip -d "$CONTENTS/Resources"
cp Assets/dance-show.json "$CONTENTS/Resources/"
cp Assets/action-catalog.json "$CONTENTS/Resources/"
if [[ -z "${MISAKA_DANCE_DIR:-}" && -f "$PWD/Build/dances/dance-catalog.json" ]]; then
    MISAKA_DANCE_DIR="$PWD/Build/dances"
fi
if [[ -n "${MISAKA_DANCE_DIR:-}" && ! -f "$MISAKA_DANCE_DIR/dance-catalog.json" ]]; then
    echo "找不到烘焙后的舞蹈目录" >&2
    exit 1
fi
if [[ -d "$CONTENTS/Resources/Dances" ]]; then
    rm -r "$CONTENTS/Resources/Dances"
fi
if [[ -n "${MISAKA_DANCE_DIR:-}" ]]; then
    mkdir -p "$CONTENTS/Resources/Dances"
    cp "$MISAKA_DANCE_DIR"/dance-catalog.json "$MISAKA_DANCE_DIR"/*.clip "$CONTENTS/Resources/Dances/"
fi
swiftc -O -module-cache-path "$BUILD/swift-cache" Tools/figure.swift -o "$BUILD/figure"
"$BUILD/figure" "$CONTENTS/Resources" "$PWD/Assets/flick-secondary.json"
if [[ -d "$CONTENTS/Resources/Dances" && -z "${MISAKA_SKIP_DECLIP:-}" ]]; then
    # Push hands and forearms out of the body in the refitted dances; unchanged clips come from the cache.
    python3 -W ignore Tools/declip_motion.py fix "$CONTENTS/Resources" "$CONTENTS/Resources/Dances" --cache "$BUILD/declip-cache" > "$BUILD/declip-report.log"
fi
# Pack the per-action clips last, after the figure fit and the arm declipping have rewritten them.
swiftc -O -parse-as-library -module-cache-path "$BUILD/swift-cache" Sources/ClipCodec.swift Tools/pack_clips.swift -o "$BUILD/pack-clips"
pack_dirs=("$CONTENTS/Resources/Motions")
[[ -d "$CONTENTS/Resources/Dances" ]] && pack_dirs+=("$CONTENTS/Resources/Dances")
"$BUILD/pack-clips" "$CONTENTS/Resources" "${pack_dirs[@]}"
ditto Brand/Face "$CONTENTS/Resources/Face"
cp Resources/companion-lines.json "$CONTENTS/Resources/"
swiftc -O -module-cache-path "$BUILD/swift-cache" Sources/TextScore.swift Tools/bake_dialogue.swift -o "$BUILD/bake-dialogue"
"$BUILD/bake-dialogue" Resources/companion-lines.json "$CONTENTS/Resources/Dialogue"
cp Info.plist "$CONTENTS/"
cp Brand/MisakaStatusTemplate.pdf PetIcon.icns 使用说明.txt "$CONTENTS/Resources/"
cp Vendor/ufbx/LICENSE "$CONTENTS/Resources/ufbx-LICENSE.txt"
cp Vendor/Sparkle/LICENSE "$CONTENTS/Resources/Sparkle-LICENSE.txt"
codesign --force --sign - "$CONTENTS/MacOS/import-fbx"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
