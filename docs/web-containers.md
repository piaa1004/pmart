# 백오피스 웹 컨테이너 (2026-12-01 작성, 2026-12-02 이미지 빌드·push·기동 시험 — §6)

pmart-clients 의 백오피스 웹 5개(`web/backoffice`·`hr-`·`mfc-`·`rider-`·`cdc-backoffice`)를 개발 서버(`npm run dev:local`) 말고 **컨테이너로도** 띄운다.
- 결정: 사용자 2026-12-01 "웹도 컨테이너로 띄울거야". 클라이언트 코드는 고치지 않는다(pmart-clients 는 읽기만).
- 상태: Dockerfile·nginx 설정·빌드 스크립트·compose·launcher 작성. **이미지 빌드와 기동 시험은 아직**(빌드는 사용자 지시 후).

## 1. 방식 — 빌드한 정적 파일 + nginx 한 컨테이너
| | 시뮬레이터(`docs/simulator-containers.md`) | 백오피스 웹(이 문서) |
|---|---|---|
| 형태 | node + vite 개발 서버(서버 기능이 vite plugin 안에 있음) | **`npm run build` 결과(정적 파일) + nginx** — 서버 기능 없음, LAN 배포(Nginx)와 같은 형태 |
| 컨테이너 | 시뮬레이터마다 하나 | **5개 앱을 nginx 하나가 포트별로**(합쳐 수십 MB, 메모리 상한 128MB) |
| API | vite 프록시 → 게이트웨이 | nginx `/api/` → netns 안 게이트웨이 `localhost:8080` |

- 앱은 기본 빌드에서 API 를 **같은 출처** `/api/v1` 로 부른다(`src/api/client.ts` — `VITE_PMART_API_BASE` 가 없을 때) → nginx 가 게이트웨이로 넘긴다.
- **Origin 헤더는 빼고 넘긴다**: 브라우저 ↔ nginx 는 같은 출처인데, 게이트웨이 local CORS 가 5173·5174 만 허락해 mfc·rider·cdc 의 쓰기 요청이 막힌다(시뮬레이터 개발 서버와 같은 처리).
- API 타입(`src/api/generated`, Git 밖)은 이미지 빌드 때 만든다 — 계약은 **백엔드 고정 커밋**(`runtime/versions.env` BACKEND_SHA)의 `contracts/openapi`(`tools/web-tools` gen:api, `PMART_CONTRACTS_DIR`).
- 카카오 지도 키(라이더 관제 `VITE_KAKAO_JS_KEY`)는 **넣지 않는다** — 공개 이미지에 키가 굳는다. 없으면 관제가 표로 보인다(앱이 원래 그렇게 동작).

## 2. 포트 — 5173~5177 그대로
| 앱 | 주소 |
|---|---|
| backoffice | `http://localhost:5173` |
| hr-backoffice | `http://localhost:5174` |
| mfc-backoffice | `http://localhost:5175` |
| rider-backoffice | `http://localhost:5176` |
| cdc-backoffice | `http://localhost:5177` |

- 직원 로그인 복귀 주소 `localhost:5173~5177/auth/callback` 이 **백엔드 local 설정에 고정**이라 포트를 바꾸지 않는다(시뮬레이터처럼 1xxxx 로 옮기면 로그인이 안 된다).
- 그래서 **`npm run dev:local`(같은 포트)과 동시에는 못 쓴다** — 화면 코드를 고치며 볼 때는 웹 컨테이너를 끄고 개발 서버를 쓴다.
- netns 의 `127.0.0.1` 에만 연다(이 PC 에서만).

