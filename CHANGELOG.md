# 바뀐 것

판 번호는 `VERSION`을 따른다. `vX.Y.Z` 태그를 올리면 릴리스 zip과 SHA-256 값이 만들어진다.

## [0.10.1]

- 새 판이 나오면 macOS 알림을 판마다 한 번 보낸다. 누르면 설정의 「일반」이 열려 바로 업데이트할 수 있다. 0.10.1을 설치하면 그다음 판부터 알림이 온다.

### English

- The app now sends one macOS notification for each new version. Click it to open Settings > General and update. Once 0.10.1 is installed, you are notified about the versions that follow.

## [0.10.0]

- 설정을 「일반」, 「계정」, 「실행」, 「환경」, 「알림」으로 나눈다. 앱의 판과 업데이트는 「일반」의 맨 위에 있다.
- 「환경별」 화면에 보일 환경을 설정에서 켜고 끄고, 끌거나 화살표를 눌러 순서를 바꾼다. 표의 왼쪽 위 단추로 바로 연다.
- 새 판이 있으면 「바뀐 것 보기」로 릴리스 글을 연다.

### English

- Settings is split into General, Account, Runs, Environments and Notifications. The app version and updates are at the top of General.
- Choose which environments the Environments view shows with checkboxes, and reorder them by dragging or with the arrows. A button at the top left of the table opens this page.
- When a new version is available, “What's new” opens its release notes.

## [0.9.0]

- 실행을 세 줄로 보인다. 첫 줄은 무엇을 바꿨는지다. 병합한 실행은 「#7 브랜치」 대신 PR 제목을 보인다.
- 도는 실행을 실패 다음에 펼쳐서 브랜치와 환경의 이름표, 시작한 사람, 걸린 시간을 보인다. 전에는 두 건 이상이면 접혀 있었다. 병합한 실행은 `develop → stage`처럼 두 브랜치를 모두 보인다.
- 「환경별」 화면을 더한다. 레포와 환경마다 GitHub Actions 실행의 결과를 표로 보인다. 브랜치와 환경의 짝은 GitHub의 배포 기록에서 찾고, 보일 환경과 순서는 설정에서 바꾼다. 방향키, Return, 「확인함」, 「안 보기」를 목록처럼 쓴다.
- 창의 폭을 480에서 660으로, 높이를 604에서 640으로 늘린다.
- 설정에서 조직 목록을 읽지 못하면 그 까닭(SSO 승인, 요청 한도, GitHub 오류)을 맞게 알린다.
- 승인이 필요한 잡을 「결과 없음」 대신 「승인 대기」로 보인다.

### English

- Each run now takes three lines, starting with what changed. A merge shows the PR title instead of “#7 branch”.
- Running runs are listed right after failures with the branch, environment label, who started them and the elapsed time. They used to be folded when there were two or more. A merge shows both branches, such as `develop → stage`.
- New “Environments” view: a table of GitHub Actions results for each repo and environment. Branches are matched to environments from GitHub Deployments, and you can choose the columns and their order in Settings. The arrow keys, Return, Reviewed and Always hide work as in the list.
- The window is wider (480 to 660) and slightly taller (604 to 640).
- When organizations can't be loaded, Settings now shows the actual reason: SSO approval, rate limit or a GitHub error.
- A job that needs approval now shows “Needs approval” instead of “No result”.

## [0.8.1]

- 알림을 누르면 GitHub 페이지가 브라우저 앞으로 나온다. 전에는 링크가 열려도 CI Glance가 앞자리를 다시 가져가서, 알림만 사라진 것처럼 보였다.
- 워크플로 이름과 실행 제목이 같으면 알림에 한 번만 쓴다.

### English

- Clicking a notification now brings the GitHub page to the front. Before, the link opened behind other windows because CI Glance took the focus back.
- A notification no longer repeats the title when it is the same as the workflow name.

## [0.8.0]

- 실패 알림에 실패한 잡과 단계 이름을 보인다. 배포가 실패했는지 검사가 실패했는지를 열어 보지 않고 안다. 잡을 10초 안에 읽지 못하면 이름 없이 바로 알린다.
- GitHub이 Actions 장애를 공지한 동안 목록 위에 한 줄로 알린다. 5분마다 GitHub의 상태 페이지(`www.githubstatus.com`)를 토큰 없이 읽는다.

### English

- Failure notifications now name the job and step that failed, so you can tell a failed deployment from a failed check. If the job can't be read within 10 seconds, the notification is sent without it.
- While GitHub reports an incident with Actions, the list shows one line about it. The app reads GitHub's status page (`www.githubstatus.com`) every 5 minutes, without your token.

## [0.7.1]

- 화면에 영어를 더한다. macOS의 언어를 따르고, 한국어가 아니면 영어로 보인다. README도 영어와 한국어로 나눈다.
- 「운영에 안 나간 변경」을 펼치면 안 나간 까닭을 한 문장으로 보이고, 누르면 그 실행을 연다. 까닭은 배포 잡을 건너뜀, 승인 대기, 아직 도는 중, 실패다. 배포 잡을 건너뛴 실행은 GitHub에서 초록색이라 운영에 나간 것으로 잘못 읽기 쉽다.
- 서버마다 배포 잡을 나눈 레포에서 일부 잡만 나갔으면 「일부만 배포됨」으로 보인다. 전에는 다 나간 것으로 보았다.
- 배포 도구를 바꿔 더는 쓰지 않는 운영 환경을 「계속 대기 중」으로 보이지 않는다. 마지막 배포 뒤 90일이 넘게 커밋이 250개를 넘어 쌓이면 판정하지 않는다.
- 기본값을 여러 조직에 맞게 넓힌다. 운영 환경은 `prod, prod-*, production*`(Vercel의 `Production – 프로젝트` 포함), 손으로 배포하는 브랜치는 `main, master`다. 이미 저장한 설정은 바뀌지 않는다.

