# runtime/ — docker compose 로 로컬 환경 띄우기

이 폴더만 있으면 `docker compose` 로 로컬 환경을 띄울 수 있다. 명령은 모두 **이 폴더(`pmart-native/runtime`)에서** Git Bash 로 한다.
(`launcher/` 는 아래 명령을 번호 순서로 묶어 둔 단축 스크립트일 뿐이다 — 맨 끝 참고.)

## 1. 처음 한 번

```bash
cd /c/development/pmart-project/pmart-native/runtime
./fetch-config.sh            # versions.env 의 커밋으로 pmart-config 받기(→ pmart-config/, Git 밖)
cp .env.example .env         # 외부 키가 들어 있는 폴더를 적는다: SECRETS_DIR=C:/pmart-keys (키가 없으면 그 기능만 안 된다)
docker login                 # 익명 pull 횟수 제한 피하기
```
- 외부 키 파일(카카오·토스·FCM 등)은 Git 에 없다. 키 폴더를 채우는 방법은 `../launcher/README.md` "키는 어디서 오나"(드라이브 묶음 내려받기 — 컨테이너를 띄우는 단계가 아니다).

## 2. 켜기 — 묶음 compose 파일 하나로

```bash
docker compose -f compose.first.yml up -d                  # 처음 — 시험 데이터 넣을 묶음(setup·backoffice·mfc·mail·cdc)
docker compose -f compose.shop.yml up -d --remove-orphans  # 평소 — 묶음 하나(파일 안에 Vault 준비 + 인프라 + 앱이 다 있다)
./check-apps.sh                                            # 앱 상태·헬스(모두 UP 까지 1~2분)
```
- Vault 준비도 파일 안에 있다(2026-12-01): `vault-keys`(로컬 라이더 서명키 처음 한 번) → `vault-setup`(처음이면 init — 열쇠는 `<pmart-project>/.pmart-vault/`, **지우지 않는다** · 풀기 · 키 폴더 `SECRETS_DIR`(기본 `C:/pmart-keys`, `runtime/.env` 로 바꿈)의 값을 Vault 에 채우기)가 먼저 돌고 끝난 뒤 config-server·앱이 뜬다. 외부 키는 앱 환경변수가 아니라 Vault → config-server 로 들어간다. 그래서 compose 파일 하나로 처음 기동부터 된다.
- 처음 켤 때는 이미지를 받느라 몇 분 걸린다(`docker compose -f compose.shop.yml pull` 로 미리 받아도 된다).
- 게이트웨이 `http://localhost:18080`, Keycloak(직원 로그인) `http://localhost:18180`, 웹메일(mail 묶음) `http://localhost:18190`. 모두 이 PC 의 127.0.0.1 에만 열린다.

| 파일 | 서비스 | 쓰임 |
|---|---|---|
| `compose.setup.yml` | 32 | 센터·상품 등록(시험 데이터 넣기) |
| `compose.shop.yml` | 32 | 고객앱 로그인·상품·검색(hybrid-query)·장바구니 |
| `compose.checkout.yml` | 42 | + 주문·결제·취소 |
| `compose.delivery.yml` | 47 | + 배송(라이더) |
| `compose.mfc.yml` | 29 | MFC 직원 업무 |
| `compose.cdc.yml` | 30 | CDC·운송 |
| `compose.backoffice.yml` | 26 | 백오피스·승인 |
| `compose.search.yml` | 23 | 상품 검색(hybrid-query)·색인 사본 |
| `compose.ai.yml` | 22 | RAG 질문(hybrid-query)·문서 청크·임베딩, 옛 상담 |
| `compose.mail.yml` | 22 | 직원 계정 발급 메일(새 직원 등록 때만) |
| `compose.first.yml` | 51 | **첫 기동·시험 데이터 넣기**(setup·backoffice·mfc·mail·cdc 를 합친 것 — `launcher/6-seed-all.sh` 가 요구하는 앱) |
| `compose.all.yml` | 69 | 전부(32GB PC 에서도 빠듯하다) |

서비스 수는 지금 커밋된 파일 기준(Vault 준비 컨테이너 2개 포함, 이미지는 Docker Hub 에 있는 `1e70bed` 판 — RAG·hybrid-query 없음). 새 이미지 push 뒤 `gen-compose.sh` 로 다시 만든다. 묶음마다 뜨는 앱 목록은 `../docs/compose-profiles.md` §3.

## 2-1. 묶음별 켜기·끄기 명령 (전부)

모두 `runtime` 폴더에서(`cd /c/development/pmart-project/pmart-native/runtime`). 켜면 그 파일에 없는 앱(다른 묶음)은 내려가고(`--remove-orphans`), 데이터는 볼륨에 남는다. Vault 준비도 파일 안에서 먼저 돈다.

