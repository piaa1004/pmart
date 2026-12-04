#!/bin/bash
# 사용: scripts/native-build.sh <app> — GraalVM 25 → 이미지 pmart-native-<app>:$(build_tag <app>) (로컬만, 푸시는 push.sh). 성공하면 runtime/images.env 의 그 앱 태그를 바꾼다
# 링크: 기본 musl 완전 정적 → scratch(check 검증 방식, 2026-11-27 결정). 정적이 안 되는 앱만
#       scripts/native-args/<app>.dynamic 을 두거나 LINK=dynamic 으로 glibc 동적 → Distroless cc(기획 §4).
# 실행 이미지는 결과 실행 파일을 보고 고른다(NEEDED 없음 = 정적 = scratch).
# AOT 는 빌드 시점에 local 프로필 설정을 config-server(netns 의 localhost:8888)에서 읽는다 → 먼저 build-all.sh 가 띄운다(config-server 자신은 예외)
# AOT 프로필 기본 local,home(2026-11-28) — config-home/<앱>-home.yml 의 기능 조건이 이미지에 들어간다. 그 전 이미지는 local 만으로 빌드했다
# 환경: MEMLIMIT(빌드 컨테이너 상한, 기본 14g·스왑 없음), XMX_OVERRIDE(native-image 힙), LOGTAG
. "$(dirname "$0")/common.sh"; need_versions
APP=${1:?앱 이름}; DIR=$(appdir $APP); mkdir -p "$W/logs" "$W/out"; LOG="$W/logs/$APP.native${LOGTAG:+.$LOGTAG}.log"
is_skipped $APP && { echo "$APP: 로컬 환경에서 만들지 않는다(eureka·mail-provisioner)"; exit 2; }
is_jvm $APP && { echo "$APP: OR-Tools 의존 → Native 금지(ADR-0053). scripts/jvm-build.sh 를 쓴다"; exit 2; }
# 메모리 한도: 기본 14g(예전 8코어 빌드 VM). 2026-12-04 c3-highcpu-22(43GB)에서 search-service 가 14g 를 넘어 OOM(137) — 22스레드라 더 쓴다.
#   그래서 VM 메모리가 40GB 넘으면 30g. 직접 정하려면 MEMLIMIT=
MEM=${MEMLIMIT:-$(awk '/MemTotal/{print ($2>40000000)?"30g":"14g"}' /proc/meminfo 2>/dev/null || echo 14g)}
LINK=${LINK:-$([ -f "$W/scripts/native-args/$APP.dynamic" ] && echo dynamic || echo static)}
EXTRA="$(cat "$W/scripts/native-args/$APP.args" 2>/dev/null || true)"; PRE=""
[ "$LINK" = static ] && { EXTRA="--static --libc=musl $EXTRA"; PRE='PATH=$MUSL_BIN:$PATH '; }
# 앱별 추가 Native 설정(AOT 가 못 잡는 리플렉션·프록시 등): native-config/<app>/reachability-metadata.json — 백엔드는 고치지 않는다
[ -d "$W/native-config/$APP" ] && EXTRA="$EXTRA -H:ConfigurationFileDirectories=/native-config/$APP"
TAG=$(build_tag $APP); IMG=$(image $APP $TAG)
NET=""; [ "$APP" != config-server ] && NET="--network container:$NETNS"
S=$(date +%s)
docker run --rm --name pmh-build-$APP $NET --memory=$MEM --memory-swap=$MEM \
  -e NATIVE_EXTRA_ARGS="$EXTRA" -e AOT_PROFILE="${AOT_PROFILE:-$(cat "$W/scripts/native-args/$APP.aot-profile" 2>/dev/null || echo local,home)}" -e AOT_EXTRA_ARGS="${AOT_EXTRA_ARGS:-$(cat "$W/scripts/native-args/$APP.aot-args" 2>/dev/null || true)}" -e NATIVE_XMX="${XMX_OVERRIDE:-$(cat "$W/scripts/native-args/$APP.xmx" 2>/dev/null || echo 10g)}" \
  -v $VOL_WORK:/work -v $VOL_GRADLE:/root/.gradle -v "$W/native-config:/native-config:ro" -w /work/pmart-backend $BUILDER \
  -c "${PRE}bash ./gradlew --no-daemon --console=plain --no-configuration-cache --no-parallel -Dorg.gradle.jvmargs='-Xmx2g -XX:MaxMetaspaceSize=768m' $(gpath $APP):nativeCompile" > "$LOG" 2>&1
