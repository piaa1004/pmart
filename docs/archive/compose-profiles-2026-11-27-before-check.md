> **보관본 (2026-11-27)** — `docs/compose-profiles.md` 를 `pmart-native-check` 기준으로 다시 쓰기(`bc99df7`) 직전 판.
> 커밋 `f26891f` 판 + 그 뒤 커밋 전 수정(PC 1 빌드·`pmart-native-` 이름·RAG 묶음). 지금 결정은 `../compose-profiles.md` 를 본다.
> 이 판에서 바뀐 것: Docker DNS + `home` 프로필 → `netns`, Distroless → `scratch`, 묶음 사이 선후를 `home.sh` 가 풀기 → 서비스마다 profile 나열, OR-Tools 이미지.

# 기능별 Docker Compose 묶음 (제안)

- 상태: 제안(2026-11-27). 아직 compose 파일을 만들거나 띄워 보지 않았다.
- 근거: `docs/pmart-home-native.md` §6, 백엔드 `deploy/lan/.config-repo/*-base-url`(동기 호출), `docs/architecture/events.md`(이벤트), `deploy/lan/placement.conf`(LAN 배치).
- 실행 대상: 팀원 집 PC 32GB(CLAUDE.md "실행 대상과 이 PC").

## 1. 나누는 원칙
1. **묶음 = 같이 떠야 동작하는 서비스들.** 동기 호출(REST)로 서로 부르는 서비스는 같은 묶음이나 선행 묶음에 둔다. 동기 호출 대상이 없으면 요청이 바로 실패하기 때문이다.
2. **이벤트(Kafka) 구독자는 빠져도 된다.** 발행자만 떠 있으면 이벤트는 토픽에 남고, 구독 서비스를 나중에 띄우면 보존 기간 안에서 따라잡는다. 그래서 이벤트 의존만 있는 서비스는 묶음을 나누는 기준으로 쓰지 않는다.
3. **무거운 인프라는 필요한 묶음에만 둔다.** Elasticsearch·Logstash(약 2.3GiB), Keycloak, Ollama는 기본으로 띄우지 않는다.
4. **서비스 정의는 한 번만 한다.** 서비스는 자기 묶음 파일 하나에만 적고, 묶음끼리의 선후는 `home.sh`가 알아서 더한다(§4).
5. **LAN 전용 구성은 띄우지 않는다.** eureka-server 는 띄우지 않고 Docker DNS 를 쓴다. 메일(mailserver·roundcube·mail-provisioner)도 띄우지 않는다.
   - **config-server 는 core 에 둔다(2026-11-27 수정).** 서비스 부트스트랩이 `spring.cloud.config.fail-fast: true` 라 설정 서버 없이는 기동하지 않는다. config-server `local` 프로필은 git 이 아니라 파일 폴더(native)를 읽으므로, pmart-config 사본 + home 덮어쓰기 파일을 마운트해 쓴다(§5-5).

## 2. 묶음

