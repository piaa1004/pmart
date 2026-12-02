# launcher/ — PMart 로컬 Native 환경 실행기 (2026-12-01 run/ 에서 이름 바꿈)

Git Bash 창에서 이 폴더로 와서 번호 순서대로 실행한다.

```bash
cd /c/development/pmart-project/pmart-native/launcher
./2-up.sh backoffice
```

실제 일은 `../runtime` 의 스크립트가 한다. 이 폴더의 파일은 그것을 순서대로 부르기만 한다(저장소를 pull 하면 그대로 따라간다). `runtime/` 의 파일별 역할은 [`../runtime/README.md`](../runtime/README.md).

## 이 폴더 (번호 = 쓰는 순서)

이 폴더에는 성격이 다른 두 가지가 같이 있다(폴더는 나누지 않음 — 2026-12-01 사용자 "폴더는 그대로, README 만").

| 구분 | 파일 | 컨테이너를 띄우나 |
|---|---|---|
| **준비 단계**(처음 한 번, 또는 키가 바뀔 때) | `0-keys-save.sh` · `1-keys-fetch.sh` | **아니다.** 외부 API 키 파일(카카오·토스·FCM 등)을 드라이브 묶음에서 내려받아 키 폴더 `C:\pmart-keys` 에 넣을 뿐이다. 키는 그다음 `2-up.sh`·`2-compose.sh` 가 켤 때 Vault 에 채운다 |
| **실행**(켜기·끄기·상태·시험) | `2-up.sh` ~ `9-down.sh` | 띄우고 내리는 것은 `2-up.sh`·`2-compose.sh`·`9-down.sh`. 나머지는 떠 있는 환경에 대고 쓴다 |

> `1-keys-fetch.sh` 는 실행 스크립트가 아니다. 평소 켤 때마다 부를 필요가 없다. 다시 불러도 묶음을 다시 받을 뿐 이미 있는 파일은 덮어쓰지 않는다. 키가 바뀌었을 때만 그 파일을 지우고 다시 부른다(아래 "키가 바뀌었을 때").

| 파일 | 언제 | 하는 일 |
|---|---|---|
| `0-keys-save.sh` · `1-keys-fetch.sh` | **준비** — 처음 한 번·키가 바뀔 때 | 드라이브 묶음 → 키 폴더 `C:\pmart-keys`(컨테이너 안 띄움) |
| `2-up.sh <묶음[,묶음]>` | 켤 때 | `runtime/up.sh` 로 켜기(여러 묶음·끄기 옵션 가능) + 앱 UP 기다림 |
| `2-compose.sh <묶음>` · `2-compose.sh down [묶음]` | 켤 때(compose 파일로) | Vault 채우기 → `docker compose -f runtime/compose.<묶음>.yml up -d --remove-orphans` + 앱 UP 기다림. 묶음 하나만 |
| `3-status.sh` | 아무 때 | 앱 상태·메모리·시뮬레이터 |
| `4-staff.sh` | 필요할 때 | 시험 직원·로그인 확인 |
| `5-seed.sh` · `6-seed-all.sh` | 처음 한 번 | 작은/전체 시험 데이터 |
| `7-sim.sh` | 필요할 때 | 시뮬레이터 — `./7-sim.sh mfc`(npm run dev, 5180~5182) 또는 **컨테이너** `./7-sim.sh up mfc`·`down mfc`(Node 없이, 15180~15182 — [`docs/simulator-containers.md`](../docs/simulator-containers.md)). 필요한 것만 하나씩 |
| `7-web.sh up`·`down`·`status` | 필요할 때 | **백오피스 웹 5개 컨테이너**(빌드한 화면 + nginx) → 5173 backoffice · 5174 hr · 5175 mfc · 5176 rider · 5177 cdc — [`docs/web-containers.md`](../docs/web-containers.md). `npm run dev:local` 과 같은 포트라 하나만 |
| `8-app.sh` + `app-connect.md` | 필요할 때 | 폰 앱 연결·설치 |
| `9-down.sh` | 끌 때 | 전부 끄기(데이터 남음) |
| `_common.sh` | — | 경로·공통 확인(직접 부르지 않음) |
| `native-secrets.sh` | — | 백엔드 파일 사본(있을 때만, Git 제외) |

## 필요한 저장소 (집 PC 등 새 PC)

