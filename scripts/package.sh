#!/usr/bin/env bash
# build/CIGlance.app을 zip과 dmg로 묶고 dist/SHA256SUMS를 쓴다.
# 묶기 전과 푼 뒤의 서명(CDHash)이 같은지 비교한다. 다르면 실패한다.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(cat VERSION)"
APP="build/CIGlance.app"
NAME="CIGlance-$VERSION"

fail() { echo "error: $*" >&2; exit 1; }
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }

# 앱 자체를 본다
codesign --verify --deep --strict "$APP" || fail "서명 검증 실패"
info="$(codesign -dvvv "$APP" 2>&1)"
grep -qx 'Identifier=dev.ciglance.CIGlance' <<<"$info" || fail "번들 ID가 다르다"
grep -qx 'Signature=adhoc' <<<"$info" || fail "ad-hoc 서명이 아니다"
[ "$(lipo -archs "$APP/Contents/MacOS/CIGlance")" = arm64 ] || fail "arm64가 아니다"
plist_version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[ "$plist_version" = "$VERSION" ] || fail "Info.plist 판($plist_version)과 VERSION($VERSION)이 다르다"
want="$(cdhash "$APP")"
[ -n "$want" ] || fail "CDHash를 읽지 못했다"

rm -rf dist && mkdir dist
ditto -c -k --keepParent "$APP" "dist/$NAME.zip"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
# dmg 창(바탕 그림, 아이콘 자리)은 dmgbuild가 .DS_Store에 쓴다. Finder 창을 띄우지 않는다.
venv="build/.dmgbuild"
if [ ! -x "$venv/bin/dmgbuild" ]; then
  python3 -m venv "$venv"
  "$venv/bin/pip" install -q --require-hashes -r scripts/dmg/requirements.txt
fi
"$venv/bin/dmgbuild" -s scripts/dmg/settings.py -D app="$APP" "CI Glance" "dist/$NAME.dmg" >/dev/null

# 받은 사람이 푸는 것과 같은 방법으로 풀어 다시 본다
mkdir "$stage/zip" && ditto -x -k "dist/$NAME.zip" "$stage/zip"
mnt="$stage/mnt" && mkdir "$mnt"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mnt" "dist/$NAME.dmg"
for got in "$stage/zip/CIGlance.app" "$mnt/CIGlance.app"; do
  codesign --verify --deep --strict "$got" || { hdiutil detach -quiet "$mnt"; fail "$got 서명 검증 실패"; }
  [ "$(cdhash "$got")" = "$want" ] || { hdiutil detach -quiet "$mnt"; fail "$got CDHash가 다르다"; }
done
[ "$(readlink "$mnt/Applications")" = /Applications ] || { hdiutil detach -quiet "$mnt"; fail "dmg에 Applications 바로 가기가 없다"; }
for f in .DS_Store .background.tiff .VolumeIcon.icns; do
  [ -f "$mnt/$f" ] || { hdiutil detach -quiet "$mnt"; fail "dmg에 ${f}가 없다"; }
done
hdiutil detach -quiet "$mnt"

(cd dist && shasum -a 256 "$NAME.zip" "$NAME.dmg" > SHA256SUMS && shasum -a 256 -c SHA256SUMS >/dev/null)
echo "$want" > dist/CDHASH
echo "✓ dist/$NAME.zip, dist/$NAME.dmg (CDHash $want)"
