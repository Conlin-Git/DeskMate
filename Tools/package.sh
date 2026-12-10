#!/bin/bash
# Package a built application and write the signed appcast for the selected release.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-$PWD/Build/Misaka.app}"
out="${2:-$PWD/Build/Release}"
signer="${SPARKLE_SIGN_UPDATE:-sign_update}"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")
name="Misaka-${version}.zip"
base="${DESKMATE_ASSET_BASE:-https://github.com/Conlin-Git/DeskMate/releases/download/v$version}"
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
X.SubElement(item,'description',{'{'+ns+'}format':'plain-text'}).text='每个角色可设置 15 个桌面动作；旧槽位和提醒保留，新增槽位留空。右键菜单和菜单栏只显示已配置的动作。'
for key,value in [('version',build),('shortVersionString',version),('minimumSystemVersion','13.0')]:
    X.SubElement(item,'{'+ns+'}'+key).text=value
X.SubElement(item,'enclosure',{'url':base+'/'+name,'type':'application/octet-stream','length':str((pathlib.Path(out)/name).stat().st_size),'{'+ns+'}edSignature':signature})
X.indent(rss)
X.ElementTree(rss).write(pathlib.Path(out)/'appcast.xml',encoding='utf-8',xml_declaration=True)
PY
