# PC 6 기본 환경 세팅

> 상태: 2026-11-28 PC 1 에서 작성 — **PC 6 에서 아직 해 보지 않았다.** 해 보며 고치고 결과를 `docs/worklog/` 에 적는다.
> PC 6(192.168.0.217) = **로컬 환경을 구현하는 PC — 프로젝트(LAN 5대 환경)에 참여하는 PC 가 아니다**(2026-11-28 사용자 확인). 같은 192.168.0.x 네트워크에 있지만 LAN 배포·LAN 설정 대상이 아니다. LAN 설정·LAN 비밀(`deploy/lan/.secrets`) 없이 로컬 Native 환경(이 저장소)을 **빌드하고** 띄우고, 그 위에서 백엔드·클라이언트·시뮬레이터 작업을 한다.

## 1. 설치
| 도구 | 판(PC 1 기준) | 쓰는 곳 |
|---|---|---|
| Windows 11 + WSL2 + **Docker Desktop** | Docker Desktop 4.93 | 로컬 환경 전체. C: 가 작으면 설정 → Resources → Disk image location 을 D: 로(PC 1 은 `D:\DockerDesktop`, 이미지·볼륨 약 50GB+) |
| **Git for Windows**(Git Bash) | — | `runtime/*.sh` 는 Git Bash 에서 돌린다 |
| Node.js | **22.12 이상**(pmart-clients `engines`), PC 1 은 24.21 | pmart-clients 웹, 시뮬레이터 3개 |
| JDK 21 | PC 1 21.0.12 | pmart-backend(Gradle), 시드 `Seed.java` |
| Python 3 | PC 1 3.11 | 시드 `*.py`, `runtime/keycloak-login-test.py` |
| Flutter | PC 1 3.47.5(Dart `^3.13.4`) | pmart-clients 앱(고객·라이더·MFC) — 앱을 만질 때만 |
| Claude Code | — | 작업 세션 |

## 2. 메모리(`.wslconfig`)
WSL2 는 `.wslconfig` 가 없으면 PC 메모리의 50% 를 Docker 에 준다(CLAUDE.md "메모리 기준").
- 32GB PC: 그대로(Docker 약 16GB).
- 16GB PC: 그대로면 Docker 약 8GB — 기능 profile 하나씩. delivery·두 개 같이·keycloak 은 `memory=10GB` **[경고] Windows 여유 약 6GB**.
- 설정: `%UserProfile%\.wslconfig` 에 `[wsl2]` 다음 줄 `memory=10GB` → `wsl --shutdown` → Docker Desktop 다시 켜기.

## 3. 저장소 받기
GitHub 조직 `code-and-pick` 에 읽기 권한이 있는 계정으로 로그인한다(pmart-native 는 비공개). 모두 `main`. **같은 부모 폴더에 나란히** 둔다 — 시뮬레이터가 `../pmart-backend/...` 를 기본 경로로 찾는다.
```bash
mkdir -p /c/development/pmart-project && cd /c/development/pmart-project   # 위치는 자유
for r in pmart-native pmart-backend pmart-clients pmart-mfc-simulation pmart-rider-simulation pmart-cdc-simulation; do
  git clone https://github.com/code-and-pick/$r.git
done
# 백엔드를 local 로 직접 돌리거나 Native 를 빌드할 때: 설정 정본을 백엔드 안에(.gitignore 대상, PC 1 과 같은 구조)
git clone https://github.com/code-and-pick/pmart-config.git pmart-backend/deploy/lan/.config-repo
```
| 저장소 | 용도 |
|---|---|
| pmart-native | 로컬 환경 실행(이미지·compose·설정·문서·일지) — 꼭 필요 |
| pmart-backend | 백엔드 작업, 시드(`deploy/lan/seed`), Native 빌드 원본 |
| pmart-clients | 백오피스 웹 5개(`web/*`)·Flutter 앱(`apps/*`) |
| pmart-mfc-simulation · pmart-rider-simulation · pmart-cdc-simulation | 시뮬레이터 |
| pmart-config(백엔드 안 `deploy/lan/.config-repo`) | 설정 정본. 로컬 환경 실행만 하면 `runtime/fetch-config.sh` 가 따로 받아서 없어도 된다 |
| pmart-native-check | 받지 않는다(옛 검증 기록) |

`deploy/lan/.secrets`(LAN 비밀)는 **PC 6 에 가져오지 않는다.** 로컬에 필요한 키는 §5.

## 4. 로컬 환경 첫 실행
```bash
cd pmart-native/runtime
./fetch-config.sh                          # versions.env 의 CONFIG_SHA 로 pmart-config → runtime/pmart-config
cp .env.example .env                       # 키는 있는 것만
docker login                               # 익명 pull 횟수 제한 피하기
COMPOSE_PROFILES=mfc ./up.sh up -d         # 처음은 작은 profile 로(이미지 받기 — Native 하나 약 80MB)
./check-apps.sh                            # 모두 UP 인지
./measure-profiles.sh mfc                  # 콜드 스타트·메모리(logs/profile-memory.txt)
COMPOSE_PROFILES=mfc ./up.sh down
```
- profile: `setup` `shop` `checkout` `delivery` `mfc` `cdc` `backoffice` `search` `ai`(+ `keycloak` 토글, `observability`). 설명은 README·`docs/compose-profiles.md` §3.
- 게이트웨이 `http://localhost:18080`, Keycloak(켰을 때) `http://localhost:18180`.
- 첫 항목으로 일지에 적을 것: PC 사양(메모리)·Docker VM 상한·`check-apps.sh` 결과·`measure-profiles.sh` 값.

