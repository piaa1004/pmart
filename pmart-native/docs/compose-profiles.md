> **2026-12-02: 실행 대상이 GCP VM(42GB) 하나로 바뀌었다 — §3-2, [`vm-setup.md`](vm-setup.md).** 아래 §0·§3-0 의 수치·PC 이야기는 32GB Windows PC 시절 기록이다.

# Native 이미지 빌드와 기능별 Docker Compose 묶음

- 상태(2026-11-28 06시): 이미지 48개(Native 46 + JVM 2) 빌드, **profile 9개(all 제외)를 모두 콜드 스타트로 띄워 앱 전부 UP·재시작 0** 확인. 고친 앱 4개는 다시 빌드했다. 헬스(UP)까지만 봤고 업무 흐름(주문 등)은 아직 시험하지 않았다.

## 0. 실측 (PC 1, 백엔드 `423e19f`, 태그 `423e19f-cc55aaa9`)
| 대상 | 결과 | 빌드 시간 | 실행 파일 | 빌드 최대 메모리(Peak RSS) | 비고 |
|---|---|---|---|---|---|
| 빌더 `pmh/builder:25` | 성공 | 1분 32초 | — | — | GraalVM CE 25.0.2, 이미지 2.5GB. **glibc 2.39**(debian12 의 2.36 보다 높다 → 동적 예외가 생기면 실행 이미지를 debian13 기반으로 바꿔야 한다) |
| config-server | 성공(정적 → scratch) | 195초 | 202MB | 7.70GB | 띄워 확인: 헬스 UP, 기동 0.44초, 메모리 81MiB, `pmart`/`pmart-local` 로 `auth-service/local` 설정을 받음 |
| ai-assistant-service | 성공(정적 → scratch) | 263초 | 250MB | 9.11GB | 아직 띄우지 않았다 |
| customer-assistant-service | 성공(정적 → scratch) | 258초 | 250MB | 9.04GB | `ai` profile 에서 UP |
| auth-service | 성공(정적 → scratch) | 249초 | 249MB | 9.22GB | `ai` profile 에서 UP |
| employee-auth-service | 성공(정적 → scratch) | 245초 | 249MB | 8.96GB | 처음엔 기동 실패 → 아래 두 가지를 고치고 다시 빌드해 UP. 직원 토큰 발급(`dev-tokens`, 역할 MD) HTTP 200 |

`ai` profile 실행(2026-11-27 23시 50분, `docker stats`, 컨테이너 11개): 합계 **약 2.5GiB**.
- 앱(Native): ai-assistant 164MiB · auth 209MiB · employee-auth 116MiB · customer-assistant 113MiB · config-server 112MiB. 기동 0.9~1.5초.
- 인프라: connect 1.19GiB · kafka 390MiB · postgres 167MiB · ai-postgres 57MiB.
- 앱이 postgres 보다 먼저 떠서 1~2번 재시작한 뒤 UP 이 된다(다음에 손볼 것).

### 전체 빌드 (2026-11-27 22:51 ~ 11-28 03:35, PC 1, 한 번에 하나씩, 포그라운드)
- **Native 46개 모두 성공, 모두 정적(musl) → scratch.** Distroless 로 돌린 앱은 없다(`native-args/<app>.dynamic` 없음).
- 빌드 시간 합계 198분(앱당 평균 259초, 197~310초). 빌드 최대 메모리 7.14~11.55GB — 10GB 를 넘은 앱: product-content·storefront·mfc-inventory·customer·review·delivery-tracking(11.2~11.6GB).
- 실행 파일 183~290MB, 합계 약 11.1GB(압축 전, 이미지마다 따로라 중복 제거가 안 된다).
- JVM 2개(mfc-capacity·delivery-dispatch, OR-Tools): Jib 이미지, mfc-capacity 1.2GB(압축 전). Jib 의 LAN 이름 `pmart-<app>` 은 지웠다.
- 실패는 첫 config-server 한 번(상한 10GB 로 낮췄을 때, 137)뿐.
- 빌드 동안 Windows 의 바로 쓸 수 있는 메모리 7.4~10.9GB(pmart-lan 멈춤, Slack·Chrome 끔). Docker VM 이 잡은 캐시를 다시 써서 12GB 아래에서도 빌드가 됐다.
- 디스크: Docker 디스크 파일 76.5GB(D:). `docker system df` 이미지 31.7GB · 볼륨 21.5GB(`pmh-work`·`pmh-gradle`) · 빌드 캐시 32.3GB.

고친 것:
1. **DB 두 개가 없었다.** 백엔드 `deploy/local/init-db.sql` 에 `employee_auth_service`·`hr_service` 가 없다(pmart-config 의 `*-local.yml` 은 쓴다). `runtime/init/init-db-home.sql` 에 추가하고 postgres 초기화에 붙였다. 이미 있는 볼륨에는 그 파일을 psql 로 한 번 실행한다.
2. **employee-auth 의 `TokensController` 가 생성자로 `HttpServletRequest` 를 받는다.** Spring 이 실행 중에 만드는 JDK 프록시를 AOT 가 등록하지 않아 `MissingReflectionRegistrationError`. 백엔드는 고치지 않고 `native-config/employee-auth-service/reachability-metadata.json` 에 프록시를 등록했다. `native-build.sh` 는 `native-config/<app>/` 가 있으면 빌드에 넣는다.

### profile 실행 (2026-11-28, PC 1, `runtime/measure-profiles.sh`, 결과 `logs/profile-memory.txt`)
profile 마다 `down` → `up -d`(볼륨 유지) → 재시작이 멈춘 뒤 30초 → `check-apps.sh`·`docker stats` 합계. 앱 수에는 config-server·auth(공통)가 들어 있다.

