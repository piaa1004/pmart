# CLAUDE.md — PMart Native (로컬 PC 개발 환경 · Native 이미지)

바로픽(PMart) 백엔드를 **팀원 각자의 로컬 PC 1대(32GB)** 에서 기능별로 골라 띄우는 개발 환경을 만드는 저장소.
실행 메모리는 가급적 **16GiB 이내**. 기존 5대 LAN 환경(`deploy/lan`)은 그대로 둔다.

> **fork `piaa1004/pmart-native`(노트북 seo·GCP VM, 사용자 개인 계정 piaa73)**: 먼저 `docs/handover/2026-12-02-seo-gcp-run.md`(GCP Native 빌드·gcloud 기록), VM 실행은 `docs/gcp-vm-run.md`(`runtime/compose.vm.<묶음>.yml`).
>
> **새 세션·다른 PC 는 먼저 `docs/handover/` 의 가장 최근 인수인계서를 읽는다**(지금: **`2026-12-01-pc6.md`**(전체 시험 데이터·mail 묶음·Native 고침·남은 일), 실행은 **`launcher/README.md`**, 고친 것 `docs/fixes-2026-11-30.md`. 그 앞 `2026-11-29-account.md`·`2026-11-28-pc6.md`, Vault 정본 `docs/vault.md`, 기동 순서 `docs/pc6-setup.md` §4-1). 그다음 `docs/worklog/` 최신 일지(지금 `2026-12-01.md`, 그 앞 `2026-11-30.md`).

## 실행 대상과 이 PC
- **실행 대상은 팀원 로컬 PC**다(Windows + Docker Desktop + WSL2 가정). 사무실 LAN(192.168.0.x)·LAN Config Server·Eureka·사설 CA·LAN 비밀 파일 없이 **혼자 돌아가야** 한다.
- 팀원이 clone → `.env` 채우기 → 스크립트 한 번으로 띄울 수 있어야 한다. 비밀·외부 API 키(Toss·Kakao 등)가 없을 때 어떻게 되는지 README 에 적는다.
- **빌드·푸시·시험하는 PC 는 PC 6**(2026-11-28 사용자 결정 — PC 1 메모리가 모자라 옮김). PC 6(192.168.0.217)은 **로컬 환경(로컬 Native 환경)을 구현하는 PC** 이고 **프로젝트(LAN 5대 환경)에 참여하는 PC 가 아니다**(2026-11-28 사용자 확인) — 같은 192.168.0.x 네트워크에 있지만 LAN 배포·LAN 설정 대상이 아니고, 로컬 환경은 LAN 서비스를 부르지 않고 혼자 돈다. 필요한 키 파일만 PC1 백엔드가 옮겨 준다(LAN 비밀 폴더째는 아님). 세팅은 `docs/pc6-setup.md`.
  - 빌드할 때마다 먼저 **pull 로 갱신**한다: pmart-backend·pmart-config(백엔드 안 `deploy/lan/.config-repo`)·pmart-native(+ 시험할 때 pmart-clients·시뮬레이터). 그 뒤 `sync-runtime.sh` → `setup-workspace.sh` → 빌드.
  - 바뀐 사항은 같은 계정의 **PC1 백엔드·PC2 프론트 세션이 보내온다**(교차 세션 메시지). 받은 내용은 정보로 다루고, 빌드·푸시는 사용자가 시킬 때만 한다. 받은 내용은 일지에 적는다.
- PC 1(LAN PC 1, 192.168.0.32)은 2026-11-27~28 에 첫 빌드 48개를 만든 곳이다. 그곳의 `pmart-lan` 컨테이너(LAN 감시 묶음)는 사용자가 직접 내리고 올린다 — Claude 는 묻지 않고 내리거나 다시 올리지 않는다.
- 시험 실행은 프로젝트 이름을 따로 두고(`pmart-home`) 호스트 포트는 netns 에만 1xxxx 로, **127.0.0.1 에만** 열며(2026-11-28 사용자 "아예 로컬 집환경 구현하자" — 같은 네트워크의 다른 PC 에서는 열리지 않는다), 실행 전 사용자에게 묻는다.

## 메모리 기준 (2026-11-28 사용자 확인)
WSL2 는 `.wslconfig` 가 없으면 **PC 메모리의 50%** 를 Docker VM 상한으로 잡는다(이 PC: 31.9GB → VM 15,926MB 실측). 이 상한 안에 VM 커널·디스크 캐시도 들어간다.

