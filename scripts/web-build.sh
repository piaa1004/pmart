#!/bin/bash
# 백오피스 웹 컨테이너 이미지 — scripts/web-build.sh. docs/web-containers.md
# - 원본: <pmart-project>/pmart-clients 의 CLIENTS_REF(기본 HEAD — 예 CLIENTS_REF=f8b244c, 커밋한 것만, git archive — 저장소는 읽기만) + 백엔드 고정 커밋(versions.env BACKEND_SHA)의 contracts/openapi
# - 이미지: $IMAGE_REGISTRY/pmart-native-web:<clients 7자리>-b<백엔드 7자리>-w<webs 해시>, 태그는 runtime/images.env 의 web. push 는 scripts/push.sh(요청할 때만)
. "$(dirname "$0")/common.sh"; need_versions
PROJ=$(cd "$W/.." && pwd)
C="${PMART_CLIENTS_DIR:-$PROJ/pmart-clients}"
[ -d "$C/.git" ] || { echo "없다: $C"; exit 1; }
CR="${CLIENTS_REF:-HEAD}"; ref=$(git -C "$C" rev-parse --short=7 "$CR^{commit}") || exit 1
# 태그에 webs/ 내용 해시(-w) — nginx 설정·Dockerfile 만 바뀌어도 새 태그(같은 태그를 덮어쓰지 않는다)
wh=$(cd "$W/webs" && find . -type f | sort | xargs cat | sha1sum | cut -c1-7); tag="$ref-b${BACKEND_SHA:0:7}-w$wh"
[ -z "$(git -C "$C" status --porcelain -- web tools/web-tools package.json package-lock.json)" ] || echo "참고: $C 에 커밋하지 않은 변경 — 이미지에는 $CR($ref)만"
ctx="$W/out/web-build"; rm -rf "$ctx"; mkdir -p "$ctx/src" "$ctx/contracts"
git -C "$C" archive "$CR" web tools/web-tools package.json package-lock.json contracts.lock | tar -x -C "$ctx/src"
git -C "${BACKEND_DIR:?.env 에 BACKEND_DIR}" archive "$BACKEND_SHA" contracts/openapi | tar -x -C "$ctx/contracts" --strip-components=2
cp -r "$W/webs/." "$ctx/"   # Dockerfile·default.conf·pmart/(TLS·자리 바꾸기·보안 헤더)·swagger-initializer.js
img="$IMAGE_REGISTRY/pmart-native-web:$tag"; t0=$(date +%s)
if docker build -q --build-arg CONTRACTS_SHA=$BACKEND_SHA --build-arg CLIENTS_REF=$ref -t "$img" "$ctx" >/dev/null; then
  set_tag web $tag
  echo "$(date '+%F %T') web OK $(( $(date +%s) - t0 ))s tag=$tag size=$(docker image inspect -f '{{.Size}}' "$img" | awk '{printf "%dMB", $1/1048576}')" | tee -a "$W/logs/summary.txt"
else
  echo "$(date '+%F %T') web FAIL(docker build -t $img — 자세히는 -q 빼고 다시)" | tee -a "$W/logs/summary.txt"
fi