| profile | 앱 UP | 재시작 | 다 뜰 때까지 | 앱 anon | 인프라 anon | **합계 anon** | cgroup 합계(캐시 포함) |
|---|---|---|---|---|---|---|---|
| delivery | 29/29 | 0 | 42초 | 3.8GiB | 1.8GiB | **5.6GiB** | 6.8GiB |
| checkout | 24/24 | 0 | 36초 | 2.8GiB | 1.7GiB | **4.5GiB** | 5.4GiB |
| search | 5/5 | 0 | 36초 | 0.4GiB | 3.2GiB(ES 1.0·logstash 0.5) | **3.7GiB** | 4.2GiB |
| mfc | 13/13 | 0 | 38초 | 1.7GiB | 1.6GiB | **3.2GiB** | 4.7GiB |
| setup | 14/14 | 0 | 38초 | 1.4GiB | 1.7GiB | **3.1GiB** | 3.6GiB |
| shop | 14/14 | 0 | 35초 | 1.4GiB | 1.5GiB | **3.0GiB** | 3.4GiB |
| cdc | 14/14 | 0 | 37초 | 1.4GiB | 1.6GiB | **2.9GiB** | 4.6GiB |
| backoffice | 10/10 | 0 | 36초 | 1.0GiB | 1.9GiB | **2.9GiB** | 3.5GiB |
| ai | 5/5 | 0 | 35초 | 0.4GiB | 1.8GiB | **2.2GiB** | 2.8GiB |
| mfc + keycloak | 13/13 + Keycloak | 0 | Keycloak 40초 | 1.7GiB | 2.0GiB | **3.6GiB** | — |

- 메모리는 `runtime/mem-snapshot.sh` 가 Docker VM 의 cgroup 에서 직접 읽은 값(2026-11-28 06시 30분~07시, 컨테이너별 값은 `logs/mem-<profile>.tsv`). anon = 프로세스 메모리, 캐시(file)는 메모리가 모자라면 커널이 돌려받는다. 기동 직후 쉬는 상태 값이고 요청을 받으면 늘어난다.
- 컨테이너 하나: Native 앱 84~137MiB(대부분 110~120), config-server 약 78MiB, JVM 앱(mfc-capacity·delivery-dispatch) 400~450MiB. 인프라: connect 0.54~1.04GiB(가장 큼), kafka 0.47~0.59GiB, postgres 0.24~0.55GiB(앱 수에 따라), elasticsearch 1.0GiB, logstash 0.52GiB, s3 0.12~0.16GiB, ai-postgres 28MiB, redis 2MiB.
- 같은 날 앞선 `docker stats` 측정은 netns 를 함께 쓰는 컨테이너에 0.5~1GiB 를 얹어 보여 줘서 위 값보다 컸다(delivery 8.7GiB 등). 그 값은 쓰지 않는다.
- search 첫 측정에서 `es-init.sh` 가 이 PC 작업 폴더에서만 CRLF 줄끝이어서 es-init 이 실패하고 logstash 가 안 떴다(Git 안은 LF — 팀원 clone 은 문제없음). 고친 뒤 다시 쟀다.
- `all` 은 띄우지 않았다(앱 50개, 16GiB 예산 밖으로 예상).

PC 메모리별 평가(**추정** — 위 32GB PC 실측 + WSL2 기본 상한 50% 로 셈, 16GB PC 에서는 아직 재지 않았다. 기준표는 CLAUDE.md "메모리 기준"):
| profile(합계 anon / 캐시 포함) | 32GB 기본(Docker 16GB) | 32GB `memory=22GB` **[경고]** Windows 여유 약 10GB | 16GB 기본(Docker 8GB) | 16GB `memory=10GB` **[경고]** Windows 여유 약 6GB |
|---|---|---|---|---|
| ai·cdc·backoffice·shop·setup·mfc(2.2~3.2 / 2.8~4.7GiB) | 여유 | 여유 | 된다 | 여유 |
| search·checkout(3.7~4.5 / 4.2~5.4GiB) | 여유 | 여유 | 된다 | 여유 |
| delivery(5.6 / 6.8GiB) | 여유 | 여유 | **빠듯하다**(요청을 받으면 8GB 에 가까워진다) | 된다 |
| 두 개 같이(예 checkout+search 약 7GiB) | 된다 | 된다 | **넘을 수 있다** | 빠듯하다 |
| 직원 profile + keycloak(+0.5GiB, 예 mfc 3.6GiB) | 여유 | 여유 | 된다 | 여유 |
| all(앱 50개) | 시험하지 않음 | 시험하지 않음 | 안 된다 | 안 된다 |
| Native 빌드(최대 11.6GB) | 된다(PC 1 실측) | 된다 | 안 된다 | 안 된다 |

profile 실행에서 고친 것(4개 앱 다시 빌드, 모두 정적 → scratch):
3. **api-gateway**: 11-06 이후 생긴 경로별 허용 목록 `access/user-type-allowlist.txt` 가 Native 리소스에 안 들어갔다 → `native-config/api-gateway/reachability-metadata.json` 의 `resources`.
4. **mfc-inventory·cdc-inventory**: `@Transactional` 로 이미 CGLIB 프록시가 되는 클래스를 `@Lazy` 로 또 주입하면 Native 에서 두 프록시 클래스 이름이 겹쳐 `CglibAopProxy$SerializableNoOp cannot be cast to Dispatcher`. `patches/apply-native.sh` 4단계가 작업 복사본에서 `ObjectProvider` 로 바꾼다(호출할 때 꺼내는 것은 같다). 새 `@Lazy` 주입이 생기면 패치가 멈추고 알린다.
5. **delivery-execution**: employee-auth 와 같은 `HttpServletRequest` 프록시 → `native-config/delivery-execution-service/`. 백엔드에서 이 주입을 하는 곳은 이 둘뿐이다(2026-11-28 grep).
6. **cdc 6개(cdc-location·cdc-quality·cdc-inbound·fleet·transport-planning·transport-execution)**: pmart-config 에 `-local.yml` 이 없어 DB 주소가 없다(`-lan.yml` 만 있다). 정본은 건드리지 않고 `runtime/config-home/<app>-local.yml` 을 두고 config-server 가 pmart-config 다음에 이 폴더도 읽게 했다. 서비스 이름 주소(`http://cdc-location-service:8602` 등)는 netns 안에서 풀리지 않아 localhost 로 덮었다. **pmart-config 정본에 이 파일들이 들어가야 한다**(백엔드 세션에 요청할 일).
7. **기동 순서**: 앱이 postgres 준비 전에 떠서 Flyway 실패로 `on-failure:5` 를 다 써 버리고 멈췄다(checkout 첫 실행에서 audit). `gen-apps.sh` 가 앱마다 postgres·kafka `service_healthy` 를 기다리게 했다 → 모든 profile 재시작 0.

