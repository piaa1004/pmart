#!/bin/bash
# 빌드 VM 전용: 만든 이미지를 Docker Hub(사용자 본인 계정 — 기본 docker.io/piaa73)에 올린다. 사용자가 요청할 때만 실행한다.
# - 올리는 곳은 $IMAGE_REGISTRY/pmart-native-<app> 뿐(LAN 저장소 pmart-<app> 에는 올리지 않는다)
# - 같은 태그가 이미 올라가 있으면 건너뛴다(태그는 고치지 않는다 — 다시 만들면 새 태그로)
#   있는지는 Docker Hub API 로 본다(docker manifest inspect 는 받기 한도를 써서 많이 부르면 막힌다 — 2026-12-02 인수인계서 §3)
# 사용: scripts/push.sh [앱 ...]   (없으면 config-server + profiles.txt 의 모든 앱 + images.env 의 web·sim-*)
. "$(dirname "$0")/common.sh"; need_versions
case "$IMAGE_REGISTRY" in docker.io/*) ;; *) echo "IMAGE_REGISTRY 는 docker.io/<계정> 이어야 한다: $IMAGE_REGISTRY"; exit 1;; esac
ns=${IMAGE_REGISTRY#docker.io/}
on_hub() { [ "$(curl -s -o /dev/null -w '%{http_code}' "https://hub.docker.com/v2/repositories/$ns/pmart-native-$1/tags/$2")" = 200 ]; }
for a in ${@:-config-server $(apps) $(grep -oE "^(web|sim-[a-z]+)" "$IMAGES" 2>/dev/null)}; do
  img=$(image $a) || continue; t=${img##*:}
  case "$img" in */pmart-native-*:*) ;; *) echo "거부: $img"; exit 1;; esac
  docker image inspect "$img" >/dev/null 2>&1 || { echo "없음(먼저 빌드) $img"; continue; }
  if on_hub $a "$t"; then echo "이미 있음 $img"; continue; fi
  docker push -q "$img" && echo "pushed $img" | tee -a "$W/logs/summary.txt"
done
