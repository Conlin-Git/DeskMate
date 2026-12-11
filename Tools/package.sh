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
X.SubElement(item,'description',{'{'+ns+'}format':'plain-text'}).text='新增换装：上衣、下装、袜子、鞋子和饰品可分别更换，支持导入服装模型、贴图层和饰品模型。服装自动跟随全部动作并隐藏被盖住的身体，已绑骨的服装保留自带权重，贴合结果会缓存。裙摆和头发加入弹簧骨骼，跟随动作自然摆动。'
for key,value in [('version',build),('shortVersionString',version),('minimumSystemVersion','13.0')]:
    X.SubElement(item,'{'+ns+'}'+key).text=value
X.SubElement(item,'enclosure',{'url':base+'/'+name,'type':'application/octet-stream','length':str((pathlib.Path(out)/name).stat().st_size),'{'+ns+'}edSignature':signature})
X.indent(rss)
X.ElementTree(rss).write(pathlib.Path(out)/'appcast.xml',encoding='utf-8',xml_declaration=True)
PY
