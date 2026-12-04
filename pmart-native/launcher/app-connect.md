# 폰 앱(고객·라이더·MFC)을 VM 환경에 붙이기 — `ops/app.sh` (개발자 PC 에서)

2026-12-02 부터 환경은 GCP VM 에 있다. VM 의 게이트웨이 HTTP(8080)·Keycloak(8180)은 **VM 의 127.0.0.1 에만** 열려 있다(공개는 HTTPS 포트만 — `docs/vm-setup.md`).
폰 debug 빌드는 VM 사설 CA 를 믿지 않으므로 HTTPS 8443 대신 아래 길로 HTTP 를 쓴다:

```
폰 localhost:18080 ──adb reverse──▶ PC localhost:18080 ──SSH 터널(ops/run-vm.sh tunnel)──▶ VM 127.0.0.1:18080(게이트웨이)
```

- **터널 창을 먼저 켜 둔다**: PC 에서 `ops/run-vm.sh tunnel`(창 하나를 쓴다, Ctrl+C 로 끝).
- **한계**: MFC 직원 앱의 직원 로그인 화면(Keycloak)은 `https://<VM IP>:8443/iam` 이라 폰에서 열리지 않는다(VM CA 를 믿지 않음). 고객·라이더 앱은 된다.

| 방법 | 권장 | 메모 |
|---|---|---|
| **무선 디버깅**(Android 11 이상) | **권장** | 케이블 없이 실제 폰. 소셜 로그인(카카오·구글)이 에뮬레이터보다 덜 막히고, 에뮬레이터 메모리(2~4GB)를 아낀다 |
| USB | 무선이 안 될 때 | 폰이 Android 10 이하이거나 무선이 자꾸 끊길 때. 명령은 같다(`connect` 만 빼고) |
| 에뮬레이터 | 폰이 없을 때 | 같은 방법(`adb reverse`). `10.0.2.2` 주소는 쓰지 않는다 — 직원 로그인 화면이 안 열린다(pmart-clients `docs/operations/local-native-env.md`) |

### 앱이 로컬 게이트웨이를 고르는 설정(프론트 확인 2026-12-02)
PC1 프론트 답(clients `f8b244c7`, 코드로 확인): **로컬 Native 전용 설정은 따로 없고 만들 계획도 없다** — 있는 빌드 값으로 고른다(`packages/pmart_core` env.dart).
| 빌드 값(`--dart-define`) | 뜻 |
|---|---|
| `PMART_ENV=local` | 로컬 환경 |
| `PMART_API_BASE_URL=http://localhost:18080/api/v1` | 게이트웨이 주소 — `adb reverse` 를 쓰면 폰에서도 이 주소(`ops/app.sh` 가 넣는다) |
| (안 주면) | 에뮬레이터(`PMART_ANDROID_EMULATOR=true`) `http://10.0.2.2:8080/api/v1`, 아니면 `http://localhost:8080/api/v1` — 로컬은 18080 이라 안 붙는다 |
- 프론트는 에뮬레이터에 `http://10.0.2.2:18080/api/v1` 도 된다고 했지만(미시험), 이 문서는 **에뮬레이터도 `adb reverse` + localhost** 로 쓴다 — 10.0.2.2 로는 직원 로그인(Keycloak 18180) 화면이 안 열린다(위 표).
- 평문 http 는 debug 빌드에서만 허용(프론트 답, 미시험). 로그인 복귀 주소(Keycloak 18180)는 앱별 — realm 허용 목록 확인 필요.
- 지금 LAN 실기기 빌드는 `https://192.168.0.40:8443/api/v1` + `--dart-define-from-file=.secrets/customer.env`(LAN 용 — 로컬에서는 쓰지 않는다).

> 2026-12-02 기준 이 흐름(무선 디버깅 + adb reverse + SSH 터널 + 고객 로그인)은 **아직 실제로 해 보지 않았다.** 처음 해 볼 때 결과를 일지에 적는다.