| 묶음 | 켜기 | 끄기 |
|---|---|---|
| 첫 기동(setup·backoffice·mfc·mail·cdc) | `docker compose -f compose.first.yml up -d` | `docker compose -f compose.first.yml down` |
| setup | `docker compose -f compose.setup.yml up -d --remove-orphans` | `docker compose -f compose.setup.yml down` |
| shop | `docker compose -f compose.shop.yml up -d --remove-orphans` | `docker compose -f compose.shop.yml down` |
| checkout | `docker compose -f compose.checkout.yml up -d --remove-orphans` | `docker compose -f compose.checkout.yml down` |
| delivery | `docker compose -f compose.delivery.yml up -d --remove-orphans` | `docker compose -f compose.delivery.yml down` |
| mfc | `docker compose -f compose.mfc.yml up -d --remove-orphans` | `docker compose -f compose.mfc.yml down` |
| cdc | `docker compose -f compose.cdc.yml up -d --remove-orphans` | `docker compose -f compose.cdc.yml down` |
| backoffice | `docker compose -f compose.backoffice.yml up -d --remove-orphans` | `docker compose -f compose.backoffice.yml down` |
| search | `docker compose -f compose.search.yml up -d --remove-orphans` | `docker compose -f compose.search.yml down` |
| ai | `docker compose -f compose.ai.yml up -d --remove-orphans` | `docker compose -f compose.ai.yml down` |
| mail | `docker compose -f compose.mail.yml up -d --remove-orphans` | `docker compose -f compose.mail.yml down` |
| all | `docker compose -f compose.all.yml up -d --remove-orphans` | `docker compose -f compose.all.yml down` |

```bash
./check-apps.sh                                   # 켠 뒤 — 앱 상태·헬스(모두 UP 까지 1~2분)
docker compose -f compose.mfc.yml down --remove-orphans   # 어느 파일로 켰는지 모를 때 — 다른 묶음 앱까지 전부 내린다(데이터 유지)
```
- **`down -v` 는 쓰지 않는다** — 데이터 볼륨(DB·Vault·검색 색인)이 지워진다.

### 화면 — 묶음 파일로 켠 뒤 **덧붙여** 켠다(`--remove-orphans` 를 붙이지 않는다 — 붙이면 묶음 앱이 내려간다)
| 화면 | 주소 | 같이 켤 묶음 | 켜기 | 그것만 끄기 |
|---|---|---|---|---|
| 백오피스 웹 5개(nginx) | `localhost:5173`~`5177` | 화면별 — `docs/web-containers.md` §4 | `docker compose -f compose.web.yml up -d` | `docker compose -f compose.web.yml rm -sf web` |
| MFC 시뮬레이터 | `localhost:15180` | mfc | `docker compose -f compose.sim-mfc.yml up -d` | `docker compose -f compose.sim-mfc.yml rm -sf sim-mfc` |
| 라이더 시뮬레이터 | `localhost:15181` | delivery | `docker compose -f compose.sim-rider.yml up -d` | `docker compose -f compose.sim-rider.yml rm -sf sim-rider` |
| CDC 시뮬레이터 | `localhost:15182` | cdc | `docker compose -f compose.sim-cdc.yml up -d` | `docker compose -f compose.sim-cdc.yml rm -sf sim-cdc` |
- 이 파일들에는 netns 와 그 화면 하나만 있다(인프라·앱은 묶음 파일 쪽). 시뮬레이터 비밀 폴더(`.pmart-vault/sim-secrets`)는 묶음 파일의 `vault-keys` 가 만든다.
- 다른 묶음 파일로 다시 `up --remove-orphans` 하면 화면 컨테이너도 내려간다 → 다시 덧붙여 켠다. 2026-12-02 기동 시험 결과는 `docs/web-containers.md` §6·`docs/simulator-containers.md` §7.
- 같은 일을 스크립트로: `../launcher/2-compose.sh <묶음>`(켜기 + UP 기다리기) · `../launcher/2-compose.sh down <묶음>`. 여러 묶음을 함께는 `../launcher/2-up.sh shop,mfc`.
- 묶음마다 뜨는 앱·확인할 흐름: `../docs/compose-profiles.md` §3.

## 3. 평소 — 바꾸기·보기·끄기

