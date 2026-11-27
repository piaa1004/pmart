# 기능별 Docker Compose 묶음 (제안)

- 상태: 제안(2026-11-27). 아직 compose 파일을 만들거나 띄워 보지 않았다.
- 근거: `docs/pmart-home-native.md` §6, 백엔드 `deploy/lan/.config-repo/*-base-url`(동기 호출), `docs/architecture/events.md`(이벤트), `deploy/lan/placement.conf`(LAN 배치).
- 실행 대상: 팀원 집 PC 32GB(CLAUDE.md "실행 대상과 이 PC").

## 1. 나누는 원칙
1. **묶음 = 같이 떠야 동작하는 서비스들.** 동기 호출(REST)로 서로 부르는 서비스는 같은 묶음이나 선행 묶음에 둔다. 동기 호출 대상이 없으면 요청이 바로 실패하기 때문이다.
2. **이벤트(Kafka) 구독자는 빠져도 된다.** 발행자만 떠 있으면 이벤트는 토픽에 남고, 구독 서비스를 나중에 띄우면 보존 기간 안에서 따라잡는다. 그래서 이벤트 의존만 있는 서비스는 묶음을 나누는 기준으로 쓰지 않는다.
3. **무거운 인프라는 필요한 묶음에만 둔다.** Elasticsearch·Logstash(약 2.3GiB), Keycloak, Ollama는 기본으로 띄우지 않는다.
4. **서비스 정의는 한 번만 한다.** 서비스는 자기 묶음 파일 하나에만 적고, 묶음끼리의 선후는 `home.sh`가 알아서 더한다(§4).
5. **LAN 전용 구성은 띄우지 않는다.** config-server·eureka-server는 띄우지 않고 `local` 프로필과 Docker DNS를 쓴다. 메일(mailserver·roundcube·mail-provisioner)도 띄우지 않는다.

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
| **rag** | customer | ai-assistant, customer-assistant | ollama, rag-pgvector | customer-assistant → order(checkout 필요 시) |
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
1. **이미지**: Docker Hub 공개 이미지(ADR-0012, `docker.io/<계정>/pmart-<service>:<git-sha>`)를 받아 쓸지, 팀원이 각자 빌드할지. 받아 쓰면 태그(git SHA)를 `.env` 에 고정한다.
2. **Schema Registry**: Confluent JSON Schema serializer 를 쓰지만 `deploy/local` compose 에는 Schema Registry 컨테이너가 없다. core 에 넣어야 하는지 확인한다.
3. **외부 키**: Toss(payment)·Kakao(serviceability)·Google 로그인·octoverse(customer) 키가 없으면 어디서 막히는지 묶음별로 정리한다.
4. **시드 데이터**: 상품·센터·재고·직원 계정 초기 데이터를 어떻게 넣을지(`deploy/lan/seed` 참고).
5. **설정**: `.config-repo/*-local.yml` 은 `localhost:<포트>` 주소가 많다. 컨테이너 안에서는 `http://<서비스>:<포트>` 로 바꿔야 해서 `home` 프로필 설정이나 환경변수로 덮어쓴다.
6. **이벤트로만 이어진 흐름 확인**: 예) 배송은 `ShipmentReady`·`PackageHandedOver`(mfc-fulfillment 발행)를 받아야 진행하므로, 주문 → 배송 E2E 는 checkout 과 delivery 를 같이 띄워야 한다. 시나리오마다 `events.md` 로 확인한다.