## 1. 준비 (PC 에 한 번)
- **Flutter** — 개발자 PC 에 설치(노트북 seo: `C:\development\tools\flutter`). 버전은 **팀 기준 Flutter 3.47.5 / Dart 3.13.4**(pmart-clients `CLAUDE.md`)에 맞춘다(2026-12-02 노트북 seo 실측): 3.47.2(Dart 3.13.2)는 `pub get` 이 "requires SDK version ^3.13.4" 로 실패, 3.50.1 은 앱 빌드가 "AGP 9.1.0 is lower than Flutter's minimum 9.1.1" 로 실패. 맞추는 법: Flutter 폴더에서 `git checkout 3.47.5` → `flutter --version`.
- **Android SDK(adb 포함)** — 앱 빌드에 필요하다. 에뮬레이터를 안 쓰면 **명령줄 SDK 만**으로 된다(Android Studio 불필요, 약 2.8GB):
  - PC 6(2026-12-02 설치): `C:\development\Tools\android-sdk` — cmdline-tools(latest 16111833), platform-tools 37.0.3(adb), platforms android-36·android-37.0(고객앱 compileSdk 37), build-tools 37.0.0, NDK 28.2.13676358(Flutter 3.47 기본). 사용자 환경변수 `ANDROID_HOME` + PATH 에 `platform-tools`·`cmdline-tools\latest\bin`, `flutter config --android-sdk`. `flutter doctor` 이상 없음.
  - 다른 PC 에서 같은 방법: Google 의 `commandlinetools-win-<번호>_latest.zip` 을 `<sdk>\cmdline-tools\latest` 로 풀고 `sdkmanager --package_file=<목록 파일>`(`.bat` 이라 `platforms;android-36` 처럼 `;` 가 든 이름을 인자로 주면 잘린다 — 파일로 넘긴다) → `flutter doctor --android-licenses`.
  - Android Studio 를 깔면 SDK·adb·에뮬레이터가 같이 생긴다(에뮬레이터를 쓸 때).
- **pmart-clients** clone — `<pmart-project>\pmart-clients`(다른 곳이면 `PMART_CLIENTS_DIR=`).
- **앱 키 파일**(각자 파일, Git 밖 — 값은 문서·대화에 남기지 않는다): 고객앱 `pmart-clients\apps\customer_app\.secrets\customer.env`(토스·카카오·네이버 등 소셜 로그인 키), **라이더앱 `pmart-clients\.secrets\rider.env`**(저장소 루트의 `.secrets` — pmart-clients `docs/operations/pc5-rider-handover.md` 의 빌드 명령 `--dart-define-from-file=../../.secrets/rider.env`. 2026-12-01 사용자 "라이더앱은 키 파일 있어야 해" — 앞서 적은 "라이더 키 파일 없음"은 틀렸다). MFC 앱은 키 파일 없이. `ops/app.sh` 는 `<앱 폴더>/.secrets/<앱>.env` → `pmart-clients/.secrets/<앱>.env` 순서로 찾아 있으면 붙인다.
- **그 밖의 Git 밖 파일**(pmart-clients `docs/operations/pc-split.md`): 푸시 설정 `apps/customer_app/android/app/google-services.json`·`apps/rider_app/android/app/google-services.json`, 카카오 로그인 키 해시가 등록된 `~/.android/debug.keystore`(다른 keystore 로 빌드하면 카카오 로그인이 키 해시 불일치로 막힐 수 있다) — PC1 프론트에서 받는다.
- **API 생성 코드**(`pmart-clients\packages\pmart_api\gen`)는 Git 에 없어 PC 마다 만든다. `ops/app.sh` 가 빌드 전에 `dart tools/gen_api.dart --check --app=<앱>`(1~2초)으로 보고, 없거나 계약과 다르면 전부 다시 만든다(**처음 약 6분**). 자세히 pmart-clients `docs/operations/update-old-pc.md`. PC 6 에는 아직 없다.
  - 손으로 할 때(PC1 프론트 알림 2026-12-02 — pmart-clients 맨 위 폴더에서): `dart tools/gen_api.dart --check --app=customer`(rider·mfc). "다르다"가 나오면 **찍힌 명령**(예 `dart tools/gen_api.dart --only=hybrid-query`, 몇 분)으로 다시 만들고 `--check` 를 한 번 더. **맨 앞 `dart` 를 빼면** 셸이 파일을 스크립트로 읽어 syntax error.
  - 계약은 형제 폴더 `../pmart-backend/contracts/openapi`(백엔드 clone 의 지금 판)를 읽는다 → 백엔드를 먼저 pull. 다른 계약으로 만들 때 `PMART_CONTRACTS_DIR=<폴더> PMART_CONTRACTS_SHA=<sha>`.
  - 2026-12-02 기준(백엔드 438b628d6, hybrid-query 0.17.2 — 설명만 바뀜) customer 는 hybrid-query 가 "다르다"로 나온다(프론트 확인).

