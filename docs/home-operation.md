# 로컬 환경 운영 — 시드·클라이언트·시뮬레이터 연결 (초안)

> **상태: 초안(2026-11-28, PC 1 에서 코드만 읽고 씀 — 실행하지 않았다).** PC 6 에서 실제로 돌리며 고치고, 업무 진행 순서(시드 → 로그인 → 주문 → MFC → 배송)를 채운다.
> 근거: pmart-backend `cf1a1f810` 작업 트리(`deploy/lan/seed/`, `deploy/lan/checks/staff_auth.py`), pmart-clients `web/*/vite.config.ts`·`packages/pmart_core/lib/src/env.dart`, pmart-mfc/rider/cdc-simulation `vite.config.ts`·`server/*.ts`. 모두 읽기만 했다.
> 로컬 이미지는 백엔드 `423e19f` 로 빌드했다 — 시드·시뮬레이터가 그 뒤 생긴 API 를 부르면 맞지 않을 수 있다.

## 1. 한눈에 — 무엇이 막혀 있나

| 할 일 | 방법(초안) | 막는 것 | 다시 빌드 |
|---|---|---|---|
| 시드(센터·상품·가격·권역·재고) | 백엔드 `deploy/lan/seed/Seed.java`·`*.py` 를 **고치지 않고** netns 안에서 돌린다 | 직원 토큰이 Keycloak(pmart-dev-cli) → employee-auth `dev-token-exchange` 경로뿐 | **employee-auth**(dev-token-exchange) |
| 백오피스 웹(pmart-clients `web/*`) | `npm run dev:local` | `dev:local` 프록시가 `http://localhost:8080` 고정 — 로컬 게이트웨이는 18080 | 아니요 |
| 고객·라이더·MFC 앱(Flutter) | `--dart-define=PMART_API_BASE_URL=http://<호스트>:18080/api/v1` | Google·카카오·네이버 로그인 키 | 아니요 |
| mfc·cdc·rider 시뮬레이터 | 환경변수로 주소를 로컬로(§4) | 서비스 직접 호출(8501·8511·8601~8603)이 호스트에 안 열려 있다 | 아니요 |
| 라이더 시뮬레이터 토큰 | 시뮬레이터가 rider-auth 서명키로 직접 서명 | 로컬 rider-auth 는 재시작마다 바뀌는 임시 키(`ephemeral`) | 아니요(설정 확인 필요) |
| 시험 고객·라이더 | 실제 소셜 계정으로 가입(§5), 시뮬레이터 `realOrder` 는 `dev-customer-tokens` | 소셜 콘솔이 LAN 주소 기준 + 로컬 이미지에 시험 고객 토큰 기능 없음 + 로컬 DB 에 고객 없음 | **auth** |

## 2. 시드
백엔드 시드는 **승인 경로 API 로만** 넣는다(ADR-0014). 순서(`deploy/lan/seed/README.md`): 센터·시간표 → 카테고리 트리 → 배송 권역 → 상품 → 콘텐츠·대표 이미지 → 기본가 → MFC 취급 ON → (`--initial-stock`) 초기 재고. 데이터는 `seed-data.json`(합성 `[시험] …`), 센터 `MFC-SEED-01`(부산진구). 뒤이어 칸·재고·CDC·TMS 스크립트(`mfc_layout*.py`·`cdc_*.py`·`tms_*.py` 등)가 있다.

### 직원 토큰을 얻는 방식(바꿀 수 없음 — 백엔드 코드)
- `Seed.java`: Keycloak 관리자(master `admin`)로 시험 직원(`seed-md`·`seed-approver`)의 비밀번호를 무작위로 바꾼 뒤 pmart-dev-cli 비밀번호 로그인 → `POST <employee-auth>/api/v1/internal/dev-token-exchange` → 관리자 `claude-dev` 토큰으로 역할·센터를 맞춘다(`PUT /employee-auth/employees/{id}`, 관리 역할 필요 — `OPERATOR_ADMIN` 로 보임).
- `*.py`: `deploy/lan/checks/staff_auth.py` — 같은 방식. 주소는 환경변수 `PMART_KEYCLOAK`·`PMART_EMPLOYEE_AUTH`·`PMART_GATEWAY`, 비밀번호는 `.secrets/keycloak-<이름>-password`. Keycloak 아이디는 **메일 전체**(`seed-md@pmart.com`, 2026-11-15 ADR-0056 결정 7).
- **Seed.java 는 지금 안 돈다**(PC1 백엔드가 LAN Keycloak 에서 확인, 2026-11-28): `seed-md`·`seed-approver` 를 짧은 아이디로 찾는데 Keycloak 아이디는 `seed-md@pmart.com`. 고칠지는 PC1 백엔드가 사용자에게 묻는다(백엔드 코드 — 이 저장소는 고치지 않는다). 로컬 realm 에 짧은 아이디로 사용자를 만들면 지금 코드로도 돌 수 있다(대신 `*.py` 는 메일 아이디를 쓴다 — 같은 운영자 ID 에 Keycloak 사용자 둘은 employee-auth 가 막는다).