| 묶음 | 선행 묶음 | 서비스 | 인프라 | 근거 |
|---|---|---|---|---|
| **core** (항상) | — | api-gateway, center-master | postgres, redis, kafka(KRaft 1노드), debezium connect(+커넥터 등록) | 모든 요청이 게이트웨이를 지난다. center-master 는 order·delivery-capacity·mfc-capacity·employee-auth 가 동기로 부른다. Outbox → Kafka 는 Debezium 이 나른다 |
| **customer** | core | auth-service, customer, delivery-serviceability, notification | — | 고객 로그인(auth → customer 동기 호출), 주소 → 배송 권역(customer → serviceability) |
| **catalog** | core | product, product-content, pricing, promotion, storefront, review, mfc-inventory | s3(SeaweedFS) | cart·content → mfc-inventory, pricing → product·promotion, content → s3. 고객앱 홈·상품 상세 |
| **search** | catalog | search | elasticsearch, logstash(검색용) | search → product·content. 무거워서 따로 뺀다 |
| **checkout** | customer, catalog | cart, order, order-orchestration, payment, claim, audit, fulfillment-routing, mfc-fulfillment, mfc-capacity(JVM), delivery-capacity | — | order → audit·customer·product·content·pricing·promotion·center-master·delivery-capacity·orchestration, orchestration → mfc-inventory·mfc-capacity·mfc-fulfillment·delivery-capacity·payment·order·claim |
| **staff** | core | employee-auth, hr | keycloak | 직원 로그인. employee-auth ↔ hr, employee-auth → center-master |
| **mfc** | staff, catalog | mfc-fulfillment, mfc-capacity(JVM), mfc-inbound, mfc-location, mfc-quality | — | mfc-* → mfc-inventory, mfc-capacity → fulfillment·inbound·location·center-master. mfc_app·MFC 백오피스 |
| **delivery** | customer | rider-auth, rider, delivery-dispatch(JVM), delivery-execution, delivery-tracking, delivery-capacity, audit | (선택) dispatch-optimizer(Python) | rider → audit, delivery-capacity → center-master. rider_app |
| **cdc** | staff | cdc-inventory, cdc-location, cdc-inbound, cdc-outbound, cdc-quality, fleet, transport-planning, transport-execution | — | CDC 와 운송은 동기 호출로 서로 얽혀 있어 한 묶음으로 둔다(planning ↔ execution, → cdc-outbound·cdc-location·fleet) |
| **backoffice** | staff | backoffice-bff, approval, case, audit | — | bff → approval. case → order·delivery-dispatch 는 checkout·delivery 를 같이 띄울 때만 쓴다 |
| **rag** | core 일부(config-server) + 토큰 발급자 | ai-assistant, customer-assistant | rag-pgvector, (선택) ollama | Kafka·Redis 의존 없음(build.gradle.kts 에 messaging 없음). JWT 확인용 JWKS 만 필요 — 운영자 토큰 employee-auth(local `dev-tokens`), 고객 토큰 auth-service. customer-assistant → order(최근 주문 안내 C6, 없으면 그 기능만 실패). `local` 프로필은 해시 임베딩(provider local)이라 Ollama 없이 동작 |
| **observability** | — | — | zipkin, prometheus, grafana | 필요할 때만 띄운다 |

- 46개 서비스가 모두 들어간다. mfc-fulfillment·mfc-capacity·delivery-capacity·audit 처럼 여러 묶음에 필요한 서비스도 정의는 한 파일에만 두고, `home.sh` 가 묶음을 합칠 때 같이 띄운다.
- (JVM) 표시는 ADR-0053 OR-Tools 서비스다. 나머지는 처음에는 JVM 이미지로 시작하고 Native 로 하나씩 바꾼다(문서 §11).

## 3. 자주 쓸 조합 (예시)

| 하려는 일 | 명령 | 뜨는 묶음 |
|---|---|---|
| 고객앱 둘러보기 | `./home.sh up catalog customer` | core·customer·catalog |
| 고객앱 주문·결제 | `./home.sh up checkout` | core·customer·catalog·checkout |
| 주문 → 배송 E2E | `./home.sh up checkout delivery` | 위 + delivery |
| MFC 작업(mfc_app) | `./home.sh up mfc` | core·staff·catalog·mfc |
| CDC·운송 백오피스 | `./home.sh up cdc` | core·staff·cdc |
| 상품 검색 | `./home.sh up search` | core·catalog·search |

## 4. 파일 구성

