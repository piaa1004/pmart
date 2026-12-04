# React 웹 — 생성·실행

백오피스 5개 `backoffice`(통합) · `hr-backoffice`(인사) · `mfc-backoffice`(MFC) · `rider-backoffice`(라이더) · `cdc-backoffice`(DC), 공통 `core`(@pmart/web-core) · `ui`(@pmart/web-ui). 화면·규칙은 `docs/apps/*-web.md`.
명령은 **저장소 루트**에서 돌린다. 백엔드 저장소(`pmart-backend`)를 이 저장소 옆 폴더에 둔다.

## 1. 설치·API 타입 만들기 — 생성물은 git 에 없다
```bash
npm install                              # 루트 workspace (web/*)
npm install --prefix tools/web-tools     # 타입 생성·ESLint 도구(TS 5)
npm run gen:api -w web/backoffice        # 계약 → 웹 5개 + core 의 src/api/generated 를 한 번에(몇 초)
```
- API 타입(`src/api/generated/`)은 백엔드 계약(`../pmart-backend/contracts/openapi/`)으로 **각 PC 가 만든다**. 커밋·PR 에 들어가지 않는다.
  → clone 한 뒤, 그리고 **PR·pull 로 남이 고친 화면 코드를 받은 뒤**에는 `gen:api` 를 다시 돌린다. 옛 타입이면 `typecheck`·`build` 가 타입 오류로 멈춘다(`dev` 는 타입을 안 봐서 그대로 뜬다).
- 어느 `-w` 로 돌려도 다섯 앱을 모두 만든다. `contracts.lock`(web)의 백엔드 커밋 기록이 바뀐다.
- Flutter 와 달리 빌드 시작 때 자동 확인은 없다 — 전부 몇 초면 다시 만들어지니 받은 뒤 한 번 돌린다.

## 2. 실행 (`-w web/<앱>`, 포트 backoffice 5173 · hr 5174 · mfc 5175 · rider 5176 · cdc 5177)
| 환경 | 명령 |
|---|---|
| 목(MSW, 서버 없음) | `npm run dev -w web/backoffice` |
| 로컬 게이트웨이 | `npm run dev:local -w web/backoffice` — 프록시 `/api` → `PMART_GATEWAY`(기본 `http://localhost:8080`) |
| 로컬 Native(PC 6) | `PMART_GATEWAY=http://localhost:18080 npm run dev:local -w web/<앱>` — 자세히 [`docs/operations/local-native-env.md`](../docs/operations/local-native-env.md) |
| LAN 서버 | `npm run dev:lan -w web/backoffice` (게이트웨이 `https://192.168.0.40:8443/api/v1`), 배포용 빌드 `npm run build:lan` — LAN 에 올리는 건 백엔드 |

PowerShell 에서는 `$env:PMART_GATEWAY='http://localhost:18080'; npm run dev:local -w web/<앱>`.

## 3. 시험
```bash
npm run typecheck -w web/backoffice
npm run lint -w web/backoffice
npm run test -w web/backoffice           # Vitest + MSW
```
공통 `web/core`·`web/ui` 를 고치면 웹 5개 모두 시험한다.
