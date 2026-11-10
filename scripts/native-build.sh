#!/bin/bash
# 사용: native-build.sh <app>  — GraalVM 25 + musl 정적 링크 → FROM scratch 이미지 pmn/<app>:native (로컬 전용, 업로드 없음)
# AOT 는 빌드 시점에 local 프로필 설정을 config-server(netns 의 localhost:8888)에서 읽는다
. "$(dirname "$0")/common.sh"; APP=$1; DIR=$(appdir $APP); LOG="$W/logs/$APP.native${LOGTAG:+.$LOGTAG}.log"
EXTRA="--static --libc=musl $(cat "$W/scripts/native-args/$APP.args" 2>/dev/null)"
NET=""; [ "$APP" != config-server ] && NET="--network container:pmart-native-netns-1"
S=$(date +%s)
MSYS_NO_PATHCONV=1 docker run --rm --name pmn-build-$APP $NET ${MEMLIMIT:+--memory=$MEMLIMIT --memory-swap=$MEMLIMIT} -e NATIVE_EXTRA_ARGS="$EXTRA" -e AOT_REFRESH="$(cat "$W/scripts/native-args/$APP.refresh" 2>/dev/null || echo false)" -e NATIVE_XMX="${XMX_OVERRIDE:-$(cat "$W/scripts/native-args/$APP.xmx" 2>/dev/null || echo 10g)}" \
  -v pmn-work:/work -v pmn-gradle:/root/.gradle -w /work/pmart-backend pmn/builder:25 \
  -c "bash ./gradlew --no-daemon --console=plain --no-configuration-cache --no-parallel -Dorg.gradle.jvmargs='-Xmx2g -XX:MaxMetaspaceSize=768m' $(gpath $APP):nativeCompile" > "$LOG" 2>&1
RC=$?; T=$(( $(date +%s)-S ))
if [ $RC -ne 0 ]; then echo "$(date +%T) native $APP FAIL ${T}s" | tee -a "$W/logs/summary.txt"; exit $RC; fi
OUT="$W/out/$APP"; rm -rf "$OUT"; mkdir -p "$OUT"
MSYS_NO_PATHCONV=1 docker run --rm -v pmn-work:/work -v "$(cygpath -w "$OUT"):/out" --entrypoint sh alpine/git -c "cp /work/pmart-backend/$DIR/build/native/nativeCompile/$APP /out/ && chmod 755 /out/$APP" || exit 3
docker build -q -t pmn/$APP:native --build-arg APP=$APP -f "$W/runtime/Dockerfile.native" "$OUT" >/dev/null || exit 4
SZ=$(stat -c %s "$OUT/$APP"); rm -rf "$OUT"
RSS=$(grep -oE 'Peak RSS: [0-9.]+GB' "$LOG" | tail -1)
echo "$(date +%T) native $APP OK ${T}s binary=$((SZ/1048576))MB $RSS" | tee -a "$W/logs/summary.txt"