```text
deploy/home/
├── compose.yml                # include 로 아래 파일을 묶는다. 프로젝트 이름 pmart-home
├── compose.core.yml           # 프로필 없음 → 항상 뜬다
├── compose.customer.yml       # 각 서비스에 profiles: [customer]
├── compose.catalog.yml
├── compose.search.yml
├── compose.checkout.yml
├── compose.staff.yml
├── compose.mfc.yml
├── compose.delivery.yml
├── compose.cdc.yml
├── compose.backoffice.yml
├── compose.rag.yml
├── compose.observability.yml
├── groups.conf                # 묶음 → 선행 묶음 (checkout: customer catalog)
├── home.sh                    # up/stop/status/memory — groups.conf 로 선행 묶음을 더해 --profile 을 만든다
├── init/postgres/             # 서비스별 DB·계정 만들기
├── init/debezium/             # 커넥터 등록
├── .env.example
└── README.md
```

- `home.sh up checkout` → `groups.conf` 를 따라 `--profile customer --profile catalog --profile checkout` 을 만든다. Compose 프로필만으로는 묶음 사이의 의존이 자동으로 풀리지 않아서 스크립트가 맡는다.
- 각 서비스에 메모리 상한(`mem_limit`)과 JVM 이면 `-Xmx` 를 같이 적는다. `home.sh memory` 는 `docker stats` 합계를 보여 준다.
- 문서 §10 에는 `compose.infra.yml`·`compose.commerce.yml` 이 있지만, 이 제안은 core·catalog·search·staff 로 나눠 이름이 다르다. 확정 전에 사용자가 고른다.

## 5. 정해야 할 것
1. **이미지 — 결정(2026-11-27)**: 목적은 **Native 이미지**. 빌드는 **PC 1 한 곳**에서 하고(Linux/WSL2, 서비스 하나씩 순차), **PC 1 의 Docker Hub 계정**(ADR-0012, LAN 이미지와 같은 계정)에 올린다. 팀원은 받아서만 쓴다. 팀원이 Native 로 빌드하는 것은 자기가 고친 서비스를 확인할 때뿐이다. 나중에 GitHub Actions 로 옮길 수 있다.
   - **이름(제안, 2026-11-27 겹침 확인)**: `docker.io/heeji4445/pmart-native-<service>:<백엔드 sha7>-c<pmart-config sha7>`.
     - 기존 저장소는 55개, LAN 서비스는 모두 `pmart-<service>`(+ `pmart-app`·실습용 몇 개). `pmart-native-*`·`pmart-home-*` 로 시작하는 저장소는 없다(Docker Hub 목록 확인).
     - 같은 저장소에 `-native` 태그만 붙이지 않는 이유: JVM(LAN)과 Native(home)가 섞여 태그 하나 실수로 LAN 에 Native 가 갈 수 있다. 저장소를 나누면 목록·정리·보존도 따로 된다.
     - 태그에 설정 커밋을 넣는 이유: AOT 가 빌드 때 설정으로 Bean 조건을 굳히므로, 같은 백엔드 커밋이라도 설정이 다르면 다른 이미지다. 두 값은 OCI 라벨(`org.opencontainers.image.revision`, `pmart.config.revision`)에도 적는다. `latest` 는 쓰지 않는다(ADR-0012).
     - OR-Tools 서비스 2개(JVM)는 기존 LAN 이미지 `pmart-<service>:<sha>` 를 그대로 받는다(JVM 은 AOT 가 없어 home 프로필로 실행 가능).
   - **LAN 배포와 부딪히지 않게**: LAN `render.sh` 는 백엔드 clone 의 `build/jib-image.digest` 를 읽어 배포한다. PC 1 은 LAN 배포 PC 이므로 Native 빌드는 **별도 clone(WSL2 파일시스템)** 에서 하고, Jib digest 파일을 쓰지 않는 방식(Dockerfile 빌드·push)으로 한다.
   - **AOT 빌드에 설정이 필요**: 부트스트랩이 config-server import·fail-fast 라, Native 빌드 때도 같은 pmart-config 커밋 + home 파일을 읽을 수 있어야 한다(빌드용 config-server 를 잠깐 띄우거나 파일로 넘김 — 첫 빌드에서 확인).
   - 이미지에는 코드·Flyway 마이그레이션·부트스트랩 `application.yml`(설정 서버 주소·`pmart-local` 비밀번호)만 들어 있다. LAN 설정은 이미지에 없고 실행 때 config-server 가 pmart-config 에서 내려준다.
   - 그래서 맞춰야 할 것은 **이미지 git SHA ↔ pmart-config 커밋의 짝**이다. 서로 다른 시점이면 새 속성·라우트·base-url 이 어긋난다. `.env` 에 둘을 함께 고정한다.
   - Native 이미지는 Spring AOT 가 빌드 때 프로필·조건부 Bean 을 굳히므로, LAN 용 JVM 이미지와 별도 산출물이다. home 용 Native 이미지는 따로 빌드·태그한다.
