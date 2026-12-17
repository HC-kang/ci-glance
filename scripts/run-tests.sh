#!/usr/bin/env bash
# 화면(Sources/App)을 뺀 코드와 시험을 한 실행 파일로 빌드해 돌린다.
set -euo pipefail

cd "$(dirname "$0")/.."
scripts/check-read-only.sh

mkdir -p build
find Sources/Domain Sources/Infra Sources/AppCore Tests -name '*.swift' -print0 | sort -z | xargs -0 swiftc \
  -target arm64-apple-macos13.0 -O -parse-as-library -o build/CIGlanceTests
build/CIGlanceTests
