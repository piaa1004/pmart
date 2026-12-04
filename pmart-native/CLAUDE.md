# CLAUDE.md — PMart Native (GCP VM 개발 환경 · Native 이미지)

바로픽(PMart) 백엔드를 **GCP VM 한 대(e2 맞춤형 6 vCPU · 42GB, Ubuntu 24.04)** 에서 기능별 compose 파일로 띄우는 개발 환경을 만드는 저장소.
2026-12-02 사용자 결정으로 **VM 전용**이 됐다(그 전 대상이던 32GB Windows PC 는 메모리가 모자라 그만둠 — 지난 내용은 `docs/archive/`). 기존 5대 LAN 환경(`deploy/lan`)은 그대로 둔다 — 이 저장소는 LAN 구조가 아니다.

> **다른 팀원 PC 에서 이 저장소를 bundle 로 받았다면** — 아래 개인 값(GCP `pmart-123`·SSH `SEO`·Docker Hub `piaa73`·IP·도메인)은 원래 주인 것이다. 먼저 **`docs/team-guide/README.md`**("DM 으로 받은 팀원 PC 라면")와 `00-시작하기.md` 를 읽고 그 사람의 값·계정으로 진행한다. 이미지는 각자 빌드, 시험 데이터는 시킬 때만.

> **새 세션은 먼저 `docs/handover/` 의 가장 최근 인수인계서를 읽는다**(지금: **`2026-12-05-monorepo.md`** — 한 저장소 piaa1004/pmart·README·저장소 정리·남은 일. 그 앞 `2026-12-02-vm-refactor.md` 는 VM 전용 리팩토링). 운용은 **`docs/vm-setup.md`**, 작업 내역 `docs/vm-refactor-2026-12-02.md`, 실행기 `launcher/README.md`. 그다음 `docs/worklog/` 최신 일지. 그 앞 인수인계서(`2026-12-01-pc6.md` 등)는 PC 시절 기록.

## 실행 대상
- **실행 VM** `pmart-run`(GCP 프로젝트 `pmart-123`, `asia-northeast3-a`): 앱·DB·Kafka·Vault·Keycloak·ES·감시(Prometheus·Alertmanager·Grafana)·로그(Kibana·logstash-logs·filebeat)·Swagger UI 를 모두 한 netns 로 띄운다. LAN Config Server·Eureka·LAN CA·LAN 비밀 없이 혼자 돈다.
- 접속은 **고정 공개 IP + HTTPS**(VM 전용 사설 CA `runtime/tls/tls.sh`), GCP 방화벽은 사용자 IP 만. 주소는 `runtime/.env` 의 `PMART_PUBLIC_HOST` 하나에서 나온다.
- **nginx 는 정적 파일만 준다(프록시 금지, 2026-12-02 사용자).** 화면은 게이트웨이 `https://<IP>:8443` 을 직접 부르고 **CORS 는 api-gateway**(`runtime/config-home/api-gateway-home.yml`).
- **빌드는 별도 빌드 VM**(`pmart-build`, 기본 c3-highcpu-22 Spot · 100GB) — 빌드할 때만 만들고 **끝나면 반드시 지운다**(비용). `ops/build-vm.sh`.
- 개발자 PC(Windows Git Bash)에서는 `ops/`(VM 만들기·올리기·터널·CA 신뢰·폰 앱)만 돌린다. 이 PC 에는 Python 이 없다(gcloud 는 딸린 Python — `ops/_gcp.sh`).
- VM 생성·삭제·push 는 비용·외부 영향이 있어 **사용자가 시킬 때만** 한다. 저장소는 VM 에서 clone 하지 않고 PC 의 clone 을 tar 로 올린다.

## 메모리 기준 (VM 42GB)
- 인프라는 늘 켠다(끄는 옵션 `PMART_OFF` 없음). 힙: Native 512m · JVM 1g · Kafka 2g · Connect 1.5g · ES 2g · Postgres shared_buffers 1GB.
- `all` + 감시·로그 ≈ 21~23GiB 는 **추정**. 실측은 VM 에서 `runtime/measure-profiles.sh`(cgroup anon). 메모리를 늘리는 변경은 `all` 이 42GB 안에 여유 있게 들어가는지 본다.
- Native 빌드(최대 11.6GB)는 실행 VM 에서 하지 않는다 — 빌드 VM. 빌드 전 남은 메모리는 `/proc/meminfo` MemAvailable(`build-all.sh`).
- 기록: 2026-11-28~12-01 의 PC 기준(WSL2 16GB 상한, `.wslconfig` 표)은 `docs/archive/pc6-setup.md`·지난 일지.

## 기획의 정본
- **`docs/pmart-home-native.md`** — 목표·아키텍처·Compose Profile·메모리 예산·체크리스트. 기획 의도는 이 문서가 정확하다.
- 문서와 코드 사실이 다르면 문서를 몰래 맞추지 말고 차이를 보고한 뒤 사용자 결정을 받는다.
- **빌드·실행 결정과 묶음: `docs/compose-profiles.md`**(2026-11-27 결정 — Distroless cc·netns·이미지 이름. 빌드는 2026-12-02 부터 별도 빌드 VM). 이미지 형태는 기본 musl 정적 + scratch, 정적 링크가 안 되는 앱만 Distroless cc. 기획 문서와 다른 점(Distroless cc 기본 → scratch 기본, Docker DNS → netns)은 사용자가 고른 것이다.
- Native 를 모든 서비스에 강제하지 않는다(OR-Tools 2개는 JVM, eureka 는 Native 미지원).
- **화면도 컨테이너로 띄운다**(2026-12-01 사용자 "웹도 컨테이너로 띄울거야"). Native 대상이 아니다.
  - 백오피스 웹 5개 + Swagger UI: `npm run build` 정적 파일 + **nginx** 컨테이너 하나(443·8444~8447·8090, TLS, **정적만 — 프록시 없음**) — `scripts/web-build.sh`, `docs/web-containers.md`.
  - 시뮬레이터 3개: node + vite 컨테이너(VM 127.0.0.1:15180~15182) — `scripts/sim-build.sh`, `docs/simulator-containers.md`.
  - 빌드할 때 백엔드(build-all)만 하고 끝내지 않는다: build-all → web-build → sim-build → push → gen-apps·gen-compose(`compose.web.yml`·`compose.sim-*.yml` 까지). 빌드·push 는 사용자가 시킬 때만.

