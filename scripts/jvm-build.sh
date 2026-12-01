#!/bin/bash
# 사용: scripts/jvm-build.sh <app> — OR-Tools 서비스(ADR-0053)용 JVM 이미지. 원본 그대로인 복사본(pmart-backend-orig)에서 백엔드 방식(Jib, temurin 21) 그대로.
# jibBuildTar = 로컬 tar 만(레지스트리 업로드 없음). 이름은 로컬 환경 저장소 $(image <app>) 로 바꾸고, Jib 이 붙인 LAN 이름(pmart-<app>)은 지운다 —
# 실수로 LAN 저장소에 올리지 않기 위해서다.
. "$(dirname "$0")/common.sh"; need_versions
APP=${1:?앱 이름}; DIR=$(appdir $APP); mkdir -p "$W/logs" "$W/out"; LOG="$W/logs/$APP.jvm.log"
TAG=$(build_tag $APP); IMG=$(image $APP $TAG)
LOCAL=pmh-jvm/pmart-$APP:$TAG
docker run --rm --name pmh-jvm-$APP -v $VOL_WORK:/work -v $VOL_GRADLE:/root/.gradle -w /work/pmart-backend-orig $BUILDER \
  -c "bash ./gradlew --no-daemon --console=plain --no-configuration-cache --no-parallel -Dorg.gradle.jvmargs='-Xmx2g -XX:MaxMetaspaceSize=768m' $(gpath $APP):jibBuildTar -PcontainerRegistry=pmh-jvm -PimageTag=$TAG -PgitRevision=$BACKEND_SHA" > "$LOG" 2>&1
RC=$?; [ $RC -ne 0 ] && { echo "$(date '+%F %T') jvm $APP FAIL (logs/$(basename "$LOG"))" | tee -a "$W/logs/summary.txt"; exit $RC; }
OUT="$W/out/jvm-$APP"; rm -rf "$OUT"; mkdir -p "$OUT"
docker run --rm -v $VOL_WORK:/work -v "$(winpath "$OUT"):/o" --entrypoint sh alpine/git -c "cp /work/pmart-backend-orig/$DIR/build/jib-image.tar /o/" || exit 3
docker load -q -i "$(winpath "$OUT/jib-image.tar")" >/dev/null || { echo "$(date '+%F %T') jvm $APP FAIL 이미지 읽기(docker load)" | tee -a "$W/logs/summary.txt"; exit 5; }   # MSYS_NO_PATHCONV=1 이라 Windows 경로로(2026-12-01 — /d/… 를 docker.exe 가 못 찾아 JVM 2개가 줄 없이 실패하던 원인)
rm -rf "$OUT"
# 라벨은 Jib 이 넣은 revision 을 쓰고, 로컬 환경 표시만 덧붙인다
printf 'FROM %s\nLABEL pmart.config.revision=%s pmart.runtime=jvm\n' "$LOCAL" "$CONFIG_SHA" | docker build -q -t "$IMG" - >/dev/null || exit 4
docker rmi "$LOCAL" >/dev/null
set_tag $APP $TAG
echo "$(date '+%F %T') jvm $APP OK tag=$TAG" | tee -a "$W/logs/summary.txt"
