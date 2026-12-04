# 요청 — 로컬 Native 환경(PC 6)에 클라이언트가 붙게 (2026-11-30)

보낸 곳: PC6 네이티브 세션(`pmart-native`) — 사용자 확인 받은 요청이라고 함
받은 곳: PC 1 프론트 세션(pmart-clients)
처리: 사용자 "추천대로 해 줘"(2026-11-30)

## 배경 (PC 6 설명)
- 로컬 게이트웨이 `http://127.0.0.1:18080`, Keycloak `18180`. 포트는 127.0.0.1 에만 연다.
- 클라이언트는 8080 을 가정해 그대로는 안 붙는다. PC 6 은 `579c1f31` 을 읽기만 하고 판단(시험 안 함).
- 백엔드 외부 키는 로컬 Vault → config-server. 앱 키(`.secrets/customer.env`)는 지금처럼 각자 파일. 값은 메시지·문서·Git 에 남기지 않는다.

## 요청과 처리
| # | 요청 | 처리 |
|---|---|---|
| 1 | 웹 백오피스 5개 `dev:local` 프록시 주소를 환경변수로(예: `PMART_GATEWAY_URL`, 비우면 localhost:8080) | **이미 있음** — 2026-11-28 `75ab809b`. 이름은 `PMART_GATEWAY`. 코드 변경 없음, PC 6 에 이름만 알림 |
| 2 | rider_app debug 에서 `10.0.2.2`·`localhost`·`127.0.0.1` http 허용(위치 전송 네이티브 서비스가 막힐 것) | **반영** — debug `network_security_config.xml` 에 세 주소 `domain-config cleartextTrafficPermitted`. 사설 CA 신뢰는 그대로. rider_app 은 PC 5 영역이지만 사용자 지시로 여기서 |
| 3 | 로컬 환경 빌드 명령 문서화 | **반영** — `docs/operations/local-native-env.md` |

## 이어서 — profile 빌드도 (사용자 질문 "debug 랑 profile 둘 다 해야 하는 거 아니야?")
- 찾은 것: http 허용은 세 앱 모두 **debug 에만** 있었다. profile 에는 없어 → profile 로는 로컬 환경(http)이 막힌다. 또 rider_app profile 은 LAN 사설 CA 도 안 믿어 LAN 에서도 **위치 전송(네이티브 연결)만** 막힌다(화면의 Dart 연결은 `trustPmartLanRootCa` 가 profile 에서도 켜져 있어 됨).
- 사용자 결정: 둘 다 고친다 — (1) 세 앱 profile 에 로컬 주소 3개만 http 허용, (2) rider_app profile 에 LAN 사설 CA 신뢰(debug 와 같게).
- 반영: 세 앱 `src/profile/res/xml/network_security_config.xml` 새로 + `src/profile/AndroidManifest.xml` 에 `networkSecurityConfig`. rider_app 은 `src/profile/res/raw/pmart_lan_root_ca.crt`(debug 것 복사). release 는 그대로. mfc_app(PC 3 영역)·rider_app(PC 5 영역)도 사용자 지시로 여기서.
- 결과 표: `docs/operations/local-native-env.md` "빌드별 네트워크 설정".

## 이어서 — 직원 로그인(Keycloak) (사용자 "mfc 앱도 키클락 때문에 필요할 것 같은데")
- 찾은 것: mfc_app 로그인 화면은 크롬 창(Custom Tab, `flutter_web_auth_2`)이 연다 → 앱 XML 설정과 상관없다. 돌아와서 토큰 받는 연결은 Dart(`trustPmartLanRootCa`, debug·profile 됨).
- 사용자 결정: 앱 코드는 그대로, 문서에 적고 PC 6 에 확인 요청.
  - 폰은 `adb reverse tcp:18180 tcp:18180` 도 필요. LAN 로그인은 폰에 CA 인증서 설치 필요.
  - PC 6 에 물음: 에뮬레이터에서 로그인 주소가 `localhost:18180` 으로 오면 못 연다 — 백엔드가 주는 Keycloak 주소가 무엇인지.
- PC 6 답(설정·compose 읽기만, 실제 응답은 안 받아 봄): 로그인 주소 호스트는 `http://localhost:18180`(issuer·`KC_HOSTNAME`). 토큰 `iss`·웹과 같은 주소라 10.0.2.2 로 바꾸지 않는 편이 맞다. 에뮬레이터도 adb reverse 가 되니 에뮬레이터·폰 모두 `adb reverse` 18080·18180 + `PMART_API_BASE_URL=http://localhost:18080/api/v1`(제안, 미시험). 복귀 `pmart-mfc://login` 은 공통 설정. 로컬 직원 로그인은 `COMPOSE_PROFILES` 에 keycloak 이 있어야 함. 직원 로그인 시험은 PC 6 이 백엔드 빌드 뒤 하고 결과를 알려 줌.
- 적은 곳: `docs/operations/local-native-env.md` "직원 로그인" — 실행 명령을 위 방법 하나로 바꿈(10.0.2.2 방식 뺌).

## PC 6 시험 결과 (2026-11-30, 메시지)
- 로컬 Native(백엔드 1e70bed 새 이미지 + 로컬 Vault)에서 직원 로그인이 끝까지 됨 — 브라우저 대신 스크립트(`keycloak-login-test.py`)로 실측.
  - 웹 5개: 로그인 시작 → Keycloak `http://localhost:18180/realms/pmart-staff/…` → 비밀번호 → 게이트웨이 콜백 `http://localhost:18080/api/v1/employee-auth/logins/callback` → `http://localhost:517x/auth/callback?ticket=…` → 티켓 교환 200.
  - PDA(app=mfc, `pmart-mfc://login`): 같은 흐름, 콜백이 `pmart-mfc://login?ticket=…`. 로그인 주소 호스트는 실제 응답도 `localhost:18180`.
  - → 폰·에뮬레이터 Custom Tab 은 18180(Keycloak)과 18080(콜백) 둘 다 닿아야 한다 = 문서의 `adb reverse` 18080·18180 이 맞다.
- PC 6 이 안 한 것: 실제 Flutter 앱·브라우저 실행, 로그아웃·refresh 쿠키. 시험 계정은 PC 6 로컬 시험용.

## 확인
- 확인함: debug·profile 설정 비교(위), 바꾼 XML 6개 형식이 맞는지, 복사한 인증서가 debug 것과 같은지.
- 안 함: 세 앱 빌드·실행, LAN·로컬 환경에 실제로 붙여 보기(로컬은 PC 6 에서 시험).
