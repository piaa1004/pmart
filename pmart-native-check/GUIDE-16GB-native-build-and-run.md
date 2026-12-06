# PMart 백엔드 — 메모리 16GB PC 에서 GraalVM 네이티브 이미지 빌드 & Docker Compose profile 로 실행하기

작성 2026-11-07 · 기준 커밋 `pmart-backend 3b97707` · 검증 PC: Windows 11 Pro, Docker Desktop 4.93(엔진 29.8.1, WSL2), 12 CPU
이 문서의 모든 수치는 실제로 실행해서 잰 값이다(추정치는 "추정"이라고 표시).

---

## 목차
0. [요약](#0-요약)
1. [원칙과 범위 (반드시 지킬 것)](#1-원칙과-범위-반드시-지킬-것)
2. [16GB PC 사전 준비](#2-16gb-pc-사전-준비)
3. [폴더 구성과 각 파일의 역할](#3-폴더-구성과-각-파일의-역할)
4. [작업 복사본 준비 (원본 저장소 무수정)](#4-작업-복사본-준비-원본-저장소-무수정)
5. [빌더 이미지](#5-빌더-이미지)
6. [네이티브 전환을 위해 바꾼 것 (빌드 설정·코드)](#6-네이티브-전환을-위해-바꾼-것-빌드-설정코드)
7. [앱별 예외 처리 (config-server · eureka-server · 빌드 힙)](#7-앱별-예외-처리)
8. [네이티브 빌드 절차 (16GB PC)](#8-네이티브-빌드-절차-16gb-pc)
9. [FROM scratch 런타임 이미지](#9-from-scratch-런타임-이미지)
10. [Docker Compose 실행 구조](#10-docker-compose-실행-구조)
11. [profile 목록·구성·실측 메모리](#11-profile-목록구성실측-메모리)
12. [실행·전환·중지 명령](#12-실행전환중지-명령)
13. [점검 (헬스·로그·메모리)](#13-점검-헬스로그메모리)
14. [(선택) JVM 이미지와 비교](#14-선택-jvm-이미지와-비교)
15. [실측 결과 전체](#15-실측-결과-전체)
16. [문제 해결 — 실제로 겪은 오류와 해결 전부](#16-문제-해결--실제로-겪은-오류와-해결-전부)
17. [한계와 주의사항](#17-한계와-주의사항)
18. [백엔드 코드가 바뀌었을 때](#18-백엔드-코드가-바뀌었을-때)
19. [정리(삭제)](#19-정리삭제)
부록 A. [스크립트·설정 파일 전문](#부록-a-스크립트설정-파일-전문)

---

## 0. 요약

| 질문 | 답 (실측) |
|---|---|
| 16GB PC 에서 네이티브 이미지를 빌드할 수 있나? | **가능.** 빌드 컨테이너를 12GB 로 제한해 36개 앱 모두 성공(가장 무거운 앱 컨테이너 최대 11.58GB). 단 Docker VM 에 13GB 를 주고 빌드 중에는 다른 작업을 모두 꺼야 한다 |
| 빌드 시간 | 앱당 3.5~5.8분, 36개 전체 약 3시간(한 번에 하나씩) |
| 16GB PC 에서 실행할 수 있나? | **가능.** 주문 흐름 전체(`claim`) 4.0GB, 전체(`all`) 6.2~9.6GB(Docker VM 사용 7.5GB) |
| 이미지 크기 | 앱당 압축 317MB(JVM) → 84MB(네이티브), -73% |
| 실행 메모리 | `claim` 18개 앱 7.5GB(JVM) → 2.6GB(네이티브), -65% |
| 기동 시간 | 동시 기동 시 앱당 50~72초(JVM) → 1~3초(네이티브) |
| 코드 변경 필요? | **예, 1가지**: 7개 서비스 설정 클래스 9곳의 `@RefreshScope` 제거(네이티브 미지원) |
| 안 되는 것 | eureka-server: 기동은 되나 등록 API(`/eureka/apps`) 404 → 미지원. 실행 중 설정 갱신(ADR-0033) 불가 |

---

## 1. 원칙과 범위 (반드시 지킬 것)

1. **원본 저장소(`pmart-backend`, `pmart-clients`, `pmart-config`)는 읽기만 한다.** 수정·커밋·푸시 금지.
   - 빌드 설정 변경과 코드 변경은 Docker 볼륨 `pmn-work` 안의 **복사본**에만 한다(복사본은 `git remote` 를 지워 푸시 자체가 불가능).
2. **레지스트리 업로드 금지.** `jib`(업로드) 작업·`docker push` 를 쓰지 않는다. JVM 이미지는 로컬 tar 만 만드는 `jibBuildTar` 만 쓴다.
3. **키 값은 파일로 복사하거나 화면에 출력하지 않는다.** 실행할 때 `.secrets` 에서 읽어 환경변수로만 넘긴다(`runtime/up.sh`).
4. 이 문서의 구성은 **local 프로필**(개발자 PC용 설정) 기준이다. LAN·운영 프로필이 아니다.
5. 빌드는 **한 번에 하나씩**. 네이티브 빌드 하나가 8~11.6GB 를 써서 병렬 빌드는 16GB PC 에서 불가능하다.

---

## 2. 16GB PC 사전 준비

### 2.1 필요한 것
| 항목 | 내용 |
|---|---|
| OS | Windows 10/11 64bit (WSL2 사용 가능) |
| Docker Desktop | WSL2 백엔드, **Linux 컨테이너** 모드. 검증 버전 4.93 |
| Git for Windows | **Git Bash** 로 모든 스크립트를 실행한다(`bash`, `cygpath`, `awk`, `sed` 사용). PowerShell·cmd 로 실행하지 않는다 |
| 네트워크 | 최초 1회 이미지·의존성 다운로드(GraalVM 이미지, Maven Central, Docker Hub, musl.cc, zlib.net) |
| GitHub 읽기 권한 | `code-and-pick/pmart-backend`, `code-and-pick/pmart-config`(private) |
| 키 파일 | `pmart-backend/deploy/lan/.secrets/` 의 `toss-secret-key`, `toss-client-key`, `kakao-rest-api-key` (없어도 앱은 뜨지만 결제·주소 좌표 기능이 `CONFIG_REQUIRED`) |
| 디스크 여유 | **최소 60GB 권장** (실측: 작업 볼륨 `pmn-work` 26GB(네이티브+JVM 둘 다 빌드 시), Gradle 캐시 1.4GB, 빌더 이미지 2.3GB, 네이티브 이미지 36개 내용 합 약 8.7GB, 빌드 캐시 수 GB. JVM 비교까지 하면 이미지가 더 늘어난다) |

### 2.2 Docker VM 메모리 늘리기 (`.wslconfig`) — 필수
Docker Desktop(WSL2)은 기본적으로 **PC 메모리의 50%(16GB PC → 약 8GB)** 만 쓴다. 이 상태로는 네이티브 빌드가 불가능하다.

1. `%USERPROFILE%\.wslconfig` 파일을 만들거나 고친다(메모장):
   ```ini
   [wsl2]
   # 네이티브 빌드용: 빌드 컨테이너 12GB + VM 자체(OS·Docker 엔진) 0.5~1GB
   memory=13GB
   # 선택: 메모리 부족 시 강제 종료 대신 느려지게(빌드 실측은 스왑 없이 성공)
   swap=4GB
   ```
   - 실행만 할 때는 `memory=10GB` 정도면 충분하다(전체 `all` profile 실측 VM 사용 7.5GB).
   - Windows 에 최소 3GB 는 남겨야 한다. 13GB 보다 크게 주지 않는다.
2. 적용: PowerShell 에서 `wsl --shutdown` → Docker Desktop 다시 시작.
3. 확인(Git Bash):
   ```bash
   docker info --format '{{.MemTotal}}'    # 13GB 근처(약 13,9xx,xxx,xxx) 이면 적용됨
   ```

### 2.3 빌드할 때의 PC 사용 규칙
- 빌드 중에는 **PMart 컨테이너(config-server 제외), IDE(IntelliJ 등), 브라우저, 다른 Docker 프로젝트를 모두 끈다.**
- 실측에서 빌드 컨테이너가 12GB 한도의 95%(11.58GB)까지 썼다. 여유가 거의 없다.

---

## 3. 폴더 구성과 각 파일의 역할

`pmart-native-check` 는 **두 저장소 밖**에 둔다. `runtime/up.sh` 가 키를 `../../pmart-backend/deploy/lan/.secrets` 에서 찾으므로 `pmart-backend` 옆에 두는 것이 기본이다(다른 위치면 `SECRETS_DIR` 환경변수).

```
PMart Projects/
├─ pmart-backend/                 ← 원본(읽기 전용). deploy/lan/.secrets/ 에 키
├─ pmart-clients/                 ← 원본(사용 안 함)
└─ pmart-native-check/            ← 이 작업 폴더
   ├─ GUIDE-16GB-native-build-and-run.md   ← 이 문서
   ├─ REPORT.md                   ← 1차 검증 보고서
   ├─ README.md
   ├─ builder/Dockerfile          ← 빌더 이미지(GraalVM 25 + JDK 21 + musl)
   ├─ patches/
   │  ├─ 01-build-logic-native.diff     ← 빌드 설정: native 플러그인·AOT 설정
   │  └─ 02-remove-refreshscope.diff    ← 코드: @RefreshScope 9곳 제거
   ├─ native-config/
   │  ├─ eureka-reflect.json            ← eureka 리플렉션 등록
   │  └─ eureka-agent/reachability-metadata.json  ← eureka 트레이싱 에이전트 수집 결과
   ├─ scripts/
   │  ├─ common.sh                ← 공통 함수(작업 폴더 경로 자동 계산)
   │  ├─ setup-workspace.sh       ← 원본 → Docker 볼륨 복사본 + 패치 적용
   │  ├─ native-build.sh          ← 앱 1개 네이티브 빌드 → pmn/<app>:native
   │  ├─ build-native-16g.sh      ← 16GB PC 전체 빌드(12GB 제한, 앱별 힙)
   │  ├─ build-all-12g.sh         ← (검증용) 12GB 제한 일괄 빌드 + 메모리 기록
   │  ├─ build-all.sh             ← (검증용) 제한 없이 native+jvm 일괄
   │  ├─ jvm-build.sh             ← (선택) 현재 방식 JVM 이미지 → pmn/<app>:jvm
   │  ├─ measure-sizes.sh         ← 이미지 크기 측정
   │  ├─ mem-snapshot.sh          ← 컨테이너별 메모리(Docker 표시·anon·file) 측정
   │  └─ native-args/             ← 앱별 추가 빌드 옵션(.args)·힙(.xmx)
   ├─ runtime/
   │  ├─ infra.yml                ← 인프라 compose(profile 포함)
   │  ├─ profiles.txt             ← 앱 ↔ profile 매핑(정본)
   │  ├─ gen-apps.sh              ← profiles.txt → apps.yml 생성
   │  ├─ apps.yml                 ← 생성 파일(직접 고치지 않는다)
   │  ├─ up.sh                    ← 키 주입 + docker compose 실행 래퍼
   │  ├─ check-apps.sh            ← 앱 상태·헬스·기동 시간 점검
   │  ├─ measure-profiles.sh      ← profile 9개 메모리 실측
   │  ├─ Dockerfile.native        ← FROM scratch 런타임
   │  ├─ pmart-config/            ← 설정 저장소 사본(읽기 전용 clone)
   │  ├─ init-db.sql, connector-registrar.sh, connectors/   ← pmart-backend/deploy/local 에서 복사
   │  └─ es-init.sh, es-indices/  ← pmart-backend 의 검색 색인 정의 복사
   ├─ logs/                       ← 빌드·측정 로그
   └─ out/                        ← 빌드 중 임시(실행 파일 → 이미지 포장 후 삭제)
```

Docker 쪽 자원:
| 이름 | 종류 | 내용 |
|---|---|---|
| `pmn-work` | 볼륨 | `pmart-backend`(패치 적용 복사본, 네이티브 빌드용), `pmart-backend-orig`(원본 그대로, JVM 비교용), `native-config/` |
| `pmn-gradle` | 볼륨 | Gradle 캐시(`/root/.gradle`) |
| `pmn/builder:25` | 이미지 | 빌더 |
| `pmn/<app>:native` | 이미지 | 네이티브(scratch) 앱 이미지 36개 |
| `pmn/<app>:jvm` | 이미지 | (선택) JVM 비교 이미지 |
| `pmart-native` | compose 프로젝트 | 실행 스택. 볼륨 `pmart-native_pgdata`·`_kafkadata`·`_s3data`·`_esdata`·`_aipgdata` |

### 3.1 다른 PC 로 옮길 때
- 이 PC 의 `pmart-native-check` 폴더를 통째로 복사한다(`logs/`, `out/` 은 빼도 된다).
- `runtime/pmart-config/` 가 없거나 오래됐으면 다시 받는다(읽기 전용):
  ```bash
  cd "pmart-native-check/runtime"
  rm -rf pmart-config && git clone https://github.com/code-and-pick/pmart-config.git pmart-config && git -C pmart-config remote remove origin
  ```
- `runtime/init-db.sql`, `connector-registrar.sh`, `connectors/`, `es-init.sh`, `es-indices/` 가 없으면 원본에서 복사한다:
  ```bash
  B="../pmart-backend"; R="runtime"
  cp "$B/deploy/local/init-db.sql" "$B/deploy/local/connector-registrar.sh" "$B/deploy/lan/elastic/es-init.sh" $R/
  cp -r "$B/deploy/local/connectors" $R/; cp -r "$B/services/search-service/src/main/resources/elasticsearch" $R/es-indices
  ```

---

## 4. 작업 복사본 준비 (원본 저장소 무수정)

```bash
cd "/c/development/codes/PMart Projects/pmart-native-check"     # 자기 경로로
scripts/setup-workspace.sh
```
하는 일(부록 A.3):
1. Docker 볼륨 `pmn-work`, `pmn-gradle` 생성.
2. 원본 `pmart-backend` 를 **읽기 전용으로 마운트**해서 HEAD 를 두 번 clone:
   - `/work/pmart-backend` — 네이티브용. `patches/01`, `patches/02` 적용.
   - `/work/pmart-backend-orig` — JVM 비교용. 원본 그대로.
   - 두 복사본 모두 `git remote remove origin` → GitHub 로 푸시 불가.
3. `runtime/pmart-config/` 를 복사본의 `deploy/lan/.config-repo/` 로(config-server local 프로필의 기본 위치).
4. `native-config/`(eureka 메타데이터)를 `/work/native-config/` 로.

> clone 은 **커밋된 HEAD** 만 가져온다. 원본 작업 트리의 커밋하지 않은 변경은 포함되지 않는다.
> 실행 결과 예: `HEAD: 3b97707 merge: ...` / `11 files changed, ...`

---

## 5. 빌더 이미지

`builder/Dockerfile` (부록 A.1). `scripts/build-native-16g.sh` 가 없으면 자동으로 만든다. 직접 만들려면:
```bash
docker build -t pmn/builder:25 builder
```
구성과 이유:
| 구성 | 이유 |
|---|---|
| `ghcr.io/graalvm/native-image-community:25` (GraalVM CE 25.0.2) | Spring Boot 4.0 의 네이티브 지원 기준 GraalVM 25. Native Build Tools 0.11.5 는 Boot 4.0.9 BOM 관리 버전 |
| Temurin 21 → `/opt/jdk21` | 프로젝트가 Java 21 툴체인을 요구(build-logic 은 foojay 자동 다운로드가 없음). `/etc/gradle-init.properties` 를 Gradle 캐시 볼륨의 `gradle.properties` 로 복사해 `org.gradle.java.installations.paths=/opt/jdk21` 지정 |
| musl 툴체인(musl.cc 10.2.1) + musl 용 zlib 1.3.1 정적 빌드 | `--static --libc=musl` 완전 정적 링크 → 런타임 이미지를 `FROM scratch` 로 |
| findutils | gradlew 가 `xargs` 사용 |

---

## 6. 네이티브 전환을 위해 바꾼 것 (빌드 설정·코드)

### 6.1 빌드 설정 (`patches/01-build-logic-native.diff`)
- `build-logic/build.gradle.kts`: `implementation("org.graalvm.buildtools:native-gradle-plugin:0.11.5")`
- `pmart.spring-service.gradle.kts`, `pmart.spring-gateway.gradle.kts`: `plugins { id("org.graalvm.buildtools.native") }` + 아래 블록
```kotlin
graalvmNative {
    toolchainDetection.set(false) // 컨테이너의 GraalVM 25 사용
    binaries.named("main") {
        imageName.set(project.name)
        buildArgs.addAll("-H:+ReportExceptionStackTraces", "--no-fallback")
        jvmArgs.add("-Xmx" + (System.getenv("NATIVE_XMX") ?: "7g"))          // native-image 힙(스크립트가 넘김)
        System.getenv("NATIVE_EXTRA_ARGS")?.split(" ")?.filter { it.isNotBlank() }?.let { buildArgs.addAll(it) }
    }
}
// AOT 는 빌드 시점에 프로필·조건을 고정한다: local 프로필 + config-server(localhost:8888)
tasks.named<org.springframework.boot.gradle.tasks.aot.ProcessAot>("processAot") {
    args("--spring.profiles.active=" + (System.getenv("AOT_PROFILE") ?: "local"),
         "--spring.cloud.refresh.enabled=" + (System.getenv("AOT_REFRESH") ?: "false"))
    System.getenv("AOT_EXTRA_ARGS")?.split(" ")?.filter { it.isNotBlank() }?.let { args(it) }
}
```
왜 필요한가:
- **Spring AOT 는 빌드 시점에 설정(프로필·`@Conditional` 조건)을 고정한다.** PMart 앱은 부팅 때 config-server 에서 설정을 받고(`spring.config.import: optional:configserver:`, `fail-fast: true`) 받지 못하면 뜨지 않는다. 그래서 **빌드할 때 config-server 가 떠 있어야 하고**, 빌더 컨테이너를 config-server 와 같은 네트워크(`netns`)에 붙인다(`native-build.sh` 의 `--network container:pmart-native-netns-1`).
- 결과적으로 이 이미지는 **local 프로필 전용**이다. LAN·운영용은 그 프로필로 다시 빌드해야 한다(`AOT_PROFILE`).
- `spring.cloud.refresh.enabled=false`: RefreshScope 는 AOT 코드 생성을 지원하지 않는다(6.2).

### 6.2 코드 (`patches/02-remove-refreshscope.diff`) — 네이티브의 유일한 필수 코드 변경
`@RefreshScope` 와 그 import 를 지운다(9개 파일, 18줄 삭제):
| 서비스 | 파일 |
|---|---|
| auth-service | `application/CustomerProperties.java`, `GuestProperties.java`, `OperatorProperties.java` |
| cart-service | `application/CartProperties.java` |
| claim-service | `application/ClaimProperties.java` |
| customer-service | `application/CustomerProperties.java` |
| delivery-capacity-service | `application/CapacityProperties.java` |
| mfc-capacity-service | `application/CapacityProperties.java` |
| order-orchestration-service | `application/OrchestrationProperties.java` |

이유(둘 다 실측):
- refresh 를 켜면(`AOT_REFRESH=true`) → AOT 실패: `UnsupportedTypeValueCodeGenerationException: Code generation does not support org.springframework.cloud.context.scope.refresh.RefreshScope`
- refresh 를 끄면 → 빌드는 되지만 기동 실패: `IllegalStateException: No Scope registered for scope name 'refresh'`

영향: 이 설정값들은 ADR-0033 의 실행 중 갱신(웹훅 → Bus) 대신 **재시작해야 반영**된다. 네이티브에서는 RefreshScope 자체가 지원되지 않으므로 네이티브로 가면 피할 수 없다.

---

## 7. 앱별 예외 처리

`scripts/native-args/<app>.args`(추가 빌드 옵션), `<app>.xmx`(힙) 파일로 관리한다. `native-build.sh` 가 자동으로 읽는다.

### 7.1 config-server — `config-server.args`
```
-H:-AddAllFileSystemProviders --initialize-at-build-time=org.bouncycastle --initialize-at-run-time=org.bouncycastle.jcajce.provider.drbg.DRBG$Default,org.bouncycastle.jcajce.provider.drbg.DRBG$NonceAndIV
```
| 옵션 | 해결한 오류 |
|---|---|
| `-H:-AddAllFileSystemProviders` | JGit SSH(Apache MINA SSHD)의 `SftpFileSystemProvider`·`RootedFileSystemProvider` 가 이미지 힙에 들어감 |
| `--initialize-at-build-time=org.bouncycastle` | `BouncyCastleProvider` 가 이미지 힙에 들어감 |
| `--initialize-at-run-time=...DRBG$Default,...DRBG$NonceAndIV` | 위 옵션 때문에 BC 난수 생성기(`SP800SecureRandom`)가 빌드 시점에 만들어짐(Random 인스턴스는 이미지 힙 금지) |
- config-server 는 AOT 에 config-server 가 필요 없다(`spring.cloud.config.enabled=false`) → `native-build.sh` 가 네트워크 연결 없이 빌드.

### 7.2 eureka-server — `eureka-server.args` (기동만 됨, 기능 미동작)
```
-H:ConfigurationFileDirectories=/work/native-config/eureka-agent -H:ReflectionConfigurationFiles=/work/native-config/eureka-reflect.json
```
+ 실행 시 `-Djava.home=/tmp` (`gen-apps.sh` 가 eureka 에만 자동 추가)

단계별로 겪은 오류:
1. `CloudJacksonJson$CloudJacksonCodec.setField` 의 `NullPointerException` — `EurekaJacksonCodec` private 필드를 리플렉션으로 찾지 못함 → `eureka-reflect.json` 으로 등록.
2. `Could not find an implementation of ClassAnalyzer with name JerseyClassAnalyzer` — Jersey/HK2 리플렉션 → **트레이싱 에이전트**로 메타데이터 수집(`native-config/eureka-agent/`). 다시 수집하는 방법:
   ```bash
   MSYS_NO_PATHCONV=1 docker run --rm --network container:pmart-native-netns-1 -v pmn-work:/work -v pmn-gradle:/root/.gradle -w /work/pmart-backend pmn/builder:25 -c '
   bash ./gradlew -q --no-daemon --no-configuration-cache :platform-services:eureka-server:bootJar
   rm -rf /work/native-config/eureka-agent; mkdir -p /work/native-config/eureka-agent
   java -agentlib:native-image-agent=config-output-dir=/work/native-config/eureka-agent -jar platform-services/eureka-server/build/libs/eureka-server.jar --spring.profiles.active=local --spring.cloud.refresh.enabled=false &
   P=$!; sleep 40
   for u in /actuator/health /eureka/apps / /eureka/apps/delta; do curl -s -o /dev/null -u pmart:pmart-local -H "Accept: application/json" http://localhost:8761$u; done
   kill $P'
   ```
3. `HijrahChronology.<clinit>` 의 `NullPointerException`(`java.home` 없음) → 실행 시 `-Djava.home=/tmp`.
4. 결과: 0.73초 기동, `/actuator/health` 200, 대시보드 `/` 200, **`/eureka/apps` 404**(JVM 은 200). Eureka 서버가 Jersey 리소스를 클래스패스 스캔으로 찾는데 네이티브에서는 동작하지 않는다 → **미지원으로 결론.**
- local 프로필에서는 Eureka 를 쓰지 않으므로 흐름 실행에는 영향 없음.

### 7.3 빌드 힙 (native-image `-Xmx`)
| 조건 | 일반 앱 | 무거운 4개(product-content·customer·delivery-tracking·notification) |
|---|---|---|
| **16GB PC (컨테이너 12GB 제한)** | **8GB** | **9GB** |
| 메모리 큰 PC(제한 없음) | 10GB (기본값) | 10GB |
- 7GB 에서는 무거운 4개가 `OutOfMemoryError` 또는 GC 감시자 중단으로 실패했다. 일반 앱도 7GB 는 한계선이라 빌드가 느렸다(최대 12분).
- 무거운 이유: AWS S3 SDK(product-content·customer), Redis 클라이언트 Lettuce+Netty(delivery-tracking), 의존성 그래프가 큼(notification).
- `build-native-16g.sh` 는 위 16GB 값을 자동 적용한다(`.xmx` 파일보다 우선).

---

## 8. 네이티브 빌드 절차 (16GB PC)

### 8.1 한 번에 전부 (권장)
```bash
cd "/c/development/codes/PMart Projects/pmart-native-check"
scripts/setup-workspace.sh            # 처음 한 번(또는 백엔드 커밋이 바뀌었을 때)
scripts/build-native-16g.sh           # 약 3시간. 이미 있는 이미지는 건너뜀(FORCE=1 이면 다시)
```
`build-native-16g.sh` 순서(부록 A.5):
1. `pmn/builder:25` 가 없으면 빌드.
2. Gradle 캐시에 JDK 21 경로 설정 복사.
3. **config-server 를 먼저** 빌드(다른 앱의 AOT 에 필요).
4. `netns` + `config-server` 기동, 헬스 UP 대기.
5. `runtime/profiles.txt` 순서대로 나머지 35개를 하나씩 빌드. 빌드 컨테이너 `--memory=12g --memory-swap=12g`, 힙 8g/9g.
6. 결과는 `logs/build-16g.txt`, 앱별 로그 `logs/<app>.native.16g.log`.

### 8.2 일부만
```bash
scripts/build-native-16g.sh order-service payment-service       # 지정 앱만
FORCE=1 scripts/build-native-16g.sh cart-service                 # 이미지가 있어도 다시
MEMLIMIT=11g scripts/build-native-16g.sh search-service          # 한도를 바꿔서
```
### 8.3 앱 하나를 직접 (`native-build.sh`, 부록 A.4)
```bash
# netns·config-server 가 떠 있어야 함(config-server 자신은 예외)
MEMLIMIT=12g XMX_OVERRIDE=8g LOGTAG=try scripts/native-build.sh order-service
```
환경변수: `MEMLIMIT`(컨테이너 메모리 한도), `XMX_OVERRIDE`(힙), `LOGTAG`(로그 파일 이름 꼬리표).
처리: 빌드 → 실행 파일을 `out/<app>/` 로 꺼냄 → `runtime/Dockerfile.native` 로 `pmn/<app>:native` 생성 → `out/` 삭제 → `logs/summary.txt` 에 한 줄.

### 8.4 진행 상황 보기
```bash
tail -f logs/build-16g.txt                                       # 앱별 결과
docker ps --filter name=pmn-build                                # 지금 빌드 중인 앱
grep -E '^\[[0-9]/8\]' logs/<app>.native.16g.log | tail -1       # native-image 8단계 중 어디인지
docker stats --no-stream pmn-build-<app>                         # 빌드 컨테이너 메모리
```

### 8.5 12GB 제한 빌드 실측 (2026-11-07, 36/36 성공)
| 앱 | 힙 | 시간 | native-image 피크 | 컨테이너 최대 |
|---|---|---|---|---|
| product-content-service | 9g | 305s | 10.65GB | **11,581MB** |
| delivery-tracking-service | 9g | 346s | 10.96GB | 11,438MB |
| customer-service | 9g | 298s | 10.74GB | 11,407MB |
| notification-service | 9g | 286s | 10.35GB | 11,049MB |
| ai-assistant-service | 8g | 305s | 9.80GB | 10,824MB |
| mfc-inbound-service | 8g | 309s | 9.84GB | 10,701MB |
| delivery-dispatch-service | 8g | 316s | 9.68GB | 10,619MB |
| mfc-inventory-service | 8g | 320s | 9.64GB | 10,619MB |
| cdc-inventory-service | 8g | 320s | 9.61GB | 10,588MB |
| delivery-serviceability-service | 8g | 313s | 9.48GB | 10,578MB |
| pricing-service | 8g | 318s | 9.59GB | 10,578MB |
| auth-service | 8g | 308s | 9.78GB | 10,568MB |
| product-service | 8g | 335s | 9.50GB | 10,547MB |
| delivery-capacity-service | 8g | 313s | 9.77GB | 10,506MB |
| storefront-service | 8g | 316s | 9.55GB | 10,486MB |
| audit-service | 8g | 320s | 9.55GB | 10,465MB |
| cart-service | 8g | 304s | 9.79GB | 10,445MB |
| case-service | 8g | 310s | 9.39GB | 10,373MB |
| center-master-service | 8g | 320s | 9.41GB | 10,342MB |
| approval-service | 8g | 323s | 9.34GB | 10,301MB |
| rider-service | 8g | 322s | 9.29GB | 10,232MB |
| mfc-fulfillment-service | 8g | 319s | 9.25GB | 10,227MB |
| payment-service | 8g | 320s | 9.75GB | 10,210MB |
| mfc-location-service | 8g | 319s | 9.22GB | 10,179MB |
| delivery-execution-service | 8g | 317s | 9.88GB | 10,156MB |
| claim-service | 8g | 313s | 9.50GB | 10,127MB |
| order-orchestration-service | 8g | 309s | 9.68GB | 10,067MB |
| mfc-quality-service | 8g | 316s | 9.55GB | 10,060MB |
| order-service | 8g | 320s | 9.67GB | 9,946MB |
| mfc-capacity-service | 8g | 311s | 9.34GB | 9,713MB |
| api-gateway | 8g | 247s | 9.22GB | 9,512MB |
| eureka-server | 8g | 234s | 7.65GB | 8,241MB |
| search-service | 8g | 219s | 7.14GB | 8,137MB |
| backoffice-bff | 8g | 212s | 7.00GB | 7,892MB |
| fulfillment-routing-service | 8g | 213s | 7.11GB | 7,598MB |
| config-server | 8g | 225s | 6.96GB | 7,560MB |
- 전체 2시간 54분(+delivery-tracking 6분). 제한 없는(힙 10GB) 빌드보다 약 10~25% 느림.
- 무거운 4개는 한도 대비 여유 0.4~1GB. **의존성이 늘면 실패할 수 있다** → 그때는 `MEMLIMIT` 를 올릴 수 있는 PC·CI 에서 빌드.

---

## 9. FROM scratch 런타임 이미지

`runtime/Dockerfile.native` (부록 A.6):
- 들어가는 것: `/app`(실행 파일 하나), `/tmp`(1777, Tomcat 작업 디렉터리), 최소 `/etc/passwd`·`/etc/group`(비루트 uid 1000).
- 없는 것: OS, 셸, curl, JRE, GraalVM. **GraalVM 은 빌드할 때만 쓰는 컴파일러**이고 이미지에는 들어가지 않는다.
- 엔트리포인트 인자: `-Duser.timezone=UTC -Dfile.encoding=UTF-8 -Djava.io.tmpdir=/tmp` (기존 Jib 설정의 JVM 플래그와 같은 의미). 나머지 인자(`--spring.profiles.active=local`, `-Xmx256m`)는 compose 의 `command` 로.
- TLS 인증서는 실행 파일 안(빌드 시점 JDK truststore)에 들어 있어 따로 넣지 않는다.
- 정적 실행 파일 제약: JNI 로 동적 라이브러리(.so)를 못 불러온다 → Kafka 압축(zstd·snappy)·Netty epoll 등은 사용 불가/대체 동작. **PMart 설정에는 Kafka 압축 설정이 없어(기본 none) 영향 없음.**

---

## 10. Docker Compose 실행 구조

### 10.1 핵심 아이디어: 네트워크 네임스페이스 공유
- PMart local 프로필 설정은 모든 주소가 `localhost:<포트>` 이고 포트가 서비스마다 고유하다(gateway 8080, 8101~8601, DB 15432 등).
- 그래서 `netns`(busybox `sleep infinity`) 컨테이너 하나를 만들고 **모든 앱·인프라를 `network_mode: service:netns` 로 같은 네트워크에 넣는다** → 설정을 하나도 바꾸지 않고 local 프로필 그대로 동작.
- 호스트에 여는 포트: `18080`(게이트웨이), `18761`(eureka), `19411`(zipkin). 개발자 로컬 스택(8080·15432·9092 등)과 겹치지 않게 1xxxx.
- local 설정 3곳이 `localhost` 대신 서비스 이름을 쓴다 → `netns` 의 `extra_hosts` 로 `127.0.0.1` 매핑:
  - cart·product-content → `mfc-inventory-service:8301`
  - customer → `delivery-serviceability-service:8401`

### 10.2 인프라 (`runtime/infra.yml`, 부록 A.7)
| 서비스 | 이미지 | profile | 비고 |
|---|---|---|---|
| netns | busybox:1.37 | 항상 | 네트워크 네임스페이스, 포트·extra_hosts |
| postgres | postgres:17-alpine | 항상 | 포트 15432, `wal_level=logical`(Debezium), `init-db.sql` 로 서비스 DB 29개 |
| kafka | apache/kafka:4.1.1 | 항상 | KRaft 단일 노드, 9092(앱)·19092(내부)·9093(컨트롤러) |
| connect | quay.io/debezium/connect:3.7 | 항상 | Outbox → Kafka |
| connector-registrar | postgres:17-alpine | 항상 | 10초마다 publication 생긴 DB 에 커넥터 등록 |
| config-server | pmn/config-server:native | 항상 | `runtime/pmart-config` 를 native(파일) 저장소로 |
| redis | redis:7-alpine | shop·checkout·claim·skeleton·all | 게이트웨이 rate limit, delivery-tracking |
| zipkin | openzipkin/zipkin:3 | observability·all | 추적 |
| s3 + s3-forward | seaweedfs:4.48 + socat | setup·shop·checkout·claim·all | SeaweedFS mini 가 8888·8080 등을 써서 netns 밖(브리지)에 두고 8333 만 socat 으로 연결 |
| elasticsearch + es-init | elasticsearch:8.18.0 + curl | search·all | nori 설치, 색인 생성 |
| ai-postgres | pgvector/pgvector:pg17 | ai·all | 포트 15433 |
- 인프라 힙은 환경변수로 줄일 수 있다: `KAFKA_HEAP`, `CONNECT_HEAP`, `ES_HEAP` (예: `KAFKA_HEAP="-Xmx512m" ./up.sh up -d`).

### 10.3 앱 (`runtime/profiles.txt` → `gen-apps.sh` → `apps.yml`)
- `profiles.txt` 가 정본(부록 A.8). `gen-apps.sh`(부록 A.9)가 `apps.yml` 을 만든다. **`apps.yml` 은 직접 고치지 않는다.**
- 앱 공통 설정: `network_mode: service:netns`, `command: ["--spring.profiles.active=local", "-Xmx${APP_XMX:-256m}"]`, `depends_on: [config-server]`, `restart: on-failure:5`.
- `IMAGE_TAG=jvm ./gen-apps.sh` 로 JVM 이미지로 바꿀 수 있다(비교용).

### 10.4 키 주입 (`runtime/up.sh`, 부록 A.10)
- `docker compose -f infra.yml -f apps.yml` 의 래퍼. 실행할 때 이 프로세스의 환경변수로만 넘긴다(파일·화면에 남지 않음):
| 환경변수 | 출처 | 받는 앱 |
|---|---|---|
| `PMART_TOSS_SECRET_KEY`, `PMART_TOSS_CLIENT_KEY` | `.secrets/toss-secret-key`, `toss-client-key` | payment-service |
| `PMART_KAKAO_REST_API_KEY` | `.secrets/kakao-rest-api-key` | delivery-serviceability-service |
| `PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS` | `pmart-config/auth-service-lan.yml` 의 `client-ids`(공개값) | auth-service |
- 키 폴더 위치가 다르면 `SECRETS_DIR=/경로/.secrets ./up.sh ...`.
- AI 모델 키(`PMART_ASSISTANT_MODEL_API_KEY`)는 없음 → ai-assistant 는 뜨지만 모델 호출 기능은 `CONFIG_REQUIRED`.
- 구글 client_secret 은 현재 코드가 쓰지 않는다(ADR-0019 ID 토큰 검증 방식). ADR-0025 가 구현되면 필요해진다.

---

## 11. profile 목록·구성·실측 메모리

모든 profile 에 **공통(항상) 7개**가 함께 뜬다: netns, postgres, kafka, connect, connector-registrar, config-server, auth-service

| profile | 확인할 수 있는 흐름 | 추가 서비스 | 앱(UP) | **전체 메모리(Docker 표시)** | Docker VM 실사용 |
|---|---|---|---|---|---|
| `setup` | 승인 → 상품·가격·센터·권역·초기 재고 등록(시험 데이터 준비) | approval, backoffice-bff, product, product-content, pricing, storefront, center-master, delivery-serviceability, mfc-inventory, mfc-inbound, cdc-inventory, s3, s3-forward | 12 (전부) | **3.25GB** | 3.88GB |
| `shop` | 회원·주소→MFC 지정, 탐색, 장바구니 | api-gateway, customer, cart, product, product-content, pricing, storefront, center-master, delivery-serviceability, mfc-inventory, redis, s3, s3-forward | 11 (전부) | **3.12GB** | 3.81GB |
| `checkout` | shop + 주문·결제 사가(S1) + 확정 후 작업 지시 | shop + order, order-orchestration, payment, mfc-capacity, mfc-fulfillment, delivery-capacity | 17 (전부) | **3.92GB** | 4.52GB |
| `claim` | checkout + 피킹 전 취소·환불(S3) | checkout + claim | 18 (전부) | **3.99GB** | 4.71GB |
| `search` | 검색 색인·조회 | search-service, product, elasticsearch, es-init | 3 (전부) | **2.97GB** | 3.50GB |
| `skeleton` | 골격 서비스 10개 기동 확인(업무 기능 없음, API 501) | delivery-dispatch, delivery-execution, delivery-tracking, rider, mfc-location, mfc-quality, fulfillment-routing, notification, audit, case, redis | 11 (전부) | **3.05GB** | 3.50GB |
| `ai` | AI 어시스턴트 | ai-assistant, ai-postgres | 2 (전부) | **1.83GB** | 2.60GB |
| `observability` | 분산 추적 | zipkin | 1 (전부) | **1.89GB** | 2.64GB |
| `all` | 전체(eureka-server 는 여기만) | 41개 | 34 (eureka 실패) | **6.2~9.6GB** | 7.53GB |
- 측정: 네이티브 이미지, 앱 `-Xmx256m`, 기동 후 재시작이 멈추고 3분 시점(`runtime/measure-profiles.sh`). 앱 수에 auth 포함, config-server 는 인프라로 계산.
- **공통 7개만으로 약 1.5~1.7GB.** `search` 는 Elasticsearch 가 약 1GB.
- `all` 은 측정 시점에 따라 6.2GB(약 10분 후)~9.6GB(3분 후). 기동 때 쓴 메모리가 아직 회수되지 않은 차이다. `claim` 은 기동 직후 4.4GB → 12시간 후 4.0GB, 재시작 0회(누수 징후 없음).
- 여러 profile 을 함께 켜도 겹치는 서비스는 한 번만 뜬다(`COMPOSE_PROFILES=claim,search`).
- `setup` 에는 api-gateway 가 없다 → 운영자 승인 API 는 approval 포트(8505)로 직접 부르거나 `setup,shop` 으로 함께 띄운다.
- 서비스 구현 상태(2026-11-06 코드 확인): 배차→픽업→전달(S2 후반)은 골격만 있어(501) 현재 끝까지 돌릴 수 있는 가장 긴 흐름은 `claim` 이다.

### 11.1 16GB PC 에서의 선택
| Docker VM 할당 | 권장 |
|---|---|
| 기본 8GB | `setup`~`claim`, `search`, `skeleton` 등 단일 또는 2개 조합 |
| 10GB 이상(`.wslconfig`) | `all` 포함 전부 |

---

## 12. 실행·전환·중지 명령

모두 `runtime` 폴더에서 Git Bash 로:
```bash
cd "/c/development/codes/PMart Projects/pmart-native-check/runtime"
IMAGE_TAG=native ./gen-apps.sh                      # apps.yml 생성(처음·profiles.txt 수정 후)

# 시작
COMPOSE_PROFILES=claim ./up.sh up -d                # 한 profile
COMPOSE_PROFILES=claim,search ./up.sh up -d         # 여러 profile
./up.sh --profile setup up -d                       # 같은 의미의 다른 표기

# 앱 힙 바꾸기(기본 256m)
APP_XMX=192m COMPOSE_PROFILES=claim ./up.sh up -d

# 상태
COMPOSE_PROFILES=all ./up.sh ps
./check-apps.sh                                     # 앱별 상태·재시작·헬스·기동 시간

# 로그
docker logs -f pmart-native-order-service-1
COMPOSE_PROFILES=all ./up.sh logs -f --tail 100 order-service

# 앱 하나만 재시작
COMPOSE_PROFILES=claim ./up.sh restart order-service

# profile 전환: 지금 앱들을 내리고(공통 인프라는 유지) 새 profile 시작
COMPOSE_PROFILES=all ./up.sh rm -sf $(grep -vE '^\s*(#|$)' profiles.txt | awk '$1!="auth-service"{print $1}') redis s3 s3-forward elasticsearch es-init zipkin ai-postgres
COMPOSE_PROFILES=setup ./up.sh up -d

# 전체 중지(데이터 볼륨은 유지)
COMPOSE_PROFILES=all ./up.sh down
# 전체 중지 + 데이터 삭제(DB·Kafka·S3·ES 초기화)
COMPOSE_PROFILES=all ./up.sh down -v
```
- 게이트웨이: `http://localhost:18080` (호스트에서). 그 밖의 앱 포트는 호스트에 열지 않았다.
- 컨테이너 안에서 다른 서비스를 부를 때는 셸이 있는 컨테이너를 쓴다(scratch 이미지에는 셸이 없다):
  ```bash
  docker exec pmart-native-postgres-1 wget -qO- http://localhost:8201/actuator/health
  ```
- 시험 데이터: `java ../pmart-backend/deploy/lan/seed/Seed.java` 는 LAN 용이다(관리자 계정·주소가 LAN 기준). local 은 config 의 부트스트랩 관리자 `admin` 을 쓴다.

---

## 13. 점검 (헬스·로그·메모리)

```bash
./check-apps.sh                                       # 예: order-service  running r=0  UP  1.317s
../scripts/mem-snapshot.sh my-snapshot                # logs/my-snapshot.csv: container,docker_mb,anon_mb,file_mb
./measure-profiles.sh claim search                    # 지정 profile 들만 다시 실측 → logs/profile-memory.txt
docker stats --no-stream                              # Docker Desktop 과 같은 값
MSYS_NO_PATHCONV=1 docker run --rm --privileged --pid=host alpine:3.22 nsenter -t 1 -m -- free -m   # VM 전체
```
메모리 값 읽는 법:
- **Docker Desktop 표시값 = 프로세스 메모리(anon) + 실행 파일 등 파일 캐시(active file).** 네이티브 앱은 실행 파일이 약 250MB 라 파일 캐시 몫이 크고, 측정 시점에 따라 앱당 60~270MB 로 흔들린다.
- **anon(프로세스가 실제로 쓰는 메모리)** 은 50~110MB 로 안정적이다. 파일 캐시는 메모리가 부족하면 커널이 회수한다(자주 쓰는 코드가 회수되면 다시 읽느라 조금 느려짐).
- Docker Desktop 의 이미지 크기 표시는 압축본+압축 해제본 합이라 실제보다 크다(예: config-server 실제 내용 212MB 인데 287MB 표시).

---

## 14. (선택) JVM 이미지와 비교

```bash
scripts/jvm-build.sh order-service                    # pmart-backend-orig(원본 그대로)에서 jibBuildTar → pmn/order-service:jvm
cd runtime && IMAGE_TAG=jvm ./gen-apps.sh && COMPOSE_PROFILES=claim ./up.sh up -d
# 되돌리기
IMAGE_TAG=native ./gen-apps.sh
```
- JVM 이미지는 반드시 **원본 그대로인 복사본**(`pmart-backend-orig`)에서 만든다. 네이티브 패치 복사본으로 만들면 `processAot` 가 끼어 실패한다(16장).
- JVM 이미지 빌드는 Docker Hub 에서 `eclipse-temurin:21-jdk` 를 받는다(익명 pull, 가끔 timeout).
- 16GB PC 에서 JVM `claim` profile 은 9.2GB 라 Docker 할당을 10GB 이상으로 해야 한다. JVM `all` 은 16GB PC 에서 불가(추정 17GB 이상).

---

## 15. 실측 결과 전체

### 15.1 이미지 크기 (`logs/sizes.csv`, 36개)
| | JVM (Jib, Temurin 21 JDK) | 네이티브 (scratch) | 차이 |
|---|---|---|---|
| 앱당 평균 압축(레지스트리 전송) | 317MB | 84MB | -73% |
| 앱당 평균 내용(압축 해제) | 593MB | 242MB | -59% |
| 네이티브 실행 파일 | – | 180~290MB (DB·Kafka 없는 앱 182~211MB) | |
| 36개 단순 합계 압축 | 11.4GB | 3.0GB | -73% |
| **36개 실제 저장(공유 레이어 1회) 압축** | **1.09GB** | **3.03GB** | **네이티브가 더 큼** |
- JVM 은 베이스 476MB(JDK+Ubuntu)를 36개가 공유하고 앱 고유 레이어는 122MB. 네이티브는 공유 레이어가 없다.
- 서버가 서비스 하나를 처음 받을 때는 네이티브가 유리(84 vs 317MB), 한 서버·레지스트리에 36개를 모두 둘 때는 JVM 이 유리.

### 15.2 실행 메모리
| 시나리오 | JVM | 네이티브 | 차이 |
|---|---|---|---|
| `claim` 앱 18개 합계 | 7,479MB | 2,595MB | -65% |
| 앱당 평균(Docker/anon) | 416/401MB | 144/109MB | |
| `claim` 인프라 포함 | 9,248MB | 4,424MB | -52% |
| 단독 order-service(힙 256m) | 380MB | 115MB | -70% |

### 15.3 기동 시간
| | JVM | 네이티브 |
|---|---|---|
| order-service 단독 | 6.93s | 0.89s |
| config-server 단독 | 4.35s | 0.41s |
| `claim` 18개 동시 | 앱당 50~72s | 1.0~3.0s |
| `all` 35개 동시 | – | 0.9~3.5s |

### 15.4 동작 확인
- Flyway 마이그레이션: order-service 10개 — 원본 파일 목록과 DB `flyway_schema_history` 일치(네이티브의 "Unable to scan location" 경고는 무해).
- 인증 없는 요청 401(보안 필터 정상), `/actuator/health` UP.

---

## 16. 문제 해결 — 실제로 겪은 오류와 해결 전부

### 16.1 빌드 환경
| 증상 | 원인 | 해결 |
|---|---|---|
| `./gradlew: Permission denied` | 복사본에서 실행 권한 없음 | `bash ./gradlew` 로 실행(스크립트 반영됨) |
| `Cannot find a Java installation ... languageVersion=21` | build-logic 은 툴체인 자동 다운로드가 없음 | 빌더에 Temurin 21, Gradle 캐시에 `org.gradle.java.installations.paths=/opt/jdk21` |
| `Unresolved reference 'graalvmNative'` | 플러그인 적용 줄 누락(BusyBox sed 의 `0,/re/` 미지원) | `patches/01` 사용(직접 sed 로 고치지 말 것) |
| `Configuration cache state could not be cached ... GraalVMReachabilityMetadataService` / `Resolution ... without an exclusive lock` | Native Build Tools 0.11.5 ↔ Gradle 9.4 구성 캐시·병렬 비호환 | `--no-configuration-cache --no-parallel` |
| `Timeout waiting to lock journal cache` | 중단된 빌드 컨테이너가 Gradle 캐시를 잡고 있음 | `docker rm -f $(docker ps -aq --filter name=pmn-build)` |
| `processAot` 실패(config-server 연결 불가) | AOT 가 config-server 에서 설정을 받아야 함(fail-fast) | netns·config-server 기동 후 빌드(`build-native-16g.sh` 가 자동) |
| JVM 빌드에서 `processAot` 실패 | 네이티브 패치 복사본으로 JVM 이미지를 빌드 | `pmart-backend-orig` 에서 빌드(`jvm-build.sh`) |
| `jibBuildTar ... Read timed out` | Docker Hub 베이스 이미지 다운로드 시간 초과 | 다시 실행 |
| BusyBox `grep: unrecognized option: include` | alpine 의 BusyBox grep | 복사본 검색은 `git grep` 사용 |

### 16.2 빌드 메모리
| 증상 | 원인 | 해결 |
|---|---|---|
| `Terminating due to java.lang.OutOfMemoryError: Java heap space` | native-image 힙 부족 | 힙 상향(7.3절) |
| `Image generator watchdog is aborting image generation` + `Free heap size: 35` | 힙이 차서 GC 만 반복 | 힙 상향 |
| 분석 단계(`[2/8]`/`[3/8]`)에서 15분 넘게 멈춤, CPU 900%대 | GC 압박 | 빌드 중단(`docker rm -f pmn-build-<app>`) 후 힙 상향 |
| 컨테이너가 갑자기 종료(exit 137) | `MEMLIMIT` 초과로 OOM kill | 힙을 1GB 낮추거나 `MEMLIMIT` 상향, 다른 작업 종료 |

### 16.3 네이티브 호환성
| 증상 | 원인 | 해결 |
|---|---|---|
| AOT: `Code generation does not support ...RefreshScope` | RefreshScope 는 AOT 미지원 | `spring.cloud.refresh.enabled=false` + `@RefreshScope` 제거(6장) |
| 기동: `No Scope registered for scope name 'refresh'` | refresh 를 껐는데 코드에 `@RefreshScope` | `patches/02` |
| config-server: `SftpFileSystemProvider ... found in the image heap` | MINA SSHD | `-H:-AddAllFileSystemProviders` |
| config-server: `BouncyCastleProvider ... found in the image heap` | BC 보안 프로바이더 | `--initialize-at-build-time=org.bouncycastle` |
| config-server: `Detected an instance of Random/SplittableRandom` | BC DRBG 가 빌드 시점에 생성 | DRBG 2개 `--initialize-at-run-time` |
| eureka: `CloudJacksonCodec.setField` NPE / `JerseyClassAnalyzer` / `HijrahChronology` NPE / `/eureka/apps` 404 | Eureka 서버의 리플렉션·Jersey 스캔 | 7.2절. 최종 미지원 |

### 16.4 실행
| 증상 | 원인 | 해결 |
|---|---|---|
| cart·product-content·customer 의 외부 호출 실패(호스트 이름 해석 불가) | local 설정이 `mfc-inventory-service`·`delivery-serviceability-service` 이름 사용 | `netns` 의 `extra_hosts`(반영됨) |
| SeaweedFS 와 config-server(8888)·gateway(8080) 포트 충돌 | mini 모드가 여러 포트 사용 | s3 를 브리지 네트워크에, 8333 만 socat(반영됨) |
| `netns` 를 다시 만든 뒤 일부 컨테이너가 통신 불가 | 옛 네임스페이스에 남은 컨테이너 | 그 컨테이너를 지우고 다시 `up`(`docker rm -f pmart-native-<svc>-1`) |
| Flyway `Unable to scan location ... unsupported protocol: resource` | 네이티브에서 클래스패스 스캔 대신 대체 경로 사용 | 무해(마이그레이션은 정상 적용) |
| `docker exec ... sh` 불가 | scratch 이미지에 셸 없음 | 로그는 `docker logs`, 호출은 다른 컨테이너(`postgres`)에서 |
| 키 파일 값 끝의 줄바꿈 | Windows openssl 이 CRLF 로 씀 | `up.sh` 가 `tr -d '\r\n'` |
| 앱 메모리가 측정마다 다름 | 실행 파일 페이지 캐시 포함 | anon 값으로 비교(13장) |

---

## 17. 한계와 주의사항
1. **eureka-server 미지원**(등록 API 404). local 은 미사용, LAN 은 Eureka 사용 → LAN 을 네이티브로 가려면 대안 필요(문서상 Kubernetes 는 Service DNS).
2. **실행 중 설정 갱신(ADR-0033) 불가.** `@RefreshScope` 제거 + refresh 비활성 → 설정 변경은 재시작으로. config-server 의 웹훅·Bus 갱신 경로도 네이티브에서는 의미가 없다.
3. **프로필이 빌드에 고정된다.** 이 문서의 이미지는 local 전용. LAN·운영은 `AOT_PROFILE` 과 해당 config-server 로 다시 빌드.
4. **빌드가 무겁다.** 16GB PC 는 12GB 제한으로 가능하지만 여유 0.4~1GB. 의존성이 늘면 실패할 수 있다 → 빌드는 메모리 큰 PC·CI, 실행은 16GB PC 를 권장.
5. **저장 공간은 JVM 보다 늘 수 있다**(공유 레이어 없음, 15.1).
6. 정적 실행 파일은 JNI 동적 라이브러리 불가(9장).
7. 이 검증의 JVM 이미지는 원본 코드(`@RefreshScope` 포함), 네이티브는 패치 코드다. 크기·메모리 비교에 이 차이의 영향은 무시할 수준(9줄 어노테이션).
8. 보안: 원본 무수정·커밋/푸시 금지·업로드 금지·키 출력 금지(1장). `pmart-backend/deploy/lan/secrets.zip` 처럼 git 제외되지 않은 비밀 파일이 저장소 안에 생기지 않게 주의.

---

## 18. 백엔드 코드가 바뀌었을 때
```bash
cd "/c/development/codes/PMart Projects/pmart-native-check"
scripts/setup-workspace.sh                    # 새 HEAD 로 복사본 다시 만들고 패치 적용
```
- 패치가 적용되지 않으면(`git apply` 실패): 빌드 설정 파일이 바뀐 것 → `patches/01` 의 내용을 새 파일에 맞게 다시 만든다.
- 새 `@RefreshScope` 가 생겼는지 확인하고 복사본에서 지운다:
  ```bash
  MSYS_NO_PATHCONV=1 docker run --rm --entrypoint sh -v pmn-work:/work alpine/git -c 'git config --global --add safe.directory "*"; cd /work/pmart-backend
  for f in $(git grep -l "^@RefreshScope" -- "services/*.java" "libraries/*.java" "platform-services/*.java" | grep -v /test/); do
    sed -i "/^@RefreshScope\$/d; /^import org.springframework.cloud.context.config.annotation.RefreshScope;\$/d" $f; echo "수정: $f"; done'
  ```
- 새 서비스가 생겼으면: `runtime/profiles.txt` 에 profile 을 정하고, DB 가 필요하면 `runtime/init-db.sql`(원본 `deploy/local/init-db.sql` 다시 복사), `runtime/pmart-config` 갱신.
- 그다음 `FORCE=1 scripts/build-native-16g.sh`(전체) 또는 바뀐 앱만.

---

## 19. 정리(삭제)
```bash
cd "/c/development/codes/PMart Projects/pmart-native-check/runtime"
COMPOSE_PROFILES=all ./up.sh down -v                                   # 실행 스택 + 데이터 볼륨
docker rmi $(docker images 'pmn/*' -q) 2>/dev/null                     # pmn/* 이미지 전부(빌더 포함)
docker volume rm pmn-work pmn-gradle                                   # 작업 복사본·Gradle 캐시
docker builder prune -f                                                # 빌드 캐시
```
원본 저장소에는 아무것도 남기지 않았으므로 원본 쪽 정리는 필요 없다.

---

## 부록 A. 스크립트·설정 파일 전문

### A.1 `builder/Dockerfile`
```dockerfile
# PMart 네이티브 빌더: GraalVM CE 25(native-image) + Temurin 21(Gradle 툴체인) + musl 툴체인·zlib(완전 정적 링크 → FROM scratch)
FROM eclipse-temurin:21-jdk AS t21
FROM ghcr.io/graalvm/native-image-community:25
RUN microdnf install -y findutils tar gzip make && microdnf clean all
COPY --from=t21 /opt/java/openjdk /opt/jdk21
RUN curl -fsSL https://more.musl.cc/10.2.1/x86_64-linux-musl/x86_64-linux-musl-native.tgz | tar -xz -C /opt \
 && curl -fsSL https://zlib.net/fossils/zlib-1.3.1.tar.gz | tar -xz -C /tmp \
 && cd /tmp/zlib-1.3.1 && CC=/opt/x86_64-linux-musl-native/bin/gcc ./configure --prefix=/opt/x86_64-linux-musl-native --static \
 && make -j8 && make install && rm -rf /tmp/zlib-1.3.1
ENV PATH=/opt/x86_64-linux-musl-native/bin:$PATH
RUN printf 'org.gradle.java.installations.paths=/opt/jdk21\norg.gradle.java.installations.auto-download=false\n' > /etc/gradle-init.properties
ENTRYPOINT ["bash"]
```

### A.2 `scripts/common.sh`
```bash
# 공통: 작업 폴더 경로는 이 스크립트 위치(scripts/..)에서 자동 계산 → 어느 PC·경로에서도 동작
W="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WW=$(cygpath -w "$W" 2>/dev/null || echo "$W")
appdir() { case $1 in api-gateway|config-server|eureka-server) echo "platform-services/$1";; *) echo "services/$1";; esac; }
gpath()  { echo ":$(appdir $1 | tr / :)"; }
```

### A.3 `scripts/setup-workspace.sh`
```bash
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
```

### A.4 `scripts/native-build.sh`
```bash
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
```

### A.5 `scripts/build-native-16g.sh`
```bash
#!/bin/bash
# 16GB PC 용 전체 네이티브 빌드(처음부터): 빌더 이미지 → config-server → netns·config-server 기동 → 나머지 35개
# - 빌드 컨테이너 메모리 12GB 제한(스왑 없음), 한 번에 하나. 힙: 무거운 4개 9g, 나머지 8g (2026-11-07 실측으로 36/36 성공)
# - 이미 이미지가 있으면 건너뜀(FORCE=1 이면 다시 빌드). 사용: scripts/build-native-16g.sh [앱 ...]
. "$(dirname "$0")/common.sh"; OUT="$W/logs/build-16g.txt"; mkdir -p "$W/logs" "$W/out"
MEM=${MEMLIMIT:-12g}; HEAVY=" product-content-service customer-service delivery-tracking-service notification-service "
docker image inspect pmn/builder:25 >/dev/null 2>&1 || docker build -t pmn/builder:25 "$W/builder" || exit 1
docker volume inspect pmn-work >/dev/null 2>&1 || { echo "먼저 scripts/setup-workspace.sh 를 실행하세요"; exit 1; }
MSYS_NO_PATHCONV=1 docker run --rm -v pmn-gradle:/root/.gradle pmn/builder:25 -c 'cp /etc/gradle-init.properties /root/.gradle/gradle.properties'
build() { local a=$1 x=8g; [[ "$HEAVY" == *" $a "* ]] && x=9g
  if [ -z "$FORCE" ] && docker image inspect pmn/$a:native >/dev/null 2>&1; then echo "skip $a"; return; fi
  MEMLIMIT=$MEM XMX_OVERRIDE=$x LOGTAG=16g "$W/scripts/native-build.sh" $a | tee -a "$OUT"; }
echo "== $(date '+%F %T') 시작 (메모리 $MEM)" >> "$OUT"
build config-server                                   # AOT 에 config-server 가 필요하므로 가장 먼저(자신은 필요 없음)
( cd "$W/runtime" && IMAGE_TAG=native ./gen-apps.sh && ./up.sh up -d netns config-server >/dev/null 2>&1 )
until docker exec pmart-native-netns-1 wget -qO- -T 2 http://localhost:8888/actuator/health 2>/dev/null | grep -q UP; do sleep 2; done
APPS=${@:-$(grep -vE '^\s*(#|$)' "$W/runtime/profiles.txt" | awk '{print $1}')}
for a in $APPS; do [ $a = config-server ] || build $a; done
echo "== $(date '+%F %T') 끝" >> "$OUT"
```

### A.6 `runtime/Dockerfile.native`
```dockerfile
# 완전 정적(musl) 네이티브 실행 파일 전용 — FROM scratch. 들어가는 것: /app, /tmp(1777), 최소 /etc/passwd·group
FROM busybox:1.37 AS prep
RUN mkdir -p /out/tmp /out/etc && chmod 1777 /out/tmp \
 && echo 'app:x:1000:1000:app:/tmp:/sbin/nologin' > /out/etc/passwd && echo 'app:x:1000:' > /out/etc/group
FROM scratch
COPY --from=prep /out/ /
ARG APP
COPY ${APP} /app
USER 1000:1000
ENV TMPDIR=/tmp
ENTRYPOINT ["/app", "-Duser.timezone=UTC", "-Dfile.encoding=UTF-8", "-Djava.io.tmpdir=/tmp"]
```

### A.7 `runtime/infra.yml`
```yaml
# pmart-native-check 런타임 인프라. 프로젝트 pmart-native. 모든 앱·인프라가 netns 의 네트워크를 공유 → local 프로필의 localhost:<port> 그대로
name: pmart-native
services:
  netns:
    image: busybox:1.37
    command: ["sleep", "infinity"]
    ports: ["18080:8080", "18761:8761", "19411:9411"]
    # local 설정 3곳이 localhost 대신 서비스 이름을 쓴다(cart·product-content → mfc-inventory-service, customer → delivery-serviceability-service)
    extra_hosts: ["mfc-inventory-service:127.0.0.1", "delivery-serviceability-service:127.0.0.1"]
  postgres:
    image: postgres:17-alpine
    network_mode: service:netns
    command: ["postgres", "-p", "15432", "-c", "wal_level=logical", "-c", "max_wal_senders=40", "-c", "max_replication_slots=40", "-c", "max_connections=600"]
    environment: { POSTGRES_USER: pmart, POSTGRES_PASSWORD: pmart-local, POSTGRES_DB: pmart, PGPORT: "15432" }
    volumes: [pgdata:/var/lib/postgresql/data, ./init-db.sql:/docker-entrypoint-initdb.d/10-init-db.sql:ro]
    healthcheck: { test: ["CMD-SHELL", "pg_isready -p 15432 -U pmart"], interval: 5s, timeout: 3s, retries: 30 }
  kafka:
    image: apache/kafka:4.1.1
    network_mode: service:netns
    environment:
      KAFKA_NODE_ID: 1
      KAFKA_PROCESS_ROLES: broker,controller
      KAFKA_CONTROLLER_QUORUM_VOTERS: 1@localhost:9093
      KAFKA_LISTENERS: PLAINTEXT://0.0.0.0:19092,CONTROLLER://0.0.0.0:9093,EXTERNAL://0.0.0.0:9092
      KAFKA_ADVERTISED_LISTENERS: PLAINTEXT://localhost:19092,EXTERNAL://localhost:9092
      KAFKA_LISTENER_SECURITY_PROTOCOL_MAP: PLAINTEXT:PLAINTEXT,CONTROLLER:PLAINTEXT,EXTERNAL:PLAINTEXT
      KAFKA_INTER_BROKER_LISTENER_NAME: PLAINTEXT
      KAFKA_CONTROLLER_LISTENER_NAMES: CONTROLLER
      KAFKA_OFFSETS_TOPIC_REPLICATION_FACTOR: 1
      KAFKA_TRANSACTION_STATE_LOG_REPLICATION_FACTOR: 1
      KAFKA_TRANSACTION_STATE_LOG_MIN_ISR: 1
      KAFKA_AUTO_CREATE_TOPICS_ENABLE: "true"
      KAFKA_LOG_DIRS: /var/lib/kafka/data
      KAFKA_HEAP_OPTS: ${KAFKA_HEAP:--Xmx768m -Xms256m}
      CLUSTER_ID: pmart-local-cluster-0000000001
    volumes: [kafkadata:/var/lib/kafka/data]
    healthcheck: { test: ["CMD-SHELL", "/opt/kafka/bin/kafka-broker-api-versions.sh --bootstrap-server localhost:19092 >/dev/null 2>&1"], interval: 10s, timeout: 10s, retries: 30 }
  connect:
    image: quay.io/debezium/connect:3.7
    network_mode: service:netns
    depends_on: { kafka: { condition: service_healthy }, postgres: { condition: service_healthy } }
    environment:
      BOOTSTRAP_SERVERS: localhost:19092
      GROUP_ID: pmart-connect
      CONFIG_STORAGE_TOPIC: _connect.configs
      OFFSET_STORAGE_TOPIC: _connect.offsets
      STATUS_STORAGE_TOPIC: _connect.status
      CONFIG_STORAGE_REPLICATION_FACTOR: 1
      OFFSET_STORAGE_REPLICATION_FACTOR: 1
      STATUS_STORAGE_REPLICATION_FACTOR: 1
      KEY_CONVERTER: org.apache.kafka.connect.storage.StringConverter
      VALUE_CONVERTER: org.apache.kafka.connect.storage.StringConverter
      HEAP_OPTS: ${CONNECT_HEAP:--Xmx768m -Xms256m}
    healthcheck: { test: ["CMD-SHELL", "curl -sf http://localhost:8083/connectors >/dev/null"], interval: 10s, timeout: 5s, retries: 30 }
  connector-registrar:
    image: postgres:17-alpine
    network_mode: service:netns
    depends_on: { connect: { condition: service_healthy } }
    entrypoint: ["/bin/sh", "/registrar/connector-registrar.sh"]
    environment: { CONNECT_URL: "http://localhost:8083", DB_HOST: localhost, DB_PORT: "15432", DB_USER: pmart, DB_PASSWORD: pmart-local, INTERVAL: "10" }
    volumes: [./connector-registrar.sh:/registrar/connector-registrar.sh:ro, ./connectors:/connectors:ro]
    restart: unless-stopped
  config-server:
    image: pmn/config-server:native
    network_mode: service:netns
    command: ["--spring.profiles.active=local", "-Xmx192m"]
    environment: { PMART_CONFIG_LOCAL_DIR: /config-repo }
    volumes: ["./pmart-config:/config-repo:ro"]
    restart: on-failure
  redis:
    image: redis:7-alpine
    network_mode: service:netns
    profiles: [shop, checkout, claim, skeleton, all]
  zipkin:
    image: openzipkin/zipkin:3
    network_mode: service:netns
    environment: { JAVA_OPTS: -Xmx256m }
    profiles: [observability, all]
  s3:   # SeaweedFS mini 는 8888·8080 등을 써서 netns 밖에 두고 8333 만 socat 으로 연결
    image: chrislusf/seaweedfs:4.48
    environment: { S3_ACCESS_KEY: pmart-local-s3, S3_SECRET_KEY: pmart-local-s3-secret }
    entrypoint:
      - sh
      - -c
      - >-
        umask 077 &&
        printf '{"identities":[{"name":"app","credentials":[{"accessKey":"%s","secretKey":"%s"}],"actions":["Admin","Read","List","Tagging","Write"]}]}'
        "$$S3_ACCESS_KEY" "$$S3_SECRET_KEY" > /tmp/s3.json &&
        chown seaweed /tmp/s3.json &&
        exec /entrypoint.sh mini -dir=/data -s3.config=/tmp/s3.json -admin.ui=false
        -s3.port.iceberg=0 -s3.port.lance=0 -bucket=pmart-product-content,pmart-customer
    volumes: [s3data:/data]
    profiles: [setup, shop, checkout, claim, all]
  s3-forward:
    image: alpine/socat:1.8.0.3
    network_mode: service:netns
    command: ["TCP-LISTEN:8333,fork,reuseaddr", "TCP:s3:8333"]
    profiles: [setup, shop, checkout, claim, all]
  elasticsearch:
    image: docker.elastic.co/elasticsearch/elasticsearch:8.18.0
    network_mode: service:netns
    command: ["sh", "-c", "bin/elasticsearch-plugin list | grep -q analysis-nori || bin/elasticsearch-plugin install --batch analysis-nori; exec /usr/local/bin/docker-entrypoint.sh eswrapper"]
    environment: { discovery.type: single-node, xpack.security.enabled: "false", action.auto_create_index: "+pmart-logs-*,+.*,-*", ES_JAVA_OPTS: "${ES_HEAP:--Xms512m -Xmx512m}" }
    volumes: [esdata:/usr/share/elasticsearch/data]
    healthcheck: { test: ["CMD-SHELL", "curl -s -o /dev/null http://127.0.0.1:9200/"], interval: 5s, timeout: 3s, retries: 120 }
    profiles: [search, all]
  es-init:
    image: curlimages/curl:8.14.1
    network_mode: service:netns
    restart: "no"
    entrypoint: ["sh", "/init/es-init.sh"]
    environment: { PMART_KIBANA_WAIT: "0", PMART_KIBANA_URL: "http://localhost:1", PMART_ES_URL: "http://localhost:9200" }
    volumes: [./es-init.sh:/init/es-init.sh:ro, ./es-indices:/init/indices:ro]
    depends_on: { elasticsearch: { condition: service_healthy } }
    profiles: [search, all]
  ai-postgres:
    image: pgvector/pgvector:pg17
    network_mode: service:netns
    command: ["postgres", "-p", "15433"]
    environment: { POSTGRES_USER: pmart, POSTGRES_PASSWORD: pmart-local, POSTGRES_DB: ai_assistant_service, PGPORT: "15433" }
    volumes: [aipgdata:/var/lib/postgresql/data]
    profiles: [ai, all]
volumes: { pgdata: {}, aipgdata: {}, kafkadata: {}, s3data: {}, esdata: {} }
```

### A.8 `runtime/profiles.txt`
```
# <앱> <profile...>   (코드 확인 기준 흐름, 2026-11-06). config-server 는 infra.yml, auth-service 는 공통(profile 없음 = 항상)
auth-service                     -
approval-service                 setup all
backoffice-bff                   setup all
product-service                  setup shop checkout claim search all
product-content-service          setup shop checkout claim all
pricing-service                  setup shop checkout claim all
storefront-service               setup shop checkout claim all
center-master-service            setup shop checkout claim all
delivery-serviceability-service  setup shop checkout claim all
mfc-inventory-service            setup shop checkout claim all
mfc-inbound-service              setup all
cdc-inventory-service            setup all
customer-service                 shop checkout claim all
cart-service                     shop checkout claim all
api-gateway                      shop checkout claim all
order-service                    checkout claim all
order-orchestration-service      checkout claim all
payment-service                  checkout claim all
mfc-capacity-service             checkout claim all
mfc-fulfillment-service          checkout claim all
delivery-capacity-service        checkout claim all
claim-service                    claim all
search-service                   search all
delivery-dispatch-service        skeleton all
delivery-execution-service       skeleton all
delivery-tracking-service        skeleton all
rider-service                    skeleton all
mfc-location-service             skeleton all
mfc-quality-service              skeleton all
fulfillment-routing-service      skeleton all
notification-service             skeleton all
audit-service                    skeleton all
case-service                     skeleton all
eureka-server                    all
ai-assistant-service             ai all
```
profile 을 이렇게 나눈 근거(코드 확인, 2026-11-06):
- HTTP 호출: order → product·product-content·customer·pricing·order-orchestration·delivery-capacity·center-master / order-orchestration → order·payment·mfc-inventory·mfc-fulfillment·mfc-capacity·delivery-capacity / cart → product·product-content·pricing·mfc-inventory / product-content → mfc-inventory / customer → delivery-serviceability / claim → order·payment / pricing → product / storefront → product-content / search → product(+ES) / delivery-capacity → center-master / mfc-inbound → mfc-inventory / backoffice-bff → approval / 모든 앱 → auth(JWKS)
- Kafka 구독: `platform.approval.v1`(approval) → product·pricing·product-content·center-master·delivery-serviceability·mfc-inbound / `commerce.product.v1` → pricing·product-content·storefront·cdc-inventory·mfc-inventory / `commerce.pricing.v1` → storefront / `platform.auth.v1` → customer / `order.order.v1` → cart·customer·claim / `order.payment.v1` → order-orchestration·claim / `order.claim.v1` → order-orchestration / `mfc.fulfillment.v1` → claim
- 골격(API 전부 501): delivery-dispatch, delivery-execution, delivery-tracking, rider, mfc-location, mfc-quality, fulfillment-routing, notification, audit, case

### A.9 `runtime/gen-apps.sh`
```bash
#!/bin/bash
# profiles.txt → apps.yml. IMAGE_TAG=native(기본)|jvm
cd "$(dirname "$0")"; TAG=${IMAGE_TAG:-native}
{
echo "# 생성 파일(gen-apps.sh). 키는 \${변수}로만 — 값은 up.sh 가 실행 시 .secrets 에서 주입"
echo "name: pmart-native"
echo "services:"
grep -vE '^\s*(#|$)' profiles.txt | while read app profs; do
  env=()
  [ "$TAG" = jvm ] && env+=("SPRING_PROFILES_ACTIVE=local" "JAVA_TOOL_OPTIONS=-Xmx\${APP_XMX:-256m}")
  case $app in
    payment-service) env+=("PMART_TOSS_SECRET_KEY=\${PMART_TOSS_SECRET_KEY:-}" "PMART_TOSS_CLIENT_KEY=\${PMART_TOSS_CLIENT_KEY:-}");;
    delivery-serviceability-service) env+=("PMART_KAKAO_REST_API_KEY=\${PMART_KAKAO_REST_API_KEY:-}");;
    auth-service) env+=("PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS=\${PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS:-}");;
  esac
  echo "  $app:"
  echo "    image: pmn/$app:$TAG"
  echo "    network_mode: service:netns"
  # eureka-server 네이티브는 실행 시 java.home 이 필요(Jersey 가 HijrahChronology 를 건드림)
  jh=""; [ "$app" = eureka-server ] && jh=", \"-Djava.home=/tmp\""
  [ "$TAG" = native ] && echo "    command: [\"--spring.profiles.active=local\", \"-Xmx\${APP_XMX:-256m}\"$jh]"
  if [ ${#env[@]} -gt 0 ]; then echo "    environment:"; for e in "${env[@]}"; do echo "      - \"$e\""; done; fi
  [ "$profs" != "-" ] && echo "    profiles: [$(echo $profs | sed 's/ /, /g')]"
  echo "    depends_on: [config-server]"
  echo "    restart: on-failure:5"
done
} > apps.yml
```

### A.10 `runtime/up.sh`
```bash
#!/bin/bash
# 사용: COMPOSE_PROFILES=checkout ./up.sh up -d   (compose 인자 그대로 전달)
# 키를 .secrets 에서 읽어 이 프로세스 환경변수로만 넘긴다(파일·화면에 남기지 않음)
cd "$(dirname "$0")"; S="${SECRETS_DIR:-../../pmart-backend/deploy/lan/.secrets}"   # 키 폴더(기본: pmart-native-check 옆의 pmart-backend)
rd() { [ -f "$S/$1" ] && tr -d '\r\n' < "$S/$1"; }
export PMART_TOSS_SECRET_KEY="$(rd toss-secret-key)" PMART_TOSS_CLIENT_KEY="$(rd toss-client-key)" PMART_KAKAO_REST_API_KEY="$(rd kakao-rest-api-key)"
export PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS="$(grep -oE "client-ids: *'[^']+'" pmart-config/auth-service-lan.yml | sed -E "s/client-ids: *'([^']+)'/\1/")"
exec docker compose -f infra.yml -f apps.yml "$@"
```

### A.11 `runtime/check-apps.sh`
```bash
#!/bin/bash
# 앱별 컨테이너 상태·재시작 횟수·/actuator/health·기동 시간
cd "$(dirname "$0")"; P=pmart-native-postgres-1
{ grep -vE '^\s*(#|$)' profiles.txt | awk '{print $1}'; echo config-server; } | while read a; do
  c=pmart-native-$a-1; st=$(docker inspect -f '{{.State.Status}} r={{.RestartCount}}' $c 2>/dev/null || echo missing)
  p=$(grep -A1 '^server:' pmart-config/$a.yml 2>/dev/null | grep -oE '[0-9]{4}'); [ $a = config-server ] && p=8888
  h=$(docker exec $P wget -qO- -T 3 http://localhost:$p/actuator/health 2>/dev/null | grep -oE '"status":"[A-Z_]+"' | head -1 | cut -d'"' -f4)
  t=$(docker logs $c 2>&1 | grep -oE 'Started [A-Za-z]+ in [0-9.]+ seconds' | tail -1 | grep -oE '[0-9.]+')
  printf "%-34s %-14s %-10s %s\n" $a "$st" "${h:-NONE}" "${t:+${t}s}"
done
```

### A.12 앱별 빌드 옵션 파일 (`scripts/native-args/`)
| 파일 | 내용 |
|---|---|
| `config-server.args` | `-H:-AddAllFileSystemProviders --initialize-at-build-time=org.bouncycastle --initialize-at-run-time=org.bouncycastle.jcajce.provider.drbg.DRBG$Default,org.bouncycastle.jcajce.provider.drbg.DRBG$NonceAndIV` |
| `eureka-server.args` | `-H:ConfigurationFileDirectories=/work/native-config/eureka-agent -H:ReflectionConfigurationFiles=/work/native-config/eureka-reflect.json` |
| `product-content-service.xmx`, `customer-service.xmx`, `delivery-tracking-service.xmx`, `notification-service.xmx` | `10g` (제한 없는 빌드용. `build-native-16g.sh` 는 9g 로 덮어씀) |

`native-config/eureka-reflect.json`:
```json
[
  {"name":"com.netflix.discovery.converters.EurekaJacksonCodec","allDeclaredFields":true,"allDeclaredMethods":true,"allDeclaredConstructors":true},
  {"name":"com.netflix.discovery.converters.wrappers.CodecWrappers","allDeclaredFields":true}
]
```

### A.13 나머지 스크립트(파일 참조)
- `scripts/jvm-build.sh` — JVM 비교 이미지(14장)
- `scripts/build-all.sh` — 제한 없이 native+jvm 일괄(검증 기록용)
- `scripts/build-all-12g.sh` — 12GB 제한 일괄 + 컨테이너 메모리 샘플링(8.5절 표의 출처)
- `scripts/measure-sizes.sh` — 앱별 content/desktop/gzip 크기와 36개 공유 레이어 합계(15.1절 출처)
- `scripts/mem-snapshot.sh` — 컨테이너별 Docker 표시값·cgroup anon·file(13장)
- `runtime/measure-profiles.sh` — profile 9개 메모리 실측(11장 출처)
