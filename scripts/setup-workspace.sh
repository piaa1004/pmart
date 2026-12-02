#!/bin/bash
# 빌드 PC 전용: 고정 커밋(runtime/versions.env)의 백엔드를 Docker 볼륨에 복사하고 Native 설정을 넣는다.
# - pmart-backend      : Native 용(apply-native.sh 적용)
# - pmart-backend-orig : JVM 용(원본 그대로) — OR-Tools 서비스(ADR-0053)
# 원본은 읽기 전용으로만 마운트한다. 복사본은 git remote 를 지워 푸시할 수 없다. 원본의 build/jib-image.digest(LAN 배포)를 건드리지 않는다.
set -euo pipefail
. "$(dirname "$0")/common.sh"; need_versions
B=${BACKEND_DIR:?".env 에 BACKEND_DIR"}
docker volume create $VOL_WORK >/dev/null; docker volume create $VOL_GRADLE >/dev/null
docker run --rm --entrypoint sh -v "$(winpath "$B"):/src:ro" -v "$WW/patches:/patches:ro" -v $VOL_WORK:/work alpine/git -c "
set -e; git config --global --add safe.directory '*'
cd /work; rm -rf pmart-backend pmart-backend-orig
for d in pmart-backend pmart-backend-orig; do
  git clone -q --no-checkout /src \$d && git -C \$d checkout -q $BACKEND_SHA && git -C \$d remote remove origin
done
cd pmart-backend && sh /patches/apply-native.sh
echo \"HEAD: \$(git log --oneline -1)\""