| 스크립트 | pmart-native 만 | + pmart-backend clone 필요 |
|---|---|---|
| `2-up.sh` · `3-status.sh` · `4-staff.sh` · `9-down.sh` | 된다 | — |
| `5-seed.sh` | `<pmart-project>\pmart-seed\`(시험 데이터 모음)가 있으면 된다 | 그 폴더가 없으면 **필요** — 백엔드 `deploy/lan/seed/` 에서 고정 커밋(`runtime/versions.env` BACKEND_SHA) 판을 꺼낸다 |
| `0-keys-save.sh` · `1-keys-fetch.sh` | 이 폴더에 `native-secrets.sh` 사본이 있으면 된다 | 사본이 없으면 **필요** — 백엔드 `deploy/vault/native-secrets.sh`(`save` 가 있는 main 판) |

- 폴더 배치: `pmart-native` 와 `pmart-backend` 를 **같은 폴더 아래 나란히** 둔다(예 `C:\development\pmart-project\pmart-native`, `…\pmart-backend`). `.pmart-vault` 도 그 폴더에 생긴다.
- 시험 데이터는 `<pmart-project>\pmart-seed\`(2026-11-30, Git 밖 — 내용·출처는 그 폴더 README)에서 읽는다. 그 폴더가 없을 때만 `pmart-native/.env` 의 `BACKEND_DIR`(백엔드 clone 경로)를 본다.
- `native-secrets.sh` 사본은 커밋하지 않는다(백엔드 파일, `.gitignore`). 새 PC 에서는 백엔드를 main 으로 clone 하면 그 판을 쓴다.
- 백엔드 clone 은 읽기만 한다(고치지 않는다).

## 명령어 모음 (Git Bash)

```bash
cd /c/development/pmart-project/pmart-native/launcher   # 항상 여기서

# --- 처음 한 번 (새 PC) ---
./0-keys-save.sh                      # (선택) 드라이브 링크·묶음 암호 저장 — 직접 입력, 안 보임
./1-keys-fetch.sh                     # 드라이브 묶음 → C:\pmart-keys
./2-up.sh setup,backoffice,mfc,mail,cdc   # 첫 기동(Vault init 자동) + 앱 UP 기다림
./6-seed-all.sh                       # LAN 과 같은 전체 시험 데이터(몇 시간, 다시 돌려도 된다) — 아래 "전체 시험 데이터"
./4-staff.sh                          # (선택) 백오피스 시험 직원 staff1@pmart.com(HOME-STAFF-1, MD)
# 작게만: ./2-up.sh setup,backoffice,mfc 후 ./5-seed.sh(부산진구·시험 상품 7·재고 70)

# --- 켜기 / 상태 / 끄기 ---
./2-up.sh backoffice                  # 묶음 하나
./2-up.sh checkout,backoffice         # 여러 개는 쉼표
./2-compose.sh shop                   # docker compose 파일로(runtime/compose.shop.yml) — 묶음 하나, 다른 묶음 앱은 내려감
./2-compose.sh down shop              # 그 파일로 끄기(데이터 남음)
./3-status.sh                         # 앱 상태 + 메모리
./9-down.sh                           # 모두 끄기(데이터 남음)

# --- 직원 로그인 ---
./4-staff.sh                          # 기본: HOME-STAFF-1, 역할 MD
./4-staff.sh HOME-STAFF-2 MFC_MANAGER MFC-BJG-01   # 운영자ID 역할 센터
./4-staff.sh login                    # 로그인 끝까지 시험(backoffice)
./4-staff.sh login mfc-backoffice     # 다른 앱

# --- 시험 데이터 다시 ---
./6-seed-all.sh                       # 전부(된 것은 건너뜀)
./6-seed-all.sh staff cdc             # 단계만: base products centers mfc-cells mfc-stock staff cdc tms
./5-seed.sh nostock                   # 작은 묶음만, 재고 단계 빼고

# --- 키가 바뀌었을 때 ---
rm /c/pmart-keys/<바뀐 파일>          # 이미 있는 파일은 덮어쓰지 않으므로 먼저 지운다
./1-keys-fetch.sh
./2-up.sh <묶음>                      # 켤 때 새 값이 Vault 에 들어간다

# --- 키 폴더가 D: 가 아닐 때(집 PC 등) ---
PMART_KEYS_DIR=C:/pmart-keys ./1-keys-fetch.sh
PMART_KEYS_DIR=C:/pmart-keys ./2-up.sh backoffice