## 3. 파일
| 파일 | 내용 |
|---|---|
| `webs/Dockerfile` | 빌드 단계(node:22-slim — `npm ci`, web-tools `npm ci`, gen:api, 5개 `npm run build`) → 실행 단계(nginx:1.29-alpine) |
| `webs/default.conf` | 포트 5173~5177 → 앱 폴더(map), `/api/` 프록시(Origin 제거, 300MB 업로드·300s), SPA(index.html) |
| `scripts/web-build.sh` | pmart-clients HEAD(`web`·`tools/web-tools`·루트 package*)와 백엔드 고정 커밋의 계약을 `git archive` 로 풀어 빌드. 이미지 `pmart-native-web:<clients 7자리>-b<백엔드 7자리>`, 태그는 `runtime/images.env` 의 `web`. push 는 `scripts/push.sh`(요청할 때만 — sim·web 도 같이) |
| `runtime/infra.yml` | 서비스 `web`(profile `web`), netns 포트 5173~5177 |
| `runtime/up.sh` | `WEB_TAG` 를 images.env 에서 |
| `runtime/gen-compose.sh` | `compose.web.yml`(+ `compose.sim-mfc·sim-cdc·sim-rider.yml`) — **덧붙여 켜는 파일**(이미지 push 뒤 만든다) |
| `launcher/7-web.sh` | `up`·`down`·`status` |

## 4. 켜기
```bash
# 스크립트로
cd launcher
./2-up.sh backoffice        # 화면이 부를 서비스(필요한 묶음만)
./7-web.sh up               # → http://localhost:5173 등
./7-web.sh down

# compose 파일로(runtime 폴더 — compose.web.yml 은 이미지 push 뒤 생긴다)
docker compose -f compose.backoffice.yml up -d --remove-orphans
docker compose -f compose.web.yml up -d          # --remove-orphans 를 붙이지 않는다(묶음 앱이 내려간다)
docker compose -f compose.web.yml rm -sf web     # 웹만 끄기
```
| 화면 | 같이 켤 묶음 |
|---|---|
| backoffice(승인·사건·감사) | `backoffice` (+ 상품·가격 화면은 `setup`) |
| hr-backoffice(인사) | `backoffice`(hr·employee-auth 포함) (+ 계정 발급 메일은 `mail`) |
| mfc-backoffice | `mfc` |
| rider-backoffice | `delivery` + `backoffice` |
| cdc-backoffice | `cdc` |

## 4-1. 컨테이너 없이 — npm 개발 서버로 열기
화면 코드를 고치며 볼 때(바로 바뀌어 보인다). pmart-clients 문서 `docs/operations/local-native-env.md` 와 같은 방법 — **이 PC 에서 아직 돌려 보지 않았다**(2026-12-01, 문서·패키지 설정을 읽고 정리).
```bash
cd /c/development/pmart-project/pmart-clients
npm ci                                   # 처음 한 번 — web/* 전체 의존성
npm --prefix tools/web-tools ci          # 처음 한 번 — API 타입 생성 도구
npm run gen:api -w web/backoffice        # API 타입 생성(Git 밖 — 빌드·실행 전에 꼭. 처음, 그리고 백엔드 계약이 바뀔 때). 앱마다 -w web/<앱>
npm run gen:api -w web/rider-backoffice  # rider 는 이것도 — 만든 타입을 자기 폴더로 복사하는 단계가 더 있다(copy-generated)
PMART_GATEWAY=http://localhost:18080 npm run dev:local -w web/backoffice
```
| 앱 | `-w` | 주소 |
|---|---|---|
| backoffice | `web/backoffice` | http://localhost:5173 |
| hr | `web/hr-backoffice` | http://localhost:5174 |
| mfc | `web/mfc-backoffice` | http://localhost:5175 |
| rider | `web/rider-backoffice` | http://localhost:5176 |
| cdc | `web/cdc-backoffice` | http://localhost:5177 |

