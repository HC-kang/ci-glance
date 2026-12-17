## 설치

Apple Silicon 맥과 macOS 13 이상에서 쓴다. 자세한 것은 [README](https://github.com/REPO#설치)에 있다.

**dmg로 받기**: 아래 `CIGlance-*.dmg`를 받아 열고, CI Glance를 Applications 폴더로 끌어 넣는다. 처음 열 때 macOS가 막으면 시스템 설정의 「개인정보 보호 및 보안」에서 「그래도 열기」를 누른다.

**터미널로 받기**: `gh`로 로그인한 터미널에서 아래를 실행한다. 이 방법으로 받으면 macOS가 막지 않는다.

```bash
d="$(mktemp -d)"
gh release download TAG --repo REPO --pattern '*.zip' --pattern SHA256SUMS --dir "$d"
(cd "$d" && shasum -a 256 -c --ignore-missing SHA256SUMS)
ditto -x -k "$d"/CIGlance-*.zip /Applications
open /Applications/CIGlance.app
```

## 서명 확인

앱은 Apple 인증서 없이 ad-hoc으로 서명한다. 받은 앱이 이 릴리스의 빌드와 같은지는 CDHash(서명한 코드의 해시)로 비교한다.

```bash
codesign --verify --deep --strict /Applications/CIGlance.app && codesign -dvvv /Applications/CIGlance.app 2>&1 | grep CDHash
```

`CDHash=CDHASH`가 나와야 한다. 다르면 열지 말고 지운다. 파일 자체는 `SHA256SUMS`의 값과 비교한다.