> **2026-12-01**: 실제 실행·시험 데이터는 `launcher/README.md`(새 PC 순서 `1-keys-fetch` → `2-up setup,backoffice,mfc,mail,cdc` → `6-seed-all`), 상태·남은 일은 `docs/handover/2026-12-01-pc6.md`. 아래 4-1 의 "지금(Vault 없음)"·"실행 확인 전" 표기는 11-28~29 기록이다 — 로컬 Vault 는 11-30 실행 확인됨.

## 4-1. 기동 구조와 순서

### 지금(Vault 없음) — 구현·실측(PC 6 mfc, 2026-11-28)
`up.sh` 한 번이 아래 순서를 compose `depends_on` 으로 지킨다.
1. **netns**(busybox) — 모든 컨테이너가 이 네트워크를 함께 쓴다(같은 localhost). 호스트 포트는 여기만, `127.0.0.1` 에만.
2. **postgres**(15432, healthy 까지)·**kafka**(19092, healthy 까지) → connect(8083) → connector-registrar.
3. **config-server**(8888) — Spring 프로필 `local`, **native 파일 저장소**(`runtime/pmart-config` 고정 커밋 + `runtime/config-home`). 비밀은 받지 않는다(로컬 고정값).
4. **앱**(Native, `local,home`) — config-server 가 뜬 뒤 + postgres·kafka healthy 뒤. 외부 키는 `up.sh` 가 `runtime/.env`/`SECRETS_DIR` 에서 읽어 환경변수로.
- 서비스는 Vault 를 모른다.

### LAN 의 공통 기동 순서(10단계)와 로컬 대응 — PC1 백엔드 전달(2026-11-29, 사용자 요청)
LAN `deploy/lan/lan-power.sh start` 의 단계를 단일 PC 에 맞춘 것. **멈출 때는 역순.** 준비 판정: 저장소·Kafka healthy, config-server `/actuator/health` 200, 앱은 health UP. 기능별 조합은 `docs/compose-profiles.md` §3-1.

| 단계 | LAN | 로컬 지금 |
|---|---|---|
| 1 관측(선택) | log-shipper·prometheus·grafana (zipkin 은 10단계로 — 아래 정정) | 없음 |
| 2 저장소 | postgres(서비스별 DB), redis(게이트웨이·delivery-tracking), rag-pgvector(embedding) | postgres(공용 1개, DB·계정은 서비스별), redis(profile 별), ai-postgres(pgvector, `ai`) |
| 3 Kafka | Bus·사건(공통 application-lan 이 거의 모든 앱에 Stream·Bus) | kafka 1노드 + connect·connector-registrar |
| 4 중간 인프라 | keycloak, mailserver(hr→mail-provisioner), es(search·RAG), ollama(embedding), s3(필요 앱만) | keycloak(토글), es·logstash(`search`), s3. **mailserver·ollama 없음** |
| 5 Vault | 자동 unseal 확인 | **없음**(아래 "결정" — 네이티브는 Eum 방식, 구현 전) |
| 6 config-server | Vault 풀린 뒤(`git,vault`) | `local` 파일 저장소 |
| 7 eureka-server | 있음 | **없음**(Native 미지원 — netns 의 localhost 로 찾음) |
| 8 인증 | auth(고객 — customer 호출), employee-auth(직원 — keycloak), rider-auth(라이더) | auth 는 늘, employee-auth·rider-auth 는 profile 에 따라 |
| 9 업무 서비스 | 기능 조합 | profile(`docs/compose-profiles.md` §3·§3-1) |
| 10 api-gateway → 웹·앱, zipkin(입구·보조) | 있음 | api-gateway(호스트 `127.0.0.1:18080`), zipkin(`observability` profile) |

- 정정(2026-11-29, PC1 백엔드 전달): LAN zipkin 은 저장소가 es 라 es 보다 먼저 켜면 unhealthy 로 기동이 멈춘다 → 마지막 그룹으로 옮겼다. 로컬 zipkin 은 저장소 설정이 없어(`runtime/infra.yml` — 메모리 저장) es 를 기다리지 않는다.

- 로컬은 단계마다 따로 켜지 않고 `up.sh` 한 번에 compose `depends_on` 이 순서를 지킨다(앱 → config-server started + postgres·kafka healthy). api-gateway 도 앱과 같은 단계에서 뜬다 — LAN 처럼 "업무 서비스 다 뜬 뒤 게이트웨이" 를 지키려면 `depends_on` 을 더해야 한다(지금은 안 함, 게이트웨이는 요청 때 대상을 찾으므로 실측상 문제 없었음).

### 로컬 Vault 구현(2026-11-30, **실행 확인 전** — config-server 다시 빌드 필요)
> **2026-12-01 바뀜**: Vault 준비는 호스트 스크립트(`vault-local.sh`)가 아니라 compose 안의 한 번 도는 컨테이너가 한다 — `vault-keys`(라이더 서명키 처음 한 번, `runtime/vault-home/rider-key.sh`) → `vault-setup`(아래 순서 그대로, `runtime/vault-home/vault-setup.sh`) → config-server 는 `vault-setup` 이 끝나야 뜬다(`service_completed_successfully`). 그래서 `docker compose -f compose.<묶음>.yml up -d` 하나로 된다(사용자 "compose 파일로 기동, sh 말고"). `vault-local.sh` 는 Vault 만 다시 채울 때 쓰는 손 도구로 남겼다.