- 먼저 로컬 묶음을 켠다(예 `launcher/2-up.sh backoffice` 또는 `docker compose -f compose.backoffice.yml up -d --remove-orphans`). 화면별 묶음은 §4 표.
- `PMART_GATEWAY` 를 빼면 `http://localhost:8080`(로컬 게이트웨이는 18080 이라 안 붙는다).
- 생성 코드는 Git 에 없어 **빌드 전에 직접 만든다**(PC1 프론트 알림 2026-12-02): 5개 앱 각각 `npm run gen:api -w web/<앱>`(backoffice·hr-backoffice·mfc-backoffice·rider-backoffice·cdc-backoffice), 저장소 맨 위 폴더에서. 다른 계약 폴더로 만들 때 `PMART_CONTRACTS_DIR=<폴더> PMART_CONTRACTS_SHA=<sha>`(웹 이미지 빌드가 이 방법 — §1).
- `gen:api` 는 계약을 `../pmart-backend/contracts/openapi`(백엔드 clone 의 지금 판 — 먼저 pull)에서 읽고 pmart-clients 의 `contracts.lock` 을 고친다 — 커밋하지 않고 `git restore contracts.lock` 으로 되돌린다(pmart-clients 규칙). 이미지 빌드는 백엔드 **고정 커밋**의 계약을 쓴다(§1).
- **웹 컨테이너(`launcher/7-web.sh up`)와 같은 포트라 둘 중 하나만** 켠다 — 개발 서버를 쓰려면 `./7-web.sh down` 먼저.
- 개발 서버는 `/api` 를 그대로 넘긴다(Origin 을 빼지 않는다) — 게이트웨이 local CORS 가 5173·5174 만 허락해 mfc·rider·cdc 의 쓰기 요청이 막힐 수 있다(확인 전). 컨테이너는 nginx 가 Origin 을 뺀다.
- **프론트 확인(2026-12-02, PC1 프론트 — clients `f8b244c7` 코드로)**: 로컬 Native 전용 설정·모드는 **없고 만들 계획도 없다**. `dev:local` = `vite --mode gateway`(5173~5177 strictPort), `/api` → `PMART_GATEWAY`(기본 8080 — vite.config.ts 에 "PC 6 Native 는 18080" 주석). 그 밖엔 `--mode lan`(LAN 게이트웨이 직접)뿐. Vite 프록시가 changeOrigin 을 켜지 않아 Origin(`http://localhost:5175` 등)이 그대로 게이트웨이로 간다 — 위 CORS 걱정과 같다(양쪽 다 미시험). 모바일 앱 설정은 `launcher/app-connect.md`.
- 라이더 관제 지도는 `VITE_KAKAO_JS_KEY`(pmart-clients 쪽 각자 설정 — 값은 문서에 안 남김)와 카카오 콘솔 Web 플랫폼에 `http://localhost:5176` 등록이 있어야 보인다.

## 5. 순서
1. 이미지 빌드(사용자 지시 후): `scripts/web-build.sh`
2. 기동 시험: backoffice 묶음 + 웹 → 5173 화면·직원 로그인(Keycloak 18180 → `/auth/callback`)·API 한 번 → mfc(5175) 쓰기 요청 1건(Origin 제거 확인)
3. push(요청할 때) → `gen-compose.sh` 로 `compose.web.yml` 등 만들어 커밋

## 6. 기동 시험 (2026-12-02, 실측)
- 이미지 `pmart-native-web:f8b244c-b4b03ac0`(clients `f8b244c`, 계약 = 백엔드 `4b03ac0`) 126MB, 빌드 15s. push 함. `compose.web.yml`(netns + web 만).
- 빌드에서 고친 것: rider-backoffice 는 gen:api 뒤 `node scripts/copy-generated.mjs` 로 타입을 자기 폴더에 복사한다 — Dockerfile 에 그 단계 추가(없으면 tsc `Cannot find module './generated/…'`).
- `compose.backoffice.yml up -d --remove-orphans` → `compose.web.yml up -d`:
  - 5173~5177 모두 200, 제목 통합백오피스·인사백오피스·MFC백오피스·라이더백오피스·DC백오피스. `/auth/callback` 같은 화면 주소도 200(SPA).
  - `/api/v1/employee-auth/me` → 401(`WWW-Authenticate: Bearer` — 게이트웨이까지 감).
  - **Origin 제거 확인**: `POST /api/v1/approvals` + `Origin: http://localhost:5175` — 게이트웨이(18080) 직접 **403**(CORS 거부), nginx(5175) 경유 **401**(통과, 로그인만 필요). → npm 개발 서버(§4-1, Origin 을 그대로 넘김)로 mfc·rider·cdc 의 쓰기 요청은 막힌다(프론트 확인과 같음).
  - 메모리 12MiB(상한 128MiB).
- 안 한 것: 브라우저로 직원 로그인(Keycloak 18180 → `/auth/callback`) 끝까지.