### 직원 로그인 Keycloak 토글 (2026-11-28)
- profile `keycloak`(infra.yml, Keycloak 26.8.1 — LAN 과 같은 판). `up.sh` 가 COMPOSE_PROFILES 에 keycloak 이 있으면 employee-auth 를 Spring 프로필 `local,keycloak` 으로 띄우고(설정 `config-home/employee-auth-service-keycloak.yml`), 없으면 `local` 로 띄우고 Keycloak 컨테이너를 멈춘다.
- Native 이미지(AOT 는 local 로 빌드)에서도 실행할 때 프로필을 더하면 설정을 읽는다 — `The following 2 profiles are active: "local", "keycloak"` 확인. employee-auth 의 Keycloak 클라이언트는 조건 없는 Bean 이라 다시 빌드할 필요가 없었다.
- realm: `scripts/home-realm.py` 가 백엔드 LAN realm 을 바꾼다(클라이언트 비밀 → 로컬 고정값, 콜백 → 게이트웨이 18080, 백채널 로그아웃 → localhost:8511, 메일 서버 제거, 시험 직원 2명). 로그인 화면 테마는 그대로. `sync-runtime.sh` 가 만든다.
- 확인(`keycloak-login-test.py`): 게이트웨이 로그인 시작 302 → Keycloak 화면 → 아이디·비밀번호 → 콜백 → 티켓 → `/employee-auth/tokens` 200, 운영자 HOME-STAFF-1·역할 MD. 틀린 비밀번호는 다시 로그인 화면. 끄면 로그인 시작이 `422 CONFIG_REQUIRED`(전과 같다), dev-tokens 는 그대로 된다. 다시 켜면 realm·사용자가 남아 있다.
- 브라우저로 직접 백오피스 화면(pmart-clients)까지는 아직 띄워 보지 않았다.
- **hr 은 붙이지 않았다**: 계정 발급이 사서함(메일 서버·mail-provisioner) → Keycloak 사용자 순서라 메일 서버 없이는 끝나지 않는다. 또 hr 의 Keycloak 관리 클라이언트는 `@ConditionalOnExpression`(admin-base-url·client-secret) Bean 이라 Native 에서는 빌드할 때 굳는다 — 붙이려면 그 값을 준 AOT 로 hr 을 다시 빌드해야 한다.

### home 프로필 — LAN 기능·운영 규칙을 로컬로 (2026-11-28, 설정만)
- 모든 앱이 `local,home` 으로 뜬다(gen-apps.sh·up.sh, Keycloak 을 켜면 employee-auth 는 `local,home,keycloak`). 설정은 `runtime/config-home/<앱>-home.yml` 16개 — LAN `-lan.yml` 에서 주소·비밀이 아닌 기능·규칙을 가져왔다. 뒤 프로필이라 local 값을 이긴다(config-server 가 home 파일을 먼저 내려 주는 것 확인).
- 설정만으로 켜지는 것(지금 이미지 그대로): payment `test-auto`(기본 켬, `PMART_PAYMENT_TEST_AUTO=false` 로 끔), mfc-inbound `dev-arrivals`·자동 보충(보충 CDC `CDC01`), 금칙어·욕설(case·delivery-execution), 본사 승인 기준(mfc-inventory·mfc-quality), 재가입 막는 기간, 배차 재시도, ETA 주기, storefront 탭, 검색 교정, 직원 역할 직접 수정·refresh 쿠키(CSRF 키는 로컬 고정값).
- **다시 빌드해야 켜지는 것**(파일에 `[다시 빌드]` 표시, AOT 때 Bean 조건): auth `dev-customer-token`, employee-auth `dev-token-exchange`, 사진 저장 S3 4곳(case·delivery-execution·mfc-quality·rider). `native-build.sh` 는 이제 AOT 프로필 `local,home` 으로 빌드한다.
- 외부 키: `runtime/.env` 또는 `SECRETS_DIR`(키 파일 폴더, 파일 이름은 LAN `.secrets` 와 같다) — 카카오·카카오 모빌리티·카카오 admin·octoverse·FCM·토스. 값은 up.sh 가 환경변수로만 넘긴다(Git·파일에 남기지 않음). 비면 그 기능만 꺼진다.
- 가져오지 않은 것: api-gateway `lb://`(LAN 구조·Eureka), LAN 데이터 ID(프로모션 보상 ID, 시험 고객 계정 ID), Kafka `auto.offset.reset`·재출고 시작 시각(LAN 전환용 값), Ollama·의미 검색(별도 결정).
- S3 를 mfc·backoffice profile 에도 붙이고 버킷 5개(storefront·case·delivery-evidence·mfc-quality-evidence·rider)를 더 만든다.
- 확인: mfc profile 콜드 스타트 13/13 UP·재시작 0, anon 3.9GiB. 다른 profile 은 PC 1 메모리가 4GB 아래로 내려가 다시 재지 못했다.

알아 둘 것: DB 오류가 나면 Flyway 가 오류 종류를 리플렉션으로 가리는데, Native 에 그 정보가 없어서 진짜 원인 대신 `NoSuchMethodException ... isFlywaySpecificVersionOf` 만 보인다. 이 오류가 보이면 postgres 로그(`FATAL`)를 먼저 본다.

- 첫 config-server 빌드는 실패했다. 남은 메모리가 9.5GB라 빌드 컨테이너 상한을 10GB, 힙을 7GB 로 낮췄는데 종료 코드 137(메모리 부족)이 났다. 기본값(상한 14GB, 힙 10GB)으로 다시 해서 성공했다. **빌드 컨테이너 상한을 10GB 아래로 낮추지 않는다.**
- 이 PC 에서는 빌드 전에 pmart-lan 을 멈추고 Slack·Chrome 을 끄고, Windows 에서 바로 쓸 수 있는 메모리가 12GB 이상인 것을 확인했다.
- 출발점: **`../pmart-native-check`** — 2026-11-06 백엔드 `3b97707` 기준 Native 빌드·실행 실측(36/36 빌드, 35 기동, claim 흐름 Native 4.0GB). 빌더·패치·스크립트·`netns` 실행 구조를 가져와 현재 백엔드에 맞춘다.
- 근거: `docs/pmart-home-native.md`(기획), check 의 `REPORT.md`·`GUIDE-16GB-native-build-and-run.md`, 백엔드 `deploy/lan/.config-repo/*-base-url`(동기 호출), `docs/architecture/events.md`(이벤트).
- 실행 대상: 팀원 로컬 PC 32GB(CLAUDE.md "실행 대상과 이 PC").

