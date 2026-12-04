# 바로픽(BaroPick) 단일 PC Native Image 개발 환경 설계

- 대상 저장소: https://github.com/code-and-pick/pmart-backend
- 목표: 기존 32GB PC 5대 분산 환경을 유지하면서 개인 PC 32GB에서 기능별 개발 환경을 구성하고 실행 메모리를 가급적 16GiB 이내로 제한한다.
- 상태: 설계 제안. 실제 Native 빌드 및 메모리 실측은 미수행.

## 1. 기존 환경과 목표 환경

| 항목 | 기존 LAN | 개인 개발 |
|---|---|---|
| PC | 5대, 총 160GB | 1대, 32GB |
| 애플리케이션 | JVM | Native + JVM 혼합 |
| 이미지 빌드 | Google Jib | GraalVM + Distroless, 기존 Jib 유지 |
| Kafka | 브로커 3개 | KRaft 단일 브로커 |
| 실행 범위 | 전체 서비스 | 기능별 선택 실행 |
| DB | 분산 구성 | PostgreSQL 단일 인스턴스, 서비스별 DB 분리 |
| 설정/발견 | Config Server, Eureka | 로컬 설정, Docker DNS |
| 모니터링/RAG | 기존 구성 | 필요 시 실행 |

## 2. 저장소 및 호환성

이전 검토에서 확인한 Gradle Monorepo 구조는 `services/`, `platform-services/`, `libraries/`, `build-logic/`, `contracts/`, `deploy/`, `docs/` 등이다. Java 21, Spring Boot 4.0.9, Spring Cloud 2025.1.4, Jib 3.5.4, OR-Tools 9.15.6755, Confluent 8.3.2, Spring AI 2.0.2를 사용한다.

