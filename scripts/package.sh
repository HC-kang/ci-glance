#!/usr/bin/env bash
# build/CIGlance.app을 zip과 dmg로 묶고 dist/SHA256SUMS를 쓴다.
# 묶기 전과 푼 뒤의 서명(CDHash)이 같은지 비교한다. 다르면 실패한다.
# NOTARY_PROFILE과 SIGN_IDENTITY를 주면(scripts/release.sh) Developer ID 서명만 받고, 앱과 dmg를 공증해 표를 붙인다.
# 주지 않으면(PR 검사) ad-hoc 서명도 받는다.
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
TEAM=MVVNA3B434
if [ -n "${NOTARY_PROFILE:-}" ]; then
  [ -n "${SIGN_IDENTITY:-}" ] || fail "SIGN_IDENTITY가 없다"
  grep -qx "TeamIdentifier=$TEAM" <<<"$info" && grep -q '^Authority=Developer ID Application:' <<<"$info" \
    || fail "팀 $TEAM의 Developer ID 서명이 아니다"
  grep -q 'flags=.*runtime' <<<"$info" || fail "hardened runtime이 아니다"
else
  grep -qx 'Signature=adhoc' <<<"$info" || grep -qx "TeamIdentifier=$TEAM" <<<"$info" || fail "ad-hoc이나 팀 $TEAM의 서명이 아니다"
fi
[ "$(lipo -archs "$APP/Contents/MacOS/CIGlance")" = arm64 ] || fail "arm64가 아니다"
plist_version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[ "$plist_version" = "$VERSION" ] || fail "Info.plist 판($plist_version)과 VERSION($VERSION)이 다르다"
want="$(cdhash "$APP")"
[ -n "$want" ] || fail "CDHash를 읽지 못했다"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

# Apple에 보내 공증을 받는다. 결과가 Accepted가 아니면 실패한다.
notarize() {
  local out
  out="$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)" || { echo "$out" >&2; fail "$1 공증 요청 실패"; }
  grep -q 'status: Accepted' <<<"$out" || { echo "$out" >&2; fail "$1 공증 거부"; }
}
if [ -n "${NOTARY_PROFILE:-}" ]; then
  # 표(ticket)를 앱에 붙여 두면 인터넷 없이 처음 열어도 macOS가 막지 않는다. 붙여도 CDHash는 그대로다.
  ditto -c -k --keepParent "$APP" "$stage/notarize.zip"
  notarize "$stage/notarize.zip"
  xcrun stapler staple -q "$APP" || fail "앱에 공증 표를 붙이지 못했다"
  [ "$(cdhash "$APP")" = "$want" ] || fail "공증 표를 붙인 뒤 CDHash가 바뀌었다"
fi

rm -rf dist && mkdir dist
ditto -c -k --keepParent "$APP" "dist/$NAME.zip"
# dmg 창(바탕 그림, 아이콘 자리)은 dmgbuild가 .DS_Store에 쓴다. Finder 창을 띄우지 않는다.
venv="build/.dmgbuild"
if [ ! -x "$venv/bin/dmgbuild" ]; then
  python3 -m venv "$venv"
  "$venv/bin/pip" install -q --require-hashes -r scripts/dmg/requirements.txt
fi
"$venv/bin/dmgbuild" -s scripts/dmg/settings.py -D app="$APP" "CI Glance" "dist/$NAME.dmg" >/dev/null
if [ -n "${NOTARY_PROFILE:-}" ]; then
  codesign --sign "$SIGN_IDENTITY" --timestamp "dist/$NAME.dmg"
  notarize "dist/$NAME.dmg"
  xcrun stapler staple -q "dist/$NAME.dmg" || fail "dmg에 공증 표를 붙이지 못했다"
  # 브라우저로 받은 것처럼 Gatekeeper에 묻는다.
  spctl -a -t open --context context:primary-signature "dist/$NAME.dmg" 2>/dev/null || fail "Gatekeeper가 dmg를 거부한다"
fi

# 받은 사람이 푸는 것과 같은 방법으로 풀어 다시 본다
mkdir "$stage/zip" && ditto -x -k "dist/$NAME.zip" "$stage/zip"
mnt="$stage/mnt" && mkdir "$mnt"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mnt" "dist/$NAME.dmg"
for got in "$stage/zip/CIGlance.app" "$mnt/CIGlance.app"; do
  codesign --verify --deep --strict "$got" || { hdiutil detach -quiet "$mnt"; fail "$got 서명 검증 실패"; }
  [ "$(cdhash "$got")" = "$want" ] || { hdiutil detach -quiet "$mnt"; fail "$got CDHash가 다르다"; }
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun stapler validate -q "$got" || { hdiutil detach -quiet "$mnt"; fail "$got에 공증 표가 없다"; }
    spctl -a -t exec "$got" 2>/dev/null || { hdiutil detach -quiet "$mnt"; fail "Gatekeeper가 $got를 거부한다"; }
  fi
done
[ "$(readlink "$mnt/Applications")" = /Applications ] || { hdiutil detach -quiet "$mnt"; fail "dmg에 Applications 바로 가기가 없다"; }
for f in .DS_Store .background.tiff .VolumeIcon.icns; do
  [ -f "$mnt/$f" ] || { hdiutil detach -quiet "$mnt"; fail "dmg에 ${f}가 없다"; }
done
hdiutil detach -quiet "$mnt"

(cd dist && shasum -a 256 "$NAME.zip" "$NAME.dmg" > SHA256SUMS && shasum -a 256 -c SHA256SUMS >/dev/null)
echo "$want" > dist/CDHASH
echo "✓ dist/$NAME.zip, dist/$NAME.dmg (CDHash $want)"
