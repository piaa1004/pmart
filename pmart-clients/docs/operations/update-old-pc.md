# 오래 안 받은 PC 를 최신으로 맞추기 — PowerShell · Git Bash

빌드가 아래처럼 깨지면 그 PC 의 저장소(앱 `pmart-clients` 또는 백엔드 `pmart-backend`)가 뒤처진 것이다(2026-12-01 다른 PC 실제 사례).
- `... is not exhaustively matched`, `... is exported from both ...`, `Type '...' not found`, `The method 'get...Api' isn't defined`
- `--check` 를 쳤는데 결과 한 줄 대신 **서비스 이름이 한 줄씩** 찍힌다(= `--check` 를 모르는 옛 도구가 전부 다시 만드는 중)
- `git pull` 이 `Your local changes to the following files would be overwritten by merge: contracts.lock` 으로 멈춘다

**왜 백엔드 저장소도 받아야 하나**: 앱이 쓰는 API 코드(`packages/pmart_api/gen/`)는 옆 폴더 `../pmart-backend/contracts/openapi/` 의 계약을 읽어 **이 PC 에서** 만든다(git 에 없음). 백엔드 저장소가 옛것이면 다시 만들어도 옛 계약으로 만들어져 같은 오류가 난다.

두 저장소는 같은 부모 폴더 아래 형제로 둔다(`.../pmart-project/pmart-backend`, `.../pmart-project/pmart-clients`). 아래는 **`pmart-clients` 폴더에서 시작**한다.

