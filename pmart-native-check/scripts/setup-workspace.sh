#!/bin/bash
# 작업 복사본 준비(원본 저장소는 읽기 전용으로만 마운트). 원본 HEAD 를 Docker 볼륨에 clone → git remote 삭제 → 패치 적용
# 사용: scripts/setup-workspace.sh  (원본 경로를 바꾸려면 BACKEND=... )
. "$(dirname "$0")/common.sh"
BACKEND=${BACKEND:-"$W/../pmart-backend"}
docker volume create pmn-work >/dev/null; docker volume create pmn-gradle >/dev/null
MSYS_NO_PATHCONV=1 docker run --rm --entrypoint sh -v "$(cygpath -w "$BACKEND"):/src:ro" -v "$WW:/nc:ro" -v pmn-work:/work alpine/git -c '
set -e; git config --global --add safe.directory "*"
cd /work; rm -rf pmart-backend pmart-backend-orig native-config
git clone -q /src pmart-backend && git -C pmart-backend remote remove origin          # 네이티브용(패치 적용)
git clone -q /src pmart-backend-orig && git -C pmart-backend-orig remote remove origin # JVM 비교용(원본 그대로)
cd pmart-backend && git apply /nc/patches/01-build-logic-native.diff && git apply /nc/patches/02-remove-refreshscope.diff
mkdir -p deploy/lan/.config-repo && cp -r /nc/runtime/pmart-config/. deploy/lan/.config-repo/
mkdir -p /work/native-config && cp -r /nc/native-config/. /work/native-config/
echo "HEAD: $(git log --oneline -1)"; git diff --stat | tail -1'