```bash
docker compose -f compose.mfc.yml up -d --remove-orphans   # 묶음 바꾸기: 다른 파일로 다시 up. 인프라는 그대로, 앱만 바뀐다
docker compose -f compose.mfc.yml ps                       # 떠 있는 것
docker compose -f compose.mfc.yml logs -f --tail 100 mfc-inventory-service   # 로그
docker compose -f compose.mfc.yml restart mfc-inventory-service              # 앱 하나 다시 시작
docker compose -f compose.mfc.yml down --remove-orphans    # 끄기 — 데이터(DB·Vault·검색 색인)는 볼륨에 남는다
```
- **`down -v` 는 쓰지 않는다** — 데이터 볼륨이 지워진다(Vault 데이터까지. 시험 데이터를 몇 시간 다시 넣어야 한다).
- 여러 묶음을 함께(예 shop + mfc): 파일을 둘 주지 말고 `COMPOSE_PROFILES=shop,mfc ./up.sh up -d`(아래 4). 인프라 일부 끄기(`PMART_OFF=es,keycloak`)도 `up.sh` 쪽에서만 된다.
- 이 PC 를 다시 켰으면 2 의 ① 부터.

## 4. 같은 일을 profile 로 — `up.sh`

`compose.<묶음>.yml` 은 `infra.yml` + `apps.yml` 을 묶음마다 펼친 것이다. 원래 두 파일을 profile 로 쓰려면 `up.sh` 를 쓴다:
```bash
COMPOSE_PROFILES=shop ./up.sh up -d          # = docker compose -f compose.shop.yml up -d
COMPOSE_PROFILES=shop,mfc ./up.sh up -d      # 여러 묶음
./switch.sh mfc                              # 인프라는 둔 채 앱 묶음만 바꾸기
./up.sh down                                 # 전부 끄기(데이터 유지)
```
두 방법은 설정이 같다(11개 모두 `docker compose config` 비교 차이 0 — PC 6 실측 2026-12-01). 섞어 써도 컨테이너를 다시 만들지 않는다.

## 5. 컨테이너가 뜨는 순서

compose `depends_on` 이 지킨다(파일 하나로 올려도 같다).
1. `netns` — 모든 컨테이너가 같은 네트워크(같은 localhost)를 쓴다. 호스트 포트는 여기만, `127.0.0.1` 에만.
2. `vault` — 다시 켜면 `.pmart-vault/unseal-keys` 로 스스로 풀린다.
3. `postgres`(15432)·`kafka`(19092) healthy 까지. `redis`·`s3`·`elasticsearch`·`ai-postgres`·`keycloak`·`zipkin` 은 같이 뜬다.
4. `config-server`(8888) — vault healthy 뒤.
5. `connect` → `connector-registrar`(Outbox 커넥터 등록), `es-init`(색인) → `logstash`.
6. 앱(Native) — config-server 가 뜨고 postgres·kafka healthy 뒤. 늦게 뜨면 `restart: on-failure:5` 로 다시. api-gateway 도 여기.
- 근거·LAN 10단계 대응: `../docs/pc6-setup.md` §4-1.

## 6. 시험 데이터

