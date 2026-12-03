#!/bin/bash
# 빌드 VM 전용(ops/build-vm.sh — 기본 c3-highcpu-22 Spot, 쓸 때만 만들고 지운다): 빌더 이미지 → config-server → netns·config-server 기동 → 나머지 앱을 한 번에 하나씩(Native, OR-Tools 는 JVM)
# - 다시 빌드가 필요한 앱만(common.sh needs_build — 빌드 입력·백엔드의 그 앱·공통 코드·그 앱 설정이 바뀐 앱). FORCE=1 이면 모두. 실패는 logs/summary.txt 에 남기고 계속.
# - 계획만 보기(빌드 없음): PLAN=1 scripts/build-all.sh
# - 빌드 하나 최대 11.6GB(pmart-native-check 실측) — 빌드 전에 다른 컨테이너·무거운 프로그램을 끈다(사용자가 직접).
# 사용: scripts/build-all.sh [앱 ...]   (앱을 주면 그것만. config-server 는 없으면 항상 먼저 만든다 — FORCE 는 이름을 준 앱에만, config-server 는 이름에 있을 때만)
. "$(dirname "$0")/common.sh"; need_versions
mkdir -p "$W/logs"
if [ -n "${PLAN:-}" ]; then
  for a in config-server ${@:-$(apps)}; do
    if needs_build $a; then echo "build $a  $(cur_tag $a) → $(build_tag $a)"; else echo "skip  $a  ($(cur_tag $a))"; fi
  done | awk '!s[$0]++'; exit 0
fi
free_mb() { awk '/^MemAvailable:/{print int($2/1024)}' /proc/meminfo 2>/dev/null; }   # 빌드 VM(Linux) — 남은 실메모리 MB
f=$(free_mb); [ -n "$f" ] && echo "남은 실메모리 ${f}MB"
[ -n "$f" ] && [ "$f" -lt 12000 ] && [ -z "${IGNORE_MEM:-}" ] && { echo "12GB 미만 — 다른 컨테이너·프로그램을 끄고 다시(무시: IGNORE_MEM=1)"; exit 1; }
docker volume inspect $VOL_WORK >/dev/null 2>&1 || { echo "먼저 scripts/setup-workspace.sh"; exit 1; }
docker image inspect $BUILDER >/dev/null 2>&1 || docker build -t $BUILDER "$W/builder" || exit 1
docker run --rm -v $VOL_GRADLE:/root/.gradle $BUILDER -c 'cp /etc/gradle-init.properties /root/.gradle/gradle.properties'

build() { local a=$1
  if ! needs_build $a; then echo "skip $a ($(cur_tag $a))"; return 0; fi
  [ -n "${PLAN:-}" ] && { echo "build $a  $(cur_tag $a) → $(build_tag $a)"; return 0; }
  if is_jvm $a; then "$W/scripts/jvm-build.sh" $a; else "$W/scripts/native-build.sh" $a; fi; }

echo "== $(date '+%F %T') 시작 backend=${BACKEND_SHA:0:7} config=${CONFIG_SHA:0:7}" >> "$W/logs/summary.txt"
# AOT 에 config-server 가 필요하므로 가장 먼저(자신은 필요 없음). 앱을 이름으로 주고 그 안에 config-server 가 없으면 FORCE 를 걸지 않는다
# (2026-12-03: FORCE=1 … review-service 등으로 돌렸더니 바뀌지 않은 config-server 까지 401초 다시 빌드)
if [ $# -gt 0 ] && ! printf ' %s ' "$@" | grep -q ' config-server '; then FORCE= build config-server || exit 1; else build config-server || exit 1; fi
( cd "$W/runtime" && PMART_PUBLIC_HOST=${PMART_PUBLIC_HOST:-127.0.0.1} PMART_VAULT_NO_SECRETS=1 ./up.sh up -d netns config-server >/dev/null ) || exit 1   # 빌드 때는 Vault 에 실제 비밀을 넣지 않는다(이미지 공개)
for i in $(seq 1 60); do docker exec $NETNS wget -qO- -T 2 http://localhost:8888/actuator/health 2>/dev/null | grep -q UP && break; sleep 2; done
docker exec $NETNS wget -qO- -T 2 http://localhost:8888/actuator/health 2>/dev/null | grep -q UP || { echo "config-server 가 UP 이 아니다"; exit 1; }
for a in ${@:-$(apps)}; do [ $a = config-server ] || build $a; done
echo "== $(date '+%F %T') 끝" >> "$W/logs/summary.txt"
grep -E "FAIL" "$W/logs/summary.txt" | tail -20 || true
