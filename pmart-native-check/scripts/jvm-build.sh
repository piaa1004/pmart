#!/bin/bash
# 수정 없는 복사본(pmart-backend-orig = 원본 HEAD 그대로)에서 빌드. 사용: jvm-build.sh <app> — 현재 저장소 방식(Jib, eclipse-temurin:21-jdk). jibBuildTar = 로컬 tar 만(레지스트리 업로드 없음) → docker load → pmn/<app>:jvm
. "$(dirname "$0")/common.sh"; APP=$1; DIR=$(appdir $APP); LOG="$W/logs/$APP.jvm.log"
MSYS_NO_PATHCONV=1 docker run --rm --name pmn-jvm-$APP -v pmn-work:/work -v pmn-gradle:/root/.gradle -w /work/pmart-backend-orig pmn/builder:25 \
  -c "bash ./gradlew --no-daemon --console=plain --no-configuration-cache --no-parallel -Dorg.gradle.jvmargs='-Xmx2g -XX:MaxMetaspaceSize=768m' $(gpath $APP):jibBuildTar -PcontainerRegistry=pmn-jvm -PimageTag=jvm" > "$LOG" 2>&1
RC=$?; [ $RC -ne 0 ] && { echo "$(date +%T) jvm $APP FAIL" | tee -a "$W/logs/summary.txt"; exit $RC; }
OUT="$W/out/jvm-$APP"; mkdir -p "$OUT"
MSYS_NO_PATHCONV=1 docker run --rm -v pmn-work:/work -v "$(cygpath -w "$OUT"):/o" --entrypoint sh alpine/git -c "cp /work/pmart-backend-orig/$DIR/build/jib-image.tar /o/"
docker load -q -i "$OUT/jib-image.tar" >/dev/null && rm -rf "$OUT"
docker tag pmn-jvm/pmart-$APP:jvm pmn/$APP:jvm && docker rmi pmn-jvm/pmart-$APP:jvm >/dev/null
echo "$(date +%T) jvm $APP OK" | tee -a "$W/logs/summary.txt"
