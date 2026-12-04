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
빌드가 `Type ... not found`·`... is exported from both ...` 등으로 깨지거나 `git pull` 이 `contracts.lock` 때문에 멈추면, 그 PC 의 앱·백엔드 저장소가 뒤처진 것이다. **PowerShell·Git Bash 별 전체 순서와 오류별 할 일은 [`docs/operations/update-old-pc.md`](../docs/operations/update-old-pc.md).**

짧게(`pmart-clients` 폴더에서, Git Bash 기준):
```bash
git restore contracts.lock && git pull          # 앱 저장소
cd ../pmart-backend && git pull                 # 백엔드 저장소(계약) — 안 받으면 다시 만들어도 옛 계약
cd ../pmart-clients
dart tools/gen_api.dart --check --app=customer  # "다르다" 면 찍힌 --only=… 를 돌린다
cd apps/customer_app && flutter pub get
```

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
