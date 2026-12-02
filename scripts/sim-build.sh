#!/bin/bash
# 시뮬레이터 컨테이너 이미지 — scripts/sim-build.sh [mfc|cdc|rider ...] (기본 셋 다). docs/simulator-containers.md
# - 원본: <pmart-project>/pmart-<이름>-simulation 의 지금 HEAD(커밋한 것만 — git archive, 작업 트리 변경은 안 들어감). 저장소는 읽기만
# - 이미지: $IMAGE_REGISTRY/pmart-native-sim-<이름>:<시뮬레이터 커밋 7자리>, 태그는 runtime/images.env 의 sim-<이름>. push 는 scripts/push.sh(요청할 때만)
. "$(dirname "$0")/common.sh"
PROJ=$(cd "$W/.." && { pwd -W 2>/dev/null || pwd; })   # C:/… — common.sh 가 MSYS_NO_PATHCONV=1 이라 Windows git 은 /c/… 를 못 읽는다
for s in ${@:-mfc cdc rider}; do
  src="$PROJ/pmart-$s-simulation"
  [ -d "$src/.git" ] || { echo "없다: $src"; exit 1; }
  ref=$(git -C "$src" rev-parse --short=7 HEAD) || exit 1
  [ -z "$(git -C "$src" status --porcelain)" ] || echo "참고: $src 에 커밋하지 않은 변경 — 이미지에는 HEAD($ref)만 들어간다"
  ctx="$W/out/sim-build/$s"; rm -rf "$ctx"; mkdir -p "$ctx/src"
  git -C "$src" archive HEAD | tar -x -C "$ctx/src"
  cp "$W/simulators/Dockerfile" "$W/simulators/entrypoint.sh" "$ctx/"
  img="$IMAGE_REGISTRY/pmart-native-sim-$s:$ref"
  t0=$(date +%s)
  if docker build -q --build-arg SIM_NAME=$s --build-arg SIM_REF=$ref -t "$img" "$(winpath "$ctx")" >/dev/null; then
    set_tag sim-$s $ref
    echo "$(date '+%F %T') sim $s OK $(( $(date +%s) - t0 ))s tag=$ref size=$(docker image inspect -f '{{.Size}}' "$img" | awk '{printf "%dMB", $1/1048576}')" | tee -a "$W/logs/summary.txt"
  else
    echo "$(date '+%F %T') sim $s FAIL" | tee -a "$W/logs/summary.txt"
  fi
  rm -rf "$ctx"
done
