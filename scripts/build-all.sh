#!/bin/bash
# 빌드 PC 전용: 빌더 이미지 → config-server → netns·config-server 기동 → 나머지 앱을 한 번에 하나씩(Native, OR-Tools 는 JVM)
# - 이미 이미지가 있으면 건너뜀(FORCE=1 이면 다시). 실패는 logs/summary.txt 에 남기고 계속.
# - 빌드 하나 최대 11.6GB(pmart-native-check 실측) — 빌드 전에 다른 컨테이너·무거운 프로그램을 끈다(사용자가 직접).
# 사용: scripts/build-all.sh [앱 ...]   (앱을 주면 그것만. config-server 는 없으면 항상 먼저 만든다)
. "$(dirname "$0")/common.sh"; need_versions
mkdir -p "$W/logs"
free_mb() { powershell -NoProfile -Command "[int]((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024)" 2>/dev/null | tr -d '\r' || echo ""; }
f=$(free_mb); [ -n "$f" ] && echo "남은 실메모리 ${f}MB"
[ -n "$f" ] && [ "$f" -lt 12000 ] && [ -z "${IGNORE_MEM:-}" ] && { echo "12GB 미만 — 다른 컨테이너·프로그램을 끄고 다시(무시: IGNORE_MEM=1)"; exit 1; }
docker volume inspect $VOL_WORK >/dev/null 2>&1 || { echo "먼저 scripts/setup-workspace.sh"; exit 1; }
docker image inspect $BUILDER >/dev/null 2>&1 || docker build -t $BUILDER "$W/builder" || exit 1
docker run --rm -v $VOL_GRADLE:/root/.gradle $BUILDER -c 'cp /etc/gradle-init.properties /root/.gradle/gradle.properties'

have() { [ -z "${FORCE:-}" ] && docker image inspect "$(image $1)" >/dev/null 2>&1; }
build() { local a=$1
  if have $a; then echo "skip $a"; return 0; fi
  if is_jvm $a; then "$W/scripts/jvm-build.sh" $a; else "$W/scripts/native-build.sh" $a; fi; }

echo "== $(date '+%F %T') 시작 tag=$IMAGE_TAG" >> "$W/logs/summary.txt"
build config-server || exit 1                          # AOT 에 config-server 가 필요하므로 가장 먼저(자신은 필요 없음)
( cd "$W/runtime" && ./up.sh up -d netns config-server >/dev/null ) || exit 1
for i in $(seq 1 60); do docker exec $NETNS wget -qO- -T 2 http://localhost:8888/actuator/health 2>/dev/null | grep -q UP && break; sleep 2; done
docker exec $NETNS wget -qO- -T 2 http://localhost:8888/actuator/health 2>/dev/null | grep -q UP || { echo "config-server 가 UP 이 아니다"; exit 1; }
for a in ${@:-$(apps)}; do [ $a = config-server ] || build $a; done
echo "== $(date '+%F %T') 끝" >> "$W/logs/summary.txt"
grep -E "FAIL" "$W/logs/summary.txt" | tail -20 || true
