#!/usr/bin/env bash
# build/CIGlance.app을 만든다. Xcode 프로젝트 없이 swiftc로 빌드한다.
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="CIGlance"
DISPLAY_NAME="CI Glance"
BUNDLE_ID="dev.ciglance.CIGlance"
DEPLOYMENT_TARGET="13.0"
VERSION="$(cat VERSION)"
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: VERSION은 X.Y.Z 꼴이어야 한다 (지금 값: '$VERSION')" >&2
  exit 1
fi
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then COMMIT="$COMMIT+dirty"; fi

APP_DIR="build/$APP_NAME.app"
CONTENTS="$APP_DIR/Contents"
rm -rf "$APP_DIR"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
# 아이콘은 swift scripts/make-icon.swift로 다시 만든다.
cp Sources/Resources/AppIcon.icns "$CONTENTS/Resources/"

find Sources -name '*.swift' -print0 | sort -z | xargs -0 swiftc \
  -target "arm64-apple-macos$DEPLOYMENT_TARGET" -O -parse-as-library \
  -o "$CONTENTS/MacOS/$APP_NAME"

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$DISPLAY_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CIGlanceBuild</key><string>$VERSION ($COMMIT)</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ko</string></array>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>$DEPLOYMENT_TARGET</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
EOF

# SIGN_IDENTITY를 주면 그 인증서로 서명한다(scripts/release.sh). 공증에는 hardened runtime과 시각 도장이 있어야 한다.
if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_DIR"
else
  codesign --force --sign - --timestamp=none "$APP_DIR"
fi
echo "✓ $APP_DIR ($VERSION, $COMMIT)"