(예전) `./up.sh up` 이 하는 순서: netns·vault 기동 → `vault-local.sh`(처음이면 init → unseal → `config/` 마운트·정책·AppRole → secret-id 재사용 → 비밀 다시 채움) → 나머지 기동(config-server 는 vault 가 풀려 healthy 일 때). 다시 켠 vault 컨테이너는 `entrypoint-unseal.sh` 가 `.pmart-vault/unseal-keys` 로 스스로 푼다.
- 파일: `<pmart-project>/.pmart-vault/` — `init.json`·`unseal-keys`·`root-token`·`config-server/`(role-id·secret-id). Git 밖, 그 PC 사용자·SYSTEM 권한. **폴더를 지우면 Vault 데이터를 못 연다**(이때는 `down -v` 가 DB 까지 지우므로 `pmart-home_vaultdata` 볼륨만 지운다 — 비밀은 원본 파일에서 다시 채워진다).
- 원본: `SECRETS_DIR` 키 파일 → 환경변수 → `runtime/.env`. 빌드 때(`build-all.sh`)는 채우지 않는다.
- 호스트 포트는 열지 않는다(Vault UI 를 보려면 netns `ports` 에 `127.0.0.1:18200:8200` 을 더한다).
- 위 "지금" 표의 "Vault 없음"·"`local` 파일 저장소"는 이 구현 전 상태다.

### Vault 를 붙일 때 — LAN 에서 바뀐 방식(참고)
PC1 백엔드가 사용자 요청으로 전함(2026-11-29, 사용자 "eum 방식으로 해", 백엔드 커밋 **e14b8f191** — main 에 push 됨). 정본: pmart-backend `docs/vault/vault-server.md` "자동 unseal" 절. Vault 이미지·데이터·secret-id 는 `docs/vault.md`.

- **왜**: Vault 는 재부팅·`docker restart`·stop→start·`up` 때마다 **sealed** 가 된다(마스터 키가 메모리에만).
- **자동 unseal(Eum 방식)**: compose `entrypoint` = `/bin/sh /vault/entrypoint-unseal.sh` — 공식 이미지의 원래 `docker-entrypoint.sh` 로 서버를 띄운 뒤, **키 파일이 있으면 컨테이너가 시작될 때마다** 스스로 푼다. 키는 `vault write sys/unseal -` **표준입력**으로(명령 인자 아님 — 프로세스 목록에 안 보이게).
- **키 파일**: `<pmart-project>/.pmart-vault/unseal-keys` — 한 줄에 키 하나, **2개만**(3번째는 관리자 구글 드라이브). 컨테이너 `/vault/unseal` 에 읽기 전용(compose `${VAULT_UNSEAL_DIR:-../../../.pmart-vault}`).
  - 저장소·데이터 볼륨(`/vault/file`)·스냅샷 폴더 **밖**에 둔다.
  - 권한: 그 PC 사용자·SYSTEM 만(상속 끊음) — `vault.sh unseal-keys-save` 가 icacls 로 맞춘다.
  - 파일이 없으면 자동 unseal 을 건너뛰고 로그 `[auto-unseal] 키 파일 없음` → 손으로 `vault.sh unseal`.
- **기동 순서**:
  1. **Vault** — `vault.sh up`. 키 파일이 있으면 스스로 풀림 → 로그 **`[auto-unseal] unsealed`** 확인.
  2. **config-server** — Spring 프로필 **`git,vault`**. Vault 가 **unsealed 여야** 비밀을 받는다. sealed 면 서비스 기동이 실패한다.
  3. **서비스** — 서비스는 Vault 를 모른다(**config-server 만 Vault 를 읽음**).
- **주의**:
  - 키 파일과 스냅샷(`pmart-vault-backups`)이 같은 `pmart-project` 폴더 아래에 있다 → **그 폴더를 통째로 복사·압축·공유하지 않는다**(키 + 스냅샷 = Vault 전체).
  - 같은 PC 에 Vault 를 두면 `vault.sh unseal-keys-save` 를 직접 쓴다(PC 1 의 `vault-remote.sh` 는 pc2·ssh 전용).
  - **폴더 권한**: `<드라이브>:\development\pmart-project` 는 드라이브 루트에서 권한을 물려받아 **모든 로그인 사용자가 수정**할 수 있다(pc2 에서 확인) → `.pmart-vault` 는 상속을 끊고 그 PC 사용자·SYSTEM 만(`unseal-keys-save` 가 `icacls … /inheritance:r /grant:r`). PC 6 이라면 `C:\development\pmart-project\.pmart-vault`.
  - **받아들인 위험**: 그 PC 사용자·관리자, 디스크를 가져간 사람은 키를 읽을 수 있다.
  - Eum 과 다른 점: Eum 은 키를 Vault 데이터 폴더(`/vault/data/keys.txt`)에 같이 둔다 — 우리는 데이터·저장소·스냅샷 **밖**에 두고 읽기 전용으로만 붙인다.
  - 키를 바꾸면(rekey) `unseal-keys-save` 로 키 파일도 다시 쓴다. 자동 unseal 을 끄려면 키 파일을 지운다(다음 시작부터 손으로).
  - `vault operator unseal` 은 표준입력을 받지 않아(터미널 필요) 스크립트는 `vault write sys/unseal -` 를 쓴다.
