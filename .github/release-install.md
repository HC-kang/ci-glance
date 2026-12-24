## Install

Requires an Apple Silicon Mac and macOS 13 or later. Download `CIGlance-*.dmg` below, open it, and drag CI Glance to Applications. The app is signed with a Developer ID and notarized by Apple. To verify the download, compare it with `SHA256SUMS` and with the CDHash at the end of this page. See the [README](https://github.com/REPO#readme) for details.

## 설치

Apple Silicon 맥과 macOS 13 이상에서 쓴다. 자세한 것은 [README](https://github.com/REPO/blob/main/README.ko.md#설치)에 있다.

**dmg로 받기**: 아래 `CIGlance-*.dmg`를 받아 열고, CI Glance를 Applications 폴더로 끌어 넣는다. 앱은 Developer ID로 서명하고 Apple의 공증을 받았으므로 처음 열 때 막히지 않는다.

**터미널로 받기**: `gh`로 로그인한 터미널에서 아래를 실행한다.

```bash
d="$(mktemp -d)"
gh release download TAG --repo REPO --pattern '*.zip' --pattern SHA256SUMS --dir "$d"
(cd "$d" && shasum -a 256 -c --ignore-missing SHA256SUMS)
ditto -x -k "$d"/CIGlance-*.zip /Applications
open /Applications/CIGlance.app
```

## 서명 확인

앱은 `Developer ID Application: Heechan Kang (MVVNA3B434)`로 서명하고 Apple의 공증을 받는다. 받은 앱이 이 릴리스의 빌드와 같은지는 CDHash(서명한 코드의 해시)로 비교한다.

```bash
spctl -a -vv /Applications/CIGlance.app
codesign -dvvv /Applications/CIGlance.app 2>&1 | grep -E '^(CDHash|TeamIdentifier)='
```

`spctl`은 `source=Notarized Developer ID`와 `origin=Developer ID Application: Heechan Kang (MVVNA3B434)`를 보여야 한다. `codesign`은 `CDHash=CDHASH`와 `TeamIdentifier=MVVNA3B434`를 보여야 한다. 다르면 열지 말고 지운다. 파일 자체는 `SHA256SUMS`의 값과 비교한다.