빈 DB 로 뜬다. 데이터는 API 로 넣는다(DB 에 직접 넣지 않음):
- **LAN 서버에 있는 데이터를 그대로 들고 온 것**(상품 504·센터 6·MFC 5곳 칸·재고·직원 235·CDC 칠곡·운송): `../launcher/6-seed-all.sh` — `COMPOSE_PROFILES=setup,backoffice,mfc,mail,cdc ./up.sh up -d` 로 띄운 뒤, 몇 시간. 단계·실측은 [`launcher/README.md` "전체 시험 데이터"](../launcher/README.md#전체-시험-데이터-6-seed-allsh--2026-11-30-pc-6-실측), 원본은 `<pmart-project>\pmart-seed\`(Git 밖).
- 작게(부산진구·시험 상품 7·재고 70): `../launcher/5-seed.sh` — [`launcher/README.md` "처음 한 번"](../launcher/README.md#처음-한-번-새-pc).

## 7. 이 폴더의 파일

파일은 옮기지 않는다 — compose 가 `./init` 처럼 이 폴더 기준 상대 경로로 붙이고, 스크립트끼리 이름으로 부른다(2026-12-01 사용자 "옮기지 말고 문서만").

```
runtime/
├─ ① 띄우기(compose)
│  ├─ compose.<묶음>.yml ×11   묶음 하나 = 파일 하나(앱 + 기본 인프라, profiles 없음)            [생성·커밋]
│  ├─ compose.vm.<묶음>.yml    같은 묶음의 GCP Linux VM(42GB)용 — 이미지 piaa73·Linux 키 폴더·인프라 힙(../docs/gcp-vm-run.md) [생성·커밋]
│  ├─ infra.yml                 인프라 정본: netns·postgres·kafka·connect·vault·config-server·redis·s3·ES·logstash·keycloak·pgvector·zipkin·메일
│  ├─ apps.yml                  앱 47개(profiles 붙음) — profiles.txt 에서 만든다                  [생성·Git 제외]
│  ├─ up.sh                     docker compose -f infra.yml -f apps.yml 래퍼(여러 묶음·PMART_OFF·이미지 태그)
│  ├─ switch.sh                 인프라는 둔 채 앱 묶음만 바꾸기
│  └─ check-apps.sh             떠 있는 앱의 상태·재시작·헬스·기동 시간
├─ ② 무엇을 어떤 판으로
│  ├─ profiles.txt              <앱> <묶음...> — 앱 묶음의 정본
│  ├─ images.env                앱마다 이미지 태그(빌드가 갱신)
│  ├─ versions.env              고정한 백엔드·pmart-config 커밋, JVM 앱(빌드 PC 의 scripts/sync-runtime.sh 가 만듦)
│  ├─ gen-apps.sh               profiles.txt + images.env → apps.yml(up.sh 가 필요할 때 부름)
│  └─ gen-compose.sh            infra.yml + apps.yml → compose.<묶음>.yml — 손으로만, 이미지 push 뒤(빌드 중 새 태그가 안 들어가게) + compose.vm.<묶음>.yml
├─ ③ 설정(config-server 가 앱에 내려줌)
│  ├─ pmart-config/             고정 커밋의 pmart-config 사본                                     [생성·Git 제외]
│  ├─ config-home/              로컬 전용 덧붙임 <앱>-home.yml 등 — LAN 기능·규칙 중 주소·비밀이 아닌 것
│  └─ fetch-config.sh           versions.env 의 커밋으로 pmart-config 받기
├─ ④ 비밀(Vault)
│  ├─ vault/                    백엔드 deploy/vault 사본: vault.hcl·자동 unseal·정책
│  ├─ vault-home/               로컬만: listener-netns.hcl(클러스터 포트 8291 — order-service 8201 과 겹침 피함)
│  ├─ vault-home/vault-setup.sh  init(처음)·unseal·AppRole·키 폴더 → Vault — compose 의 한 번 도는 컨테이너 vault-setup 이 up 때마다(2026-12-01)
│  ├─ vault-home/rider-key.sh    로컬 라이더 서명키 처음 한 번 — 컨테이너 vault-keys
│  └─ vault-local.sh            Vault 만 다시 채우기(손으로 — 평소엔 필요 없음)
├─ ⑤ 인프라가 처음 뜰 때 붙이는 것(compose 마운트)
│  ├─ init/                     postgres 처음 생성: 서비스별 DB·계정, pgvector
│  ├─ connectors/ + connector-registrar.sh   Debezium Outbox 커넥터 등록
│  ├─ es-indices/ + es-init.sh  Elasticsearch 색인·별칭
│  ├─ logstash/                 검색 색인 파이프라인
│  └─ keycloak/                 직원 로그인 realm(로컬판)·로그인 화면 테마
├─ ⑥ 시험 데이터 스크립트(위 6)
│  ├─ seed-local.sh  seed-stock.py  seed-products.*  seed-display.*  seed-centers.*  seed-cdc-approvals.py
│  ├─ lan-seed.sh + lan-seed-*.py   LAN seed 스크립트를 주소·토큰만 로컬로 바꿔 실행
│  └─ mail-local.sh                 Keycloak realm 에 사내 메일(SMTP) 설정
├─ ⑥-2 시뮬레이터 컨테이너  infra.yml 의 sim-mfc·sim-rider·sim-cdc(profile 같은 이름) — 이미지는 ../simulators/Dockerfile(scripts/sim-build.sh), 켜기 ../launcher/7-sim.sh up <이름>
├─ ⑦ 직원 로그인 확인  keycloak-staff.sh · keycloak-login-test.py
├─ ⑧ 측정             measure-profiles.sh · mem-snapshot.sh
└─ ⑨ 빌드 PC 만       Dockerfile.scratch · Dockerfile.distroless(실행에는 안 씀)
```
- 생성 파일(`apps.yml`·`compose.*.yml`·`pmart-config/`)은 손으로 고치지 않는다. `__pycache__/` 는 지워도 된다.

## launcher/ 와의 관계
`../launcher/` 는 위 명령을 번호 순서로 묶은 단축 스크립트다: `2-up.sh shop` = 4 의 `COMPOSE_PROFILES=shop ./up.sh up -d` + UP 기다리기, `2-compose.sh shop` = 2 의 ①②③, `9-down.sh` = `./up.sh down`. 키 받기(`0`·`1`)와 시험 데이터(`5`·`6`)도 거기 있다.