참고: [버전 카탈로그](https://github.com/code-and-pick/pmart-backend/blob/main/gradle/libs.versions.toml), [서비스 책임 문서](https://github.com/code-and-pick/pmart-backend/blob/main/docs/architecture/service-map.md).

ADR-0053에 따라 OR-Tools 의존 서비스는 Native 전환 대상에서 제외하고 JVM을 유지한다. 공통 Native 빌드 설정은 build-logic에, 공통 RuntimeHints는 libraries에 추가하는 방향을 권장한다.

| 서비스 | 실행 방식 후보 | 검증 사항 |
|---|---|---|
| product, pricing, cart, review | Native 우선 | JPA, Kafka, Flyway |
| customer, product-content, storefront | Native | S3, AWS SDK |
| order, order-orchestration, payment | Native | Saga, TLS, 외부 API |
| auth, rider-auth, employee-auth | Native | JWT, OAuth2, Keycloak |
| search | Native | Elasticsearch |
| api-gateway | Native 후보 | WebFlux, Spring Cloud AOT |
| mfc-capacity | JVM | OR-Tools |
| delivery-dispatch, transport 관련 서비스 | JVM 우선 | OR-Tools 의존 여부 확인 |
| config-server, eureka-server | JVM 또는 미실행 | 로컬 대체 설정 |
| ai-assistant, customer-assistant | JVM 우선 | Spring AI, RAG |

Native 표시는 전환 후보이며 빌드 성공을 의미하지 않는다.

## 3. 목표 아키텍처

```mermaid
flowchart TD
  Client --> Gateway[API Gateway]
  Gateway --> Auth[고객 / 라이더 / 직원 인증 서비스]
  Gateway --> Services[기능별 비즈니스 서비스: Native + JVM]
  Services --> PG[PostgreSQL: 서비스별 DB]
  Services --> Redis
  Services --> Kafka[Kafka KRaft 단일 노드]
  PG --> Connect[Debezium Connect]
  Connect --> Kafka
  Kafka --> Registry[Schema Registry 연동]
  Kafka --> Search[선택: Logstash / Elasticsearch]
```

기존 인증 서비스 3개는 API Gateway 뒤에 유지한다. 도메인 책임, API 계약, Outbox/Inbox 및 Saga 구조를 유지하고 물리 배치와 실행 방식을 변경한다.

## 4. Google Distroless와 GraalVM

| 기술 | 역할 |
|---|---|
| Google Jib | 컨테이너 이미지 생성 |
| Google Distroless | 최소 실행 환경 베이스 이미지 |
| GraalVM Native Image | Java를 네이티브 실행 파일로 컴파일 |
| Spring AOT | 빌드 시점 애플리케이션 분석 |
| Docker Compose | 컨테이너 실행 관리 |

기존: Java → JAR → Jib → JVM 포함 이미지.

변경: Java → Spring AOT → GraalVM → Linux 바이너리 → Distroless 이미지.

| 베이스 이미지 | 용도 |
|---|---|
| scratch | 완전 정적 바이너리 한정 |
| Distroless static | 정적 링크 검증 후 |
| Distroless base | 공유 라이브러리 호환 검증 |
| Distroless cc | Native 초기 추천 |
| Alpine | musl 호환 검증 필요 |
| Temurin JRE | JVM 유지 서비스 |

```dockerfile
FROM gcr.io/distroless/cc-debian12:nonroot
WORKDIR /app
COPY --chown=65532:65532 application /app/application
USER 65532:65532
ENTRYPOINT ["/app/application"]
```

실행 이미지 예시이며 빌드 단계는 별도 구성한다. Linux 바이너리 아키텍처, glibc, 공유 라이브러리, CA 인증서 호환성을 확인한다. 이미지 크기보다 정상 동작이 우선이다.

- https://github.com/GoogleContainerTools/distroless
- https://docs.spring.io/spring-boot/reference/packaging/native-image/introducing-graalvm-native-images.html

## 5. Kafka 단일 브로커

```properties
process.roles=broker,controller
default.replication.factor=1
min.insync.replicas=1
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
```

Kafka Connect 설정:

```properties
config.storage.replication.factor=1
offset.storage.replication.factor=1
status.storage.replication.factor=1
```

Schema Registry 내부 토픽과 명시적 토픽 생성 스크립트의 복제 계수도 1로 변경한다. KRaft 리스너, controller quorum, cluster ID 등은 사용하는 Kafka 이미지에 맞춰 설정한다. 기존 파티션, Consumer Group, DLT, Outbox, Inbox는 유지한다. 기존 3노드 볼륨은 재사용하지 않고 개인 개발용 볼륨을 초기화한다. 단일 노드에서는 복제 및 브로커 장애 대응을 검증할 수 없다.

## 6. 기능별 Docker Compose Profiles

| Profile | 대상 |
|---|---|
| core | Gateway, PostgreSQL, Redis, Kafka, Schema Registry |
| customer | 고객 인증, 고객 정보, 배송 권역 |
| commerce | 상품, 콘텐츠, 가격, 진열, 프로모션 |
| search | 검색, Elasticsearch, Logstash |
| checkout | 장바구니, 주문, 결제, Saga 및 의존 서비스 |
| cdc | 중앙 물류센터 |
| mfc | 입고, 재고, 위치, 피킹, 패킹 |
| delivery | 라이더, 배차, 배송, 추적 |
| transport | 간선 운송, 차량 |
| claim | 취소, 반품, 교환, 환불 |
| backoffice | 직원 인증, Keycloak, BFF, 승인, 인사 |
| observability | Prometheus, Grafana, Zipkin, 로그 수집 |
| rag | Ollama, 임베딩, pgvector, RAG |
| full | 전체 실행용 스크립트 |

```bash
docker compose --profile customer --profile commerce --profile search up -d
docker compose --profile delivery up -d
```

위 명령은 구성 후 사용 가능한 예시다. 공통 인프라는 기본 활성화하거나 core를 명시적으로 활성화해야 한다. 실제 동기/비동기 의존 관계를 분석하여 필요한 서비스까지 함께 실행하도록 한다. Profile만으로 모든 의존성이 자동 해결되지는 않는다.

```bash
./home.sh up search
./home.sh up checkout
./home.sh up delivery
./home.sh up mfc
./home.sh stop search
./home.sh status
./home.sh memory
```

## 7. 메모리 예산

아래 수치는 실측이 아닌 초기 계획용 추정치다.

| 항목 | JVM | Native |
|---|---:|---:|
| 서비스당 RAM | 250~600MB | 80~200MB |
| 시작 시간 | 5~30초 | 0.2~3초 |
| 이미지 크기 | 200~450MB | 60~150MB |
| 빌드 시간 | 상대적으로 짧음 | 상대적으로 김 |

30개 서비스 기준 JVM 400MB씩이면 12,000MB, Native 130MB씩이면 3,900MB로 약 67.5% 감소하는 가정이다. 실제 결과는 부하와 JVM 유지 서비스 수에 따라 달라진다.

| 인프라 | 초기 예산(MiB) |
|---|---:|
| PostgreSQL | 1024 |
| Redis | 256 |
| Kafka | 1024 |
| Debezium Connect | 1024 |
| Schema Registry | 512 |
| Elasticsearch | 1536 |
| Logstash | 768 |
| Keycloak | 768 |
| Config Server | 384 |
| Eureka Server | 384 |
| Prometheus | 384 |
| Grafana | 256 |
| Zipkin | 384 |
| 합계 | 8704 (8.5GiB) |

예상 계산식: Native 서비스 수 × 서비스당 RAM + JVM 서비스 수 × 서비스당 RAM + 활성 인프라 RAM + WSL2 여유분.

예시: Native 20개 × 130MiB + JVM 3개 × 400MiB + PostgreSQL/Redis/Kafka/Connect/Registry/ES/Logstash 6144MiB + WSL2 여유 1536MiB = 11480MiB (약 11.21GiB).

Ollama는 모델 및 컨텍스트 길이에 따라 수 GiB 이상을 사용하므로 별도 실행한다. 위 예산에는 S3 호환 저장소, 메일 인프라, 프론트엔드 등 추가 구성과 Native 빌드 메모리가 포함되지 않는다. 컨테이너 메모리 제한과 JVM heap은 별도로 설정하고 OOM 여부를 확인한다.

## 8. PostgreSQL 통합

단일 PostgreSQL 인스턴스 안에 product_db, order_db, payment_db, customer_db 등 서비스별 데이터베이스와 사용자 및 권한을 분리한다. 서비스 간 직접 DB 접근은 허용하지 않는다.

```yaml
spring:
  datasource:
    hikari:
      minimum-idle: 1
      maximum-pool-size: 4
```

서비스 40개에 커넥션 10개씩이면 최대 400개이므로 개인 환경에서는 풀 크기를 줄인다. PostgreSQL max_connections, Debezium replication slot, publication, WAL 설정을 함께 조정한다. 비활성 커넥터의 WAL 누적을 관리한다.

## 9. Config Server 및 Eureka

이전 검토에서 Config Client, Eureka Client, Spring Cloud Bus는 기본 비활성화되고 LAN에서 활성화되는 구성을 확인했다.

| 기능 | LAN | 개인 환경 |
|---|---|---|
| 서비스 발견 | Eureka | Docker DNS |
| 설정 | Config Server | 환경변수 및 로컬 설정 |
| 동적 갱신 | Spring Cloud Bus | 재시작 |
| Gateway | lb:// 라우팅 | Docker 서비스 이름 |

예: `lb://product-service` → `http://product-service:8080` (실제 포트 확인 필요).

Gateway뿐 아니라 서비스 간 RestClient 호출 설정도 검증한다. Spring AOT의 Bean 구성, @RefreshScope 및 Profile 제약을 확인하고 LAN 설정과 개인 설정을 분리한다.

## 10. GitHub Fork 및 디렉토리

개발자별로 전체 Monorepo를 Fork하고 home-native 브랜치를 사용한다. 서비스별 저장소 분리는 불필요하다. 공통 Native 호환성 작업은 팀에서 공유해 중복을 줄인다.

```text
pmart-backend/
├── build-logic/           # Native 공통 빌드 설정
├── libraries/             # RuntimeHints
├── platform-services/
├── services/
├── deploy/
│   ├── lan/               # 기존 유지
│   └── home/
│       ├── compose.yml
│       ├── compose.infra.yml
│       ├── compose.commerce.yml
│       ├── compose.checkout.yml
│       ├── compose.cdc.yml
│       ├── compose.mfc.yml
│       ├── compose.delivery.yml
│       ├── compose.backoffice.yml
│       ├── compose.observability.yml
│       ├── compose.rag.yml
│       ├── docker/
│       │   ├── Dockerfile.native
│       │   └── Dockerfile.jvm
│       ├── config/
│       ├── init/
│       │   ├── postgres/
│       │   ├── kafka/
│       │   └── debezium/
│       ├── home.sh
│       ├── native-build.sh
│       ├── .env.example
│       └── README.md
└── docs/native/
    ├── architecture.md
    ├── compatibility.md
    └── memory-benchmark.md
```

개인 환경의 비밀키와 데이터는 LAN과 분리하고 Git에 커밋하지 않는다.

## 11. Native 빌드 및 개발 흐름

Native는 실행 메모리를 줄일 수 있지만 컴파일 메모리와 시간이 증가한다. 전체 서비스 동시 빌드를 피하고 Linux/WSL2에서 순차 빌드한다.

```bash
./gradlew :services:product-service:nativeCompile --max-workers=1 --no-parallel
```

Gradle Native Build Tools 적용 후 사용할 명령 예시다.

1. 수정하지 않는 서비스는 Native 이미지로 실행한다.
2. 개발 중인 서비스만 JVM으로 실행한다.
3. 기존 Gradle/Testcontainers 단위·통합 테스트를 수행한다.
4. 변경 서비스만 Native 컴파일한다.
5. Distroless 이미지 생성 후 해당 컨테이너만 교체한다.
6. Native 환경에서 E2E 테스트한다.

## 12. 구현 체크리스트

### 1단계: 개인 개발 환경 분리
- [ ] GitHub Fork 및 home-native 브랜치 생성
- [ ] deploy/home 생성, 기존 deploy/lan 유지

### 2단계: 인프라 경량화
- [ ] Kafka 단일 KRaft 브로커 구성
- [ ] Schema Registry 및 Kafka Connect 단일화
- [ ] PostgreSQL 단일 인스턴스 구성
- [ ] Redis 및 DB 커넥션 최적화
- [ ] 기능별 Compose Profiles와 의존성 실행 구성

### 3단계: Native 빌드 기반
- [ ] GraalVM Java 21 및 Native Build Tools 적용
- [ ] 공통 build-logic 작성
- [ ] Distroless Dockerfile 작성
- [ ] 기존 Jib 빌드 유지

### 4단계: 호환성 검증
- [ ] ADR-0053 및 OR-Tools 서비스 제외
- [ ] JPA, Flyway, Jackson RuntimeHints 검증
- [ ] Kafka, Confluent Serializer 검증
- [ ] JWT, OAuth2, HTTPS 검증
- [ ] Gateway, Spring Cloud AOT 검증

### 5단계: 서비스별 전환
- [ ] product-service Native 빌드
- [ ] pricing-service Native 빌드
- [ ] cart-service Native 빌드
- [ ] 나머지 서비스 순차 전환

### 6단계: 최종 검증
- [ ] 기능별 실행 스크립트 작성
- [ ] Docker/WSL2 메모리 제한 설정
- [ ] Outbox, Inbox, DLT 검증
- [ ] 주문, 결제, 배송 E2E 테스트
- [ ] JVM 대비 RAM, 시작 시간, 이미지 크기 실측
- [ ] 기존 LAN 환경 회귀 테스트

## 13. 결론 및 미확인 사항

권장 순서는 **단일 PC 인프라 경량화 → 기능별 선택 실행 → Native Image 전환**이다. 모든 서비스를 Native로 강제하지 않고 OR-Tools 등 제약이 있는 서비스는 JVM을 유지한다. Windows라면 Docker Desktop + WSL2를 활용한다.

이 문서는 이전 답변의 설계 내용을 정리한 것으로, 저장소 코드를 변경하거나 Native 빌드, Compose 실행, 메모리 실측을 수행하지 않았다. PostgreSQL 통합, Docker DNS, Distroless cc, 기능별 Profile 및 디렉토리 구조는 제안 사항이며 확정된 기존 설정이 아니다. 16GiB 이내 실행 가능 여부는 실제 업무 부하와 의존 인프라를 포함하여 검증해야 한다.
