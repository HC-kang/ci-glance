#!/usr/bin/env bash
# 앱이 GitHub에 쓰는 요청을 보낼 길이 생기면 실패한다.
# gh가 주는 토큰에는 쓰기 권한이 있고, 일부 레포는 다시 실행하면 운영에 배포된다.
set -euo pipefail

cd "${1:-$(dirname "$0")/..}"
bad=0
deny() { # 설명, 정규식, 예외 파일
  if grep -rnE --include='*.swift' "$2" Sources | grep -vE "^(${3:-없음}):"; then
    echo "✗ $1" >&2
    bad=1
  fi
}
deny "요청 방식이나 본문을 정하는 코드" 'httpMethod|httpBody|uploadTask|upload\(|downloadTask|webSocketTask|"(POST|PUT|PATCH|DELETE)"'
deny "GitHubClient 밖에서 요청을 만드는 코드" 'URLRequest\(|URLSession|CFHTTP|NWConnection' Sources/Infra/GitHubClient.swift
deny "TokenSource와 Updater 밖에서 프로그램을 실행하는 코드" 'Process\(\)' 'Sources/Infra/TokenSource.swift|Sources/Infra/Updater.swift'
deny "TokenSource 밖에서 다른 방법으로 프로그램을 실행하는 코드" \
  'posix_spawn|NSAppleScript|NSTask|NSUser(Unix|AppleScript|Automator)?Task|Process\.run|launchPath|\.launch\(\)|(^|[^.[:alnum:]_])(system|popen|exec[lv]p?e?)\(' \
  Sources/Infra/TokenSource.swift
# Updater는 zip을 푸는 ditto만, 한 곳에서만 실행한다. 실행 파일을 정하는 줄은 줄 전체가 아래와 같아야 한다.
ditto='^[[:space:]]*process\.executableURL = URL\(fileURLWithPath: "/usr/bin/ditto"\)$'
if grep -n 'executableURL' Sources/Infra/Updater.swift | cut -d: -f2- | grep -vE "$ditto"; then
  echo "✗ Updater가 ditto 말고 다른 프로그램을 실행한다" >&2
  bad=1
fi
[ "$(grep -c 'Process()' Sources/Infra/Updater.swift)" = 1 ] && [ "$(grep -c 'executableURL' Sources/Infra/Updater.swift)" = 1 ] \
  || { echo "✗ Updater의 프로그램 실행은 한 곳이어야 한다" >&2; bad=1; }
deny "gh의 상태를 바꾸는 명령" '"(switch|login|logout|refresh|setup-git|api|run|workflow)"'
[ "$bad" = 0 ] && echo "✓ 앱은 GET 요청만 보낸다"
exit "$bad"