## 1. 결정 (2026-11-27 사용자 "추천대로")

| 항목 | 결정 | 이유 |
|---|---|---|
| 목적 | 서비스별 **Native 이미지**. JVM 은 OR-Tools 서비스 2개(ADR-0053)와 팀원이 고치는 중인 서비스만 | 기획 §11 |
| 이미지 형태 | 2026-11-27 사용자 결정. **기본: musl 완전 정적 + `FROM scratch`**(check 방식). **정적 링크가 안 되는 앱만 glibc 동적 + `gcr.io/distroless/cc-debian12:nonroot`**(`native-args/<app>.dynamic` 또는 `LINK=dynamic`, libz 는 debian12 에서 넣음) — 기획 §4 의 Distroless cc 는 이 예외용. 실행 이미지는 결과 실행 파일로 고른다(라벨 `pmart.native.base`) | check 에서 36개 검증(musl + scratch). 동적이면 빌드 직후 공유 라이브러리와 glibc 판(≤ 2.36)을 검사한다(`native-build.sh`). 빌더의 glibc 가 2.39 라 동적 예외가 생기면 debian13 기반으로 바꿔야 한다(§0). Distroless 쪽은 **아직 빌드·실행하지 않았다.** 베이스 이미지(약 37MB, 압축 전)는 모든 이미지가 같이 쓴다 |
| 네트워크 | **`netns` 공유 네트워크**(모든 앱·인프라 `network_mode: service:netns`) | `local` 프로필의 `localhost:<포트>` 가 그대로 동작 → 설정 파일 무수정, AOT 도 같은 `local` 로 빌드해 이미지와 설정이 저절로 맞는다. 기획 §9 의 Docker DNS + `home` 프로필 안은 쓰지 않는다 |
| 설정 | pmart-config 를 고정 커밋으로 받아 config-server(native 파일 저장소)에 마운트. `home` 프로필 파일은 만들지 않는다 | 위와 같음. 외부 키는 실행 때 환경변수로만 |
| 빌드 위치 | **별도 빌드 VM**(2026-12-02 사용자 — e2-highmem-8, 쓸 때만 만들고 지운다, `ops/build-vm.sh`). 그 전: PC 1 → PC 6 | 빌드 하나 최대 11.6GB → 한 PC 에서 동시에 2개 불가 |
| 빌드 소스 | Docker 볼륨 안 **복사본**(`git remote` 삭제) + `patches/` | 원본 무수정, LAN `build/jib-image.digest` 를 건드리지 않음 |
| 올리기 | **사용자 본인 Docker Hub 계정 `docker.io/piaa73`**(2026-12-02 — 빌드 VM 에서 push, `IMAGE_REGISTRY` 기본값), 저장소 **`pmart-native-<service>`**, 태그는 **앱마다 `runtime/images.env`**(2026-11-28 — `<백엔드 sha7>-c<config sha7>-n<빌드 입력 해시>`, 처음 48개는 `<백엔드 sha7>-c<config sha7>`), `latest` 없음 | 기존 `pmart-<service>`(LAN JVM, 55개 저장소) 와 분리. `pmart-native-*` 저장소 없음 확인. 설정 커밋을 태그에 넣는 이유는 AOT 가 빌드 때 설정을 굳히기 때문 |
| OR-Tools 2개 | mfc-capacity·delivery-dispatch 는 JVM. **같은 고정 커밋으로 Jib 이미지를 만들어 `pmart-native-<service>:<같은 태그>` 로** 둔다(라벨 `pmart.runtime=jvm`). Jib 이 붙인 LAN 이름 `pmart-<service>` 는 지운다 | ADR-0053. LAN 이미지는 다른 커밋일 수 있어 설정 짝이 어긋난다. check 는 11-10 ADR 전이라 Native 로 빌드했다 — 되돌린다 |
| 컨테이너 | 빌드할 때 사용자가 컨테이너를 내린다(사용자 2026-11-27). Claude 는 묻지 않고 내리지 않는다 | 빌드 메모리 확보 |

## 2. check 이후 바뀐 것 (반영할 일)
1. **앱 36 → 50개.** 새로 넣을 것: cdc-inbound·cdc-location·cdc-outbound·cdc-quality, transport-planning·transport-execution, fleet, hr, employee-auth, rider-auth, promotion, review, customer-assistant, mail-provisioner(로컬 환경에서는 띄우지 않음).
2. **골격이던 배송 서비스가 구현됨** → check 의 `skeleton` 묶음은 없앤다.
3. **`@RefreshScope` 다시 찾기** — check 는 7개 서비스 9곳. 새 서비스에 생겼을 수 있다(check 가이드 §18 명령).
4. **ADR-0053** — OR-Tools 2개를 Native 대상에서 빼는 장치(의존성으로 판정)를 빌드 스크립트에 넣는다.
5. **eureka-server** — Native 미지원(등록 API 404), 로컬 환경은 쓰지 않으므로 빌드하지 않는다.
6. 백엔드 `init-db.sql`·`pmart-config` 사본·ES 색인 정의를 현재 것으로 다시 복사.
7. **이미지 형태**: 기본은 check 와 같은 musl + scratch, 정적 링크가 안 되는 앱만 glibc + Distroless cc(2026-11-27). Distroless 로 돌리는 앱은 메모리를 따로 잰다.

## 3-0. 2026-11-29 구조 — 인프라는 항상, profile 은 앱만 (PC 시절 기록 — 2026-12-02 부터는 §3-2: 끄는 옵션 PMART_OFF 없음)
사용자 결정. §3 표의 "인프라" 열과 §0 의 메모리 값은 그 전 구조 것이다.

| 구분 | 대상 |
|---|---|
| 항상(끌 수 없음) | netns, postgres, kafka, connect(+registrar), redis, s3, config-server, auth-service |
| 기본 켬, `PMART_OFF` 로 끔 | `es`(elasticsearch·es-init·logstash), `keycloak`, `zipkin`, `pgvector`(ai-postgres) |
| 필요할 때만 | 메일 서버, Ollama(아직 없음) |
| Vault | 항상 켜기로 정함 — **아직 미구현**(`docs/vault.md`) |

