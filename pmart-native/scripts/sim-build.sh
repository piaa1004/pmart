#!/bin/bash
# 시뮬레이터 컨테이너 이미지 — scripts/sim-build.sh [mfc|cdc|rider ...] (기본 셋 다). docs/simulator-containers.md
# - 원본: <pmart-project>/pmart-<이름>-simulation 의 지금 HEAD(커밋한 것만 — git archive, 작업 트리 변경은 안 들어감). 저장소는 읽기만
# - 이미지: $IMAGE_REGISTRY/pmart-native-sim-<이름>:<시뮬레이터 커밋 7자리>, 태그는 runtime/images.env 의 sim-<이름>. push 는 scripts/push.sh(요청할 때만)
. "$(dirname "$0")/common.sh"
PROJ=$(cd "$W/.." && pwd)
for s in ${@:-mfc cdc rider}; do
  src="$PROJ/pmart-$s-simulation"
  stop=$(src_top "$src" 2>/dev/null) || { echo "없다(git 저장소 안이 아님): $src"; exit 1; }
  full=$(src_commit "$src" HEAD) || exit 1; ref=${full:0:7}   # 그 폴더를 마지막으로 바꾼 커밋(한 저장소, 2026-12-04)
  [ -z "$(src_dirty "$src")" ] || echo "참고: $src 에 커밋하지 않은 변경 — 이미지에는 HEAD($ref)만 들어간다"
  ctx="$W/out/sim-build/$s"; rm -rf "$ctx"; mkdir -p "$ctx/src"
  git -C "$stop" archive "$(src_tree "$src" "$full")" | tar -x -C "$ctx/src"
  cp "$W/simulators/Dockerfile" "$W/simulators/entrypoint.sh" "$ctx/"
  img="$IMAGE_REGISTRY/pmart-native-sim-$s:$ref"
  t0=$(date +%s)
  if docker build -q --build-arg SIM_NAME=$s --build-arg SIM_REF=$ref -t "$img" "$ctx" >/dev/null; then
    set_tag sim-$s $ref
    echo "$(date '+%F %T') sim $s OK $(( $(date +%s) - t0 ))s tag=$ref size=$(docker image inspect -f '{{.Size}}' "$img" | awk '{printf "%dMB", $1/1048576}')" | tee -a "$W/logs/summary.txt"
  else
    echo "$(date '+%F %T') sim $s FAIL" | tee -a "$W/logs/summary.txt"
  fi
  rm -rf "$ctx"
done