2. **Schema Registry**: Confluent JSON Schema serializer 를 쓰지만 `deploy/local` compose 에는 Schema Registry 컨테이너가 없다. core 에 넣어야 하는지 확인한다.
3. **외부 키**: Toss(payment)·Kakao(serviceability)·Google 로그인·octoverse(customer) 키가 없으면 어디서 막히는지 묶음별로 정리한다.
4. **시드 데이터**: 상품·센터·재고·직원 계정 초기 데이터를 어떻게 넣을지(`deploy/lan/seed` 참고).
5. **설정**: `local` 프로필은 호스트에서 `bootRun` 하는 용도라 `localhost:<포트>` 주소가 많다(공통 kafka·jwks·zipkin, 서비스별 base-url 약 60개). 컨테이너 안에서는 `http://<서비스>:<포트>` 여야 한다. 방법:
   - **결정(2026-11-27): `home` 프로필 파일은 이 저장소에 둔다.** pmart-config 는 바꾸지 않는다. 팀원 모두 pmart-config 읽기 권한이 있다(사용자 확인).
   - 서비스는 `SPRING_PROFILES_ACTIVE=local,home` — 뒤 프로필 `home` 이 `local` 을 덮어쓴다.

```text
deploy/home/config/
├── application-home.yml       # 손으로 관리: kafka·postgres·redis·jwks·zipkin 주소, 토큰 발급자 표
├── <서비스>-home.yml          # 손으로 관리(필요한 것만): 집 PC 에서만 다른 값(외부 키 없음 처리 등)
└── generated/                 # 스크립트가 만든다(Git 제외)
    └── <서비스>-home.yml      # <서비스>-local.yml 의 http://localhost:<포트> → http://<서비스>:<포트>
```

   - `home.sh up` 순서: ① `.env` 의 `PMART_CONFIG_REF`(pmart-config 커밋)를 `.cache/pmart-config` 로 받는다 → ② 각 서비스 `server.port` 로 포트 → 서비스 표를 만들고 `*-local.yml` 의 `localhost:<포트>` 를 바꿔 `generated/` 에 쓴다. 바꾸지 못한 `localhost` 가 남으면 경고 → ③ config-server(`local` 프로필, native)의 검색 경로를 `.cache/pmart-config`, `config/`, `config/generated/` 로 마운트해 띄운다.
   - 이유: pmart-config 에 `-home.yml` 을 넣으면 LAN 설정 저장소가 바뀌어 웹훅·Bus(ADR-0033)로 LAN 앱이 불필요하게 설정을 다시 받을 수 있고, 백엔드 개발자가 `-local.yml` 을 고칠 때마다 `-home.yml` 도 챙겨야 한다. 고정 커밋에서 매번 다시 만들면 base-url(약 60개)이 빠지지 않고, 이미지 SHA 와 설정 커밋의 짝도 유지된다.
   - 환경변수로만 덮어쓰는 방법은 키가 많아 쓰지 않는다.
6. **이벤트로만 이어진 흐름 확인**: 예) 배송은 `ShipmentReady`·`PackageHandedOver`(mfc-fulfillment 발행)를 받아야 진행하므로, 주문 → 배송 E2E 는 checkout 과 delivery 를 같이 띄워야 한다. 시나리오마다 `events.md` 로 확인한다.
