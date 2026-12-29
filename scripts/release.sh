#!/usr/bin/env bash
# 이 맥에서 Developer ID로 서명하고 공증해 GitHub 릴리스를 올린다.
# 서명 키와 공증 자격 증명은 이 맥의 키체인에만 있다. CI에는 두지 않는다.
# 쓰기 전에: VERSION과 CHANGELOG.md를 고친 PR을 main에 병합하고, 이 작업 트리를 origin/main에 맞춘다.
# 실행: GH_TOKEN="$(gh auth token --user HC-kang)" scripts/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=HC-kang/ci-glance
VERSION="$(cat VERSION)"
TAG="v$VERSION"
export SIGN_IDENTITY="Developer ID Application: Heechan Kang (MVVNA3B434)"
export NOTARY_PROFILE=ciglance-notary
fail() { echo "error: $*" >&2; exit 1; }

[ -z "$(git status --porcelain --untracked-files=no)" ] || fail "커밋하지 않은 변경이 있다"
git fetch -q origin main --tags
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "HEAD가 origin/main이 아니다"
! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || fail "$TAG 태그가 이미 있다"
grep -q "^## \[$VERSION\]" CHANGELOG.md || fail "CHANGELOG.md에 $VERSION 절이 없다"
security find-identity -v -p codesigning | grep -qF "$SIGN_IDENTITY" || fail "키체인에 $SIGN_IDENTITY가 없다"

scripts/run-tests.sh
./build.sh
scripts/package.sh

notes="$(awk -v v="$VERSION" '$0 ~ "^## \\[" v "\\]"{f=1;next} /^## \[/{f=0} f' CHANGELOG.md)"
install="$(sed -e "s|TAG|$TAG|g" -e "s|REPO|$REPO|g" -e "s|CDHASH|$(cat dist/CDHASH)|g" .github/release-install.md)"
gh release create "$TAG" dist/*.zip dist/*.dmg dist/SHA256SUMS --repo "$REPO" --target "$(git rev-parse HEAD)" \
  --title "$TAG" --notes "$notes"$'\n\n'"$install"
echo "✓ $TAG"
