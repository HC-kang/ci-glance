## 설치

Apple Silicon 맥과 macOS 13 이상에서 쓴다. `gh`로 로그인한 터미널에서 아래를 실행한다. 자세한 것은 [README](https://github.com/REPO#설치)에 있다.

```bash
d="$(mktemp -d)"
gh release download TAG --repo REPO --pattern 'CIGlance-*' --dir "$d"
(cd "$d" && shasum -a 256 -c CIGlance-*.sha256)
ditto -x -k "$d"/CIGlance-*.zip /Applications
open /Applications/CIGlance.app
```

브라우저로 받았으면 `/Applications`로 옮긴 뒤 `xattr -dr com.apple.quarantine /Applications/CIGlance.app`을 실행하고 연다.