## 참고 저장소 (읽기 전용)
| 저장소 | 경로 | 볼 것 |
|---|---|---|
| 백엔드 | `C:\development\pmart-project\pmart-backend`(fork piaa1004/pmart-backend, 원본 code-and-pick — 읽기 전용) | `CLAUDE.md`, `docs/architecture/service-map.md`, `docs/adr/`, `gradle/libs.versions.toml`, `build-logic/`, `deploy/local/`, `deploy/lan/` |
| 클라이언트 | `C:\development\pmart-project\pmart-clients`(fork piaa1004/pmart-clients) | `CLAUDE.md`, 앱이 부르는 게이트웨이 경로·포트 |
| **Native 검증** | `pmart-native-check`(PC 6 에만 — 노트북 seo 에는 없음) | 2026-11-06 백엔드 `3b97707` 기준 실측(`REPORT.md`, `GUIDE-16GB-native-build-and-run.md`). 빌더·패치·스크립트·`runtime/` 의 출발점. 겪은 오류와 해결은 가이드 §16 |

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
- **작업 내역·진행 보고는 md 파일로 남긴다**(2026-12-02 사용자 "이런 내역들은 md 파일로 만들어야지") — `docs/` 아래, 채팅에는 요약과 경로.
- **작업 일지 `docs/worklog/YYYY-MM-DD.md`**(규칙·형식은 `docs/worklog/README.md`) — 커밋할 때 같은 커밋에 항목을 넣는다. 다른 PC 로 옮길 때 인수인계 문서다(2026-11-28 PC 1 → PC 6).
- 다른 에이전트(서브에이전트·Agent·Workflow·fork)를 쓰지 않는다(백엔드 저장소의 사용자 결정 2026-11-21). 조사·구현·검토 모두 지금 세션에서 직접 한다.
- **명령은 백그라운드로 돌리지 않고 포그라운드로 돌린다**(2026-11-30 사용자 "백그라운드에서 하지말고 앞으로 포그라운드에서 해줘"). 빌드·데이터 넣기처럼 오래 걸리는 것도 같다.
  한 번에 10분(도구 한도)을 넘을 일은 나눠서 돌린다 — 예: `build-all.sh <앱 몇 개>` 씩, seed 는 `STEPS=` 단계별로.
- 무거운 작업(Native 빌드·여러 컨테이너 기동) 전에 남은 실메모리를 본다: VM 에서 `awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo`(MB). 4GB 아래면 미루고 알린다.
- Native 빌드는 한 번에 하나씩(빌드 하나 최대 11.6GB, 앱당 3.5~5.8분 — check 실측). 빌드 컨테이너 메모리 상한을 둔다.
- 메모리·시작 시간·이미지 크기는 **실측한 값과 추정치를 구분**해 적는다. 문서 §7 의 수치는 추정치다.

## 절대 규칙
- 참고 저장소(`pmart-backend`, `pmart-clients`) 파일 수정 금지.
- 도메인 책임·API 계약·Outbox/Inbox·Saga 구조는 바꾸지 않는다. 바꾸는 것은 물리 배치와 실행 방식뿐이다.
- 서비스 간 직접 DB 접근 금지. PostgreSQL 을 하나로 합쳐도 서비스별 DB·계정·권한은 나눈다.
- 비밀값(키·비밀번호·토큰)·개인 데이터는 Git 에 넣지 않는다. `.env.example` 만 커밋한다. LAN 비밀과 섞지 않는다.
- 요청 없이 새 프레임워크 도입·주 버전 변경 금지.
- 이미지는 **사용자 본인 Docker Hub 계정 `docker.io/piaa73`** 로만 올리고 받는다(2026-12-02 사용자 "도커 허브는 본인 계정으로"): `docker.io/piaa73/pmart-native-<service>`. 다른 계정(heeji4445 등)은 받기 용도로도 쓰지 않는다. 저장소 이름은 `pmart-native-<service>` 만 — LAN 저장소 `pmart-<service>` 에는 올리지 않는다. 푸시는 사용자가 요청할 때만. 태그 확인은 Docker Hub API(`docker manifest inspect` 반복 금지 — pull 한도).
- 용어(2026-11-29 사용자): 문서에서 "집" 환경 → **"로컬" 환경**. 코드 이름(`pmart-home` 프로젝트, Spring 프로필 `home`, `config-home/`, `*-home.yml`)은 그대로 둔다. 지난 일지(2026-11-27·28)는 기록이라 그대로.
- 원격 배포·LAN 환경 변경·운영 DB 변경 금지.
- 실행하지 않은 빌드·Compose 기동·실측을 했다고 보고하지 않는다.
