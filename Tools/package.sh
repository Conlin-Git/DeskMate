#!/bin/bash
# Package a built application and write the signed appcast for the selected release.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-$PWD/Build/Misaka.app}"
out="${2:-$PWD/Build/Release}"
# Sparkle's sign_update: $SPARKLE_SIGN_UPDATE, then PATH, then the fixed tools folder.
signer="${SPARKLE_SIGN_UPDATE:-}"
if [[ -z "$signer" ]]; then
    for candidate in "$(command -v sign_update || true)" "$HOME/Library/Developer/Sparkle/bin/sign_update"; do
        if [[ -n "$candidate" && -x "$candidate" ]]; then signer="$candidate"; break; fi
    done
fi
if [[ -z "$signer" || ! -x "$signer" ]]; then
    echo "找不到 Sparkle 的 sign_update。请把 Sparkle 2.7.1 发布包（https://github.com/sparkle-project/Sparkle/releases/tag/2.7.1）里的 bin 目录放到 ~/Library/Developer/Sparkle/bin，或用 SPARKLE_SIGN_UPDATE 指定路径。" >&2
    exit 1
fi
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
name="Misaka-${version}.zip"
base="${MISAKA_ASSET_BASE:-https://github.com/Conlin-Git/Misaka/releases/download/v$version}"
mkdir -p "$out"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/$name"
sig=$("$signer" --account Conlin-DeskMate -p "$out/$name")
"$signer" --account Conlin-DeskMate --verify "$out/$name" "$sig"
python3 - "$out" "$name" "$base" "$build" "$version" "$sig" <<'PY'
import sys,pathlib,xml.etree.ElementTree as X
out,name,base,build,version,signature=sys.argv[1:]
ns='http://www.andymatuschak.org/xml-namespaces/sparkle'
X.register_namespace('sparkle',ns)
rss=X.Element('rss',version='2.0');channel=X.SubElement(rss,'channel')
X.SubElement(channel,'title').text='Misaka';item=X.SubElement(channel,'item')
X.SubElement(item,'title').text='Misaka '+version
X.SubElement(item,'description',{'{'+ns+'}format':'plain-text'}).text='120Hz 屏幕上动作可达 120 帧，可在设置中选择自适应或固定帧率。新增摸头、拖动、桌面小跑和坐到窗口上等互动，以及久坐提醒、专注计时、全屏与通话时勿扰、拖入文字记待办、日程提醒和全局快捷键。动作包体积大幅缩小，并包含 2.0.19 的动作汉化分类与设置精简。'
for key,value in [('version',build),('shortVersionString',version),('minimumSystemVersion','13.0')]:
    X.SubElement(item,'{'+ns+'}'+key).text=value
X.SubElement(item,'enclosure',{'url':base+'/'+name,'type':'application/octet-stream','length':str((pathlib.Path(out)/name).stat().st_size),'{'+ns+'}edSignature':signature})
X.indent(rss)
X.ElementTree(rss).write(pathlib.Path(out)/'appcast.xml',encoding='utf-8',xml_declaration=True)
PY
