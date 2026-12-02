# 시뮬레이터 컨테이너 (2026-12-01 작성, 2026-12-02 이미지 빌드·push·기동 시험 — §7, 같은 날 GCP VM 으로 옮김)

> **2026-12-02 부터 VM 전용**: 시뮬레이터는 실행 VM 에서 컨테이너로만 띄운다(`npm run dev` 방식·5180~5182 는 PC 시절 기록). 포트는 VM 의 `127.0.0.1:15180·15181·15182` — 개발자 PC 에서는 `ops/run-vm.sh tunnel` 을 켠 뒤 `http://localhost:15180` 등으로 연다. 메모리 상한 1g.

시뮬레이터 3개(pmart-mfc·cdc·rider-simulation)를 지금의 `npm run dev`(`launcher/7-sim.sh`) 말고 **컨테이너로도** 띄울 수 있게 한다.
- 결정: 사용자 2026-12-01 — "A안으로", "빌드가 끝난 후 작성", "시뮬레이션도 필요한 것만 띄우는 방식".
- 상태: 2026-12-01 Native 빌드(`5cd6f0e`, 49개) 끝난 뒤 파일을 작성했다(§6). 수치는 따로 적지 않으면 추정.

## 1. 방식 — A안: node 컨테이너에서 vite 그대로

| 방법 | 되나 | 이유 |
|---|---|---|
| **A. node 컨테이너 + `vite`(개발 서버)** | **된다 — 고른 것** | 시뮬레이터 코드를 고치지 않는다 |
| 화면 파일(`vite build`) + nginx | 안 된다 | 서버 기능이 빠진다(아래) |
| GraalVM Native 이미지 | 안 된다 | Java 대상. 시뮬레이터는 TypeScript/Node |
| Node SEA·Bun/Deno compile(실행 파일 하나) | 지금은 안 된다 | 서버 기능이 Vite plugin 안에만 있어 묶을 서버 코드가 따로 없다 — 시뮬레이터 저장소를 고쳐야 한다(이 저장소 규칙상 시뮬레이터는 받기만) |

시뮬레이터의 서버 기능(`vite.config.ts` plugin, `server/`):
- MFC: 시험 토큰 `/sim-auth/tokens`, 라벨 파일, 실제 주문 넣기, `/api` → 게이트웨이
- CDC: 시험 토큰, `/api` → 게이트웨이
- 라이더: 라이더 토큰 서명·직원 토큰·길찾기/주소(카카오)·운행 감시, `/api` → 게이트웨이

## 2. 필요한 것만 띄운다

시뮬레이터는 **하나씩 따로** 켠다. VM(42GB)은 여러 묶음을 함께 켜도 된다(PC 시절에는 Docker 16GB 제한이 있었다).

| 시뮬레이터 | 화면 | 같이 켤 백엔드 묶음 |
|---|---|---|
| MFC | `http://localhost:15180`(PC — 터널, VM 127.0.0.1:15180) | `mfc` (+ 주문 넣기는 `checkout`) |
| CDC | `http://localhost:15182`(PC — 터널, VM 127.0.0.1:15182) | `cdc` |
| 라이더 | `http://localhost:15181`(PC — 터널, VM 127.0.0.1:15181) | `delivery` (+ 관제는 `backoffice`) |

시뮬레이터 하나 약 200~400MB(추정).

## 3. 만들 것

1. **Dockerfile 3개**(`simulators/<mfc|cdc|rider>/Dockerfile` 예정): `node:22-slim`, 시뮬레이터 저장소를 **고정 커밋**으로 받아 `npm ci` → `vite --host 0.0.0.0 --port <포트>`. 이미지 이름 `pmart-native-sim-<이름>`(push 는 요청할 때만).
2. **compose**(`runtime/infra.yml`): 서비스 3개, profile 은 시뮬레이터마다 따로 `sim-mfc`·`sim-cdc`·`sim-rider`(묶음과 별개 — 켤 때 같이 고른다). `network_mode: service:netns`.
   - 환경변수는 지금 `7-sim.sh` 와 같게, 다만 netns 안이라 주소가 짧아진다: 게이트웨이 `http://localhost:8080`, Keycloak `http://localhost:8180`, employee-auth `8511`, 고객 auth `8501`, rider 발급자 `8510`, cdc-inventory `8601`, cdc-outbound `8603`.
   - 붙이는 폴더(읽기 전용): 비밀 `<pmart-project>/.pmart-vault/sim-secrets`(시험 직원 비밀번호·로컬 라이더 서명키), MFC 라벨 `<pmart-project>/pmart-seed/mfc/busanjin/labels`.