- 고른 묶음이 꼭 쓰는 것은 끄라고 해도 켠다: `search` → es, `ai` → pgvector, `all` → 전부.
- logstash 는 product-content 가 있는 묶음(setup·shop·checkout·delivery·search)에서만 — 없을 때 돌면 콘텐츠 사건이 `search-index.DLT` 로 빠져 색인에 상품명이 빈다. 꺼져 있는 동안 사건은 Kafka 에 남는다.
- keycloak 이 켜지면 employee-auth 는 `local,home,keycloak`.
- `api-gateway` 를 setup·search·ai 에도 넣었다.
- 묶음 바꾸기: `runtime/switch.sh <묶음[,묶음]>`(인프라 컨테이너는 그대로).
- 새 RAG 는 구현이 끝난 뒤 별도 `rag` profile.

**실측(PC 6, 2026-11-29, 옛 이미지 `423e19f-cc55aaa9`, 쉬는 상태)**: mfc 13/13 UP·재시작 0, anon **5,087MiB**(앱 1,652 / 인프라 3,435), cgroup current 9,461MiB(캐시 포함). 인프라 anon: elasticsearch 1,019 · connect 805 · keycloak 551 · kafka 409 · postgres 220 · zipkin 201 · s3 146 · ai-postgres 4 · redis 2MiB. `switch.sh` 로 mfc → backoffice → mfc 전부 UP.
- **[경고] 16GB PC 기본값(Docker 8GB)**: mfc 는 anon 이 들어가지만 여유가 적다. delivery 는 약 7.7GiB 로 **안 들어갈 것(추정)** → `PMART_OFF=es,keycloak,zipkin`(약 1.8GiB 줄어듦, 실측 합) 또는 `.wslconfig memory=10GB`(Windows 여유 약 6GB).
- 아직 안 잰 것: logstash 가 뜨는 묶음, mfc 밖의 묶음, `PMART_OFF` 로 끈 상태, 8GB 상한에서의 기동.

## 3. 묶음 (profile)

> **2026-12-01 RAG·검색 사본 반영 — 아래 표에 반영함**(백엔드 `6f481c9`·pmart-config `db24632`): 게이트웨이가 상품 검색·자동완성·필터·카테고리 이미지·최근 검색어·고객 주문 목록을 **hybrid-query-service**(전 rag-query)로 보낸다 → `hybrid-query-service` 를 `shop checkout delivery search ai`, 그 색인 사본(sku-availability·search-categories·order-search)을 채우는 `search-service` 를 `shop checkout delivery search` 에. `embedding-service`·`chunking-service`·`integration-service` 는 `ai`. 이 묶음들은 `PMART_OFF=es` 여도 ES 를 켠다(up.sh). 로컬 설정 `runtime/config-home/hybrid-query-service-home.yml`(상품 검색·주문 사본 켬, 의미 검색·답 생성 끔 — Ollama 없음), embedding DB 는 `runtime/init/init-ai-db-home.sql`(ai-postgres). 아래 표의 메모리 값은 그 전 것이다.

check 처럼 **서비스마다 속한 profile 을 모두 적는다**(`profiles.txt` → `gen-apps.sh` → `apps.yml`). 여러 profile 을 함께 켜도 겹치는 서비스는 한 번만 뜨고, 묶음 사이의 선후를 스크립트로 풀 필요가 없다.

**2026-12-01 갱신**(`runtime/profiles.txt` 에서 뽑음 — 백엔드 `6f481c9`·pmart-config `db24632` 기준). 서비스 수는 `docker compose config --services`(인프라·Vault 준비 컨테이너 vault-keys·vault-setup 포함, 기본값 = es·keycloak·zipkin·pgvector 켬) 실측 — 새 이미지(RAG 포함) 기준.

**공통 — 어느 묶음이든 늘 뜬다**
- 항상(profile 없음): netns, vault, **vault-keys·vault-setup**(한 번 돌고 끝 — Vault 준비, 2026-12-01), config-server, postgres, kafka, connect, connector-registrar, redis, s3, s3-forward, **auth-service**
- 늘 켬(VM, 2026-12-02): elasticsearch + es-init, keycloak, zipkin, ai-postgres(pgvector), 감시·로그(§3-2). logstash(색인)는 setup·shop·checkout·delivery·search 에서만

