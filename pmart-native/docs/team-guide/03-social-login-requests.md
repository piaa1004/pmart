# 03. 소셜 로그인·알림 — 앱 주인에게 요청할 것, 내 계정으로 만들 것 (2026-12-03)

> **사람은 [00-시작하기.md](00-시작하기.md) 만 보면 돼요.** 이 문서는 Claude 가 읽고 실행하거나 문제를 풀 때 쓰는 참고서예요.
> 표시: 🙋 사용자가 직접 · 🤖 Claude 가 실행 · 📨 앱 주인에게 보냄

## 한눈에 (팀 결정 2026-12-03)
| 서비스 | 방침 | 할 일 |
|---|---|---|
| **카카오** (고객·라이더·시뮬레이션, 앱 주인 여럿) | 공용 앱 **그대로** 씀 | §1 📨 키 해시·도메인 등록 요청, 키 값 받기 |
| **네이버** (고객·라이더) | 공용 앱 **그대로** 씀 | §1 📨 Callback URL·테스터 등록 요청, Client Secret 받기 |
| **Google 로그인 + Firebase 알림** | **각자 자기 계정 프로젝트**로(교수님: 보안·비용). 고객·라이더 **앱별로 프로젝트 하나씩** | §2 🙋 직접 만들기 |

- **요청부터 먼저 보내요.** 앱 주인이 답할 때까지 시간이 걸려서, 기다리는 동안 §2 를 해요.
- 아래 `<도메인>` = 내 DuckDNS 도메인 `pmart-<이름>.duckdns.org`([01](01-vm-domain-https.md) §1). `xxxx` 는 자리표시예요.
- 받은 키는 **모두 모은 다음 한 번에** pack 해요(§3).

---

## 1. 📨 앱 주인에게 요청 보내기

### 1-1. 🤖 내 키 해시 구하기 (노트북 Git Bash)
```bash
keytool -exportcert -alias androiddebugkey -keystore "$USERPROFILE/.android/debug.keystore" -storepass android | openssl sha1 -binary | openssl base64
```
- `XXXXXXXXXXXXXXXXXXXXXXXXXXX=` 같은 28자가 나와요. 공개값이라 그대로 보내도 돼요.
- 디버그 키는 PC 마다 달라요. 다른 PC 에서 빌드하거나 디버그 키를 새로 만들면 다시 등록해야 해요.
- `keytool` 이 없으면 Android Studio 의 `jbr/bin/keytool.exe` 나 JDK 의 것을 써요.

### 1-2. 요청 문구 (`<…>` 만 채워서 그대로 보내기)

**고객 카카오 앱 주인에게**
> 고객 앱 카카오에 내 노트북 키 해시를 추가해 줄 수 있어?
> 앱 → 플랫폼 키 → 네이티브 앱 키 → Android (예전 화면: 앱 설정 → 플랫폼 → Android)
> - 패키지명 `com.pmart.customer_app` (이미 있으면 그대로)
> - **키 해시 추가**: `<내 키 해시>`
> 그리고 이 앱 **Admin 키**도 알려 줘(탈퇴 시 연결 끊기용). REST API 키에 허용 IP 가 있으면 비워 줘. 기존 등록은 지우지 말고 추가만 해 줘.

**라이더 카카오 앱 주인에게**
> 라이더 앱 카카오에 내 키 해시 추가해 줄 수 있어?
> 앱 → 플랫폼 키 → 네이티브 앱 키 → Android — 패키지명 `com.pmart.rider_app`, **키 해시 추가** `<내 키 해시>`
> 이 앱 **Admin 키**도 알려 줘. 기존 등록은 지우지 말고 추가만.

**라이더 백오피스 지도 JS 키를 발급한 앱 주인에게**
> 앱 → 플랫폼 키 → JavaScript 키 → **JavaScript SDK 도메인**에 `https://<도메인>:8446` 추가해 줄 수 있어?

**시뮬레이션 카카오 앱 주인에게**
> 라이더 시뮬레이터를 내 VM 에서 띄우는데,
> 1. 앱 → 플랫폼 키 → JavaScript 키 → **JavaScript SDK 도메인**에 `https://<도메인>:15181` 추가
> 2. 그 앱의 **JavaScript 키**랑 **REST API 키** 알려 줘
> 3. REST API 키에 **허용 IP** 가 설정돼 있으면 비워 줘(내 VM 은 켤 때마다 IP 가 바뀜)
> 기존 등록은 지우지 말고 추가만 해 줘.

(백오피스 지도와 시뮬레이션이 같은 카카오 앱이면 한 사람에게 8446 과 15181 을 같이 부탁해요.)

