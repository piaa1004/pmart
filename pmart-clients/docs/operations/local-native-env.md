# 로컬 Native 환경(PC 6)에 클라이언트 붙이기

PC 6(`pmart-native`)의 로컬 환경: 게이트웨이 `http://127.0.0.1:18080`, Keycloak `18180`. 포트는 127.0.0.1 에만 연다(같은 PC 에서만, 폰은 USB `adb reverse`).
요청 원문 정리: `docs/operations/2026-11-30-pc6-native-local-env-request.md`.

## 웹 백오피스 5개 (backoffice·hr·mfc·rider·cdc)
```bash
PMART_GATEWAY=http://localhost:18080 npm run dev:local -w web/<앱>
```
- `PMART_GATEWAY` 를 비우면 지금처럼 `http://localhost:8080`(2026-11-28 `75ab809b`, `vite.config.ts` 5개).
- 로그인 복귀 주소(`localhost:5173~5177/auth/callback`)는 백엔드 employee-auth `-local` 설정에 있다(PC 6 확인).

## Flutter 앱 (customer·rider·mfc) — 코드 변경 없음
- **에뮬레이터·실제 폰(USB) 모두 같은 방법**(PC 6 제안 2026-11-30, 미시험 — 에뮬레이터도 adb reverse 가 된다):
  ```bash
  adb reverse tcp:18080 tcp:18080   # 게이트웨이(API)
  adb reverse tcp:18180 tcp:18180   # Keycloak(직원 로그인 화면)
  flutter run --dart-define=PMART_ENV=local --dart-define=PMART_API_BASE_URL=http://localhost:18080/api/v1
  ```
  - `PMART_API_BASE_URL` 을 주면 `PMART_ANDROID_EMULATOR` 는 쓰이지 않는다(`pmart_core` `env.dart`, 주소를 직접 주면 그것이 먼저).
  - `http://10.0.2.2:18080` 은 쓰지 않는다 — API 는 되지만 직원 로그인 화면이 안 열린다(아래).
- 고객앱은 소셜 로그인 키가 필요하면 지금처럼 `--dart-define-from-file=.secrets/customer.env`(각자 파일, Git·문서에 값 안 남김).
- **직원 로그인(mfc_app 등, Keycloak 18180)**: 로그인 화면은 앱이 아니라 크롬 창(Custom Tab, `flutter_web_auth_2`)이 연다 → 앱 네트워크 설정(아래 표)과 상관없고 폰 크롬이 직접 붙는다.
  - 로그인 주소는 `http://localhost:18180`(PC 6 답 2026-11-30 — `employee-auth-service-keycloak.yml` issuer·`KC_HOSTNAME`, 설정만 읽고 확인). 토큰 `iss` 와 웹도 같은 주소라 10.0.2.2 로 바꾸지 않는다 → 폰·에뮬레이터는 `adb reverse tcp:18180` 으로 맞춘다.
  - 복귀 주소 `pmart-mfc://login` 은 백엔드 공통 설정에 있어 로컬도 그대로.
  - 로컬 직원 로그인은 PC 6 `COMPOSE_PROFILES` 에 keycloak 이 있을 때만 된다(없으면 employee-auth 가 `CONFIG_REQUIRED`).
  - LAN 은 Keycloak 이 https(사설 CA) → **폰에 CA 인증서(`pmart-lan-root-ca.crt`)를 설치**해야 크롬이 경고 없이 연다. 앱 XML 의 CA 는 크롬에 효과가 없다.
- 위 명령에 `--profile` 을 붙이거나 `flutter build apk --profile …` 로 빌드해도 된다(2026-11-30 부터).

## 빌드별 네트워크 설정 (2026-11-30)
| 앱 | debug | profile | release |
|---|---|---|---|
| customer_app | http 전부 허용(`usesCleartextTraffic`) | 로컬 주소 3개만 http | https 만 |
| mfc_app | http 전부 허용(`usesCleartextTraffic`) | 로컬 주소 3개만 http | https 만 |
| rider_app | LAN 사설 CA 신뢰 + 로컬 주소 3개만 http | debug 와 같음 | https 만 |

- 로컬 주소 3개 = `10.0.2.2`(에뮬레이터)·`localhost`·`127.0.0.1`(폰 `adb reverse`). LAN `192.168.0.40` 은 계속 https 만.
- 파일: `apps/<앱>/android/app/src/{debug,profile}/res/xml/network_security_config.xml`, profile 은 `src/profile/AndroidManifest.xml` 의 `networkSecurityConfig` 로 켠다. rider_app profile 의 CA 는 `src/profile/res/raw/pmart_lan_root_ca.crt`(debug 것과 같은 파일).
- LAN 사설 CA: Dart HTTP 는 `pmart_core` `trustPmartLanRootCa` 가 믿는다(release 만 끔 → debug·profile 됨). 안드로이드 네이티브 연결(rider_app 위치 전송 서비스)은 위 XML 을 따른다 — 그래서 rider_app 만 XML 에 CA 를 넣었다.

### 결과 (설정을 읽고 판단 — 빌드해서 시험하지는 않음)
| | LAN (https) | 로컬 Native (http) |
|---|---|---|
| 세 앱 debug | 됨 | 됨 |
| 세 앱 profile | 됨 (rider_app 위치 전송 포함) | 됨 |

2026-11-30 전에는 profile 에 설정이 없어 세 앱 모두 로컬 환경이 막히고, rider_app profile 은 LAN 에서도 위치 전송이 막혔다.
