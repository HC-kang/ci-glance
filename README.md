# CI Glance

GitHub Actions 상태를 macOS 메뉴 막대에서 보는 앱이다. 여러 레포의 실행을 한 목록에 모으고, 실패와 회복을 알린다. GitHub에는 읽기 요청만 보낸다.

![목록 화면](docs/images/list.png)

## 설치

Apple Silicon 맥과 macOS 13 이상, Xcode Command Line Tools(`xcode-select --install`)가 필요하다.

```bash
git clone https://github.com/HC-kang/ci-glance.git
cd ci-glance
scripts/run-tests.sh
./build.sh
open build/CIGlance.app
```

계속 쓰려면 `cp -R build/CIGlance.app /Applications/`로 옮긴다. 새 판을 쓰려면 `git pull` 뒤에 `./build.sh`를 다시 실행하고 옮긴다. 자동 업데이트는 없다.

앱은 ad-hoc 서명만 한다. 그래서 다른 맥에서 받은 앱은 Gatekeeper가 막는다. 이때는 `xattr -dr com.apple.quarantine CIGlance.app`을 실행한 뒤 연다.

## 연결

메뉴 막대 아이콘을 누르고 설정에서 계정과 조직을 고른다.

- **gh CLI(기본, 2.40 이상)**: `gh auth login`으로 로그인한 계정을 고른다. 앱은 켤 때와 401을 받았을 때 `gh auth token --user <계정>`을 실행하고, 토큰을 메모리에만 둔다. `gh`의 활성 계정은 바꾸지 않는다. `gh`는 `/opt/homebrew/bin`과 `/usr/local/bin`에서 찾는다. 다른 곳에 있으면 설정에서 위치를 정한다.
- **붙여 넣은 토큰**: `gh`를 쓰지 않을 때 고른다. 토큰은 macOS 키체인에만 둔다.

토큰에 필요한 권한은 다음과 같다.

| 토큰 | 권한 |
|---|---|
| fine-grained | Actions 읽기, Metadata 읽기 |
| classic, gh | `repo`, `read:org` |

`gh` 토큰에는 쓰기 권한도 들어 있다. 앱 코드는 GET 요청만 보내고, `scripts/check-read-only.sh`가 시험 때마다 이것을 검사한다.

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
- 새로 빌드한 앱은 서명이 달라진다. 그래서 붙여 넣은 토큰을 쓰면 macOS가 키체인 접근을 다시 묻는다. `gh`를 쓰면 묻지 않는다.

## 개발

지어낸 자료로 화면을 보려면 다음처럼 켠다. 네트워크와 저장된 설정을 쓰지 않는다.

```bash
CIGLANCE_DEMO=busy CIGLANCE_WINDOW=list,settings build/CIGlance.app/Contents/MacOS/CIGlance
```

`CIGLANCE_DEMO`에는 `busy`, `good`, `offline`, `limited`, `loggedout`을 쓸 수 있다. 이 레포에는 회사 이름, 사내 주소, 사람 이름, 실제 로그를 넣으면 안 된다.