**카카오 REST·모빌리티 키를 가진 사람에게** (서버용, 아직 없으면)
> 서버에서 쓰는 카카오 **REST API 키**(주소 검색)랑 **카카오모빌리티 REST 키**(경로) 알려 줄 수 있어?

**고객 네이버 앱 주인에게**
> 네이버 개발자센터 → 내 애플리케이션 → 고객 앱 → **API 설정**의 "네이버 로그인 Callback URL" 에
> `https://<도메인>:8443/api/v1/auth/oauth-callbacks/naver/customer` 한 줄 추가해 줄 수 있어?
> **멤버 관리**에 내 네이버 아이디 `<내 네이버 아이디>` 도 테스터로 넣어 줘. 그리고 이 앱 **Client Secret** 알려 줘. 기존 등록은 지우지 말고 추가만.

**라이더 네이버 앱 주인에게** — 위와 같은 내용, 주소 끝만 `/naver/rider`.

**토스·옥토모 키를 가진 사람에게** (팀에서 쓰던 값)
> 토스 테스트 키(secret·client)랑 옥토모 API 키 알려 줄 수 있어?
(토스는 토스페이먼츠 개발자센터에서 각자 테스트 키를 받아도 돼요.)

### 1-3. 왜 이런 등록이 필요한가 (참고)
**카카오**
| 쓰는 곳 | 카카오 키 | 콘솔에 등록할 것 |
|---|---|---|
| 고객 앱 — 로그인·지도(`kakao_flutter_sdk`·`kakao_map_sdk`) | 네이티브 앱 키 | **Android 키 해시**(내 노트북 것) |
| 라이더 앱 — 로그인·지도·내비 | 네이티브 앱 키 | **Android 키 해시** |
| 라이더 백오피스 관제 지도(웹) | JavaScript 키 | **JavaScript SDK 도메인** `https://<도메인>:8446` |
| 라이더 시뮬레이터 지도(웹) | JavaScript 키 | **JavaScript SDK 도메인** `https://<도메인>:15181` |
| 서버(주소·배송 경로·탈퇴 연결 끊기), 시뮬레이터 서버(길찾기·주소 검색) | REST API 키 · Admin 키 | 없음. 단 **허용 IP 는 비워 둠**(VM IP 가 바뀜) |
- 카카오 로그인 **리다이렉트 URI 는 등록하지 않아요.** 두 앱 모두 네이티브 SDK 로그인이라 `kakao{네이티브 앱 키}://oauth` 로 앱에 바로 돌아와요. 서버는 앱이 받아 온 ID 토큰을 카카오 공개키로 확인만 해요.
- 카카오는 웹 주소를 **프로토콜 + 도메인 + 포트까지** 비교해요. 8446 을 등록했어도 15181 은 따로 넣어야 해요.

**네이버**
- 네이버 로그인은 **웹 방식**이에요. 앱이 네이버 로그인 화면을 열고 → 끝나면 폰 브라우저가 **내 게이트웨이**의 콜백 주소로 돌아오고 → 서버가 Client Secret 으로 인가 코드를 교환해요.
- 그래서 앱마다 **내 도메인 콜백 주소**가 콘솔에 있어야 하고, 서버에 **Client Secret** 이 있어야 해요.
- Callback URL 은 앱당 **5개**까지예요. 6명이면 한 명은 네이버 로그인을 빼거나 도메인을 같이 써요([01](01-vm-domain-https.md) §1).
- 앱이 **"개발 중"** 상태면 **멤버 관리에 등록된 아이디만** 로그인돼요.
- 마지막 콜백은 폰 브라우저가 VM 으로 직접 가요. 그래서 폰이 **방화벽을 통과하는 와이파이**(노트북과 같은 곳)에 있어야 해요.

---

## 2. 🙋 Google 로그인 + Firebase 알림 — 내 프로젝트 만들기
고객 앱(`com.pmart.customer_app`)과 라이더 앱(`com.pmart.rider_app`)에 **각각** 아래를 반복해요. Claude 는 사용자가 콘솔을 누르는 동안 한 단계씩 안내해요.

### 2-1. 🤖 내 노트북 디버그 키 SHA-1
```bash
keytool -list -v -keystore "$USERPROFILE/.android/debug.keystore" -alias androiddebugkey -storepass android | grep SHA1
```