| 묶음 | 확인할 흐름 | 켜기 | 앱(서비스 이름의 `-service` 생략) | 서비스 수 | 같이 켤 시뮬레이터 |
|---|---|---|---|---|---|
| `setup` | 승인 → 상품·가격·센터·권역·초기 재고 등록(시험 데이터 넣기) | `launcher/2-up.sh setup` · `compose.setup.yml` | api-gateway, center-master, approval, backoffice-bff, product, product-content, pricing, promotion, storefront, delivery-serviceability, mfc-inventory, mfc-inbound, cdc-inventory | 32 | — |
| `shop` | 회원·주소→MFC, 상품 탐색·**검색**, 장바구니, 리뷰 | `2-up.sh shop` · `compose.shop.yml` | api-gateway, center-master, product, product-content, pricing, promotion, storefront, delivery-serviceability, mfc-inventory, customer, cart, review, **search, hybrid-query** | 33 | — (고객앱은 폰 — `launcher/8-app.sh customer`) |
| `checkout` | shop + 주문·결제 사가 + 작업 지시 + 취소·환불, **주문 목록(hybrid-query)** | `2-up.sh checkout` · `compose.checkout.yml` | shop + order, order-orchestration, payment, claim, audit, notification, fulfillment-routing, mfc-fulfillment, mfc-capacity(JVM), delivery-capacity | 43 | MFC(주문 넣기) |
| `delivery` | checkout + 배차 → 픽업 → 전달 | `2-up.sh delivery` · `compose.delivery.yml` | checkout + rider-auth, rider, delivery-dispatch(JVM), delivery-execution, delivery-tracking | 48 | 라이더(관제는 + `backoffice`) |
| `mfc` | 직원 로그인 + MFC 작업·입고·위치·품질 | `2-up.sh mfc` · `compose.mfc.yml` | api-gateway, center-master, employee-auth, hr, mfc-inventory, mfc-inbound, mfc-fulfillment, mfc-capacity(JVM), mfc-location, mfc-quality, cdc-inventory | 29 | MFC(주문 넣기는 + `checkout`) |
| `cdc` | 직원 로그인 + CDC·운송 | `2-up.sh cdc` · `compose.cdc.yml` | api-gateway, center-master, employee-auth, hr, cdc-inventory, cdc-location, cdc-inbound, cdc-outbound, cdc-quality, fleet, transport-planning, transport-execution | 30 | CDC |
| `backoffice` | 직원 로그인 + 승인·사건·감사(GRANT 승인 포함) | `2-up.sh backoffice` · `compose.backoffice.yml` | api-gateway, center-master, employee-auth, hr, backoffice-bff, approval, case, audit | 26 | — |
| `search` | 상품 검색·자동완성·필터(hybrid-query) + 색인 사본(search-service) | `2-up.sh search` · `compose.search.yml` | api-gateway, product, product-content, search, hybrid-query | 24 | — |
| `ai` | 운영자·고객 RAG 질문(hybrid-query), 문서 청크·임베딩, 옛 상담 | `2-up.sh ai` · `compose.ai.yml` | api-gateway, employee-auth, hybrid-query, embedding, chunking, integration, ai-assistant, customer-assistant | 26 | — |
| `first` | **첫 기동·시험 데이터 넣기** — setup·backoffice·mfc·mail·cdc 를 합친 것 | `docker compose -f compose.first.yml up -d` · `2-up.sh setup,backoffice,mfc,mail,cdc` | 위 다섯 묶음의 앱 합집합 | 51 | — |
| `mail` | 직원 계정 발급 — 인사 등록 → 사서함 → Keycloak → 안내 메일 | `2-up.sh setup,backoffice,mfc,mail` 처럼 **다른 묶음과 같이** | mail-provisioner + mailserver·mail-accounts-init·roundcube(웹메일 127.0.0.1:18190) | 22 | — |
| `all` | 전체 | `2-up.sh all` · `compose.all.yml` | 52개 앱(eureka 제외, config-server 는 인프라) | 73 | — |

