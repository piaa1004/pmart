#!/bin/bash
# 16GB PC 용 전체 네이티브 빌드(처음부터): 빌더 이미지 → config-server → netns·config-server 기동 → 나머지 35개
# - 빌드 컨테이너 메모리 12GB 제한(스왑 없음), 한 번에 하나. 힙: 무거운 4개 9g, 나머지 8g (2026-11-07 실측으로 36/36 성공)
# - 이미 이미지가 있으면 건너뜀(FORCE=1 이면 다시 빌드). 사용: scripts/build-native-16g.sh [앱 ...]
. "$(dirname "$0")/common.sh"; OUT="$W/logs/build-16g.txt"; mkdir -p "$W/logs" "$W/out"
MEM=${MEMLIMIT:-12g}; HEAVY=" product-content-service customer-service delivery-tracking-service notification-service "
docker image inspect pmn/builder:25 >/dev/null 2>&1 || docker build -t pmn/builder:25 "$W/builder" || exit 1
docker volume inspect pmn-work >/dev/null 2>&1 || { echo "먼저 scripts/setup-workspace.sh 를 실행하세요"; exit 1; }
MSYS_NO_PATHCONV=1 docker run --rm -v pmn-gradle:/root/.gradle pmn/builder:25 -c 'cp /etc/gradle-init.properties /root/.gradle/gradle.properties'
build() { local a=$1 x=8g; [[ "$HEAVY" == *" $a "* ]] && x=9g
  if [ -z "$FORCE" ] && docker image inspect pmn/$a:native >/dev/null 2>&1; then echo "skip $a"; return; fi
  MEMLIMIT=$MEM XMX_OVERRIDE=$x LOGTAG=16g "$W/scripts/native-build.sh" $a | tee -a "$OUT"; }
echo "== $(date '+%F %T') 시작 (메모리 $MEM)" >> "$OUT"
build config-server                                   # AOT 에 config-server 가 필요하므로 가장 먼저(자신은 필요 없음)
( cd "$W/runtime" && IMAGE_TAG=native ./gen-apps.sh && ./up.sh up -d netns config-server >/dev/null 2>&1 )
until docker exec pmart-native-netns-1 wget -qO- -T 2 http://localhost:8888/actuator/health 2>/dev/null | grep -q UP; do sleep 2; done
APPS=${@:-$(grep -vE '^\s*(#|$)' "$W/runtime/profiles.txt" | awk '{print $1}')}
for a in $APPS; do [ $a = config-server ] || build $a; done
echo "== $(date '+%F %T') 끝" >> "$OUT"
