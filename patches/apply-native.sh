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

# 4) 클래스에 붙은 @Lazy 주입 → ObjectProvider (2026-11-28, checkout 실행에서 겪음)
#    @Transactional 로 이미 CGLIB 프록시가 되는 클래스를 @Lazy 로 또 주입하면 Native 에서 두 프록시 클래스 이름이 겹쳐
#    "CglibAopProxy$SerializableNoOp cannot be cast to Dispatcher" 로 기동 실패. ObjectProvider 도 호출할 때 꺼내므로 순환 의존을 끊는 뜻은 같다.
OP=org.springframework.beans.factory.ObjectProvider
lazy_fix() { # <파일> <바꿀 문자열> <새 문자열> ... — 이미 바뀌었으면 건너뛴다
  f=$1; shift; [ -f "$f" ] || die "파일 없음: $f"
  while [ $# -ge 2 ]; do
    if grep -qF "$1" "$f"; then sed -i "s#$1#$2#" "$f"; elif ! grep -qF "$2" "$f"; then die "기준 줄 없음($f): $1"; fi
    shift 2
  done
  echo "Lazy → ObjectProvider: $f"
}
lazy_fix services/mfc-inventory-service/src/main/java/com/pmart/mfc/inventory/application/SkuProjector.java   "private @Nullable SkuHandlingService handlings;" "private org.springframework.beans.factory.@Nullable ObjectProvider<SkuHandlingService> handlings;"   "@org.springframework.context.annotation.Lazy SkuHandlingService handlings" "$OP<SkuHandlingService> handlings"   "handlings.discontinue(" "handlings.getObject().discontinue("
lazy_fix services/cdc-inventory-service/src/main/java/com/pmart/cdc/inventory/application/DepartureService.java   "private final ReceiptService receipts;" "private final $OP<ReceiptService> receipts;"   "@org.springframework.context.annotation.Lazy ReceiptService receipts" "$OP<ReceiptService> receipts"   "receipts.applyPending(" "receipts.getObject().applyPending("
left=$(git grep -n 'annotation.Lazy\|@Lazy' -- 'services/*/src/main/*.java' 'libraries/*/src/main/*.java' 'platform-services/*/src/main/*.java' | grep -vE ':[0-9]+:[[:space:]]*(\*|//)' || true)
[ -z "$left" ] || { echo "$left" >&2; die "새 @Lazy 주입이 있다 — Native 에서 같은 오류가 나는지 보고 위 목록에 넣는다"; }

# 5) com.pmart 의 record 전부를 JSON 직렬화용으로 리플렉션 등록(2026-11-30, 로컬 업무 흐름 시험에서 겪음)
#    RequestIdempotency(common-messaging)가 처리 결과를 ObjectMapper 로 쓰고(resultType 으로 다시 읽는다) — 컨트롤러 응답 타입이 아닌
#    내부 record(예: approval ApprovalStore$ChangeRequestRow)는 AOT 가 몰라 Native 에서
#    "Record components not available for record class …" → 500. 서비스마다 찾지 않고 AOT 때 클래스패스의 record 를 모두 등록한다.
d=libraries/common-messaging/src/main
[ -d "$d/java/com/pmart/common/messaging" ] || die "폴더 없음: $d/java/com/pmart/common/messaging"
mkdir -p "$d/java/com/pmart/nativehints" "$d/resources/META-INF/spring"
cat > "$d/java/com/pmart/nativehints/PmartRecordBindingHints.java" <<'EOF'
package com.pmart.nativehints;

import org.springframework.aot.hint.BindingReflectionHintsRegistrar;
import org.springframework.aot.hint.RuntimeHints;
import org.springframework.aot.hint.RuntimeHintsRegistrar;
import org.springframework.context.annotation.ClassPathScanningCandidateComponentProvider;

/** [pmart-native 작업 복사본 전용] com.pmart 의 record 를 Jackson 직렬화·역직렬화용으로 등록한다(Native). */
public class PmartRecordBindingHints implements RuntimeHintsRegistrar {
  @Override
  public void registerHints(RuntimeHints hints, ClassLoader classLoader) {
    ClassPathScanningCandidateComponentProvider scanner = new ClassPathScanningCandidateComponentProvider(false);
    scanner.addIncludeFilter((reader, factory) -> "java.lang.Record".equals(reader.getClassMetadata().getSuperClassName()));
    BindingReflectionHintsRegistrar binding = new BindingReflectionHintsRegistrar();
    for (var candidate : scanner.findCandidateComponents("com.pmart")) {
      try {
        binding.registerReflectionHints(hints.reflection(), Class.forName(candidate.getBeanClassName(), false, classLoader));
      } catch (Throwable ignored) {
        // 클래스패스에 없는 의존을 가진 record 는 건너뛴다
      }
    }
    // Flyway 가 DB 연결 오류를 가릴 때 sqlExceptions 의 static isFlywaySpecificVersionOf 를 리플렉션으로 부른다 — 없으면 진짜 오류 대신
    // NoSuchMethodException 으로 죽는다(2026-11-30 볼륨을 지운 첫 기동에서 겪음)
    ClassPathScanningCandidateComponentProvider flyway = new ClassPathScanningCandidateComponentProvider(false);
    flyway.addIncludeFilter((reader, factory) -> true);
    for (var candidate : flyway.findCandidateComponents("org.flywaydb.core.internal.exception.sqlExceptions")) {
      hints.reflection().registerType(org.springframework.aot.hint.TypeReference.of(candidate.getBeanClassName()),
          org.springframework.aot.hint.MemberCategory.INVOKE_PUBLIC_METHODS, org.springframework.aot.hint.MemberCategory.INVOKE_DECLARED_METHODS);
    }
  }
}
EOF
f="$d/resources/META-INF/spring/aot.factories"
grep -q PmartRecordBindingHints "$f" 2>/dev/null || printf 'org.springframework.aot.hint.RuntimeHintsRegistrar=com.pmart.nativehints.PmartRecordBindingHints\n' >> "$f"
echo "record 힌트: $d/java/com/pmart/nativehints/PmartRecordBindingHints.java"

echo "apply-native: 완료 ($(git diff --stat | tail -1))"