### 2-2. 🙋 Google Cloud 프로젝트
1. **console.cloud.google.com** → 프로젝트 선택 → **새 프로젝트**(예 `pmart-customer-<이름>`, `pmart-rider-<이름>`). 결제 계정 연결은 필요 없어요(로그인·FCM 무료).
2. **API 및 서비스 → OAuth 동의 화면**: 외부(External), 앱 이름·지원 이메일 = 내 Gmail, **테스트 사용자에 로그인할 내 Gmail 추가**.
3. **사용자 인증 정보 → 사용자 인증 정보 만들기 → OAuth 클라이언트 ID** 를 두 개 만들어요.
   - **웹 애플리케이션**: 이름만 넣고 원본·리디렉션은 **비워요** → 만들어진 **클라이언트 ID**(`123456789012-xxxx.apps.googleusercontent.com`)를 적어 둬요(공개값, Claude 에게 알려 줘도 돼요).
   - **Android**: 패키지 이름(위), SHA-1(§2-1).

### 2-3. 🙋 Firebase — 같은 프로젝트에 붙이기
1. **console.firebase.google.com → 프로젝트 추가 → "기존 Google Cloud 프로젝트에 Firebase 추가"** → 2-2 의 프로젝트 선택. Google 애널리틱스는 꺼도 돼요.
   - 목록에 안 보이면 잠시 뒤 새로고침해요.
   - **"계속" 을 여러 번 누르면 프로젝트가 여러 개 생겨요.** 생겼으면 GCP 에서 프로젝트 ID 를 보고 남는 것을 지워요.
2. **Android 앱 추가**: 패키지 이름(위) → **`google-services.json` 다운로드** → `C:\development\pmart-project\pmart-clients\apps\<customer|rider>_app\android\app\google-services.json` 에 덮어써요(Git 제외 대상 파일).
   - Gradle 설정 안내 단계(Kotlin DSL/Groovy)는 이미 들어 있으니 **다음**으로 넘겨요.
3. **프로젝트 설정 → 서비스 계정 → 새 비공개 키 생성** → 받은 JSON 을 키 폴더([02](02-vault-key-bundle.md) §2)에 이름을 바꿔 저장해요.
   - 고객: `fcm-customer-service-account.json`, 라이더: `fcm-rider-service-account.json`. 이 JSON 은 **비밀**이에요(채팅·Git 금지).

### 2-4. 왜 앱별 프로젝트인가 (참고)
- 앱은 Google 로그인으로 **ID 토큰**을 받고, 서버가 그 토큰의 `aud`(= **웹 클라이언트 ID**)를 확인해요. 앱은 이 웹 클라이언트 ID 를 `serverClientId` 로 써요.
- 그래서 한 앱의 **Android 클라이언트와 웹 클라이언트가 같은 프로젝트**에 있어야 해요.
- 웹 로그인 방식이 아니라서 승인된 JavaScript 원본·리디렉션 URI 는 비워 둬요(도메인 필요 없음).
- **같은 "패키지 이름 + SHA-1" 쌍은 전 세계에서 한 프로젝트에만** 등록돼요. "Android 패키지 이름과 디지털 지문이 이미 사용 중" 이 나오면 예전 프로젝트의 Android 클라이언트를 먼저 지워요.

---

## 3. 받은 값 넣기 (모두 모이면 한 번에)

### 3-1. 🙋 비밀값 → 키 폴더 → pack
- 키 폴더에 저장할 것: `kakao-rest-api-key`, `kakao-mobility-rest-api-key`, `kakao-admin-key.txt`, `kakao-rider-admin-key.txt`, `kakao-sim-js-key`, `kakao-sim-rest-key`, `naver-customer-client-secret`, `naver-rider-client-secret`, FCM JSON 2개, 토스·옥토모 키. 이름은 [02](02-vault-key-bundle.md) §2 표 그대로(메모장 `.txt` 주의).
- 그다음 pack → 드라이브. 처음이면 [02](02-vault-key-bundle.md) §3~5, 이미 올렸으면 §6(새 버전 업로드).
- 🤖 VM 반영 뒤 재시작이 필요한 것:
  - 네이버: `docker restart pmart-home-auth-service-1 pmart-home-rider-auth-service-1`
  - 시뮬레이터 키: `./7-sim.sh up rider`

### 3-2. 🤖 공개값
- **VM** `~/pmart/pmart-native/runtime/.env`:
  ```
  PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS=<고객 웹 클라이언트 ID>
  PMART_RIDER_GOOGLE_CLIENTIDS=<라이더 웹 클라이언트 ID>
  ```
- 카카오 서버 Client ID(= 네이티브 앱 키, ID 토큰 `aud`)와 네이버 Client ID 는 `runtime/vault-home/vault-setup.sh` 기본값이 팀 공용 앱 값이라 그대로 둬요.
  다른 앱을 쓰면 `.env` 에 `PMART_KAKAO_CUSTOMER_CLIENTIDS`·`PMART_KAKAO_RIDER_CLIENTIDS`.