- **백엔드 시험(정본 기준, 2026-11-29 PC 1 임시 Vault 1.21.4)**: `docker restart`·stop→start 모두 자동 unsealed, 키 파일 CRLF·키 1·3 조합도 됨, 프로세스 목록에 키 없음, 멈추기 신호에 정상 종료. 운영 Vault(pc2)에는 아직 적용 전(사용자가 키 파일 저장 → up 예정).
- 정본과 대조: 2026-11-29 pmart-backend **e14b8f191**(main) `docs/vault/vault-server.md` "자동 unseal" 절과 맞춤.
### 결정(2026-11-29 사용자): LAN 은 구글 드라이브 링크, **네이티브(로컬)는 Eum 방식**
PC1 백엔드가 사용자 요청으로 전함. 배경: 개발·공부 환경 + 메모리 절약용 네이티브 구조라 보안을 지나치게 조이지 않는다. 정본: pmart-backend **5686302b6** `docs/vault/vault-server.md` "자동 unseal — 구글 드라이브 링크"·"init 을 자주 하는 구조에 대해".

| | LAN(pc2) | **네이티브(로컬, PC 6 등)** |
|---|---|---|
| init | 한 번(2026-11-28), 데이터 유지, **정본은 Vault 안** | **처음 한 번 init**(결과 키·토큰을 로컬 파일로 — `.pmart-vault/` 처럼 저장소·데이터 볼륨 밖). 2026-11-29 사용자 확인 |
| unseal | 켤 때마다 `entrypoint-unseal.sh` 가 `<pmart-project>/.pmart-vault/unseal-keys-url`(드라이브 공유 링크 한 줄)에서 키를 받아 **메모리에서만** 씀 → 없으면 로컬 `unseal-keys` → 둘 다 없으면 손으로. 인터넷·드라이브가 안 되면 sealed → 3분 재시도 → 손으로 | 켤 때마다 **로컬 키 파일**(`.pmart-vault/unseal-keys`)로 — 같은 `entrypoint-unseal.sh` 를 링크 파일 없이 그대로 쓸 수 있다 |
| 비밀 원본 | Vault 안 | **그 PC 의 평문 원본 파일**(Eum 도 `docker-compose/vault/file/` 평문 JSON + `keys.txt` 가 정본) → **켤 때마다** 원본 파일로 다시 채움(정본은 파일). 정책·AppRole·마운트는 setup. 2026-11-29 사용자 확인 |

- 정석(문서용): Vault 는 원래 **init 한 번 + 재시작 때 unseal**(운영은 KMS·HSM·Transit auto-unseal). 매번 init·재주입은 개발·시험용(`vault server -dev`, Testcontainers).
- 서비스는 어느 쪽이든 Vault 를 모른다 — config-server 만(`git,vault` 또는 목표 Vault-only). 순서: **Vault(풀림 확인) → config-server → 서비스.**
- 로컬 규칙과 맞추기: 원본 비밀 파일·키 파일·토큰 파일은 **Git 밖**(`.pmart-vault/` 등, 지금 `C:\pmart-keys` 와 같은 취급), 값은 문서·일지에 남기지 않는다. 로컬 Vault 는 같은 PC 안이라 "LAN 없이 혼자 돈다"(CLAUDE.md)와 맞는다.
- init 은 한 번이라 Vault 데이터가 남는다 → config-server AppRole secret-id 는 **재사용**한다(`docs/vault.md` §2 "쌓임").
- **Vault 는 항상 켜는 인프라**(2026-11-29 사용자 — 끄기 옵션 없음). 구현 순서: profile 구조(인프라 상시·앱만 profile)를 먼저 고쳐 Vault 없이 띄워 본 뒤 Vault 를 붙인다.

- **로컬 환경에 넣으려면 바뀌는 것**(구현 전, `docs/vault.md` §3): ① `infra.yml` 에 vault(+ netns, 키 폴더 마운트) ② config-server 를 `local` 파일 저장소 → `git,vault`(28208a39e 이후 코드로 **Native 다시 빌드**) ③ config-server `depends_on` 에 Vault unsealed 확인. (Vault 는 항상 켜므로 끄고 돌리는 길은 만들지 않는다.)

## 5. 키·비밀
- 외부 키(토스·카카오·카카오 모빌리티·octoverse·FCM 등)는 `runtime/.env` 또는 `SECRETS_DIR`(키 파일 폴더) — 목록은 `.env.example`. Git·저장소에 넣지 않는다.
- 비면 그 기능만 꺼진다(결제는 기본 자동 승인 `test-auto`).
- 키 파일은 구글 드라이브의 암호화 묶음으로 받을 수 있다 — `docs/native-secrets.md`(2026-11-29).
- 고객·라이더는 **실제 소셜 계정**이 필요하다. 소셜 콘솔에 로컬 주소를 넣는 일은 사용자가 한다 — `docs/home-operation.md` §5.
- 시드·시뮬레이터용 로컬 비밀 폴더(직원 비밀번호 파일·로컬 rider-auth 서명키)는 아직 없다 — `docs/home-operation.md` §2·§4(초안).