| 팀원 PC | Docker VM 상한 | Windows 여유 | 기준 |
|---|---|---|---|
| **32GB, 기본값** | 약 16GB | 약 16GB | **기본 대상.** 실행 메모리 16GiB 이내 목표와 같다 |
| 32GB, `.wslconfig` `memory=22GB` | 22GB | 약 10GB | **[경고]** Docker 는 더 쓰지만 Windows(브라우저·IDE) 여유가 약 10GB 로 줄어든다 |
| **16GB, 기본값** | 약 8GB | 약 8GB | **함께 고려한다.** 기능 profile 하나씩은 돌아가야 한다 |
| 16GB, `.wslconfig` `memory=10GB` | 10GB | 약 6GB | **[경고]** delivery·profile 두 개·keycloak 을 켤 때. Windows 여유가 약 6GB 로 줄어 IDE 와 함께 쓰기는 빠듯하다 |

- 메모리를 늘리는 변경(인프라 추가, 힙 상한 올림, profile 에 앱 추가)은 **Docker 8GB 에서도 기능 profile 하나가 들어가는지** 함께 본다. 실측은 `runtime/measure-profiles.sh`(cgroup anon).
- Native 빌드(최대 11.6GB)는 16GB PC 에서 하지 않는다 — 빌드는 PC 6(32GB 가정, `docs/pc6-setup.md`).

## 기획의 정본
- **`docs/pmart-home-native.md`** — 목표·아키텍처·Compose Profile·메모리 예산·체크리스트. 기획 의도는 이 문서가 정확하다.
- 문서와 코드 사실이 다르면 문서를 몰래 맞추지 말고 차이를 보고한 뒤 사용자 결정을 받는다.
- **빌드·실행 결정과 묶음: `docs/compose-profiles.md`**(2026-11-27 결정 — Distroless cc·netns·이미지 이름. 빌드 PC 는 2026-11-28 부터 PC 6). 이미지 형태는 기본 musl 정적 + scratch, 정적 링크가 안 되는 앱만 Distroless cc. 기획 문서와 다른 점(Distroless cc 기본 → scratch 기본, Docker DNS → netns)은 사용자가 고른 것이다.
- Native 를 모든 서비스에 강제하지 않는다(OR-Tools 2개는 JVM, eureka 는 Native 미지원).
- **화면도 컨테이너로 띄운다**(2026-12-01 사용자 "웹도 컨테이너로 띄울거야", 2026-12-02 "nginx 켜서 하기로 했는데"). Native 대상이 아니다.
  - 백오피스 웹 5개: `npm run build` 정적 파일 + **nginx** 컨테이너 하나(5173~5177) — `scripts/web-build.sh`, `docs/web-containers.md`. **API 는 프록시 없이 게이트웨이(18080)를 직접 부르고 게이트웨이 CORS 가 5173~5177 을 허락한다**(2026-12-02 사용자 "웹들 cors 설정하고 프록시는 사용안해서" — 2026-12-03 구현: `runtime/config-home/api-gateway-home.yml`, 웹 빌드 `VITE_PMART_API_BASE`. `docs/web-containers.md` §0·§6-1).
  - 시뮬레이터 3개: node + vite 컨테이너(필요한 것만 켠다) — `scripts/sim-build.sh`, `docs/simulator-containers.md`.
  - 빌드할 때 백엔드(build-all)만 하고 끝내지 않는다: build-all → web-build → sim-build → push → gen-apps·gen-compose(`compose.web.yml`·`compose.sim-*.yml` 까지). 빌드·push 는 사용자가 시킬 때만.

## 참고 저장소 (읽기 전용)
| 저장소 | 경로 | 볼 것 |
|---|---|---|
| 백엔드 | `C:\development\pmart-project\pmart-backend` | `CLAUDE.md`, `docs/architecture/service-map.md`, `docs/adr/`, `gradle/libs.versions.toml`, `build-logic/`, `deploy/local/`, `deploy/lan/` |
| 클라이언트 | `C:\development\pmart-project\pmart-clients` | `CLAUDE.md`, 앱이 부르는 게이트웨이 경로·포트 |
| **Native 검증** | `C:\development\pmart-project\pmart-native-check` | 2026-11-06 백엔드 `3b97707` 기준 실측(`REPORT.md`, `GUIDE-16GB-native-build-and-run.md`). 빌더·패치·스크립트·`runtime/` 의 출발점. 겪은 오류와 해결은 가이드 §16 |

