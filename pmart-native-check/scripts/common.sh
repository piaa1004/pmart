# 공통: 작업 폴더 경로는 이 스크립트 위치(scripts/..)에서 자동 계산 → 어느 PC·경로에서도 동작
W="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WW=$(cygpath -w "$W" 2>/dev/null || echo "$W")
appdir() { case $1 in api-gateway|config-server|eureka-server) echo "platform-services/$1";; *) echo "services/$1";; esac; }
gpath()  { echo ":$(appdir $1 | tr / :)"; }