### 로컬에서 돌리려면(초안)
1. `COMPOSE_PROFILES=setup,backoffice,keycloak` — `setup` 에는 게이트웨이·employee-auth 가 없다(시드는 게이트웨이를 부른다). `setup` 에 api-gateway·employee-auth 를 넣을지 정한다.
2. **employee-auth 다시 빌드**(AOT `local,home` → `dev-token-exchange` Bean). `config-home/employee-auth-service-home.yml` 에 이미 켜 두었다.
3. 로컬 realm 에 시험 직원 추가(`scripts/home-realm.py`): `claude-dev`·`seed-md`·`seed-approver`(+ 시뮬레이터·스크립트가 쓰는 `claude-mfc-sup`·`claude-mfc-wrk`·`claude-cdc-sup`·`claude-approver`·`claude-cs` 등) — 메일 아이디, `pmart_operator_id` 속성.
4. 같은 운영자 ID 로 employee-auth 계정을 만든다(`runtime/keycloak-staff.sh` — `claude-dev` 는 `OPERATOR_ADMIN`).
5. 로컬 비밀 폴더(Git 제외)에 `keycloak-admin-password`·`keycloak-claude-dev-password`·`keycloak-<이름>-password` = 로컬 고정값을 둔다(LAN `.secrets` 를 쓰지 않는다). 만들어 주는 스크립트를 둔다.
6. 시드를 netns 안 컨테이너에서 돌린다(호스트에 8511 이 안 열려 있으므로):
   ```bash
   docker run --rm --network container:pmart-home-netns -v <백엔드 clone>:/src:ro -w /src \
     -e PMART_SEED_KEYCLOAK_ADMIN_PASSWORD=pmart-local -e PMART_SEED_DEV_PASSWORD=pmart-local \
     eclipse-temurin:21 java deploy/lan/seed/Seed.java --gateway http://localhost:8080 \
     --keycloak http://localhost:8180 --employee-auth http://localhost:8511 [--initial-stock]
   ```
   Keycloak 토큰의 iss 는 요청 주소와 상관없이 `http://localhost:18180`(KC_HOSTNAME)이라 employee-auth 설정과 맞는다.
7. 그 뒤 `*.py` 도 같은 방식(파이썬 컨테이너, `PMART_KEYCLOAK=http://localhost:8180` 등). CDC 스크립트는 `PMART_CDC_LOCATION`·`PMART_CDC_INVENTORY`.

## 3. 클라이언트(pmart-clients)
- **백오피스 웹 5개**(`web/backoffice`·`mfc-`·`hr-`·`cdc-`·`rider-backoffice`): `npm run dev:local` 은 `/api` 를 `http://localhost:8080` 으로 넘긴다(고정, 환경변수 없음). 로컬 게이트웨이는 호스트 18080.
  - **정함(2026-11-28 사용자 승인, PC1 백엔드가 전함): 안 B** — PC1 프론트가 다섯 앱의 local 프록시를 `process.env.PMART_GATEWAY ?? 'http://localhost:8080'` 으로 바꾼다(lan 모드는 그대로). **들어옴: pmart-clients `75ab809b`(2026-11-29)** — 함께 Vite 8 이 mode 이름 `local` 을 막아 `dev:local` 이 오류로 끝나던 것을 안쪽 mode `gateway` 로 바꿈(명령 이름 `dev:local` 은 그대로). 그 뒤 로컬에서는 `PMART_GATEWAY=http://localhost:18080 npm run dev:local -w web/<앱>`(포트 5173~5177).
  - LAN 웹 배포(백엔드 `lan.sh web-sync` — PC 4 Nginx·https·SSH 전제)는 로컬에서 쓰지 않는다. 늘 켜 둔 화면(빌드 + Nginx 컨테이너, `/api` → 18080)이 필요하면 pmart-native 몫으로 따로 정한다(사용자 결정 전).
  - (안 A — 게이트웨이 호스트 포트를 8080 으로 바꿀 수 있게 — 는 하지 않는다.)
  - 라이더 백오피스 관제 지도: 카카오 콘솔 Web 플랫폼에 `http://localhost:<포트>` 등록(사용자).
  - 앱 복귀 주소(`http://localhost:5173~5177/auth/callback`)는 local 설정에 이미 있다. 게이트웨이 CORS 는 local 이 `5173·5174` 만 — 다른 백오피스는 프록시라 상관없을 것으로 본다(확인 필요).
- **Flutter 앱**(`apps/customer_app`·`rider_app`·`mfc_app`): `--dart-define=PMART_API_BASE_URL=http://<호스트>:18080/api/v1`. 에뮬레이터는 호스트가 `10.0.2.2`. 로그인 키: `KAKAO_NATIVE_APP_KEY`·`NAVER_CLIENT_ID`·Google 서버 client ID(dart-define).