## 5-0. 같은 네트워크라서 주의할 것
- 로컬 환경은 호스트 포트(18080 게이트웨이·18180 Keycloak·19411 zipkin)를 **127.0.0.1 에만** 연다(2026-11-28 사용자 "아예 로컬 집환경 구현하자") — PC 6 안에서만 열리고 LAN 의 다른 PC 에서는 열리지 않는다(Keycloak 관리자·시험용 경로 보호). PC 1 에서 확인: localhost 18080 → 401·18180 → 302, 192.168.0.32(LAN 주소) → 응답 없음, Keycloak 직원 로그인 그대로 됨.
- 시뮬레이터 3개는 주소 기본값이 **LAN**(`http://192.168.0.40:8080`, Keycloak `192.168.0.101:8180` 등)이다. PC 6 은 LAN 에 닿으므로 `PMART_GATEWAY`·`PMART_KEYCLOAK`·`PMART_EMPLOYEE_AUTH` 등을 빼먹으면 **LAN 서비스를 부른다** — 시뮬레이터는 늘 로컬 주소 환경변수와 함께 띄운다(`docs/home-operation.md` §4).
- 키 파일은 PC1 백엔드가 네트워크로 옮겨 준다(PC 5 연결과 같은 방식, 2026-11-28 부탁). 무엇을 옮겼는지(파일 이름)는 일지에 적는다.

## 5-1. Git 에 없어서 따로 옮기는 것
2026-11-28 PC 1 에서 파일 이름만 확인(값은 보지 않음) + PC1 프론트 세션 답(고객앱 담당, PC 1 디스크 기준) + PC1 백엔드 세션 답. rider_app·rider-backoffice·cdc 클라이언트는 **PC 5 담당**이라 그 PC 에만 있는 파일은 아직 모른다.

### 클라이언트(pmart-clients)
| 무엇 | 위치 | 없으면 | 메모 |
|---|---|---|---|
| 고객 앱 키 | `apps/customer_app/.secrets/customer.env`(TOSS_CLIENT_KEY·KAKAO_NATIVE_APP_KEY·NAVER_CLIENT_ID·NAVER_CLIENT_SECRET) | 소셜 로그인·토스 결제만 안 됨(목 모드·빌드는 됨) | `--dart-define-from-file` 로 넣는다. `build.gradle` 이 KAKAO_NATIVE_APP_KEY 로 `kakao{키}://oauth` 를 만든다 |
| 고객 앱 Google 서버 client ID | `PMART_GOOGLE_SERVER_CLIENT_ID`(define) — PC 1 의 customer.env 에는 없음 | Google 로그인 | 백엔드가 aud 로 검사하는 웹 client ID |
| 고객 앱 Firebase | `apps/customer_app/android/app/google-services.json` | 푸시만 안 됨(파일이 있을 때만 플러그인) | |
| 라이더 앱 Firebase | `apps/rider_app/android/app/google-services.json` | **빌드 안 됨**(플러그인이 늘 켜짐) | PC 1 에 있음 |
| 라이더 앱 키 | `apps/rider_app/.secrets/rider.env` — **PC 1 에 없음(PC 5)** | 라이더 소셜 로그인 | 코드가 읽는 이름: KAKAO_NATIVE_APP_KEY·NAVER_CLIENT_ID·네이버 리디렉트·rider Google 서버 client ID. 카카오내비 SDK(knsdk) 키도 필요한지 PC 5 확인 |
| **서명 키** | 사용자 폴더 `~/.android/debug.keystore`(세 앱 모두 release 도 debug 서명) | PC 6 에서 새로 생기면 SHA-1·key hash 가 바뀌어 Google·카카오·네이버 로그인이 깨진다 | **PC 1 것을 복사**하면 콘솔은 그대로. 새로 쓰면 Google Android OAuth 클라이언트(com.pmart.customer·com.pmart.rider)에 SHA-1, 카카오 Android 플랫폼에 key hash 추가 |
| rider-backoffice 환경 | VITE_KAKAO_JS_KEY(지도)·VITE_SIM_URL(시뮬레이터 주소) — env 파일 없음(LAN 은 vite.config 가 넣음) | 지도·시뮬레이터 연결 | PC 5 확인 |
| 디자인 참고 | `docs/customer-app-design/`(83MB) | 시험에는 상관없음 | 디자인 작업 때만 |

- 웹 앱 5개는 Git 밖 파일이 없다. `dev:local` 프록시는 다섯 앱 모두 `/api → PMART_GATEWAY ?? http://localhost:8080`(pmart-clients `75ab809b`, 2026-11-29 — 그 전에는 8080 고정). → 2026-11-28 정함: PC1 프론트가 `PMART_GATEWAY` 환경변수를 받게 고친다(커밋 대기). 그 뒤 `PMART_GATEWAY=http://localhost:18080 npm run dev:local -w web/<앱>` — `docs/home-operation.md` §3.
- 생성물은 PC 6 에서 다시 만든다: 웹 `npm run gen:api -w web/backoffice`, Flutter `dart tools/gen_api.dart`(옆 폴더에 `../pmart-backend` 필요).
- Flutter 주소: `PMART_ENV=local` 기본값은 `10.0.2.2:8080`(에뮬레이터)·`localhost:8080` → 로컬은 `PMART_API_BASE_URL=http://10.0.2.2:18080/api/v1` 을 꼭 넣는다.
- http 평문: customer_app·mfc_app 은 debug 에서 허용(usesCleartextTraffic). **rider_app 은 설정이 없어 `http://10.0.2.2:18080` 이 막힐 수 있다**(PC 5 확인).
- 소셜 SDK 로그인은 API 주소와 상관없고 **서명 지문**이 바뀔 때 깨진다. 카카오 지도 JS 키는 카카오 Web 플랫폼에 `http://localhost:<포트>`(5176 등)를 등록. 네이버는 패키지 기준이라 대개 그대로(리디렉트 define 만 확인). 서버 쪽 검증(Google aud·카카오·네이버 키)은 로컬 백엔드 설정이 하고, 서버가 인터넷에 나갈 수 있어야 한다.

