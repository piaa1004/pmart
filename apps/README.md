# Flutter 앱 — 생성·실행

`customer_app`(고객) · `rider_app`(라이더) · `mfc_app`(MFC 현장 PDA). 앱별 자세한 실행은 각 폴더 `README.md`, 화면·규칙은 `docs/apps/*.md`.
명령은 따로 적지 않으면 **저장소 루트**에서 돌린다. 백엔드 저장소(`pmart-backend`)를 이 저장소 옆 폴더에 둔다.

## 1. API 코드 만들기 — 생성물은 git 에 없다
앱이 쓰는 API 코드(`packages/pmart_api/gen/`)는 백엔드 계약(`../pmart-backend/contracts/openapi/`)으로 **각 PC 가 직접 만든다**. `.gitignore` 대상이라 커밋·PR 에 들어가지 않는다.
→ clone 한 뒤, 그리고 **PR·pull 로 남이 고친 앱 코드를 받은 뒤**에는 이 PC 의 생성 코드가 옛것일 수 있다(그러면 `... isn't defined`, `Type ... not found` 같은 빌드 오류).

```bash
dart tools/gen_api.dart --check --app=mfc   # 이 PC 의 생성 코드가 지금 계약과 같은지만 본다(customer·rider·mfc)
dart tools/gen_api.dart --only=rider,mfc-inbound   # --check 가 알려 준 서비스만 다시 만들기
dart tools/gen_api.dart                     # 전부 다시 만들기(몇 분)
flutter pub get
```
- 앱 Android 빌드(`flutter run`·`flutter build apk`)가 시작될 때 `--check` 를 자동으로 돌려, 다르면 첫머리에 ⚠ 경고와 다시 만들 명령을 찍는다(빌드는 막지 않음, `tools/gen_check.gradle.kts`).
- 2026-11-30 전에 만든 생성 코드는 비교 기록이 없어 한 번은 "기록 없음"으로 전부 다시 만들라고 나온다.
- 다시 만들면 `contracts.lock`(dart)의 백엔드 커밋 기록이 바뀐다 — 서비스별 기준은 `dart.serviceCommits`.

## 1-1. 오래 안 받은 PC 를 최신으로 맞추기(빌드 실패 때 먼저)
빌드가 `... is not exhaustively matched`, `... is exported from both ...`, `Type ... not found` 로 깨지거나, `--check` 를 쳤는데 결과 한 줄 대신 **서비스 이름이 한 줄씩** 찍히면(= `--check` 를 모르는 옛 도구가 전부 다시 만드는 중) 그 PC 의 저장소가 뒤처진 것이다(2026-12-01 다른 PC: main 이 367커밋 뒤).

```bash
# 0) 지금 상태 — "behind 'origin/main' by N commits" 면 뒤처진 것
git status
git branch --show-current
git log --oneline -1

# 1) 생성 도구가 자동으로 고친 contracts.lock 은 되돌린다(그대로 두면 pull 이 "local changes would be overwritten" 으로 멈춘다)
git restore contracts.lock
git pull
git log --oneline -1          # 원격 main 맨 위 커밋과 같은지

# 2) 생성 코드 맞추기 — 새 도구로
dart tools/gen_api.dart --check --app=customer   # 1~2초. "같다" 면 끝, "다르다" 면 찍힌 --only=… 를 돌린다
dart tools/gen_api.dart --only=<찍힌 서비스들>      # 서비스당 몇 분
dart tools/gen_api.dart                           # 목록이 길면 전부(약 6분)
# case 에서 'InquiryMisdeliveryStateEnum' is exported from both … 이면: 옛 도구로 만든 것 — 계약이 같아도 --check 가 못 잡는다
dart tools/gen_api.dart --only=case

# 3) 다시 빌드(앱 폴더에서)
flutter pub get
```

**오래된 PC 에서 실제로 나오는 것(2026-12-01 예)과 할 일**
```text
== case-service
  같은 이름 enum 숨김: inquiry_misdelivery.dart hide InquiryMisdeliveryStateEnum     ← case 는 고쳐짐
packages\pmart_api\gen\rider\pubspec.yaml is included in the workspace … does not have `resolution: workspace`.
gen_api: flutter.bat pub get … 실패(1)                                              ← 아주 옛날에 만든 다른 생성 코드(rider) 때문
gen_api --check (customer 앱): 생성 API 코드가 지금 계약과 다르다 …
  - auth: 언제 만들었는지 기록 없음(2026-11-30 전에 만듦)                              ← 11-30 전에 만든 것은 다 이렇게 나온다
  - rag-query: 생성 코드 없음                                                        ← 새로 쓰기 시작한 서비스
```
- `resolution: workspace` 가 없다는 오류 = 그 생성 코드가 지금 규칙보다 옛것. 그 서비스를 다시 만들면 풀린다.
- "기록 없음"·"생성 코드 없음" 이 거의 전부면 `--only` 대신 **전부 다시 만든다**:
  ```bash
  dart tools/gen_api.dart                           # 약 6분, 서비스 이름이 한 줄씩 찍힌다(정상)
  dart tools/gen_api.dart --check --app=customer    # 이번엔 "같다"
  cd apps/customer_app && flutter pub get           # 그다음 빌드
  ```
- 전부 만드는 중에도 `pub get … 실패` 가 나오면 그 바로 위 줄에 원인(어느 pubspec)이 찍힌다.
- `git pull` 이 다른 파일 때문에 멈추면 그 메시지의 파일 이름을 보고, 직접 고친 게 아니면 `git restore <파일>` 뒤 다시 pull.
- 생성 중에 `Ctrl+C` 로 끊으면 반쯤 만든 서비스가 남을 수 있다 — 같은 `--only` 를 다시 돌린다.
- 빌드 맨 위 `os_info_plugin` KGP 경고는 늘 뜨는 것(토스 결제 SDK) — 무시해도 된다.

## 2. 실행
| 환경 | 명령(앱 폴더에서) |
|---|---|
| 목(서버 없음) | `flutter run --dart-define=PMART_ENV=mock` |
| LAN 서버 | `flutter build apk --profile --dart-define=PMART_ENV=local --dart-define=PMART_API_BASE_URL=https://192.168.0.40:8443/api/v1` (고객앱은 `--dart-define-from-file=.secrets/customer.env` 도) |
| 로컬 Native(PC 6) | `adb reverse tcp:18080 tcp:18080` · `adb reverse tcp:18180 tcp:18180` 후 `flutter run --dart-define=PMART_ENV=local --dart-define=PMART_API_BASE_URL=http://localhost:18080/api/v1` — 자세히 [`docs/operations/local-native-env.md`](../docs/operations/local-native-env.md) |

- debug·profile 빌드만 LAN 사설 CA 와 로컬 주소 http 를 믿는다. release 는 https 만.
- 빌드 뒤 폰에 설치하면 앱을 실제로 켜 보고 확인한다(폰용 라이브러리 `arm64-v8a` 가 APK 에 있는지 등 — [`docs/operations/2026-11-29-apk-build-hang.md`](../docs/operations/2026-11-29-apk-build-hang.md)).

## 3. 시험
```bash
cd apps/<앱> && flutter analyze && flutter test --concurrency=1
```
전체 시험은 메모리를 많이 쓴다(20GB 넘게) — 평소엔 바꾼 기능의 시험 파일만, 실메모리 4GB 미만이면 미룬다.