## 2. 폰 준비 (한 번)
1. 설정 → 휴대전화 정보 → 빌드 번호 7번 눌러 **개발자 옵션** 켜기.
2. 개발자 옵션 → **무선 디버깅** 켜기(폰과 PC 가 같은 와이파이).
3. 무선 디버깅 → **페어링 코드로 기기 페어링** → 화면의 `IP:포트`(페어링용)와 6자리 코드:
   ```bash
   cd /c/development/pmart-project/pmart-native
   ops/app.sh pair 192.168.0.xx:4xxxx      # 코드를 물어본다
   ```
4. 무선 디버깅 화면 맨 위의 `IP 주소 및 포트`(페어링 포트와 **다름**):
   ```bash
   ops/app.sh connect 192.168.0.xx:3xxxx
   ```

## 3. 앱 설치·실행 (쓸 때마다)
```bash
# VM(ops/run-vm.sh ssh): launcher/2-compose.sh shop   — 로그인·상품 화면까지(주문까지는 checkout, 배송까지는 delivery)
# PC 다른 창: ops/run-vm.sh tunnel
ops/app.sh customer            # 포트 연결 + 빌드 → 설치 → 실행(처음 몇 분). 이 창에 앱 로그. Ctrl+C 로 빠져도 앱은 폰에 남는다
ops/app.sh customer install    # 설치만(실행·로그 없이)
```
- 다른 앱: `ops/app.sh rider`, `ops/app.sh mfc`(직원 로그인은 폰에서 안 됨 — 위 한계).
- 이미 설치했으면 다음부터는 `ops/app.sh connect …`(폰을 다시 켰다면) → `ops/app.sh reverse` 만 하고 폰에서 앱을 연다.

## 4. 고객 계정
고객 계정은 **소셜 로그인으로만** 생긴다(auth-service 에 로컬 가짜 로그인 없음). 앱에서 한 번 로그인하면 `CU-…` 고객 ID 가 생긴다 → 그 ID 로 주문·결제·취소·배송·오배송 시험(일지 참고).
- 앱이 카카오·구글에서 받은 토큰을 로컬 auth-service 가 확인하므로 **PC 에 인터넷이 필요**하다. 카카오 서버 키는 `C:\pmart-keys` → Vault 로 들어간다.

## 5. 안 될 때
| 증상 | 확인 |
|---|---|
| 앱이 "응답 없음"·연결 실패 | 터널 창(`ops/run-vm.sh tunnel`)이 살아 있는지 → `ops/app.sh status`(기기 `device`, 포트 연결) → `ops/app.sh reverse`. VM 에서 `launcher/3-status.sh` 로 묶음이 떠 있는지 |
| 폰을 다시 켰다·무선 디버깅이 꺼졌다 | 포트가 바뀐다 — 무선 디버깅 화면의 새 `IP:포트` 로 `connect`, 그리고 `reverse`(페어링은 다시 안 해도 된다) |
| 기기가 둘 이상(에뮬레이터 + 폰) | `PMART_ADB_SERIAL=<adb devices 의 이름> ops/app.sh customer` |
| `adb 가 없다` | §1 Android SDK |
| 직원 로그인 화면(mfc 앱)이 안 열림 | VM 환경의 알려진 한계(VM CA) — 직원 업무 시험은 브라우저 백오피스·시뮬레이터로 |