3. **netns 포트**: `127.0.0.1:5180`·`5181`·`5182` 추가(LAN 에 열지 않는다). netns 설정이 바뀌므로 **처음 한 번은 묶음이 다시 시작**된다. 컨테이너 방식이 자리 잡으면 시뮬레이터용으로 열었던 호스트 포트 18511·18501·18601·18603 은 뺄 수 있다(`npm run dev` 방식을 계속 쓰면 둔다).
4. **`launcher/7-sim.sh` 컨테이너 모드**: 예) `./7-sim.sh up mfc`(비밀 폴더 만들기 → 해당 profile 만 up), `./7-sim.sh down mfc`. 지금의 `./7-sim.sh mfc`(npm run dev)는 그대로 둔다 — 시뮬레이터를 고치며 볼 때는 그쪽이 빠르다.
5. 문서: `launcher/README.md`·`runtime/README.md`·최상위 README 에 사용법, 일지.

## 4. 순서

1. 지금 Native 빌드 끝 → 결과 보고
2. 위 1~4 작성(문법·`docker compose config` 확인)
3. 시뮬레이터 이미지 빌드(사용자 지시 후) → 하나씩 기동 시험: MFC(`mfc` 묶음)부터, 토큰·게이트웨이 프록시·라벨 확인 → CDC → 라이더
4. 메모리 실측(`runtime/mem-snapshot.sh`) — 위 추정치를 실측으로 바꾼다

## 5. 주의
- **LAN 이 아니라 로컬에 붙는다.** 시뮬레이터 코드의 기본 주소는 LAN(게이트웨이 `192.168.0.40:8080`, Keycloak·employee-auth `192.168.0.101`, CDC `192.168.0.222`)이지만 모두 환경변수로 덮인다 — 컨테이너(`infra.yml` sim-*)는 netns 안 `localhost:8080·8180·8511·8501·8510·8601·8603`, `npm run dev`(`launcher/7-sim.sh`)는 `localhost:18080` 등. 비밀 폴더도 로컬(`sim-secrets` — 시험 비밀번호 `pmart-local`·로컬 라이더 키, LAN 비밀 없음). 2026-12-01 시뮬레이터 코드의 `192.168.` 을 전부 찾아 확인.
- **화면 안 링크 두 개는 LAN 주소 그대로다**(환경변수가 없어 바꿀 수 없음 — 시뮬레이터 코드를 고쳐야 한다): MFC·CDC 의 "DC 백오피스" `https://192.168.0.40:8447`(`src/config.ts`), 라이더의 "라이더 백오피스" `https://192.168.0.40:8446`(`src/config.ts`·`src/ui/opsLinks.ts`). **누르면 LAN 백오피스가 열린다** — 로컬 시험 중에는 누르지 않는다(로컬 백오피스는 따로 띄운다). 시뮬레이터가 스스로 LAN 을 부르지는 않는다. 바꾸려면 시뮬레이터 저장소 담당에게 링크 주소를 환경변수로 받게 해 달라고 요청한다.
- MFC 의 "LAN 에서 볼 수 있는 기기" 목록(`lanViewers` `192.168.0.101`·`.222`)도 화면 코드에 있으나, 로컬은 127.0.0.1 에만 열려 영향 없다.
- 개발 서버를 컨테이너에 넣는 것이다(운영용 아님). 이미지는 node_modules 포함 수백 MB(추정).
- 시뮬레이터 코드가 바뀌면 이미지를 다시 만든다(고정 커밋을 올리고 빌드).
- 시뮬레이터 저장소는 읽기만 한다(고치지 않는다).

## 6. 구현(2026-12-01) — 계획과 달라진 점
| 파일 | 내용 |
|---|---|
| `simulators/Dockerfile` · `entrypoint.sh` | 셋이 같은 파일 하나. `node:22-slim` + socat, `npm ci`, vite 는 컨테이너 안 127.0.0.1:519x, socat 이 0.0.0.0:518x → 519x |
| `scripts/sim-build.sh [mfc cdc rider]` | 시뮬레이터 저장소 HEAD 를 `git archive` 로 풀어 빌드(저장소는 읽기만, 커밋 안 한 변경은 안 들어감). 이미지 `pmart-native-sim-<이름>:<시뮬레이터 커밋 7자리>`, 태그는 `runtime/images.env` 의 `sim-<이름>`. `scripts/push.sh` 가 같이 올린다(요청할 때만) |
| `runtime/infra.yml` | 서비스 `sim-mfc`·`sim-rider`·`sim-cdc`(profile 도 같은 이름, 하나씩), netns 포트 `127.0.0.1:15180·15181·15182`, 메모리 상한 1g(VM) |
| `runtime/up.sh` | `SIM_MFC_TAG`·`SIM_CDC_TAG`·`SIM_RIDER_TAG` 를 images.env 에서 |
| `launcher/7-sim.sh` | `up <이름>`·`down <이름>`(컨테이너), `status`(VM — 컨테이너만, 2026-12-02 `npm run dev` 방식 제거) |

