# 생성 코드(gen_api)와 앱 빌드 — 언제 돌리고 무엇을 피하나

2026-12-02 PC 1 에서 정리(사용자 "그거를 md 파일 문서에 남겨줘"). 대상: 고객앱·라이더앱·MFC앱(Flutter).
생성 코드(`packages/pmart_api/gen/*`)는 git 에 없어서 PC 마다 만들어 둬야 한다. 처음 맞추는 순서는 [update-old-pc.md](update-old-pc.md).

## 1. 빌드할 때마다 생성을 돌릴 필요는 없다

- 앱을 빌드하면 시작할 때 `dart tools/gen_api.dart --check --app=<앱>` 이 **저절로** 돈다(`tools/gen_check.gradle.kts`).
  - 생성 코드가 지금 백엔드 계약과 같은지만 본다. 아무것도 바꾸지 않는다.
  - 다르면 빌드 화면에 `⚠ … 다시 만들기: dart tools/gen_api.dart --only=…` 경고만 찍고 빌드는 계속한다.
- 그래서 평소에는 **그냥 빌드**하면 된다.

## 2. 생성을 직접 돌려야 할 때

- 빌드할 때 위 ⚠ 경고가 나왔을 때(백엔드가 계약을 바꿨을 때)
- 새 PC 에 처음 받았을 때, 오래 안 받은 PC 를 최신으로 맞출 때
- 그때 **빌드 전에 한 번** 돌리고, 끝난 뒤 빌드한다.

```
cd C:\development\pmart-project\pmart-clients
dart tools/gen_api.dart --check --app=customer   # 같다/다르다만 (몇 초) — rider·mfc 도 같은 식
dart tools/gen_api.dart                          # 다를 때: 전체 생성 (6~10분, 서비스 이름이 한 줄씩 찍히면 정상)
dart tools/gen_api.dart --check --app=customer   # 이번엔 "같다"
cd apps\customer_app
flutter build apk ...                            # 그다음 빌드
```

- 반드시 **저장소 맨 위 폴더(pmart-clients)** 에서 돌린다. 다른 폴더면 `Error when reading 'tools/gen_api.dart'`.
- `dart` 를 빼고 `tools/gen_api.dart …` 만 치면 셸이 파일을 스크립트로 읽어 `syntax error` 가 난다.
- `--only=<서비스>` 로 일부만 만들어도 되지만, 아래 3번 사고가 날 수 있어 **헷갈리면 전체 생성**이 안전하다.

## 3. 하지 말아야 할 것

- **빌드와 생성을 동시에** — 생성이 파일을 지우고 다시 쓰는 사이에 빌드가 읽으면 깨진다.
- **생성을 두 창에서 동시에** — 서로 폴더를 지우고 써서 `gen_api: flutter.bat pub get … 실패(66)` 가 난다.
- **`--only` 가 중간에 실패한 채로 두기** — 2026-12-02 PC 1 에서 `--only=cart,review` 가 마지막 `pub get` 에서 실패했고, 그 사이 다시 쓴 다른 생성 패키지 28개의 `*.g.dart` 가 비어 세 앱 모두 컴파일이 안 됐다. 전체 생성 한 번으로 복구했다.

## 4. `gen_api: flutter.bat pub get … 실패(66)` 가 나오면

- 뜻: 어떤 앱이 쓰는 **생성 패키지 폴더가 없다**(66 = 있어야 할 것이 없음). 실패 문구 바로 위에
  `Because rider_app depends on pmart_api_notification from path which doesn't exist …` 처럼 빠진 폴더 이름이 나온다.
- 흔한 까닭: 다른 PC 가 새 생성 패키지를 쓰기 시작했는데 이 PC 엔 아직 없음(예 2026-12-02 rider_app 의 `notification`, 새 `cdc-outbound`) / 생성을 두 개 동시에 돌림 / `--only` 가 다른 폴더를 다시 쓰는 중.
- 고치기: 다른 생성·빌드가 돌고 있지 않은지 보고, 맨 위 폴더에서 **전체 생성** `dart tools/gen_api.dart` 한 번. 끝나면 `flutter pub get` 이 `Got dependencies!` 로 끝나는지, `--check` 가 "같다"인지 본다.
- 그래도 나면 `Because … doesn't exist` 줄을 담당 세션에 보낸다.

## 5. 웹(백오피스 5개)은 따로

- 웹 생성 코드는 `npm run gen:api -w web/backoffice`(core·hr·mfc 사본도 만든다), rider·cdc 백오피스는 각자 `gen:api`. 빌드 전에 한 번. Flutter 생성과는 둘 다 `contracts.lock` 을 고치니 차례로 돌린다.
