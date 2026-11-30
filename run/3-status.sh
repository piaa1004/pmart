#!/usr/bin/env bash
# [언제든] 떠 있는 앱 상태(재시작 횟수·헬스·기동 시간)와 컨테이너 메모리.
. "$(dirname "$0")/_common.sh"
cd "$RT" && ./check-apps.sh
echo; echo "시뮬레이터(npm run dev — ./7-sim.sh)"; "$HERE/7-sim.sh" status
echo; echo "메모리(MiB: 이름 anon file current)"; ./mem-snapshot.sh 2>/dev/null | sort -t$'\t' -k2 -nr | head -15