### 시뮬레이터
| 무엇 | 위치 | 메모 |
|---|---|---|
| 라이더 시뮬레이터 키 | `pmart-rider-simulation/.env.local`(VITE_KAKAO_JS_KEY) | 지도 |
| 비밀 파일 폴더 | `PMART_SECRETS_DIR`(기본 `../pmart-backend/deploy/lan/.secrets`) | 읽는 파일 — mfc: `keycloak-claude-dev-password`·`keycloak-claude-mfc-wrk-password`·`keycloak-claude-mfc-sup(-bn/-cc/-mk/-sj)-password`·`keycloak-mfc-test-workers-password` / cdc: `keycloak-claude-cdc-sup-password`·`keycloak-cdc-test-workers-password` / rider: `rider-auth-signing-key.pem`·`rider-auth-signing-kid`·`keycloak-claude-mfc-wrk-password`·`keycloak-claude-dev-password` |

- ⚠ 위 값은 **LAN Keycloak 비밀번호·LAN rider-auth 서명 키**다. 로컬 Keycloak·rider-auth 는 계정·키가 따로라 옮겨도 맞지 않는다 → **로컬 시드 계정·로컬 키로 같은 이름의 파일을 만든 로컬 비밀 폴더**를 `PMART_SECRETS_DIR` 로 가리킨다(`docs/home-operation.md` §2·§4, 아직 구현 전).
- 라벨은 `PMART_LABELS_DIR`(기본 `../pmart-backend/deploy/lan/seed/labels`) — Git 에 있다.
- 시뮬레이터가 디스크에 쓰는 상태 파일은 없다(프론트 확인). 브라우저 localStorage 는 새로 시작하면 된다.

