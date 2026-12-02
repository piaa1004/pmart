#!/bin/bash
# 백오피스 웹 컨테이너 이미지 — scripts/web-build.sh. docs/web-containers.md
# - 원본: <pmart-project>/pmart-clients 의 지금 HEAD(커밋한 것만, git archive — 저장소는 읽기만) + 백엔드 고정 커밋(versions.env BACKEND_SHA)의 contracts/openapi
# - 이미지: $IMAGE_REGISTRY/pmart-native-web:<clients 7자리>-b<백엔드 7자리>, 태그는 runtime/images.env 의 web. push 는 scripts/push.sh(요청할 때만)
. "$(dirname "$0")/common.sh"; need_versions
PROJ=$(cd "$W/.." && { pwd -W 2>/dev/null || pwd; })   # C:/… — common.sh 가 MSYS_NO_PATHCONV=1 이라 Windows git 은 /c/… 를 못 읽는다
C="${PMART_CLIENTS_DIR:-$PROJ/pmart-clients}"
[ -d "$C/.git" ] || { echo "없다: $C"; exit 1; }
ref=$(git -C "$C" rev-parse --short=7 HEAD) || exit 1; tag="$ref-b${BACKEND_SHA:0:7}"
[ -z "$(git -C "$C" status --porcelain -- web tools/web-tools package.json package-lock.json)" ] || echo "참고: $C 에 커밋하지 않은 변경 — 이미지에는 HEAD($ref)만"
ctx="$W/out/web-build"; rm -rf "$ctx"; mkdir -p "$ctx/src" "$ctx/contracts"
git -C "$C" archive HEAD web tools/web-tools package.json package-lock.json contracts.lock | tar -x -C "$ctx/src"
git -C "${BACKEND_DIR:?.env 에 BACKEND_DIR}" archive "$BACKEND_SHA" contracts/openapi | tar -x -C "$ctx/contracts" --strip-components=2
cp "$W/webs/Dockerfile" "$W/webs/default.conf" "$ctx/"
img="$IMAGE_REGISTRY/pmart-native-web:$tag"; t0=$(date +%s)
if docker build -q --build-arg CONTRACTS_SHA=$BACKEND_SHA --build-arg CLIENTS_REF=$ref -t "$img" "$(winpath "$ctx")" >/dev/null; then
  set_tag web $tag
  echo "$(date '+%F %T') web OK $(( $(date +%s) - t0 ))s tag=$tag size=$(docker image inspect -f '{{.Size}}' "$img" | awk '{printf "%dMB", $1/1048576}')" | tee -a "$W/logs/summary.txt"
else
  echo "$(date '+%F %T') web FAIL(docker build -t $img — 자세히는 -q 빼고 다시)" | tee -a "$W/logs/summary.txt"
fi
