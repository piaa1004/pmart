#!/bin/sh
# 작업 복사본(Docker 볼륨 안 pmart-backend)에 Native 빌드 설정을 넣는다. 원본 저장소에는 쓰지 않는다.
# pmart-native-check 의 patches/01·02 를 diff 대신 "기준 줄을 찾아 넣기"로 바꿨다 — 백엔드 build-logic 이 바뀌어도 기준 줄만 있으면 된다.
# 사용(alpine/git 컨테이너 안, 현재 폴더 = 작업 복사본): sh /patches/apply-native.sh
set -eu
NBT_VERSION="${NBT_VERSION:-0.11.5}" # GraalVM Native Build Tools — check 에서 Gradle 9.4·Boot 4.0 과 확인된 판

die() { echo "apply-native: $*" >&2; exit 1; }

# 1) build-logic classpath 에 Native Build Tools 플러그인
f=build-logic/build.gradle.kts
grep -q 'implementation(libs.plugin.jib)' "$f" || die "기준 줄 implementation(libs.plugin.jib) 없음: $f"
if ! grep -q native-gradle-plugin "$f"; then
  awk -v v="$NBT_VERSION" '{print} /implementation\(libs\.plugin\.jib\)/ && !d {match($0,/^ */); printf "%simplementation(\"org.graalvm.buildtools:native-gradle-plugin:%s\")\n", substr($0,1,RLENGTH), v; d=1}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
fi

# 2) 앱 convention plugin 두 개에 플러그인 적용 + 설정 블록
for f in build-logic/src/main/kotlin/pmart.spring-service.gradle.kts build-logic/src/main/kotlin/pmart.spring-gateway.gradle.kts; do
  [ -f "$f" ] || die "파일 없음: $f"
  grep -q 'id("org.springframework.boot")' "$f" || die "기준 줄 id(\"org.springframework.boot\") 없음: $f"
  grep -q 'org.graalvm.buildtools.native' "$f" && continue
  awk '{print} /id\("org\.springframework\.boot"\)/ && !d {match($0,/^ */); printf "%sid(\"org.graalvm.buildtools.native\")\n", substr($0,1,RLENGTH); d=1}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  cat >> "$f" <<'EOF'

// ---- [pmart-native 작업 복사본 전용] GraalVM Native Image ----
graalvmNative {
    toolchainDetection.set(false) // 빌더 컨테이너의 GraalVM 25 사용
    binaries.named("main") {
        imageName.set(project.name)
        buildArgs.addAll("-H:+ReportExceptionStackTraces", "--no-fallback")
        jvmArgs.add("-Xmx" + (System.getenv("NATIVE_XMX") ?: "10g"))
        System.getenv("NATIVE_EXTRA_ARGS")?.split(" ")?.filter { it.isNotBlank() }?.let { buildArgs.addAll(it) }
    }
}
// AOT 는 빌드 시점에 프로필·조건을 굳힌다: local 프로필 + 떠 있는 config-server(netns 의 localhost:8888)
tasks.named<org.springframework.boot.gradle.tasks.aot.ProcessAot>("processAot") {
    args("--spring.profiles.active=" + (System.getenv("AOT_PROFILE") ?: "local"), "--spring.cloud.refresh.enabled=false")
    System.getenv("AOT_EXTRA_ARGS")?.split(" ")?.filter { it.isNotBlank() }?.let { args(it) }
}
EOF
done

# 3) @RefreshScope 제거 — Native 미지원(켜면 AOT 실패, 끄면 기동 실패 "No Scope registered for scope name 'refresh'")
#    대신 ADR-0033 실행 중 설정 갱신은 안 되고 재시작으로 반영된다. 지운 파일을 출력한다.
for j in $(git grep -l '^@RefreshScope$' -- 'services/*.java' 'libraries/*.java' 'platform-services/*.java' | grep -v /test/ || true); do
  sed -i '/^@RefreshScope$/d; /^import org\.springframework\.cloud\.context\.config\.annotation\.RefreshScope;$/d' "$j"
  echo "RefreshScope 제거: $j"
done
# 남은 것 확인 — 주석(* · //, Javadoc 의 {@code @RefreshScope})은 빼고 본다
left=$(git grep -n 'RefreshScope' -- 'services/*/src/main/*.java' 'libraries/*/src/main/*.java' 'platform-services/*/src/main/*.java' | grep -vE ':[0-9]+:[[:space:]]*(\*|//)' || true)
[ -z "$left" ] || { echo "$left" >&2; die "줄 맨 앞이 아닌 RefreshScope 가 남았다 — 손으로 확인"; }

echo "apply-native: 완료 ($(git diff --stat | tail -1))"