### English

- The app is now available in English. It follows your macOS language: Korean if that is your language, English otherwise.
- Expand a repo under “Not in production” to see why the latest commit was not deployed: the deploy job was skipped, the run needs approval, is still running, or failed. Click the sentence to open the run.
- If you deploy to several servers with separate jobs and only some of them ran, the repo is shown as “Partly deployed”. It used to count as fully deployed.
- Production environments you no longer use are not shown as waiting forever.
- Broader defaults: production environments `prod, prod-*, production*`, manually deployed branches `main, master`. Saved settings do not change.

## [0.7.0]

- 병합했지만 운영에 배포하지 않은 변경을 레포마다 한 줄로 보인다. 펼치면 PR과 마지막 운영 배포가 보인다.
- 병합하고 하루가 지나면 메뉴 막대에 세고 한 번 알린다. 날 수, 운영 환경 이름, 배포와 상관없는 경로는 설정에서 바꾼다.
- 운영 배포를 판정한 레포의 「배포 대기」 실행은 목록에서 빼고 위의 레포 줄이 대신한다. 검색하면 나온다.
- fine-grained 토큰에는 Deployments 읽기와 Contents 읽기 권한이 더 필요하다. 없으면 목록에 알린다.

## [0.6.0]

- 실행마다 시작한 사람의 프로필 사진과 닉네임을 보인다. 줄에 포인터를 올리면 처음 실행한 사람과 다시 돌린 사람을 함께 보인다.

## [0.5.0]

- 앱과 dmg를 Developer ID(팀 `MVVNA3B434`)로 서명하고 Apple의 공증을 받는다. 브라우저로 받아도 처음 열 때 막히지 않는다.
- 업데이트는 이 팀의 Developer ID 서명만 받는다. ad-hoc 서명은 받지 않는다.
- 릴리스는 서명 키가 있는 맥에서 `scripts/release.sh`로 만든다. 태그를 올려 CI가 만들던 `release.yml`은 지운다.

## [0.4.0]

- SSO 승인이 없어 레포 목록의 일부만 받았거나, 레포가 한 번이라도 거부되면 「모두 성공했습니다」라고 하지 않는다.
- 잡이 100개를 넘는 실행은 다음 쪽까지 읽어 배포 잡을 찾는다. 중간 쪽을 읽지 못하면 배포를 확인하지 못한 것으로 둔다.
- 회복 알림을 「워크플로 다시 성공」으로 쓰고, 배포를 판정할 때는 배포 결과를 아직 확인하지 않았다고 붙인다.
- 수동 배포 브랜치가 배포를 기다리면 머리말에 「실행은 모두 성공했습니다, 배포 대기 N」이라고 쓴다.
- 레포, 브랜치, 내 실행만 필터를 쓰면 알림 범위도 줄어든다고 목록 위에 쓰고, 「범위 초기화」를 둔다.
- 업데이트할 때 ad-hoc 서명과 함께, Apple이 팀 `MVVNA3B434`에 준 Developer ID 인증서의 서명도 받는다. 다음 판부터 Developer ID로 서명하기 위한 다리다. CDHash, SHA-256, 번들 ID, 판 번호 검사는 그대로다.

## [0.3.0]

- 하루에 한 번 새 릴리스를 확인하고, 목록 아래 「업데이트」를 누르면 받아서 바꾸고 다시 켠다. 설정의 「GitHub 호출」에서 바로 확인할 수도 있다.
- 받은 zip의 SHA-256, 앱의 서명과 CDHash, 번들 ID, 판 번호가 릴리스와 모두 맞을 때만 바꾼다.
- dmg 창의 아이콘 이름을 라이트와 다크 모드에서 모두 읽을 수 있게 바탕을 다시 그린다.

## [0.2.0]

- 실패, 배포 안 됨, 승인 대기를 목록 맨 위에 둔다. 7개 이상이면 첫 5개 뒤에 나머지를 한 줄로 묶는다.
- 이미 본 실패와 배포 안 됨을 「확인함」(⌘K)으로 치운다. 목록 아래 「확인함」에서 모아 보고 되돌린다.
- 같은 레포, 워크플로, 브랜치의 실행을 「계속 안 보기」(⇧⌘K)로 숨긴다. 목록 아래 「안 보기」에서 다시 본다.
- 돋보기나 ⌘F로 레포, 브랜치, 워크플로, 제목, 상태를 검색한다.
- 지난 실행은 최근 100개를 먼저 보이고, 끝까지 내리면 이어서 보인다.
- 설정에서 `gh`에 로그인한 계정과 조직을 모두 보여 주고 바로 고른다.
- 앱 아이콘과 색을 GitHub(Primer)에 맞춘다. 성공은 체크 기호만 초록으로 보인다.
- 목록과 설정은 열 때 만들고 닫을 때 비운다. 레포 124개에서 평균 CPU 0.22%, 닫은 뒤 메모리 약 42 MB로 줄었다.
- 펼친 목록의 위쪽이 화면 밖으로 나가던 문제를 고친다.

## [0.1.0]

- 조직의 레포를 지켜보고 실패, 도는 중, 배포 안 됨, 연결 안 됨을 메뉴 막대에 모양과 수로 보인다.
- 최근 실행 목록, 레포와 브랜치와 내 실행 거르기, 잡과 실패한 단계의 로그 끝부분.
- 실패와 회복 알림, 알림을 끄는 시간대.
- `gh` CLI 로그인으로 연결하거나 토큰을 키체인에 두고 연결한다.
