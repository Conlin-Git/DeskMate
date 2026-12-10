#!/bin/bash
# Only replace a disposable test bundle with a distinct bundle identifier.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/deskmate-upgrade.XXXXXX)
mkdir -p "$root/old" "$root/new" "$root/feed"
for entry in old new; do
    bundle="$root/$entry/桌伴.app"
    ditto Build/桌伴.app "$bundle"
    plutil -replace CFBundleIdentifier -string local.deskmate.upgrade-test "$bundle/Contents/Info.plist"
    if [[ $entry == old ]]; then
        plutil -replace CFBundleVersion -string 19 "$bundle/Contents/Info.plist"
        plutil -replace CFBundleShortVersionString -string 1.9.0 "$bundle/Contents/Info.plist"
    fi
    codesign --force --sign - "$bundle"
done
python3 - "$root/feed" "$root/port" <<'PY' &
import http.server,functools,pathlib,sys
server=http.server.ThreadingHTTPServer(('127.0.0.1',0),functools.partial(http.server.SimpleHTTPRequestHandler,directory=sys.argv[1]))
pathlib.Path(sys.argv[2]).write_text(str(server.server_port))
server.serve_forever()
PY
server_pid=$!
trap 'kill "$server_pid" 2>/dev/null || true' EXIT
for i in {1..50}; do [[ -f "$root/port" ]] && break; sleep .1; done
base="http://127.0.0.1:$(cat "$root/port")"
DESKMATE_ASSET_BASE="$base" Tools/package.sh "$root/new/桌伴.app" "$root/feed"
cli="${SPARKLE_CLI:?Specify the official Sparkle CLI executable}"
args=("$root/old/桌伴.app" --user-agent-name DeskMateValidation --feed-url "$base/appcast.xml" --verbose)
"$cli" "${args[@]}" --probe
"$cli" "${args[@]}" --check-immediately
test "$(plutil -extract CFBundleVersion raw "$root/old/桌伴.app/Contents/Info.plist")" = 20
codesign --verify --deep --strict "$root/old/桌伴.app"
echo "Sparkle 已将独立测试 App 从 build 19 更新到 build 20。"