RC=$?; T=$(( $(date +%s)-S ))
if [ $RC -ne 0 ]; then echo "$(date '+%F %T') native $APP FAIL rc=$RC ${T}s (logs/$(basename "$LOG"))" | tee -a "$W/logs/summary.txt"; exit $RC; fi
OUT="$W/out/$APP"; rm -rf "$OUT"; mkdir -p "$OUT"
# 꺼내면서 실행 이미지를 고른다: 정적(NEEDED 없음) → scratch. 동적 → distroless cc-debian12(+libz)에 있는 라이브러리만 쓰는지, glibc 판이 2.36 이하인지 본다
docker run --rm -v $VOL_WORK:/work -v "$OUT:/out" $BUILDER -c '
  set -e; B=/work/pmart-backend/'"$DIR"'/build/native/nativeCompile/'"$APP"'
  libs=$(objdump -p "$B" | awk "/NEEDED/{print \$2}")
  mkdir -p /out/lib
  if [ -z "$libs" ]; then echo "libs: 없음(정적) → scratch"; echo scratch > /out/.base; cp "$B" /out/ && chmod 755 /out/'"$APP"'; exit 0; fi
  echo distroless > /out/.base
  # GraalVM 이 실행 파일 옆에 만든 JDK 공유 라이브러리(AWT 의 libawt·libjavajpeg 등 — 실행 중 dlopen). 실행 파일과 같은 폴더(/)에 둔다(2026-11-30)
  #   libawt_xawt.so(X11 화면용)는 넣지 않는다 — 서버는 headless 라 libawt_headless 를 쓴다. libfontmanager 의 libfreetype 은 Dockerfile.distroless 가 debian12 에서
  for so in $(dirname "$B")/*.so; do [ -f "$so" ] || continue; case "$(basename "$so")" in libawt_xawt.so) continue;; esac; cp "$so" /out/lib/; libs="$libs
$(objdump -p "$so" | awk "/NEEDED/{print \$2}")"; done
  echo "옆 라이브러리: $(ls /out/lib | tr "
" " ")"
  libs=$(echo "$libs" | grep -v "^$" | grep -vxF -f <(ls /out/lib) | sort -u)
  bad=$(echo "$libs" | grep -vE "^(libc|libm|libpthread|libdl|librt|libz|libgcc_s|libstdc\+\+|ld-linux-x86-64|libfreetype)\.so" || true)
  glibc=$(objdump -T "$B" | grep -oE "GLIBC_[0-9]+\.[0-9]+" | sort -uV | tail -1)
  echo "libs: $(echo $libs) / max $glibc"
  [ -z "$bad" ] || { echo "실행 이미지에 없는 라이브러리: $bad" >&2; exit 5; }
  printf "%s\n%s\n" "$glibc" GLIBC_2.36 | sort -CV || { echo "glibc 판이 debian12(2.36)보다 높다: $glibc" >&2; exit 6; }
  cp "$B" /out/ && chmod 755 /out/'"$APP" >> "$LOG" 2>&1 || { echo "$(date '+%F %T') native $APP FAIL 라이브러리 검사 (logs/$(basename "$LOG"))" | tee -a "$W/logs/summary.txt"; exit 3; }
BASE=$(cat "$OUT/.base"); rm -f "$OUT/.base"
docker build -q -t "$IMG" --build-arg APP=$APP \
  --label org.opencontainers.image.title=$APP --label org.opencontainers.image.revision=$BACKEND_SHA \
  --label pmart.config.revision=$CONFIG_SHA --label pmart.runtime=native --label pmart.native.base=$BASE --label pmart.native.inputs=${TAG##*-n} \
  -f "$W/runtime/Dockerfile.$BASE" "$OUT" >/dev/null || exit 4
SZ=$(stat -c %s "$OUT/$APP"); rm -rf "$OUT"
RSS=$(grep -oE 'Peak RSS: [0-9.]+GB' "$LOG" | tail -1)
set_tag $APP $TAG
echo "$(date '+%F %T') native $APP OK ${T}s $LINK→$BASE binary=$((SZ/1048576))MB $RSS tag=$TAG" | tee -a "$W/logs/summary.txt"