- 네이버 콜백 주소는 `PMART_PUBLIC_HOST` 로 자동으로 만들어져요.
- 확인(VM): `docker logs pmart-home-vault-setup-1 2>&1 | tail -1` 에 `rider-google-client-ids`, `pmart.notification.fcm.customer-service-account-json`, `pmart.auth.customer.naver.client-secret`, `pmart.rider-auth.naver.client-secret`, `…callback-url` 등이 있으면 돼요.

---

## 4. 폰 앱 빌드 (노트북 — 공개값만)
`ops/app.sh customer|rider` 가 `C:\development\pmart-project\.pmart-vault\` 의 파일을 `--dart-define-from-file` 로 넣어요(Git 밖, pmart-clients 폴더는 건드리지 않음).

### 4-1. 🤖 파일 만들기
| 파일 | 내용 |
|---|---|
| `vm-host` | `pmart-<이름>.duckdns.org` 한 줄 → 앱 서버 주소 `https://<도메인>:8443/api/v1`([01](01-vm-domain-https.md) §4) |
| `app-ids.json` | Google 웹 클라이언트 ID 2개 |
| `app-customer.json` | 고객 앱 카카오·네이버 |
| `app-rider.json` | 라이더 앱 카카오·네이버 |

`app-ids.json`
```json
{
  "PMART_GOOGLE_SERVER_CLIENT_ID": "<고객 웹 클라이언트 ID>",
  "PMART_RIDER_GOOGLE_SERVER_CLIENT_ID": "<라이더 웹 클라이언트 ID>"
}
```
`app-customer.json`
```json
{
  "KAKAO_NATIVE_APP_KEY": "<고객 카카오 앱 네이티브 앱 키>",
  "NAVER_CLIENT_ID": "<고객 네이버 앱 Client ID>",
  "PMART_NAVER_REDIRECT_URL": "https://<도메인>:8443/api/v1/auth/oauth-callbacks/naver/customer"
}
```
`app-rider.json` (라이더 앱은 redirect 이름이 달라요: `NAVER_REDIRECT_URL`)
```json
{
  "KAKAO_NATIVE_APP_KEY": "<라이더 카카오 앱 네이티브 앱 키>",
  "NAVER_CLIENT_ID": "<라이더 네이버 앱 Client ID>",
  "NAVER_REDIRECT_URL": "https://<도메인>:8443/api/v1/auth/oauth-callbacks/naver/rider"
}
```
- 네이티브 앱 키·네이버 Client ID 는 공개값(앱 안에 들어감)이에요. 앱 주인에게 받거나, 팀 설정 저장소 `auth-service-lan.yml`·`rider-auth-service-lan.yml` 의 `client-ids` 와 같은 값이에요.

### 4-2. 빌드·설치
🙋 폰을 USB 로 연결하고 노트북과 같은 와이파이에 붙여요. 🤖 그다음:
```bash
cd /c/development/pmart-project/pmart-native && ops/app.sh customer      # 또는 rider
```
처음에 "서버: https://<도메인>:8443/api/v1 (도메인 — 터널 필요 없음)", "카카오·네이버 ID 파일: .pmart-vault/app-customer.json" 이 찍히면 맞아요.

---

## 5. 다 됐는지 확인
| 확인 | 어디서 | 정상 | 안 되면 |
|---|---|---|---|
| 라이더 백오피스 관제 지도 | `https://<도메인>:8446` → 관제(계정 `claude-dev@pmart.com` / `pmart-local` — 데이터 넣기 `staff` 단계에서 생김) | 카카오 지도 | JS SDK 도메인 8446 등록 확인 |
| 라이더 시뮬레이터 지도 | `https://<도메인>:15181`(`7-sim.sh up rider` 뒤) | 카카오 지도, 로그 `[sim-route] … 도로 경로` | JS SDK 도메인 15181, `kakao-sim-*` 키 확인 |
| 고객 앱 구글 로그인 | 폰 | 로그인 완료 | 웹·Android 클라이언트가 같은 프로젝트인지, SHA-1, 테스트 사용자 |
| 고객 앱 카카오 로그인 | 폰 | 로그인 완료 | "keyHash validation failed" → 키 해시 등록 확인 |
| 고객 앱 네이버 로그인 | 폰 | 로그인 완료 | 콜백에서 멈춤 → Callback URL·테스터·와이파이 확인 |
| 알림 | 주문 등 알림 발생 | 폰 알림 | Firebase 프로젝트·`google-services.json`·FCM 키가 같은 짝인지 |