## 4. 시뮬레이터
| 시뮬레이터 | 바꿀 환경변수(기본값은 LAN) | 직접 부르는 곳 |
|---|---|---|
| pmart-mfc-simulation | `PMART_GATEWAY=http://localhost:18080`, `PMART_KEYCLOAK=http://localhost:18180`, `PMART_EMPLOYEE_AUTH`, `PMART_CUSTOMER_AUTH`(auth 8501 — 시험 고객 토큰), `PMART_SECRETS_DIR` | employee-auth 8511, auth 8501 |
| pmart-rider-simulation | `PMART_GATEWAY`, `PMART_KEYCLOAK`, `PMART_EMPLOYEE_AUTH`, `PMART_SECRETS_DIR`, `PMART_RIDER_ISSUER`(로컬 rider-auth 발급자 `http://localhost:8510`), `VITE_KAKAO_JS_KEY` | employee-auth 8511 |
| pmart-cdc-simulation | `PMART_GATEWAY`, `PMART_KEYCLOAK`, `PMART_EMPLOYEE_AUTH`, `PMART_SECRETS_DIR`, `PMART_CDC_INVENTORY`·`PMART_CDC_OUTBOUND`(또는 `PMART_CDC_HOST`) | employee-auth 8511, cdc-inventory 8601, cdc-outbound 8603 |

- **호스트에 열 포트(초안)**: netns 에 `127.0.0.1` 로만 — auth 18501, rider-auth 18510, employee-auth 18511, cdc-inventory 18601, cdc-location 18602, cdc-outbound 18603. 게이트웨이·Keycloak·zipkin 은 2026-11-28 부터 이미 `127.0.0.1` 에만 연다.
- **라이더 토큰**: 시뮬레이터가 `PMART_SECRETS_DIR` 의 `rider-auth-signing-key.pem`·`rider-auth-signing-kid` 로 직접 서명한다(LAN rider-auth 와 같은 키). 로컬은 `rider-auth-service-home.yml` 에 고정 키(`pmart.rider-auth.signing.keys` — kid·private-key, `ephemeral: false`)를 두고 같은 키 파일을 로컬 비밀 폴더에 둔다. **LAN 키가 아니라 로컬에서 만든 키**로(만드는 스크립트). 설정만으로 되는지(Bean 조건) 확인 필요.
- 시뮬레이터 비밀 폴더(`PMART_SECRETS_DIR`)는 §2-5 의 로컬 비밀 폴더를 같이 쓴다.

## 5. 고객·라이더 로그인 — 실제 소셜 계정 (PC1 백엔드 안내 2026-11-28, 사용자 전달)
- **고객**: auth-service 소셜 로그인(Google·네이버·카카오)뿐, 비밀번호 가입 없음 → 시험 고객도 **실제 소셜 계정으로 한 번 로그인**해 만든다.
- **라이더**: rider-auth-service 가 Google ID 토큰만 받는다(ADR-0055, 앱마다 웹 클라이언트 ID 하나 — aud 검사) → 실제 Google 계정. (라이더 시뮬레이터는 `RD-sim-` 라이더 토큰을 서명키로 직접 만든다 — §4)
- **시험 고객 토큰**(`POST /internal/dev-customer-tokens`, LAN 전용 기능)은 **실제로 가입한 계정 ID** 를 `allowed-accounts` 에 넣어야 발급된다. 가짜 계정을 만드는 길은 없다.
- 탈퇴하면 그 계정 ID 는 WITHDRAWN 으로 남고 토큰 발급 403(ACCOUNT_NOT_AVAILABLE). 다시 로그인하면 **새 계정 ID** → 허용 목록(`PMART_DEV_CUSTOMER_ACCOUNTS`)도 바꾼다.
- **소셜 쪽 설정**: Google·네이버·카카오 개발자 콘솔의 리디렉트 URI·허용 출처·Google 웹 클라이언트 ID 가 지금은 LAN 주소 기준이다 → 로컬 주소(`http://localhost:18080` 등, 에뮬레이터는 `10.0.2.2`)를 받아 주게 추가해야 한다(콘솔 관리자 — 사용자). 로컬 환경에 맞는 client ID·키는 `.env`/`SECRETS_DIR`.
- 순서(초안): ① 소셜 콘솔에 로컬 주소 추가 → ② 고객 앱(Flutter, `PMART_API_BASE_URL`)으로 실제 계정 가입 → ③ 그 계정 ID 를 `PMART_DEV_CUSTOMER_ACCOUNTS` 에 → ④ auth **다시 빌드**(AOT `local,home`) → ⑤ 시뮬레이터 `realOrder` 가 그 계정으로 주문.
- 직원은 소셜이 아니라 Keycloak(employee-auth)이라 로컬 환경에서 시험 계정을 만들어 쓸 수 있다(§2).

## 6. PC 6 에서 할 순서(제안)
1. 다시 빌드 묶음: employee-auth·auth(+ case·delivery-execution·mfc-quality·rider — S3). 백엔드·pmart-config 를 새 커밋으로 옮길지 먼저 정한다.
2. 로컬 realm 시험 직원·로컬 비밀 폴더·포트 열기(§2·§4) 구현 → 시드(§2) 실행.
3. 백오피스 웹 → 고객 앱 가입(§5) → 시뮬레이터 순서로 붙이며 이 문서의 업무 진행 순서를 채운다.