- 여러 묶음은 쉼표로(`launcher/2-up.sh checkout,backoffice`) — compose 파일은 묶음 하나씩이라 여러 묶음은 `up.sh`(2-up) 로. 겹치는 서비스는 한 번만 뜬다.
- 백오피스 웹: `launcher/7-web.sh up`(컨테이너 — https://<IP>·:8444~:8447, profile `web`) — `docs/web-containers.md`. 화면별 같이 켤 묶음은 그 문서 §4.
- 시뮬레이터: `launcher/7-sim.sh up mfc|cdc|rider`(컨테이너, VM 127.0.0.1:15180~15182 — PC 는 터널) — `docs/simulator-containers.md`. compose profile 은 `sim-mfc`·`sim-cdc`·`sim-rider`(묶음과 따로 고른다).
- 같이 넣을 시험 데이터: `launcher/6-seed-all.sh`(LAN 과 같은 전체 — `setup,backoffice,mfc,mail,cdc` 로 띄운 뒤) 또는 `5-seed.sh`(작게). 고객 흐름(checkout·delivery)은 고객앱 로그인으로 고객이 하나 있어야 한다.
- 메모리: 아래 §0·§3-0 의 값은 이 갱신 전(RAG·hybrid-query 없을 때) 실측이다. 새 구성 실측은 아직 없다.
- `compose.<묶음>.yml` 커밋본은 이미지 push 전까지 옛 판(RAG 없음)이다 — push 뒤 `runtime/gen-compose.sh` 로 다시 만든다(서비스 수가 위 표와 같아진다).

- check 의 `claim` profile 은 `checkout` 에 합쳤다 — order-orchestration 이 claim 을 동기로 부른다(시스템 자동 전체 취소).
- 확인할 것: mfc-capacity 가 동기로 부르는 mfc-inbound·mfc-location 은 checkout·delivery 에 없다(작업자 "다음 작업 받기"·피킹 순서 용). 주문 흐름에서 필요하면 넣는다.
- 묶음은 동기 호출 기준이다(CLAUDE.md 표). 이벤트 구독자는 빠져도 토픽에 남았다가 나중에 따라잡는다. 다만 이벤트로만 이어진 흐름(예: 배송은 mfc-fulfillment 의 `ShipmentReady`·`PackageHandedOver` 필요)은 시나리오마다 `events.md` 로 확인한다.
- 직원 토큰: Keycloak 은 늘 켠다(브라우저 직원 로그인 — 게이트웨이 HTTPS /iam). 스크립트용은 employee-auth 의 `dev-tokens`·`dev-token-exchange`.
- 기록: 2026-11-28 옛 표(RAG 없음)로 profile 9개를 띄워 앱이 모두 UP(§0). 2026-11-30~12-01 PC 6 에서 setup·backoffice·mfc·mail·cdc·delivery·ai 를 띄워 시험 데이터·시험을 돌렸다(일지). **위 새 표(hybrid-query·RAG 포함)로는 아직 띄워 보지 않았다.**

## 3-2. GCP VM(e2 맞춤형 6 vCPU · 42GB, Ubuntu) — 2026-12-02 부터 유일한 실행 대상

2026-12-02 사용자 결정으로 pmart-native 는 **VM 전용**이 됐다(32GB Windows PC 용 장치 — `PMART_OFF`·`PMART_TARGET`·`infra.vm.yml`·`compose.vm.*`·127.0.0.1 전용 포트·Windows 경로 — 는 없앴다). 위 §0·§3-0 의 PC 실측은 기록으로 남긴다. 운용은 [`vm-setup.md`](vm-setup.md).

| 항목 | 값 |
|---|---|
| 인프라 | **늘 켠다**(끄는 옵션 없음): DB·Kafka·connect·Vault·config-server·redis·s3·elasticsearch·keycloak·ai-postgres·zipkin + 감시(prometheus·alertmanager·grafana·es-exporter·kafka-exporter) + 로그(kibana·logstash-logs·filebeat·log-janitor). logstash(검색 색인)만 setup·shop·checkout·delivery·search·all |
| 이미지 계정 `IMAGE_REGISTRY` | `docker.io/piaa73`(사용자 본인 계정) |
| 힙 | Native `APP_XMX` 512m · JVM `JVM_XMX` 1g(product-content 1g) · kafka 2g · connect 1.5g · ES 2g · logstash 512m ×2 · zipkin 512m · postgres `shared_buffers` 1GB(`shm_size` 1g) |
| `mem_limit` | keycloak 2g · kibana 1.5g · logstash-logs 1.5g · prometheus 1g · mailserver 1g · grafana 512m · vault 512m · web 256m · sim 1g |
| 포트 | 공개(방화벽 — 사용자 IP 만): 443·8443~8447·8090·3000·5601. 127.0.0.1 만: 18080·18180·19090·19095·19411·18190·15180~15182 |
| employee-auth | 늘 `local,home,keycloak` |
| 키·Vault·인증서 폴더 | `~/pmart/pmart-keys` · `~/pmart/.pmart-vault` · `~/pmart/.pmart-tls`(pmart-native 의 부모 아래 — 기본값) |
| ES | 하나(상품 검색 + 로그 `pmart-logs-*`). LAN 은 둘(ADR-0038) — VM 한 대라 합쳤다 |

**메모리 예상(추정 — VM 실측 전)**: `all` + 감시·로그 ≈ 21~23GiB(앱 6~7 + 기존 인프라 9~10 + 감시·로그 약 5). 실측은 VM 에서 `runtime/measure-profiles.sh` 로 잰다.

**여러 묶음을 함께**: `docker compose -f compose.all.yml up -d --remove-orphans`, 또는 `COMPOSE_PROFILES=delivery,backoffice ./up.sh up -d`, 또는 자주 쓰는 조합을 파일로 `BUNDLES="ops=delivery,backoffice,mfc" ./gen-compose.sh` → `compose.ops.yml`.

**[주의] 이미지 태그**: 지금 `images.env`(백엔드 `4b03ac0` 등 혼합 57개)는 `piaa73` 에 없다(2026-12-02 Hub API 57/57 404). 게이트웨이(HTTPS 조건)·웹(nginx 정적·자리 바꾸기)·employee-auth 는 이번 바뀜 때문에도 **다시 빌드해야 한다** — 빌드 VM(`ops/build-vm.sh`)으로 전부 빌드·push 한 뒤 띄운다.

**아직 안 한 것**: 빌드 VM 빌드·push, 실행 VM 기동·실측(VM 생성은 사용자 승인 뒤).

## 3-1. 기능별 조합 — PC1 백엔드 전달(LAN 기준, 2026-11-29)과 지금 로컬 profile 비교

> PC1 백엔드가 사용자 요청으로 전함: "서비스 기동 순서와 **기능별로 띄울 조합**을 pmart-native 저장소 문서에 남겨 주세요. 기능마다 다른 조합으로 열게 됩니다." 근거(그쪽): pmart-config `*.yml` 의 서비스 간 호출 주소(`lb://`·`http://`) — 코드 기본값으로만 부르는 의존(예 backoffice-bff)은 빠질 수 있어 기동 후 health·로그로 확인 필요. 정본 참고: pmart-backend `docs/architecture/service-map.md`, `deploy/lan/lan-power.sh`, `docs/vault/vault-server.md`. 기동 순서는 `docs/archive/pc6-setup.md` §4-1.
> **아직 `runtime/profiles.txt` 에 반영하지 않았다** — 아래 "차이" 를 보고 사용자가 정한다(묶음 기준 동기 호출 = 같은 profile, §3).

**공통 기반(LAN)**: postgres·kafka·redis·Vault·config-server·eureka·api-gateway. 로컬은 netns·postgres·kafka·connect·config-server·auth(+ profile 마다 api-gateway·redis) — **eureka 없음**(Native 미지원, netns 의 localhost 로 대신), **Vault 아직 없음**(`docs/vault.md`), mail-provisioner 없음.

| 기능 | LAN 조합(전달받은 그대로) | 지금 로컬 profile | 차이(로컬에 없는 것) |
|---|---|---|---|
| 고객 로그인·내 정보 | auth, customer(→ claim·order·delivery-serviceability 를 일부 화면에서) | `shop` | order·claim(=`checkout` 에만) |
| 상품 조회·검색 | product, product-content, pricing, promotion, mfc-inventory(→ approval), storefront, search + es(색인은 Kafka·connect) | `shop` + `search` | approval(mfc-inventory 가 부름 — `setup`·`backoffice` 에만). search 는 별도 profile |
| 장바구니 | 상품 조합 + cart | `shop` | 위와 같음 |
| 주문·결제(TEST_AUTO) | 상품 조합 + customer, order, order-orchestration, payment, claim, audit, center-master, delivery-capacity, **delivery-dispatch**, fulfillment-routing, mfc-capacity(→ hr·mail-provisioner·mfc-inbound·mfc-location·mfc-quality), mfc-fulfillment — 가장 큼 | `checkout` | delivery-dispatch(JVM, `delivery` 에만), hr·mfc-inbound·mfc-location·mfc-quality(§3 의 "확인할 것" 과 같음), mail-provisioner(로컬 없음). 로컬 `checkout` 에는 notification 도 있음 |
| 백오피스(직원) | keycloak, employee-auth, hr(→ mail-provisioner), backoffice-bff, approval, audit, case(→ order·delivery-dispatch), center-master + 그 화면의 업무 서비스 | `backoffice`(+ `keycloak` 토글) | order·delivery-dispatch(case 가 부름) |
| MFC 현장 | mfc-inventory·location·quality·inbound·fulfillment·capacity, approval, pricing, center-master, hr, cdc-inventory·outbound(입고) | `mfc` | approval·pricing·cdc-outbound |
| CDC·TMS | cdc-inventory·location·inbound·outbound·quality, product, fleet, transport-planning·execution | `cdc` | product |
| 배송·라이더 | rider-auth, rider, delivery-serviceability·capacity·dispatch·execution·tracking(tracking 은 redis), center-master | `delivery`(= checkout 전체 + 배송) | (로컬이 더 큼 — 주문부터 이어 보려고 checkout 을 포함) |
| 리뷰·알림 | review(→ customer·order·product-content·center-master), notification(→ order·review) | review=`shop`, notification=`checkout` | review 가 부르는 order 는 `checkout` 에만 |
| 새 RAG | integration → chunking(es) → embedding(rag-pgvector·**ollama**) → rag-query(es·embedding). 옛 ai-assistant·customer-assistant 제외(ADR-0097) | 없음(지금 `ai` 는 옛 두 서비스) | 4개 모두 + es·rag-pgvector·ollama. 이미지도 아직 없음(빌드 전) |

**정할 것(사용자)**
1. LAN 조합을 그대로 새 profile 로 둘지(이름 예 `login`·`catalog`·`cart`·`order`·`staff`·`mfc-floor`·`cdc-tms`·`rider`·`review`·`rag`) / 지금 profile 에 "차이" 만 보탤지. 보태면 메모리가 늘어난다 → Docker 8GB 에서 profile 하나가 들어가는지 `measure-profiles.sh` 로 다시 잰다(CLAUDE.md).
2. mail-provisioner·Ollama 를 로컬에 둘지(지금은 둘 다 없음 — hr 계정 발급·임베딩이 안 됨).
3. 새 RAG 4개: Native 가능 여부는 첫 빌드에서 확인.

## 4. 파일 구성 (check 를 옮겨 와서)

```text
builder/Dockerfile               # GraalVM CE 25 + Temurin 21 + musl·zlib(정적 빌드용)
patches/apply-native.sh          # build-logic Native 플러그인·AOT 인자 + @RefreshScope 제거(diff 대신 기준 줄 찾아 넣기)
scripts/
├── setup-workspace.sh           # 백엔드 고정 SHA → 볼륨 복사본, remote 삭제, 패치 적용
├── native-build.sh <app>        # 앱 하나 (netns·config-server 기동 상태에서 AOT)
├── build-all.sh                 # 순차 전체(OR-Tools·eureka 자동 제외, 이미 있으면 건너뜀)
├── push.sh                      # pmart-native-<app>:<태그> 푸시(이미 있으면 건너뜀)
├── sync-runtime.sh              # 커밋 고정 → runtime/versions.env + 실행 파일 복사(원본 읽기만)
├── jvm-build.sh <app>           # OR-Tools 서비스 JVM(Jib) 이미지
└── native-args/<app>.args|.xmx|.dynamic  # 앱별 빌드 옵션·힙·동적 링크 예외(→ Distroless)
runtime/
├── infra.yml                    # netns·postgres·kafka·connect·config-server·redis·s3·es·rag-pgvector·zipkin
├── profiles.txt                 # <앱> <profile...> — 정본
├── gen-apps.sh                  # profiles.txt → apps.yml (직접 고치지 않음)
├── gen-compose.sh               # infra.yml + apps.yml → compose.<묶음>.yml 11개(2026-12-01 사용자 "묶음별 파일 여러 개") — 손으로만, 이미지 push 뒤
├── compose.<묶음>.yml (생성·커밋) # 묶음 하나 = 파일 하나(앱 + 기본 인프라, profiles 없음) — docker compose -f 로 바로. 사용법 README "묶음별 docker compose 파일"
├── up.sh                        # Vault 채우기 + compose 래퍼(여러 묶음·끄기 옵션은 이쪽)
├── check-apps.sh                # 떠 있는 앱의 상태·재시작·헬스·기동 시간
├── measure-profiles.sh <p...>   # profile 마다 콜드 스타트 → 헬스·메모리(logs/profile-memory.txt)
├── config-home/                 # pmart-config 에 -local 파일이 없는 서비스의 로컬 환경 추가분(정본에 생기면 지운다)
├── pmart-config/ (생성)         # 고정 커밋 사본 — Git 제외
└── .env.example                 # BACKEND_SHA, PMART_CONFIG_REF, IMAGE_REGISTRY
```

- 팀원 PC 는 `builder/`·`patches/`·`scripts/` 가 필요 없다. `runtime/` 과 `.env` 만으로 `docker compose pull` → `up.sh`. 또는 `docker compose -f compose.<묶음>.yml up -d --remove-orphans`(2026-12-01 — Vault 준비 vault-setup 도 파일 안, 첫 기동은 `compose.first.yml`).
- 호스트에 여는 포트는 netns 에만 둔다(check: 18080 게이트웨이, 19411 zipkin). 내부 포트가 PC 1 의 `pmart-lan` 컨테이너와 겹치지 않는다.

## 5. 다른 PC 를 빌드에 붙일 때 (나중에)
1. 먼저 PC 1 혼자 절차를 굳힌다: 빌더 → config-server → 앱 2~3개(ai 포함) → 푸시 → 팀원 방식으로 pull·실행.
2. 빌더 이미지는 PC 1 이 한 번 만들어 올리고(`pmart-native-builder:25-<날짜>`), 다른 PC 는 받아서만 쓴다. 백엔드 SHA·config 커밋·패치를 같은 값으로 고정한다.
3. `build-plan.txt` 에 앱 → 빌드 PC 를 적는다. 다른 PC 는 **빌드만** 하고, PC 1 이 `ssh <pc> docker save … | docker load` 로 가져와 푸시한다(push 토큰은 PC 1 에만, ADR-0012).
4. 빌드 컨테이너는 12GB 상한·스왑 없음. 빌드 전 남은 메모리를 확인해 부족하면 건너뛴다.

## 6. 남은 확인
1. **Schema Registry**: check 는 Schema Registry 없이 claim 흐름까지 돌았다 — 현재 코드에서도 local 에 필요 없는지 확인.
2. **외부 키**: Toss·Kakao·Google 로그인·octoverse 키가 없는 팀원 PC 에서 어디서 막히는지 profile 별로 정리(check `up.sh` 는 LAN `.secrets` 에서 읽었다 — 팀원용은 `.env` 로).
3. **시드 데이터**: 상품·센터·재고·직원 계정(`deploy/lan/seed` 참고).
4. **Spring AI 2.0 Native**: check 에서 ai-assistant 는 UP 이었다. customer-assistant 는 처음.
5. **ADR**: 백엔드에 Native 운영 결정(ADR-0053 결정 4 "Native 빌드 설정은 새 ADR") — 이 저장소는 백엔드를 고치지 않으므로, 결정 기록이 필요하면 사용자 확인 후 백엔드 세션에 요청.
