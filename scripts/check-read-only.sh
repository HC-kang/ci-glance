#!/usr/bin/env bash
# 앱이 GitHub에 쓰는 요청을 보낼 길이 생기면 실패한다.
# gh가 주는 토큰에는 쓰기 권한이 있고, 일부 레포는 다시 실행하면 운영에 배포된다.
set -euo pipefail

cd "${1:-$(dirname "$0")/..}"
bad=0
deny() { # 설명, 정규식, 예외 파일
  if grep -rnE --include='*.swift' "$2" Sources | grep -v "^${3:-없음}:"; then
    echo "✗ $1" >&2
    bad=1
  fi
}
deny "요청 방식이나 본문을 정하는 코드" 'httpMethod|httpBody|uploadTask|upload\(|downloadTask|webSocketTask|"(POST|PUT|PATCH|DELETE)"'
deny "GitHubClient 밖에서 요청을 만드는 코드" 'URLRequest\(|URLSession|CFHTTP|NWConnection' Sources/Infra/GitHubClient.swift
deny "TokenSource 밖에서 프로그램을 실행하는 코드" 'Process\(\)|posix_spawn|NSAppleScript' Sources/Infra/TokenSource.swift
deny "gh의 상태를 바꾸는 명령" '"(switch|login|logout|refresh|setup-git|api|run|workflow)"'
[ "$bad" = 0 ] && echo "✓ 앱은 GET 요청만 보낸다"
exit "$bad"