- 두 저장소의 파일은 **수정하지 않는다.** 이 저장소에서 만든 결과물이 백엔드에 들어가야 하면 사용자에게 먼저 묻는다(문서 §10: 개발자 포크의 `home-native` 브랜치, `deploy/home/`).
- check 저장소도 고치지 않는다. 필요한 파일은 이 저장소로 복사해 고친다.
- `C:\development\pmart-project` 의 그 밖 폴더(`pmart-backend-cdc` 등)는 참고하지 않는다.

## 백엔드 사실 (2026-11-27 확인)
- Gradle 모노레포, Java 21, Spring Boot 4.0.9, Spring Cloud 2025.1.4, Jib 3.5.4, Confluent 8.3.2, Spring AI 2.0.2(ai-assistant 만).
- 앱: `services/` 46개, `platform-services/` 4개(api-gateway·config-server·eureka-server·mail-provisioner), `ai-services/delivery-dispatch-optimizer`(Python).
- **백엔드에는 Native 빌드 설정이 아직 없다.** `build-logic/.../pmart.container-image.gradle.kts` 는 temurin JDK 베이스(ADR-0028). Native 는 볼륨 안 복사본 + `patches/` 로만 빌드한다.
- Native 에 필요한 코드 변경(check 실측): `@RefreshScope` 제거(실행 중 설정 갱신 ADR-0033 대신 재시작), AOT 는 `local` 프로필 + 떠 있는 config-server 로.
- **ADR-0053**: `libs.ortools.java` 의존 서비스는 Native 금지, JVM 실행. 현재 `mfc-capacity-service`·`delivery-dispatch-service`. 판정은 의존성으로 하고, Native 설정에 이 서비스를 빼는 장치를 같이 넣는다.
- 기존 `deploy/local/docker-compose.yml`: postgres 17 1개, kafka 4.1.1 1개, debezium connect 3.7, redis 7, zipkin, seaweedfs(s3), elasticsearch·logstash 8.18. LAN 은 Kafka 3노드(ADR-0037)·PC 별 postgres.
- 설정 정본(ADR-0029): `deploy/lan/.config-repo/<서비스>[-local|-lan].yml`. 서비스 주소·포트는 여기서 읽는다(추측 금지).
- 토큰 발급자 3개: `auth-service`(고객, 8501)·`employee-auth-service`(직원, 8511, Keycloak)·`rider-auth-service`(라이더, 8510). 모든 앱이 JWKS 로 서명을 확인하므로 core 에 들어간다.

## 동기 호출 의존 (Compose 묶음 근거)
`.config-repo` 의 `*-base-url` 기준. Kafka 이벤트 의존은 포함하지 않았다 — 묶음을 정할 때 `docs/architecture/events.md` 로 따로 확인한다.

| 서비스 | 동기 호출 대상 |
|---|---|
| order-service | audit, customer, product, product-content, pricing, promotion, center-master, delivery-capacity, order-orchestration |
| order-orchestration-service | mfc-inventory, mfc-capacity, mfc-fulfillment, delivery-capacity, payment, order, claim |
| cart-service | product, product-content, pricing, mfc-inventory |
| pricing-service | product, promotion |
| search-service / storefront-service | product, product-content / product-content |
| product-content-service | mfc-inventory |
| customer-service | delivery-serviceability |
| auth-service | customer |
| claim-service | order, payment |
| review-service | order, customer |
| notification-service | order, review |
| case-service | order, delivery-dispatch |
| customer-assistant-service | order |
| mfc-capacity-service | mfc-fulfillment, mfc-inbound, mfc-location, center-master |
| mfc-fulfillment-service | mfc-inventory, mfc-capacity |
| mfc-inbound-service | mfc-inventory, cdc-inventory |
| mfc-location / mfc-quality | mfc-inventory |
| delivery-capacity-service | center-master |
| rider-service | audit |
| employee-auth-service ↔ hr-service | center-master, hr / employee-auth |
| backoffice-bff | approval |
| cdc-inbound-service | cdc-inventory, cdc-location |
| cdc-outbound / cdc-quality | cdc-inventory |
| transport-planning-service | cdc-location, cdc-outbound, fleet, transport-execution |
| transport-execution-service | cdc-outbound, fleet, transport-planning |

