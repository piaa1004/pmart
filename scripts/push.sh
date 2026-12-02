#!/bin/bash
# 빌드 PC 전용(PC 1): 만든 이미지를 Docker Hub 에 올린다. 사용자가 요청할 때만 실행한다.
# - 올리는 곳은 $IMAGE_REGISTRY/pmart-native-<app> 뿐(LAN 저장소 pmart-<app> 에는 올리지 않는다)
# - 같은 태그가 이미 올라가 있으면 건너뛴다(태그는 고치지 않는다 — 다시 만들면 새 커밋으로)
# 사용: scripts/push.sh [앱 ...]   (없으면 config-server + profiles.txt 의 모든 앱 + images.env 의 web·sim-*)
. "$(dirname "$0")/common.sh"; need_versions
# 웹(web, scripts/web-build.sh)·시뮬레이터(sim-<이름>, scripts/sim-build.sh) 이미지도 같이(2026-12-03 — 전엔 web 이 빠져 있었다)
for a in ${@:-config-server $(apps) $(grep -oE "^(web|sim-[a-z]+)=" "$IMAGES" 2>/dev/null | tr -d =)}; do
  img=$(image $a)
  case "$img" in */pmart-native-*:*) ;; *) echo "거부: $img"; exit 1;; esac
  docker image inspect "$img" >/dev/null 2>&1 || { echo "없음(먼저 빌드) $img"; continue; }
  if docker manifest inspect "$img" >/dev/null 2>&1; then echo "이미 있음 $img"; continue; fi
  docker push -q "$img" && echo "pushed $img" | tee -a "$W/logs/summary.txt"
done