쓰는 창에 맞는 쪽 하나만 따라 한다. 명령 줄은 같고, 다른 것은 파일 안 글자 찾기(`Select-String` ↔ `grep`)와 경로 구분자(`\` ↔ `/`)뿐이다.
- PowerShell: 창 제목·프롬프트가 `PS C:\...>`
- Git Bash: 프롬프트가 `$`, 경로가 `/c/...` — 여기서는 `\` 경로·`Select-String` 이 안 된다(`bash: Select-String: command not found`)

## A. PowerShell

```powershell
# 0) 앱 저장소 상태 — "behind 'origin/main' by N commits" 면 뒤처진 것
git status
git branch --show-current          # main 이어야
git log --oneline -1

# 1) 앱 저장소 받기 — 생성 도구가 고친 contracts.lock 은 되돌린다(그대로 두면 pull 이 멈춘다)
git restore contracts.lock
git pull
git log --oneline -1               # 원격 main 맨 위 커밋과 같은지

# 2) 백엔드 저장소 받기
cd ..\pmart-backend
git pull
git log --oneline -1
Select-String -Path contracts\openapi\hybrid-query-service.yaml -Pattern '^  version'   # 계약 판 확인(예)

# 3) 앱 저장소로 돌아와 생성 코드 맞추기
cd ..\pmart-clients
dart tools/gen_api.dart --check --app=customer    # 1~2초. "같다" 면 4) 로, "다르다" 면 찍힌 --only=… 를 돌린다
dart tools/gen_api.dart --only=<찍힌 서비스들>       # 서비스당 몇 분
dart tools/gen_api.dart --check --app=customer    # 이번엔 "같다"

# 4) 빌드 준비
cd apps\customer_app
flutter pub get
```

## B. Git Bash

```bash
# 0) 앱 저장소 상태 — "behind 'origin/main' by N commits" 면 뒤처진 것
git status
git branch --show-current          # main 이어야
git log --oneline -1

# 1) 앱 저장소 받기 — 생성 도구가 고친 contracts.lock 은 되돌린다(그대로 두면 pull 이 멈춘다)
git restore contracts.lock
git pull
git log --oneline -1               # 원격 main 맨 위 커밋과 같은지

# 2) 백엔드 저장소 받기
cd ../pmart-backend
git pull
git log --oneline -1
grep -m1 '^  version' contracts/openapi/hybrid-query-service.yaml   # 계약 판 확인(예)

# 3) 앱 저장소로 돌아와 생성 코드 맞추기
cd ../pmart-clients
pwd                                # 끝이 pmart-clients 인지 — 아니면 생성 도구를 못 찾는다("Error when reading 'tools/gen_api.dart'")
dart tools/gen_api.dart --check --app=customer    # 1~2초. "같다" 면 4) 로, "다르다" 면 찍힌 --only=… 를 돌린다
dart tools/gen_api.dart --only=<찍힌 서비스들>       # 서비스당 몇 분
dart tools/gen_api.dart --check --app=customer    # 이번엔 "같다"

# 4) 빌드 준비
cd apps/customer_app
flutter pub get
```

## 이럴 때는
- **빌드할 때마다 생성을 돌려야 하나·동시에 돌리면 안 되나·`pub get … 실패(66)`**: [gen-api-and-build.md](gen-api-and-build.md)(2026-12-02). 요약 — 평소엔 그냥 빌드(빌드가 `--check` 를 저절로 돌려 경고만), ⚠ 가 나오면 빌드 전에 전체 생성 한 번, 생성과 빌드·생성 두 개를 동시에 돌리지 않는다.
- **`--check` 결과가 "기록 없음"·"생성 코드 없음" 으로 거의 전부**: `--only` 대신 전부 다시 만든다 — `dart tools/gen_api.dart`(약 6분, 서비스 이름이 한 줄씩 찍히는 것이 정상). 2026-11-30 전에 만든 생성 코드는 비교 기록이 없어 한 번은 이렇게 나온다.
- **`... does not have resolution: workspace` 와 `pub get … 실패`**: 그 생성 코드(예 `gen\rider`)가 아주 옛것. 그 서비스를 다시 만들거나 전부 다시 만든다.
- **case 에서 `'InquiryMisdeliveryStateEnum' is exported from both …`**: 옛 도구로 만든 것 — 계약이 같아도 `--check` 가 못 잡는다. `dart tools/gen_api.dart --only=case`.
- **다시 만들었는데 같은 `Type ... not found`**: 2) 백엔드 저장소를 안 받았거나 pull 이 멈춘 것. 계약 판(위 `Select-String`/`grep`)을 확인한다.
- **백엔드 `git pull` 이 "local changes" 로 멈춤**: 백엔드 저장소는 이 PC 에서 고치지 않는 곳이다. 함부로 되돌리지 말고 메시지를 PC 1 에 보낸다.
- **앱 `git pull` 이 다른 파일로 멈춤**: 메시지의 파일 이름을 보고, 직접 고친 게 아니면 `git restore <파일>` 뒤 다시 pull.
- **`pmart_api_rag_query` 를 찾을 수 없음 / `generated/rag-query` 없음**: 2026-12-01 백엔드가 rag-query-service 를 **hybrid-query-service** 로 이름 바꿈(경로·요청·응답 그대로). 앱 저장소를 받은 뒤 `dart tools/gen_api.dart --only=hybrid-query` 와 `npm run gen:api -w web/backoffice` 를 다시 돌린다. 남은 옛 `packages/pmart_api/gen/rag-query` 폴더는 지워도 된다(생성물).
- **생성 중 `Ctrl+C` 로 끊음**: 반쯤 만든 서비스가 남을 수 있다 — 같은 `--only` 를 다시 돌린다.
- 빌드 맨 위 `os_info_plugin` KGP 경고는 늘 뜨는 것(토스 결제 SDK) — 무시. `dart` 첫 실행의 분석 수집 안내도 한 번만 뜬다(끄려면 `dart --disable-analytics`).

## 오래된 PC 에서 실제로 나온 것(2026-12-01 예)
```text
== case-service
  같은 이름 enum 숨김: inquiry_misdelivery.dart hide InquiryMisdeliveryStateEnum     ← case 는 고쳐짐
packages\pmart_api\gen\rider\pubspec.yaml is included in the workspace … does not have `resolution: workspace`.
gen_api: flutter.bat pub get … 실패(1)                                              ← 아주 옛날에 만든 다른 생성 코드(rider) 때문
gen_api --check (customer 앱): 생성 API 코드가 지금 계약과 다르다 …
  - auth: 언제 만들었는지 기록 없음(2026-11-30 전에 만듦)                              ← 11-30 전에 만든 것은 다 이렇게 나온다
  - rag-query: 생성 코드 없음                                                        ← 새로 쓰기 시작한 서비스
```
```text
lib/features/support/data/faq_repository.dart:30:9: Error: Type 'api.FaqsApi' not found.   ← rag-query 생성 코드가 옛 계약(백엔드 저장소 안 받음)
```
