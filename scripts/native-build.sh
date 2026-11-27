#!/bin/bash
# 사용: scripts/native-build.sh <app> — GraalVM 25 + musl 정적 링크 → FROM scratch 이미지 $(image <app>) (로컬만, 푸시는 push.sh)
# AOT 는 빌드 시점에 local 프로필 설정을 config-server(netns 의 localhost:8888)에서 읽는다 → 먼저 build-all.sh 가 띄운다(config-server 자신은 예외)
# 환경: MEMLIMIT(빌드 컨테이너 상한, 기본 14g·스왑 없음), XMX_OVERRIDE(native-image 힙), LOGTAG
. "$(dirname "$0")/common.sh"; need_versions
APP=${1:?앱 이름}; DIR=$(appdir $APP); mkdir -p "$W/logs" "$W/out"; LOG="$W/logs/$APP.native${LOGTAG:+.$LOGTAG}.log"
is_skipped $APP && { echo "$APP: 집 환경에서 만들지 않는다(eureka·mail-provisioner)"; exit 2; }
is_jvm $APP && { echo "$APP: OR-Tools 의존 → Native 금지(ADR-0053). scripts/jvm-build.sh 를 쓴다"; exit 2; }
MEM=${MEMLIMIT:-14g}
EXTRA="--static --libc=musl $(cat "$W/scripts/native-args/$APP.args" 2>/dev/null || true)"
NET=""; [ "$APP" != config-server ] && NET="--network container:$NETNS"
S=$(date +%s)
docker run --rm --name pmh-build-$APP $NET --memory=$MEM --memory-swap=$MEM \
  -e NATIVE_EXTRA_ARGS="$EXTRA" -e NATIVE_XMX="${XMX_OVERRIDE:-$(cat "$W/scripts/native-args/$APP.xmx" 2>/dev/null || echo 10g)}" \
  -v $VOL_WORK:/work -v $VOL_GRADLE:/root/.gradle -w /work/pmart-backend $BUILDER \
  -c "bash ./gradlew --no-daemon --console=plain --no-configuration-cache --no-parallel -Dorg.gradle.jvmargs='-Xmx2g -XX:MaxMetaspaceSize=768m' $(gpath $APP):nativeCompile" > "$LOG" 2>&1
RC=$?; T=$(( $(date +%s)-S ))
if [ $RC -ne 0 ]; then echo "$(date '+%F %T') native $APP FAIL rc=$RC ${T}s (logs/$(basename "$LOG"))" | tee -a "$W/logs/summary.txt"; exit $RC; fi
OUT="$W/out/$APP"; rm -rf "$OUT"; mkdir -p "$OUT"
docker run --rm -v $VOL_WORK:/work -v "$(winpath "$OUT"):/out" --entrypoint sh alpine/git -c "cp /work/pmart-backend/$DIR/build/native/nativeCompile/$APP /out/ && chmod 755 /out/$APP" || exit 3
docker build -q -t "$(image $APP)" --build-arg APP=$APP \
  --label org.opencontainers.image.title=$APP --label org.opencontainers.image.revision=$BACKEND_SHA \
  --label pmart.config.revision=$CONFIG_SHA --label pmart.runtime=native \
  -f "$W/runtime/Dockerfile.native" "$OUT" >/dev/null || exit 4
SZ=$(stat -c %s "$OUT/$APP"); rm -rf "$OUT"
RSS=$(grep -oE 'Peak RSS: [0-9.]+GB' "$LOG" | tail -1)
echo "$(date '+%F %T') native $APP OK ${T}s binary=$((SZ/1048576))MB $RSS" | tee -a "$W/logs/summary.txt"