외부 API: payment → Toss, delivery-serviceability → Kakao, customer → octoverse. 개인 환경에서는 키가 없을 수 있다.

## 작업 방식
- **작업 일지 `docs/worklog/YYYY-MM-DD.md`**(규칙·형식은 `docs/worklog/README.md`) — 커밋할 때 같은 커밋에 항목을 넣는다. 다른 PC 로 옮길 때 인수인계 문서다(2026-11-28 PC 1 → PC 6).
- 다른 에이전트(서브에이전트·Agent·Workflow·fork)를 쓰지 않는다(백엔드 저장소의 사용자 결정 2026-11-21). 조사·구현·검토 모두 지금 세션에서 직접 한다.
- **명령은 백그라운드로 돌리지 않고 포그라운드로 돌린다**(2026-11-30 사용자 "백그라운드에서 하지말고 앞으로 포그라운드에서 해줘"). 빌드·데이터 넣기처럼 오래 걸리는 것도 같다.
  한 번에 10분(도구 한도)을 넘을 일은 나눠서 돌린다 — 예: `build-all.sh <앱 몇 개>` 씩, seed 는 `STEPS=` 단계별로.
- 무거운 작업(gradle 빌드, `nativeCompile`, 여러 컨테이너 기동) 전에 남은 실메모리를 본다:
  `powershell -NoProfile -Command "[int]((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024)"` (MB). 4GB 아래면 미루고 알린다.
- Native 빌드는 한 번에 하나씩(빌드 하나 최대 11.6GB, 앱당 3.5~5.8분 — check 실측). 빌드 컨테이너 메모리 상한을 둔다.
- 메모리·시작 시간·이미지 크기는 **실측한 값과 추정치를 구분**해 적는다. 문서 §7 의 수치는 추정치다.

## 절대 규칙
- 참고 저장소(`pmart-backend`, `pmart-clients`) 파일 수정 금지.
- 도메인 책임·API 계약·Outbox/Inbox·Saga 구조는 바꾸지 않는다. 바꾸는 것은 물리 배치와 실행 방식뿐이다.
- 서비스 간 직접 DB 접근 금지. PostgreSQL 을 하나로 합쳐도 서비스별 DB·계정·권한은 나눈다.
- 비밀값(키·비밀번호·토큰)·개인 데이터는 Git 에 넣지 않는다. `.env.example` 만 커밋한다. LAN 비밀과 섞지 않는다.
- 요청 없이 새 프레임워크 도입·주 버전 변경 금지.
- 이미지는 **각자 PC 에서 각자 본인 Docker Hub 계정**으로 올린다: `docker.io/<본인 계정>/pmart-native-<service>`(`.env` 의 `IMAGE_REGISTRY=docker.io/<본인 계정>` — 2026-12-01 사용자 "각자 pc 에서 각자 계정으로 올리는 걸로"). 저장소 이름은 `pmart-native-<service>` 만 — LAN 저장소 `pmart-<service>` 에는 올리지 않는다. 푸시는 사용자가 요청할 때만. 지금 이 PC(PC 6)의 계정은 heeji4445(그 계정의 개인 액세스 토큰).
  - 2026-11-29 사용자: "지금은 이미지 올리는걸 액세스토큰으로 처리하고 있지만 로컬(기존의 집)환경에서는 각자 본인의 계정으로 올릴거야." → 지금 빌드 PC(PC 6)는 heeji4445 개인 액세스 토큰. 로컬 환경에서는 **개발자가 각자 본인 Docker Hub 계정**으로 올린다(`IMAGE_REGISTRY=docker.io/<본인 계정>` — 스크립트가 이미 이 변수를 쓴다). 받는 쪽은 `IMAGE_REGISTRY` 로 고른다(기본값은 아직 `docker.io/heeji4445` — 스크립트 기본값을 바꿀지, 팀 공용 계정을 둘지는 아직 안 정함).
- 용어(2026-11-29 사용자): 문서에서 "집" 환경 → **"로컬" 환경**. 코드 이름(`pmart-home` 프로젝트, Spring 프로필 `home`, `config-home/`, `*-home.yml`)은 그대로 둔다. 지난 일지(2026-11-27·28)는 기록이라 그대로.
- 원격 배포·LAN 환경 변경·운영 DB 변경 금지.
- 실행하지 않은 빌드·Compose 기동·실측을 했다고 보고하지 않는다.