- **달라진 점 ① 포트**: 컨테이너는 **15180·15181·15182**(1xxxx). 계획의 5180~5182 는 `npm run dev` 방식과 같은 호스트 포트라 둘을 같이 쓸 수 없어서 바꿨다.
- **달라진 점 ② socat**: 라이더 시뮬레이터(`server/lanPolicy.ts`)와 MFC(`server/thisPc.ts`)는 **루프백(127.0.0.1)에서 온 요청만** 관제·토큰 발급을 허락한다. 컨테이너로 들어온 브라우저 요청은 Docker 게이트웨이 주소로 보여 막히므로, 컨테이너 안에서 socat 으로 한 번 받아 vite 가 127.0.0.1 로 보게 했다. 밖에서는 netns 의 127.0.0.1 포트로만 열려 VM 안(또는 SSH 터널)에서만 들어온다.
- 묶음별 compose 파일(`compose.<묶음>.yml`)에는 시뮬레이터가 없다 — 덧붙여 켜는 파일 `compose.sim-<이름>.yml`(2026-12-02, `runtime/README.md` §2), `./7-sim.sh up <이름>` 또는 `COMPOSE_PROFILES=<묶음>,sim-<이름> ./up.sh up -d`.

사용:
```bash
cd ~/pmart/pmart-native/launcher   # VM
./2-compose.sh mfc       # 백엔드 묶음
./7-sim.sh up mfc        # → PC 에서 ops/run-vm.sh tunnel 후 http://localhost:15180
./7-sim.sh status
./7-sim.sh down mfc
```

## 7. 이미지 빌드·기동 시험 (2026-12-02, 실측)
| 이미지 | 태그(시뮬레이터 커밋) | 크기 | 빌드 |
|---|---|---|---|
| sim-mfc | `c38ae86` | 532MB | 46s |
| sim-cdc | `999ecf4` | 549MB | 14s |
| sim-rider | `dd1eec7` | 762MB | 18s |
- push 함. 덧붙여 켜는 compose 파일 `compose.sim-mfc·sim-cdc·sim-rider.yml`(netns + 그 시뮬레이터만).
- 빌드에서 고친 것: `sim-build.sh`·`web-build.sh` 가 `/c/…` 경로를 Windows git 에 넘겨 실패(`common.sh` 의 `MSYS_NO_PATHCONV=1`) → `pwd -W`(C:/…). (전에 sim-build 가 안 됐던 것은 권한 확인 단계에서 막힌 것이고 이것과 별개.)
- 비밀 폴더: compose 만으로 켤 수 있게 `vault-keys`(`runtime/vault-home/rider-key.sh`)가 `.pmart-vault/sim-secrets` 를 만든다(시험 비밀번호 10개 + 로컬 라이더 서명키·kid, 12개 — `7-sim.sh` make_secrets 와 같은 내용).
- 하나씩 켬(묶음 파일 → 시뮬레이터 파일):
  - **MFC**(mfc 묶음): 15180 200 「PMart MFC 가상 현장」. `POST /sim-auth/tokens {"account":"claude-mfc-wrk"}` → 토큰 발급(Keycloak·employee-auth 통과). 그 토큰으로 `/api/v1/tasks` → 400(mfcId 필요)·`?mfcId=MFC-BUSANJIN` → 403 — 게이트웨이·서비스까지 감(권한·조건 판단). 라벨 확인은 안 함.
  - **CDC**(cdc 묶음): 15182 200 「PMart 칠곡 DC 가상 현장」. `claude-cdc-sup`·`cdcw-fc-01` 토큰 발급.
  - **라이더**(delivery 묶음): 15181 200 「라이더 배송 관제 System」. `/sim-auth/status` riderSigning·observer·control 모두 true. `X-Sim-Rider: RD-sim-01` 로 `/api/v1/riders/me` → 404 **RIDER_NOT_FOUND** — 시뮬레이터가 서명한 라이더 토큰은 게이트웨이·rider-service 가 받았고, 로컬 DB 에 시뮬레이터 라이더(RD-sim-…)가 없다(시험 데이터 문제 — 라이더 시험 전에 넣어야 함).
  - delivery 묶음 + sim-rider 컨테이너 합계 12.5GB(docker stats).