# --- 로그 보기 ---
docker logs --tail 100 pmart-home-<앱>-1          # 예: pmart-home-order-service-1
```

## 파일 출처 — 이 폴더는 부르기만 한다

이 폴더의 `.sh` 는 2026-11-30 PC 6 Claude 세션이 새로 만든 실행 순서용 바로가기다(pmart-native 저장소 `launcher/`). 실제 일은 아래 원래 스크립트가 한다.

| 이 폴더 | 부르는 원래 스크립트 | 원래 스크립트가 있는 곳 |
|---|---|---|
| `0-keys-save.sh` · `1-keys-fetch.sh` | `native-secrets.sh save` · `fetch` | 백엔드 `deploy/vault/native-secrets.sh`(PC1 백엔드). 저장소 판에 `save` 가 없으면 이 폴더의 사본(`native-secrets.sh`) |
| `2-up.sh` | `up.sh` → `vault-local.sh`, `check-apps.sh` | `runtime/` |
| `2-compose.sh` | `docker compose -f compose.<묶음>.yml`(Vault 준비도 파일 안), `check-apps.sh` | `runtime/` |
| `3-status.sh` | `check-apps.sh`, `mem-snapshot.sh` | `runtime/` |
| `4-staff.sh` | `keycloak-staff.sh`, `keycloak-login-test.py` | `runtime/` |
| `5-seed.sh` | `seed-local.sh` → 백엔드 `deploy/lan/seed/Seed.java`(실행할 때 복사해 씀) + `seed-stock.py`(MFC 칸·재고) | `runtime/` |
| `6-seed-all.sh` | `seed-local.sh`·`seed-products.sh`·`seed-centers.sh`·`mail-local.sh`·`seed-cdc-approvals.py` + `lan-seed.sh`(LAN 원본 `mfc_clone_center`·`mfc_test_workers`·`cdc_*`·`tms_*` 를 주소·토큰만 로컬로) | `runtime/` + `<pmart-project>\pmart-seed\` |
| `9-down.sh` | `up.sh down` | `runtime/` |
| `_common.sh` | — (경로·공통 확인) | 이 폴더 |

다른 PC 는 pmart-native 를 clone·pull 하면 같이 온다. `5-seed.sh`·`0`·`1` 번은 백엔드 clone(`pmart-backend`)이 pmart-native 옆에 있어야 한다.
`native-secrets.sh` 사본은 백엔드 파일이라 커밋하지 않는다(`.gitignore`) — 백엔드 저장소를 최신 main 으로 받으면 그 판을 쓴다.

## 처음 한 번 (새 PC)

| 순서 | 명령 | 하는 일 |
|---|---|---|
| 0 | `./0-keys-save.sh` | (선택) 드라이브 링크·묶음 암호를 이 PC 에 저장. 직접 입력하고, 화면에 보이지 않는다 |
| 1 | `./1-keys-fetch.sh` | 드라이브 묶음을 받아 `C:\pmart-keys` 에 외부 API 키 파일을 넣는다 |
| 2 | `./2-up.sh setup,backoffice,mfc,mail,cdc` | 첫 기동. Vault init 이 저절로 된다 |
| 3 | `./6-seed-all.sh` | LAN 과 같은 전체 시험 데이터(아래 표) — 몇 시간. 작게만 하려면 대신 `./5-seed.sh`(부산진구·시험 상품 7·재고 70) |
| 4 | `./4-staff.sh` | (선택) 백오피스 시험 직원(Keycloak `staff1@pmart.com` / `pmart-local`) |

## 전체 시험 데이터 (`6-seed-all.sh`) — 2026-11-30 PC 6 실측

LAN 과 같은 데이터를 승인·정식 입고·인사 등록 경로(API)로 넣는다. DB 에 직접 넣지 않는다. 원본은 `<pmart-project>\pmart-seed\`.

| 단계 | 넣는 것 | 결과(PC 6) |
|---|---|---|
| `base` | 부산진구 센터·카테고리·권역·시험 상품 7 | 승인 |
| `products` | LAN 상품 정본 seed-v2 — 카테고리 76노드·상품 504·이미지 4,006·가격 504·부산진구 취급 | 게시 |
| `centers` | MFC 4곳(목포·세종·춘천·부산남구)·CDC01 + 시간표·배송 권역 5·MFC 5곳 취급 504, Keycloak 메일 설정 | 승인 |
| `mfc-cells` | MFC 칸(부산진구 11-24 고정본·목포 복사·세종/춘천/부산남구 위치 파일·넓은 칸 랙) | 15,529 · 15,529 · 18,056 · 9,804 · 13,540 |
| `mfc-stock` | MFC 재고 503 SKU(예정 → 수령 → 품질검사 → 적치) | 센터마다 약 9,671, 피킹 가능 9,125~9,672(나머지는 수령 칸 — 추천 칸 한계·소비기한, LAN 과 같은 한계) |
| `staff` | 직원 235 — MFC 작업자 202(부산진구 70·나머지 33씩)·센터 관리자 4·CDC 29. **mail 묶음 필요** | 발급 DONE 235, 센터마다 로그인 확인 |
| `cdc` | 칠곡 CDC 위치 43,958·피킹면 21,846·통로 피킹 방식 87·취급·안전량 0·시작 재고 | 1,060줄·188,180개 |
| `tms` | 칠곡 간선 운송사·정규차·기사 25·고정 노선 RT-01~10 | 등록 |

- 시험 직원 로그인: `<아이디>@pmart.com` / `pmart-local`(로컬 공개 시험값). 예 `mfcw-pp-01`(부산진구 피킹·포장), `mfcw-mk-qc-03`(목포 품질검사), `cdcw-fc-01`(칠곡 FC 피킹), 센터 관리자 `claude-mfc-sup-mk` 등. 사서함은 웹메일에서 같은 아이디로.
- 승인 번호: LAN 원본 스크립트가 지어내지 않고 인자로 받는 것(CDC 위치·재고)은 로컬에서 실제 승인을 만들어 쓴다(`runtime/seed-cdc-approvals.py`, 번호는 `out/seed-cdc/approvals.env`). 안전량 승인 유형은 LAN 기록이 없어 추정(INITIAL_STOCK).
- 부산진구 재고에는 `5-seed.sh` 의 시험 재고 70(7 SKU × 10)이 더해져 있을 수 있다(먼저 돌렸으면).
- 업무 흐름 시험: 백엔드 LAN 확인 스크립트(`deploy/lan/checks/*_e2e.py`)도 `runtime/lan-seed.sh <스크립트>` 로 돌린다. 라이더 쪽은 `PMART_PIP=cryptography ./lan-seed.sh rider_backoffice_e2e.py`(라이더 시험 토큰을 로컬 서명키로 만든다 — 위 `rider-auth\`).

## 평소

| 명령 | 하는 일 |
|---|---|
| `./2-up.sh <묶음>` | 켜기. 켤 때마다 `C:\pmart-keys` 로 Vault 를 다시 채운다 |
| `./3-status.sh` | 앱 상태(재시작 횟수·헬스·기동 시간)와 메모리 |
| `./4-staff.sh login [앱]` | 브라우저 대신 직원 로그인을 끝까지 시험 |
| `./5-seed.sh nostock` | 재고 단계 없이 다시(재고는 이미 있는 SKU 를 건너뛰므로 보통은 그냥 `./5-seed.sh`) |
| `./7-sim.sh mfc\|cdc\|rider` | 시뮬레이터를 로컬 환경에 붙여 `npm run dev` 로 켠다(컨테이너 아님 — 그 창에서 돌고 **Ctrl+C 로 끈다**). 처음이면 `npm ci` |
| `./7-sim.sh stop [mfc\|cdc\|rider]` | 창을 닫았거나 남은 시뮬레이터를 포트(5180·5181·5182)로 찾아 하위 프로세스까지 끈다. `./9-down.sh` 는 시뮬레이터를 끄지 않는다 |
| `./8-app.sh pair\|connect\|customer\|rider\|mfc\|reverse\|status` | 폰(무선 디버깅·USB)·에뮬레이터를 adb 로 붙이고 포트 연결(`adb reverse` 18080·18180) + 앱 빌드·설치 — **안내 [`app-connect.md`](app-connect.md)** |
| `./9-down.sh` | 끄기. 데이터(DB·Vault·검색 색인)는 남는다 |

- 묶음: `setup` `shop` `checkout` `delivery` `mfc` `cdc` `backoffice` `search` `ai` `mail` `all` (여러 개는 쉼표로. 자세히 `docs/compose-profiles.md` §3)
- **묶음별 docker compose 파일**(2026-12-01): 켜기·끄기 명령 전부는 [`runtime/README.md` §2-1](../runtime/README.md#2-1-묶음별-켜기끄기-명령-전부). `runtime/compose.<묶음>.yml` 11개 — 그 묶음의 앱 + 늘 켜는 인프라가 한 파일에 다 들어 있다(profiles 없음). 스크립트 없이 쓰려면 `runtime` 폴더에서 `docker compose -f compose.shop.yml up -d --remove-orphans`(첫 기동은 `compose.first.yml` — Vault 준비도 파일 안에서 돈다)(다른 묶음 앱은 내려가고 데이터는 남음). 끄기 `docker compose -f compose.shop.yml down`. 생성 파일이다 — 정본은 `infra.yml`·`profiles.txt`, `gen-compose.sh` 가 만든다. 이미지 태그는 커밋된(Docker Hub 에 올린) 판 — 자동으로 다시 만들지 않는다 — 빌드 중의 새 태그(아직 push 전)가 들어가지 않게, 이미지를 push 한 뒤 `runtime/gen-apps.sh && runtime/gen-compose.sh` 로 갱신해 그 판 `images.env` 와 함께 커밋한다(2026-12-01 사용자 "지금 빌드하는 거 기준 말고"). `up.sh` 로 띄운 것과 설정이 같다(11개 모두 `docker compose config` 비교 차이 0, PC 6 실측)
- `mail` 묶음(2026-11-30): 메일 서버(docker-mailserver)·mail-provisioner·웹메일. **새 직원을 등록할 때만** 켠다 — 꺼져 있으면 계정 발급이 재시도하다 실패한다. 이미 만든 직원의 로그인·작업에는 필요 없다
- 시뮬레이터(`7-sim.sh`, 2026-12-01): `<pmart-project>\pmart-{mfc,cdc,rider}-simulation` 을 고치지 않고 환경변수만 로컬로(게이트웨이 18080·Keycloak 18180·employee-auth 18511·고객 auth 18501·cdc-inventory 18601·cdc-outbound 18603 — 모두 127.0.0.1). 비밀 폴더는 `<pmart-project>\.pmart-vault\sim-secrets`(시험 직원 비밀번호 `pmart-local` + 로컬 라이더 서명키, 켤 때마다 다시 만듦). 이 PC 에서만 열린다(`--host 127.0.0.1`). 먼저 띄울 묶음: mfc → `mfc`(주문 넣기는 `checkout` 도), cdc → `cdc`, rider → `delivery`. 시뮬레이터가 쓰는 관리자 계정(`claude-mfc-sup`·`claude-dev`·센터 관리자)은 `6-seed-all.sh staff` 끝의 `sim_accounts.py` 가 만든다(이미 데이터를 넣은 환경은 `cd ../runtime && ./lan-seed.sh sim_accounts.py` 한 번 — mail·backoffice 묶음 필요). 2026-12-01 PC 6 실측: 세 시뮬레이터 모두 토큰·게이트웨이 프록시·내부 경로·라벨 확인(화면 조작은 안 해 봄)
- 직원 로그인 앱: `backoffice` `hr-backoffice` `mfc-backoffice` `rider-backoffice` `cdc-backoffice`
- 주소(이 PC 에서만): 게이트웨이 http://localhost:18080 · Keycloak http://localhost:18180 · 웹메일 http://localhost:18190(mail 묶음)

## 키는 어디서 오나

```
구글 드라이브 묶음(.enc) ──1-keys-fetch.sh──▶ C:\pmart-keys ──2-up.sh(매번)──▶ 로컬 Vault ──▶ config-server ──▶ 앱
```

- 원본은 `C:\pmart-keys` 의 파일이다(Eum 방식). `up` 은 인터넷·드라이브를 쓰지 않는다.
- 드라이브는 새 PC 이거나 키 값이 바뀌었을 때만 `1-keys-fetch.sh` 로 받는다.
- `C:\pmart-keys` 가 비어 있어도 환경은 뜬다. 결제(Toss)·카카오 같은 외부 연동 기능만 안 된다.
- 이미지 빌드에는 키를 쓰지 않는다(이미지는 공개). 빌드 중에는 `2-up.sh`·`5-seed.sh` 가 멈춘다.

### 비밀값 위치 (모두 Git 밖)

| 위치 | 들어 있는 것 | 누가 쓰나 | 정하는 곳 |
|---|---|---|---|
<<<<<<< HEAD
| `C:\pmart-keys\` | 외부 API 키 파일 12종 | `1-keys-fetch.sh` 가 채우고, `2-up.sh` 가 켤 때마다 읽어 Vault 에 넣는다 | `_common.sh` 의 `KEYS="${PMART_KEYS_DIR:-C:/pmart-keys}"` |
=======
| `C:\pmart-keys\` | 외부 API 키 파일 12개(= 드라이브 묶음, 로컬에서 실제로 쓰는 것만 — 2026-12-01 정리). 파일별 용도는 최상위 `README.md` "`C:\pmart-keys\` 에 들어 있는 것" | `1-keys-fetch.sh` 가 채우고, `2-up.sh` 가 켤 때마다 읽어 Vault 에 넣는다 | `_common.sh` 의 `KEYS="${PMART_KEYS_DIR:-C:/pmart-keys}"` |
>>>>>>> fc7a3cf13d1200473955bee754052741639fdc84
| `<pmart-project>\.pmart-vault\` | Vault 열쇠(`unseal-keys`·`root-token`·`init.json`·`config-server\`) + 드라이브 링크·암호(`native-secrets-url`·`-pass`) + 라이더 토큰 서명키(`rider-auth\`, 로컬 전용) | 열쇠·라이더 서명키는 처음 `2-up.sh` 때 저절로 생긴다(서명키는 Vault → rider-auth, 같은 파일을 `lan-seed.sh` 가 라이더 확인 스크립트에 준다). 링크·암호는 `0-keys-save.sh` 가 쓰고 `1-keys-fetch.sh` 가 읽는다 | `_common.sh` 의 `VAULT_DIR` — pmart-native 의 한 단계 위(저장소 밖. 저장소 안이면 멈춘다) |
| `pmart-native\runtime\.env` | (선택) 키 파일에 없는 값을 대신 줄 때 | `vault-local.sh` 가 키 파일 → 셸 환경변수 → `.env` 순서로 본다 | 각 PC 에서 직접(`.env.example` 참고) |

비밀이 아닌 것(공개된 로컬 고정값): Keycloak 시험 계정 비밀번호 `pmart-local`, 로컬 config-server 계정, 로컬 전용 해시 키 3개(라이더 면허·검색·직원 CSRF — `vault-local.sh` 안의 기본값).

집 PC 에서 바꿔야 할 수 있는 것:
- `D:` 드라이브가 없으면 키 폴더를 바꾼다 — `PMART_KEYS_DIR=C:/pmart-keys ./2-up.sh backoffice` 처럼 앞에 붙인다(1번도 같게).
- `.pmart-vault` 는 `pmart-project` 폴더를 어디에 두든 그 안에 생긴다.
- `native-secrets.sh` 는 ① 백엔드 저장소 판에 `save` 가 있으면 그것 ② 이 폴더의 사본(Git 제외) ③ 키 폴더의 사본 순서로 찾는다. 집 PC 에서는 백엔드 저장소 main 판을 쓰거나 사본을 이 폴더에 둔다.

### `1-keys-fetch.sh` 가 값을 어디서 가져오나

```
PC 1 원본 키 폴더(백엔드 deploy/lan/.secrets)
   │  PC 1 이 native-secrets.sh pack 으로 묶어 암호화(AES-256) → 드라이브에 올림
   ▼
구글 드라이브: pmart-native-secrets…enc   (암호 없이는 열 수 없음)
   │  1-keys-fetch.sh
   │   ① .pmart-vault/native-secrets-url 에서 링크를 읽는다(없으면 묻는다)
   │   ② 그 링크로 .enc 를 내려받는다
   │   ③ .pmart-vault/native-secrets-pass 의 암호로 복호화(없으면 묻는다)
   │   ④ 묶음 안의 해시 목록과 대조 — 틀리면 아무것도 쓰지 않는다
   ▼
C:\pmart-keys\   (키 파일 12개)
```

- 값의 진짜 원본은 PC 1 의 `deploy/lan/.secrets` 다. 드라이브 묶음은 그것을 옮기는 암호화 사본이다.
- 묶음에 든 것(12종): Toss 키 2 · Kakao 키 4(REST·모빌리티·고객 관리자·라이더 관리자) · Octomo 키 · Firebase 서비스 계정 JSON · RAG 비밀 4. LAN 전용 비밀은 넣지 않는다.
- 키 값이 바뀌면 PC 1 이 다시 `pack` 해서 드라이브의 **같은 파일에 "새 버전"**으로 올린다 → 링크는 그대로, 각 PC 에서 `1-keys-fetch.sh` 를 다시.
- 이미 있는 **다른 내용의** 파일은 덮어쓰지 않는다(화면에 이름을 알려 준다). 새 값을 받으려면 그 파일을 지우고 다시 받는다.
- 받은 뒤 `2-up.sh` 를 하면 새 값이 Vault 에 들어간다.

## 링크 두 가지 — 헷갈리지 않기

| 드라이브 파일 | 쓰는 곳 | 넣는 명령 |
|---|---|---|
| `pmart-native-secrets…enc` | 로컬 환경(PC 6·집 PC) | `./0-keys-save.sh` |
| `pmart-vault-…snap` | LAN Vault 복원(PC 1) | 백엔드 `vault-remote.sh snapshot-url-save` |

스냅샷 링크를 `0-keys-save.sh` 에 넣으면 "받은 것이 묶음 파일이 아니다"와 "ignored null byte" 경고가 난다.
로컬 Vault 는 켤 때마다 키 파일로 다시 채우므로 스냅샷이 필요 없다.

## `0-keys-save.sh` 성공 화면

```
저장: C:/development/pmart-project/.pmart-vault/native-secrets-url · …/native-secrets-pass — 이제 fetch 는 묻지 않는다(묶음 12개 확인)
주의: 두 파일이 있으면 이 PC 에 들어온 사람은 묶음을 풀 수 있다. 바꾸려면 save 를 다시, 끄려면 두 파일을 지운다
```

- 링크·암호가 맞았다. 드라이브에서 실제로 받아 풀어 보니 키 파일 12개가 다 있고 해시도 맞았다(풀어 본 임시 파일은 지웠다).
- 이제 `1-keys-fetch.sh` 가 링크·암호를 묻지 않는다.
- 주의 문구: 두 파일이 있으면 이 PC 에 들어온 누구나 묶음을 풀 수 있다(받아들인 방식). 그만 쓰려면 두 파일을 지운다 — 다음 fetch 때 다시 묻는다.

## 건드리지 않는 것

| 폴더 | 무엇 | 지우면 |
|---|---|---|
| `<pmart-project>\.pmart-vault\` | Vault 열쇠(`unseal-keys`·`root-token`·`init.json`·`config-server\`) — 처음 기동 때 자동으로 생긴다. `0-keys-save.sh` 의 링크·암호 파일도 여기 | Vault 데이터를 못 연다. 그때는 Docker 볼륨 `pmart-home_vaultdata` 만 지우고 다시 `2-up.sh`(새로 init, 키 파일에서 다시 채움) |
<<<<<<< HEAD
| `C:\pmart-keys\` | 외부 API 키 원본(묶음 12종) + `es-search-*-password` 9개·`README-pmart-key-pc6-ver3.md`(로컬 ES 인증을 켤 때 쓸 LAN 검색 ES 계정 — 묶음에 없음, 원본은 PC 1·LAN Vault) | 12종은 `1-keys-fetch.sh` 로 다시 받는다. `es-search-*` 는 묶음에 없어 PC 1 에서 다시 받아야 하므로 지우지 않는다 |
=======
| `C:\pmart-keys\` | 외부 API 키 원본 12개(= 드라이브 묶음) | `1-keys-fetch.sh` 로 다시 받는다 |
| `C:\pmart-keys-old-2026-12-01\` | 2026-12-01 정리 전 키 폴더 전체(22개). `es-search-*-password` 9개·`README-pmart-key-pc6-ver3.md`(로컬 ES 인증을 켤 때 쓸 LAN 검색 ES 계정)는 이제 여기에만 있다 | 묶음에 없어 PC 1 에서 다시 받아야 하므로 **지우지 않는다** |
>>>>>>> fc7a3cf13d1200473955bee754052741639fdc84

## 문제가 생기면

- 앱이 UP 이 아니다: `./3-status.sh` 로 어느 앱인지 보고 `docker logs pmart-home-<앱>-1`
- 메모리: Docker VM 이 16GB 를 다 쓰면 느려진다. 안 쓰는 묶음은 `9-down.sh` 뒤 필요한 것만 `2-up.sh`
- `native-secrets.sh` 는 지금 이 폴더의 사본을 쓴다(2026-11-30 키 폴더에서 옮김). RAG 작업이 끝나 백엔드 저장소를 최신으로 pull 하면 저장소 판을 쓴다(`_common.sh`)