### 백엔드·계정 (PC1 백엔드 세션 답, 2026-11-28)
| 무엇 | 위치 | 메모 |
|---|---|---|
| 외부 키 원본 | `pmart-backend/deploy/lan/.secrets/` | **폴더째 옮기지 않는다** — 쓸 키만 골라 PC 6 키 폴더(`SECRETS_DIR`)로, 또는 로컬 전용 키를 새로 받는다. 목록: 토스·카카오(REST·JS·admin·rider admin)·카카오 모빌리티·네이버(customer·rider client secret)·octomo·Google(`google-oauth/` — rider installed client 등)·Firebase adminsdk JSON 2개(지금 쓰는 것은 pmart-123)·slack 웹훅(LAN 경보 — 로컬에는 필요 없음) |
| 백엔드 local 실행 키 | `pmart-backend/deploy/local/.env`(Git 밖) | S3_ACCESS_KEY·S3_SECRET_KEY(SeaweedFS 컨테이너) — 서비스 `-local.yml` 의 고정값(`pmart-local-s3`)과 같은 값을 넣는다. 기능별로 PMART_KAKAO_REST_API_KEY·PMART_TOSS_*(비면 그 기능만 꺼짐) |
| pmart-config clone | `pmart-backend/deploy/lan/.config-repo` | 백엔드 config-server local 은 git 이 아니라 파일을 읽는다(`PMART_CONFIG_LOCAL_DIR`, 기본 이 위치). 기본·-local 파일에는 `{cipher}` 가 없어 암호화 키가 필요 없다 |
| 원본 자료(큼, Git 밖) | `C:\development\pmart-project\p마트 상품\`(6.1GB 상품 seed zip), `상품데이터 보정\`(2.5GB 사진 보정), `홈편성\`(팝업·스플래시 이미지), `고객앱 ui\`(시안) | **상품 사진·seed zip 은 Git·공개 저장소·운영에 올리지 않는다(사용자 규칙).** PC 6 으로 복사할지는 사용자가 정한다 |
| product-data | 따로 git 저장소 | clone 하면 된다(PC 1 `C:\development\pmart-project\product-data`) |
| 참고 자료 | `pmart-backend/local-reference/`(29MB) | 시드는 쓰지 않는다 |
| 계정 | — | GitHub `code-and-pick` 읽기, Docker Hub **본인 계정** 개인 액세스 토큰(푸시할 때만 — §6. 각자 PC 에서 각자 계정으로 올린다 — 2026-12-01 사용자. PC 6 은 heeji4445) |

- **필요 없는 것**(LAN 전용 — `.secrets/PC1-only-data.md` 의 대부분): 설정 암호화 키·salt, config deploy key·webhook, 토큰 서명 키 3종, 사설 CA·인증서, LAN DB·Keycloak·Eureka·S3·Grafana 비밀번호, 서비스 간 인증 비밀(`service-clients/`), SSH 키(`~/.ssh/pmart_lan.pem`·config), `registry.env`, `customer-token`(옛 15분 토큰).
- **시드**: 데이터 파일은 모두 Git 안(`deploy/lan/seed` — seed-data.json·CSV·labels·seed-template-2026-11-24.json·wide-cells-2026-11-18.json, `docs/simulator/{cdc,mfc}/layout`). Git 밖은 **비밀번호 파일뿐**(Seed.java: keycloak-admin·seed-md·seed-approver·claude-dev, `*_test_workers.py`·`staff_auth.py`: 시험 계정) — 로컬 Keycloak 에 맞춰 새로 만든다. 인자로 받는 파일(apply_estimated_dimensions.py 의 barcodes·sources, cdc_stock.py `--skus-file`, category_sections_br94.py)은 사람이 넘긴다.
- **Seed.java 는 지금 안 돈다**(PC1 백엔드가 LAN Keycloak 에서 확인): 사용자 `seed-md`·`seed-approver` 를 짧은 아이디로 찾는데 Keycloak 아이디는 `seed-md@pmart.com`. 고칠지는 PC1 백엔드가 사용자에게 묻는다(백엔드 코드).
- 옮기지 않아도 되는 것: 빌드 볼륨·빌더·Gradle 캐시(PC 6 이 새로 만듦), 생성 파일, mfc·cdc 시뮬레이터(Git 밖 파일 없음), 백오피스 `*-dist`(LAN 배포 결과).

### PC 6 에 옮긴 것 (2026-11-28 PC1 백엔드가 scp 로 — 사용자 승인, sha256 이 PC 1 과 같음, 값은 남기지 않음)
PC 6 = `d603-14`, 192.168.0.217. 14개:
- **`C:\pmart-keys\`** — 로컬 환경 `SECRETS_DIR` 로 가리킨다(`runtime/.env` 에 `SECRETS_DIR=C:/pmart-keys`): toss-secret-key, toss-client-key, kakao-rest-api-key, kakao-mobility-rest-api-key, kakao-admin-key.txt, kakao-rider-admin-key.txt, octomo-api-key.txt, pmart-123-firebase-adminsdk-fbsvc-*.json(8개). pmart-42b37 Firebase 키는 옮기지 않음(사용자 "아니" — 지금 쓰지 않는 옛 키).
- **clone 의 같은 경로**(Git 무시 대상): `pmart-clients/apps/customer_app/.secrets/customer.env`, `pmart-clients/apps/customer_app/android/app/google-services.json`, `pmart-clients/apps/rider_app/android/app/google-services.json`, `pmart-clients/.secrets/rider.env`(PC 5 판), `pmart-rider-simulation/.env.local`(VITE_KAKAO_JS_KEY + KAKAO_MOBILITY_REST_KEY, PC 5 판과 같음).
  - 확인할 것: 프론트 세션은 라이더 앱 키를 `apps/rider_app/.secrets/rider.env` 로 안내했는데 옮긴 위치는 `pmart-clients/.secrets/rider.env` 다 — 라이더 앱 빌드가 어느 경로를 읽는지 PC 6 에서 본다.
- **`C:\Users\ds\.android\debug.keystore`** — 세 앱 서명(PC 1 과 같음 → 소셜 콘솔 그대로).
- 옮기지 않음: LAN 전용 비밀 전부.
- PC 6 SSH(22)는 PC 1 에서만 열려 있다(방화벽 규칙 `PMart SSH (LAN)`). 더 옮길 게 없으면 PC 6 에서 `Disable-NetFirewallRule -DisplayName 'PMart SSH (LAN)'`(pmart-backend `deploy/lan/README.md` "PC 6" 절). PC 1 `~/.ssh/config` 에 별칭 `pmart-pc6`.

### PC 6 으로 옮길 것 — 요약
- `pmart-clients/apps/customer_app/.secrets/customer.env`
- `pmart-clients/apps/customer_app/android/app/google-services.json`, `pmart-clients/apps/rider_app/android/app/google-services.json`
- `%USERPROFILE%\.android\debug.keystore`(소셜 로그인 서명 지문 — 복사하면 콘솔은 그대로)
- `pmart-rider-simulation/.env.local`
- 쓸 외부 키만(LAN `.secrets` 폴더째 아님), `pmart-backend/deploy/local/.env`(백엔드를 직접 돌릴 때)
- PC 5 에서: `apps/rider_app/.secrets/rider.env` 등(라이더·rider-backoffice·cdc 클라이언트 담당)
- 사용자 결정: 원본 자료(상품 seed zip·사진 등 8GB+)
- 새로 만들 것(옮기지 않음): 로컬 비밀 폴더(로컬 Keycloak 시험 계정 비밀번호 파일·로컬 rider-auth 서명 키) — `docs/home-operation.md` §2·§4

## 6. 빌드도 PC 6 에서 (2026-11-28 사용자 결정)
> "빌드도 PC6에서 하는게 낫겠다.. 그럼 빌드할때마다 pull 로 업데이트하고, 같은 아이디니까 바뀐 사항을 PC1 백엔드와 PC2 프론트 세션에서 보내올거야."

**빌드 PC 로 쓰기 위한 준비(한 번)**
- 메모리 32GB(빌드 하나 최대 11.6GB, 빌드 컨테이너 상한 14GB — 10GB 아래로 낮추지 않는다). 빌드 중에는 다른 컨테이너·무거운 프로그램을 끈다.
- 디스크: 빌더 약 2.5GB + Gradle 캐시·작업 볼륨(`pmh-gradle`·`pmh-work`, PC 1 에서 약 21GB) + 이미지(약 32GB). 여유 80GB 이상 권장.
<<<<<<< HEAD
- `pmart-native/.env`(Git 제외): `BACKEND_DIR=<pmart-backend 경로>`(예 `C:/development/pmart-project/pmart-backend`), 필요하면 `BACKEND_REF`·`CONFIG_REF`(기본 HEAD). `CONFIG_DIR` 기본은 `$BACKEND_DIR/deploy/lan/.config-repo`.
- Docker Hub 푸시: 비밀번호 대신 **개인 액세스 토큰**(hub.docker.com → Account settings → Personal access tokens → 설명 예 `pc6-pmart-native`, 권한 **Read & Write**, 만료는 짧게). PC 6 에서 `docker login -u heeji4445` → Password 에 토큰. 로그인은 Windows 자격 증명 관리자에 저장된다.
  - 토큰은 사용자가 직접 입력한다(Claude 세션에서는 `! docker login -u heeji4445`). Claude 세션·`.env`·문서·다른 세션 메시지에 넣지 않는다.
=======
- `pmart-native/.env`(Git 제외): `BACKEND_DIR=<pmart-backend 경로>`(예 `C:/development/pmart-project/pmart-backend`), 필요하면 `BACKEND_REF`·`CONFIG_REF`(기본 HEAD). `CONFIG_DIR` 기본은 `$BACKEND_DIR/deploy/lan/.config-repo`.
- Docker Hub 푸시: 비밀번호 대신 **개인 액세스 토큰**(hub.docker.com → Account settings → Personal access tokens → 설명 예 `pc6-pmart-native`, 권한 **Read & Write**, 만료는 짧게). 그 PC 에서 `docker login -u <본인 계정>`(PC 6 은 heeji4445) → Password 에 토큰. `pmart-native/.env` 에 `IMAGE_REGISTRY=docker.io/<본인 계정>`. 로그인은 Windows 자격 증명 관리자에 저장된다.
  - 토큰은 사용자가 직접 입력한다(Claude 세션에서는 `! docker login -u <본인 계정>`). Claude 세션·`.env`·문서·다른 세션 메시지에 넣지 않는다.
>>>>>>> fc7a3cf13d1200473955bee754052741639fdc84
  - 개인 토큰은 저장소를 고르지 못한다(계정의 모든 저장소에 쓸 수 있음) — `pmart-native-*` 에만 올리는 것은 `scripts/push.sh` 가 지킨다. PC 6 을 그만 쓰거나 새었다고 보이면 그 토큰만 Revoke.
  - 푸시는 사용자가 요청할 때만, `pmart-native-*` 저장소에만.
- 빌더 이미지(`pmh/builder:25`)는 `scripts/build-all.sh` 가 처음에 만든다. 첫 빌드는 Gradle 의존성을 새로 받아 PC 1 보다 오래 걸릴 수 있다.

**빌드할 때마다**
```bash
git -C ../pmart-backend pull && git -C ../pmart-backend/deploy/lan/.config-repo pull && git pull   # 원본 갱신
for r in pmart-clients pmart-mfc-simulation pmart-rider-simulation pmart-cdc-simulation; do git -C ../$r pull; done   # 시험할 때(웹·앱·시뮬레이터)
scripts/sync-runtime.sh          # 백엔드·config 커밋 고정 → runtime/versions.env, 실행 파일 복사
scripts/setup-workspace.sh       # 볼륨 안 복사본 + patches/apply-native.sh
PLAN=1 scripts/build-all.sh      # 다시 빌드할 앱 보기
scripts/build-all.sh             # 그 앱만 빌드(또는 scripts/native-build.sh <앱>) — AOT 는 local,home, 성공하면 runtime/images.env 의 그 앱 태그가 바뀐다
scripts/push.sh <앱>             # 사용자가 요청할 때만
git add runtime docs && git commit   # 푸시한 뒤에 images.env·versions.env 를 커밋(일지 함께) — 먼저 커밋하면 다른 PC 가 없는 태그를 받으려 한다
```
- 무엇을 다시 빌드할지: `PLAN=1 scripts/build-all.sh` 가 앱마다 판단한다(`scripts/common.sh` `needs_build`). PC1 백엔드·PC2 프론트 세션이 보내온 변경과 맞는지 본다.
- **태그는 앱마다**(`runtime/images.env`, 2026-11-28 사용자 결정 "B"). 새 태그 = `<백엔드 sha7>-c<config sha7>-n<빌드 입력 해시>`(JVM `-jvm`). 다시 빌드한 앱만 새 태그, 나머지는 예전 태그 그대로 — 백엔드가 서비스 하나만 바꾸면 그 서비스만 빌드한다. 같은 태그는 덮어쓰지 않는다(`push.sh` 는 건너뛴다).
- 처음 48개는 옛 형식 태그(`423e19f-cc55aaa9`, 빌드 입력을 모름)라 **PC 6 첫 빌드는 모두 다시 빌드**한다(home 프로필로 AOT 를 다시 하는 것이기도 하다).
- 확인(2026-11-28 PC 1, 빌드 없이 판단만): 백엔드 `f9f457f..cf1a1f8`(ai-assistant·approval·gateway·customer-assistant 변경 + 새 이벤트 계약 `ApplicationReceiptRecorded`)에서 47개 중 13개만 다시 빌드 — 그 이벤트를 쓰는 서비스(center-master·product·pricing 등) 포함.
- 받은 변경 알림·빌드 결과(시간·최대 메모리·실패)는 일지에 적는다.

## 7. 다음
- `docs/worklog/2026-11-28.md` 맨 아래 "PC 6 에서 이어 할 일".
- `docs/home-operation.md` — 시드·클라이언트·시뮬레이터 연결(초안).
