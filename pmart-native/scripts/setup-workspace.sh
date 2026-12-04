#!/bin/bash
# 빌드 PC 전용: 고정 커밋(runtime/versions.env)의 백엔드를 Docker 볼륨에 복사하고 Native 설정을 넣는다.
# - pmart-backend      : Native 용(apply-native.sh 적용)
# - pmart-backend-orig : JVM 용(원본 그대로) — OR-Tools 서비스(ADR-0053)
# 원본은 읽기 전용으로만 마운트한다. 복사본은 git remote 를 지워 푸시할 수 없다. 원본의 build/jib-image.digest(LAN 배포)를 건드리지 않는다.
set -euo pipefail
. "$(dirname "$0")/common.sh"; need_versions
# 한 저장소(2026-12-04): 저장소 루트를 읽기 전용으로 붙이고, 고정 커밋의 pmart-backend 폴더(합치기 전 커밋이면 루트)를 꺼내
# 작업 복사본마다 새 git 저장소(커밋 1개)로 만든다 — apply-native.sh 가 git grep·git diff 를 쓴다. 원격이 없어 푸시할 수 없다.
B=$BACKEND_DIR; BTOP=$(src_top "$B"); BT=$(src_tree "$B" "$BACKEND_SHA") || { echo "백엔드 고정 커밋이 없다: $BACKEND_SHA" >&2; exit 1; }
docker volume create $VOL_WORK >/dev/null; docker volume create $VOL_GRADLE >/dev/null
docker run --rm --entrypoint sh -v "$BTOP:/src:ro" -v "$W/patches:/patches:ro" -v $VOL_WORK:/work alpine/git -c "
set -e; git config --global --add safe.directory '*'
cd /work; rm -rf pmart-backend pmart-backend-orig
for d in pmart-backend pmart-backend-orig; do
  mkdir \$d && git -C /src archive $BT | tar -x -C \$d
  git -C \$d init -q && git -C \$d add -A && git -C \$d -c user.name=pmart-native -c user.email=pmart-native@localhost commit -q -m 'pmart-backend ${BACKEND_SHA:0:9}'
done
cd pmart-backend && sh /patches/apply-native.sh
echo \"HEAD: \$(git log --oneline -1)\""
