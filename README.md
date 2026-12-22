# CI Glance

GitHub Actions 상태를 macOS 메뉴 막대에서 보는 앱이다. 여러 레포의 실행을 한 목록에 모으고, 실패와 회복을 알린다. GitHub에는 읽기 요청만 보낸다.

![목록 화면](docs/images/list.png)

[전체 화면 모음](docs/images/overview-all.png)에서 밝은 화면과 어두운 화면을 비교할 수 있다. [밝은 화면](docs/images/overview-light.png)과 [어두운 화면](docs/images/overview.png)을 따로 볼 수도 있다.

## 설치

Apple Silicon 맥과 macOS 13 이상이 필요하다. 연결에는 [GitHub CLI](https://cli.github.com)(`gh`) 2.40 이상을 권장한다. `gh`가 없으면 `brew install gh`로 설치하고 `gh auth login`으로 로그인한다.

### dmg로 받기

1. [최신 릴리스](https://github.com/HC-kang/ci-glance/releases/latest)에서 `CIGlance-<판>.dmg`를 받아 연다.
2. CI Glance를 Applications 폴더로 끌어 넣는다.
3. Applications 폴더에서 CI Glance를 연다.
4. 메뉴 막대에 생긴 아이콘을 누르고, 아래 「연결」대로 계정과 조직을 고른다.

| 라이트 모드 | 다크 모드 |
|---|---|
| ![라이트 모드의 dmg 창](docs/images/dmg-light.png) | ![다크 모드의 dmg 창](docs/images/dmg.png) |

Finder는 아이콘 이름을 라이트 모드에서 검정, 다크 모드에서 흰색으로 그린다. 그래서 dmg 바탕의 이름 줄은 두 색 모두 대비 4.3 이상이 되는 중간 밝기로 칠한다. `scripts/make-dmg-background.swift`가 그림을 만들 때 이 대비를 재고, 4.0보다 낮으면 실패한다.

0.5.0부터 앱은 Developer ID로 서명하고 Apple의 공증을 받는다. 그래서 브라우저로 받아도 macOS가 막지 않는다. 0.4.0 이하는 ad-hoc 서명이라 처음 열 때 시스템 설정의 「개인정보 보호 및 보안」에서 「그래도 열기」를 눌러야 한다.

### 터미널로 받기

앱을 켜 두었으면 먼저 메뉴 막대에서 끝낸다. 새 판으로 바꿀 때도 같은 명령을 쓴다.

```bash
d="$(mktemp -d)"
gh release download --repo HC-kang/ci-glance --pattern '*.zip' --pattern SHA256SUMS --dir "$d"
(cd "$d" && shasum -a 256 -c --ignore-missing SHA256SUMS)
ditto -x -k "$d"/CIGlance-*.zip /Applications
open /Applications/CIGlance.app
```

### 서명 확인

앱은 `Developer ID Application: Heechan Kang (MVVNA3B434)`로 서명한다. 받은 앱이 릴리스의 빌드와 같은지는 CDHash(서명한 코드의 해시)로 비교한다. 아래 명령이 보여 주는 값은 릴리스 글의 「서명 확인」에 적힌 값과 같아야 한다. 다르면 열지 말고 지운다.

```bash
spctl -a -vv /Applications/CIGlance.app
codesign -dvvv /Applications/CIGlance.app 2>&1 | grep -E '^(CDHash|TeamIdentifier)='
```

`spctl`은 `source=Notarized Developer ID`를 보여야 한다. 릴리스 작업은 앱, zip을 푼 앱, dmg 안의 앱이 모두 같은 CDHash인지, 공증 표가 붙었는지, Gatekeeper가 받는지 보고, 하나라도 아니면 릴리스를 올리지 않는다(`scripts/package.sh`). CDHash 비교는 PR마다 ad-hoc 빌드로도 돈다.

### 업데이트

0.3.0부터는 앱이 하루에 한 번 새 릴리스를 확인한다. 새 판이 있으면 목록 아래에 알리고, 「업데이트」를 누르면 받아서 바꾸고 다시 켠다. 설정의 「GitHub 호출」에서 「업데이트 확인」을 눌러 바로 확인할 수도 있다. 0.2.0 이하를 쓰고 있으면 한 번은 위 방법으로 직접 받는다.

![새 판 알림](docs/images/update.png)

앱은 받은 zip의 SHA-256을 릴리스의 `SHA256SUMS`와 비교한다. 그다음 푼 앱의 서명을 검증하고, 번들 ID, 서명, 릴리스 글의 CDHash, 판 번호가 모두 맞을 때만 지금 앱 자리에 바꿔 넣는다. 하나라도 다르면 바꾸지 않고 까닭을 보인다. 서명은 Apple이 팀 `MVVNA3B434`에 준 Developer ID 인증서의 것이어야 한다. 0.4.0은 ad-hoc 서명도 받고, 0.5.0부터는 Developer ID 서명만 받는다. 서명 키는 릴리스를 만드는 맥의 키체인에만 있다. 그래서 GitHub 계정만 털려서는 가짜 판을 업데이트로 보낼 수 없다.

업데이트 확인과 받기에는 토큰을 쓰지 않는다. 앱 폴더에 쓸 권한이 없거나 격리된 위치(App Translocation)에서 돌면 바꾸지 않고 릴리스 페이지로 안내한다. 바뀐 것은 [CHANGELOG.md](CHANGELOG.md)에 적는다.

### 직접 빌드

Xcode Command Line Tools(`xcode-select --install`)가 필요하다.

```bash
git clone https://github.com/HC-kang/ci-glance.git
cd ci-glance
scripts/run-tests.sh
./build.sh
cp -R build/CIGlance.app /Applications/
```

### 릴리스 만들기

릴리스는 서명 키가 있는 맥에서만 만든다. `VERSION`과 `CHANGELOG.md`를 고쳐 main에 병합한 뒤, origin/main에 맞춘 작업 트리에서 아래를 실행한다. `scripts/release.sh`는 시험, Developer ID 서명, 앱과 dmg의 공증, CDHash 비교를 하고 태그와 릴리스를 만든다. dmg의 바탕 그림은 `swift scripts/make-dmg-background.swift`로 다시 그린다.

```bash
GH_TOKEN="$(gh auth token --user HC-kang)" scripts/release.sh
```

키체인에는 아래 두 가지가 있어야 한다.

- 서명 ID `Developer ID Application: Heechan Kang (MVVNA3B434)`
- 공증 자격 증명 `ciglance-notary`(`xcrun notarytool store-credentials`로 넣은 App Store Connect API 키)

## 연결

메뉴 막대 아이콘을 누르고 설정을 연다.

![계정과 조직 선택](docs/images/settings.png)

1. 설정에 표시된 `gh` 계정 중 하나를 고른다. 처음 연결할 때 저장된 계정과 조직이 없고 `gh` 계정이 하나면 앱이 그 계정을 고른다.
2. 개인 레포를 보려면 「내 계정」을 고른다. 조직 레포를 보려면 조직을 고른다. 다른 계정을 눌러도 조직이나 「내 계정」을 고를 때까지 이전 연결을 유지한다.
3. 조직이 목록에 없으면 이름을 직접 입력하고 저장 단추나 Return 키를 누른다. `gh` 위치와 토큰은 「고급 설정」에서 바꿀 수 있다.

로그인할 때 앱을 열려면 설정에서 「로그인할 때 CI Glance 열기」를 켠다. 기본값은 꺼짐이다. macOS에서 승인을 요구하면 시스템 설정의 로그인 항목에서 승인한다.

- **gh CLI(기본, 2.40 이상)**: `gh auth login`으로 로그인한 계정을 고른다. 앱은 켤 때와 401을 받았을 때 `gh auth token --user <계정>`을 실행하고, 토큰을 메모리에만 둔다. `gh`의 활성 계정은 바꾸지 않는다. `gh`는 `/opt/homebrew/bin`과 `/usr/local/bin`에서 찾는다. 다른 곳에 있으면 설정에서 위치를 정한다.
- **붙여 넣은 토큰**: `gh`를 쓰지 않을 때 고른다. 토큰은 macOS 키체인에만 둔다.

토큰에 필요한 권한은 다음과 같다.

| 토큰 | 권한 |
|---|---|
| fine-grained | Actions 읽기, Metadata 읽기 |
| classic, gh | `repo`, `read:org` |

`gh` 토큰에는 쓰기 권한도 들어 있다. 앱 코드는 GET 요청만 보내고, `scripts/check-read-only.sh`가 시험 때마다 이것을 검사한다.

## 목록 읽기

메뉴 막대에는 실패, 배포 안 됨, 승인 대기, 확인하지 못한 레포, 도는 중 순으로 첫 번째 상태의 수만 표시한다. 아이콘에 포인터를 올리거나 목록을 열면 다른 상태의 수도 보인다.

![메뉴 막대의 상태별 그림](docs/images/menubar.png)

실패와 배포 안 됨, 승인 대기를 먼저 보여 준다. 세 상태를 합쳐 6개까지는 모두 표시한다. 7개부터는 처음 5개 다음에 나머지 상태와 수를 한 줄로 묶는다. 요약과 메뉴 막대는 접힌 실행까지 센다. 도는 실행과 차례를 기다리는 실행은 합쳐서 두 건 이상이면 묶는다. 확인한 실행 외에 지난 실행은 모든 레포를 합쳐 최근 100개를 먼저 보이고, 끝까지 내리면 이어서 보인다. 그중 배포 대기가 두 건 이상이면 한 줄로 묶는다. 묶음을 펼치면 각 실행을 볼 수 있다.

실행마다 그 시도를 시작한 사람의 GitHub 프로필 사진과 닉네임을 보인다. 다시 돌린 실행은 다시 돌린 사람을 보이고, 줄에 포인터를 올리면 처음 실행한 사람도 보인다. 사진은 `avatars.githubusercontent.com`에서 토큰 없이 받고, 같은 사람의 사진은 앱을 켜 둔 동안 한 번만 받는다.

돋보기나 ⌘F로 실행을 검색한다. 레포, 브랜치, 워크플로, 실행 제목, 상태를 검색할 수 있다. 여러 단어를 띄어 쓰면 모든 단어가 들어 있는 실행을 찾는다. 현재 필터에 맞는 실행 중 접힌 실행과 최근 100개 밖의 실행도 검색한다. 검색어는 요약과 알림에 영향을 주지 않는다. Return 키로 첫 결과를 고른다. Esc 키를 누르거나 검색창의 닫기 단추를 누르면 검색을 끝낸다.

현재 상태를 나타내는 실패와 배포 안 됨은 「확인함」으로 표시할 수 있다. 줄 끝의 눈 모양 단추를 누르거나 방향키로 줄을 고르고 ⌘K를 누른다. 그러면 그 실행이 「최근 실행」의 시작 시각 순서에 들어간다. 목록 아래 「확인함」을 누르면 확인한 실행만 모아 보고 하나씩 또는 모두 되돌린다. 실패나 배포 안 됨의 수에서 빠지고 요약에 「확인함」 수가 붙는다. 확인한 실행만 남으면 메뉴 막대에 동심원과 수가 나타난다. 같은 줄의 되돌리기 단추를 누르면 다시 「먼저 볼 것」에 나타난다.

앱은 확인한 실행 번호와 시도를 로컬 설정에 31일 동안 기억한다. 새 실행이나 다시 돌린 시도가 실패하면 다시 표시한다. 확인한 실패가 성공으로 바뀌면 기존처럼 회복을 알린다. GitHub에는 확인 기록을 보내지 않는다.

「계속 안 보기」를 고르면 같은 조직의 레포, 워크플로, 브랜치, PR 여부가 모두 같은 실행을 숨긴다. 새로 돌린 실행도 목록과 검색, 요약, 메뉴 막대의 상태별 수, 알림에서 빠진다. 목록 아래에 숨긴 브랜치와 워크플로의 수가 표시된다. 앱을 다시 켜도 숨긴 상태를 유지한다.

실행을 오른쪽 클릭하거나 잡을 펼쳐 「계속 안 보기」를 고른다. 바로 되돌리려면 ⌘Z를 누른다. 나중에 되돌리려면 목록 아래 「안 보기」를 누르고 원하는 줄에서 「다시 보기」를 고른다. 이미 있던 실패는 다시 알리지 않는다.

목록 아래에서 「단축키」를 누르면 키 안내를 펼치거나 접을 수 있다.

| 키 | 동작 |
|---|---|
| ↑, ↓ | 이전 줄, 다음 줄 |
| →, ← | 묶음이나 잡 펼치기, 접기 |
| Space | 펼치기와 접기 전환 |
| ⌘F | 실행 검색 |
| ⇧⌘K | 계속 안 보기 |
| ⌘Z | 방금 숨긴 것 다시 보기 |
| ⌘K | 확인함 표시 또는 되돌리기 |
| Return | GitHub에서 실행 열기 또는 묶음 펼치기와 접기 전환 |

![잡과 로그 화면](docs/images/jobs.png)

## 상태를 정하는 방법

- 레포, 워크플로, 브랜치가 같은 실행끼리 묶고, 가장 새 실행의 상태를 그 묶음의 상태로 본다. 같은 브랜치라도 PR 실행은 따로 묶는다. 취소한 실행은 앞 결과를 덮지 않는다.
- 실행은 성공했는데 이름에 `deploy`가 들어간 잡을 모두 건너뛰었으면 「배포 안 됨」으로 보인다. 배포 잡이 하나라도 돌았으면 성공으로 본다. PR 실행은 배포를 건너뛰는 것이 정상이므로 성공으로 본다.
- 손으로 배포하는 브랜치(기본값 `main`)는 「배포 대기」로 보인다.
- 새로 확인하지 못한 레포나 배포를 확인하지 못한 실행이 있으면 「모두 성공」으로 보이지 않는다.
- 알림은 실패했을 때와, 실패하던 묶음이 다시 성공했을 때만 보낸다. 앱을 켰을 때 이미 있던 실패는 알리지 않는다.

## 호출 한도

GitHub은 계정마다 시간당 5,000번까지 받는다. 앱은 조건부 요청(ETag)을 쓰고, 바뀐 것이 없다는 응답(304)은 한도를 쓰지 않는다. 레포를 보는 간격은 다음과 같다.

| 레포 | 간격 |
|---|---|
| 도는 실행이 있거나 10분 안에 push됨 | 20초 |
| 하루 안에 실행하거나 push됨 | 2분 |
| 그보다 조용함 | 10분 |
| 실행이 한 번도 없음 | 30분 |

남은 한도가 30% 아래면 간격을 두 배, 15% 아래면 네 배로 늘린다. 5% 아래면 한도가 풀릴 때까지 멈춘다. 멈추거나 늘린 동안에는 화면에 알린다.

## 아는 한계

- 계정 하나와 조직 하나만 본다. GitHub Enterprise Server는 보지 못한다.
- 레포마다 최근 실행 100개까지만 본다. 그보다 앞선 실패는 아이콘의 수에서도 빠진다.
- push 없이 시작한 실행(손으로 시작, 예약)은 조용한 레포에서 최대 10분, 실행이 없던 레포에서 최대 30분 늦게 보인다.
- 알림을 끄는 시간대에 생긴 알림은 나중에 다시 보내지 않는다.
- 0.4.0 이하는 ad-hoc 서명이라 판마다 서명이 달라진다. 그래서 붙여 넣은 토큰을 쓰면 업데이트할 때마다 macOS가 키체인 접근을 다시 묻는다. 0.5.0부터는 같은 팀의 서명이라 묻지 않을 것으로 보지만, 아직 확인하지 않았다. `gh`를 쓰면 묻지 않는다.

## 개발

지어낸 자료로 화면을 보려면 다음처럼 켠다. 네트워크와 저장된 설정을 쓰지 않는다.

```bash
CIGLANCE_DEMO=busy CIGLANCE_WINDOW=list,settings build/CIGlance.app/Contents/MacOS/CIGlance
```

`CIGLANCE_DEMO`에는 `busy`, `good`, `offline`, `limited`, `loggedout`, `crowded`(레포 124개), `failures`(실패 20개), `empty`(빈 목록), `setup`(첫 연결), `update`(새 판 알림), `filtered`(내 실행만 거른 목록)를 쓸 수 있다. 데모에서는 실행을 열면 브라우저를 여는 대신 실행 번호만 기록한다. 로그인 항목과 키체인은 변경할 수 없다.

앱 아이콘은 `swift scripts/make-icon.swift`로 다시 만든다.

업데이트를 끝까지 시험하려면 판 번호를 낮춘 복사본을 임시 폴더에 두고 `CIGLANCE_WINDOW=update-check`로 켠다. 앱이 최신 릴리스를 받아 검증하고 자기를 바꾼 뒤 다시 켜면 0으로, 바꾸지 못하면 1로 끝난다.

```bash
d="$(mktemp -d)" && ditto build/CIGlance.app "$d/CIGlance.app"
/usr/libexec/PlistBuddy -c 'Set CFBundleShortVersionString 0.0.1' "$d/CIGlance.app/Contents/Info.plist"
codesign --force --sign - "$d/CIGlance.app"
CIGLANCE_DEMO=busy CIGLANCE_WINDOW=update-check "$d/CIGlance.app/Contents/MacOS/CIGlance"
```

다시 켠 앱은 데모가 아니라 저장된 설정으로 돈다. 확인한 뒤 PID로 끈다.

이 레포에는 회사 이름, 사내 주소, 사람 이름, 실제 로그를 넣으면 안 된다.
