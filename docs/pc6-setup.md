# PC 6 기본 환경 세팅

> 상태: 2026-11-28 PC 1 에서 작성 — **PC 6 에서 아직 해 보지 않았다.** 해 보며 고치고 결과를 `docs/worklog/` 에 적는다.
> PC 6 = 사무실 LAN(192.168.0.x)에 연결된 적 없는 PC. LAN 설정·LAN 비밀(`deploy/lan/.secrets`) 없이 집 Native 환경(이 저장소)을 **빌드하고** 띄우고, 그 위에서 백엔드·클라이언트·시뮬레이터 작업을 한다.

## 1. 설치
| 도구 | 판(PC 1 기준) | 쓰는 곳 |
|---|---|---|
| Windows 11 + WSL2 + **Docker Desktop** | Docker Desktop 4.93 | 집 환경 전체. C: 가 작으면 설정 → Resources → Disk image location 을 D: 로(PC 1 은 `D:\DockerDesktop`, 이미지·볼륨 약 50GB+) |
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
mkdir -p /d/development/pmart-project && cd /d/development/pmart-project   # 위치는 자유
for r in pmart-native pmart-backend pmart-clients pmart-mfc-simulation pmart-rider-simulation pmart-cdc-simulation; do
  git clone https://github.com/code-and-pick/$r.git
done
# 백엔드를 local 로 직접 돌리거나 Native 를 빌드할 때: 설정 정본을 백엔드 안에(.gitignore 대상, PC 1 과 같은 구조)
git clone https://github.com/code-and-pick/pmart-config.git pmart-backend/deploy/lan/.config-repo
```
| 저장소 | 용도 |
|---|---|
| pmart-native | 집 환경 실행(이미지·compose·설정·문서·일지) — 꼭 필요 |
| pmart-backend | 백엔드 작업, 시드(`deploy/lan/seed`), Native 빌드 원본 |
| pmart-clients | 백오피스 웹 5개(`web/*`)·Flutter 앱(`apps/*`) |
| pmart-mfc-simulation · pmart-rider-simulation · pmart-cdc-simulation | 시뮬레이터 |
| pmart-config(백엔드 안 `deploy/lan/.config-repo`) | 설정 정본. 집 환경 실행만 하면 `runtime/fetch-config.sh` 가 따로 받아서 없어도 된다 |
| pmart-native-check | 받지 않는다(옛 검증 기록) |

`deploy/lan/.secrets`(LAN 비밀)는 **PC 6 에 가져오지 않는다.** 집에 필요한 키는 §5.

## 4. 집 환경 첫 실행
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

## 5. 키·비밀
- 외부 키(토스·카카오·카카오 모빌리티·octoverse·FCM 등)는 `runtime/.env` 또는 `SECRETS_DIR`(키 파일 폴더) — 목록은 `.env.example`. Git·저장소에 넣지 않는다.
- 비면 그 기능만 꺼진다(결제는 기본 자동 승인 `test-auto`).
- 고객·라이더는 **실제 소셜 계정**이 필요하다. 소셜 콘솔에 집 주소를 넣는 일은 사용자가 한다 — `docs/home-operation.md` §5.
- 시드·시뮬레이터용 집 비밀 폴더(직원 비밀번호 파일·집 rider-auth 서명키)는 아직 없다 — `docs/home-operation.md` §2·§4(초안).

## 6. 빌드도 PC 6 에서 (2026-11-28 사용자 결정)
> "빌드도 PC6에서 하는게 낫겠다.. 그럼 빌드할때마다 pull 로 업데이트하고, 같은 아이디니까 바뀐 사항을 PC1 백엔드와 PC2 프론트 세션에서 보내올거야."

**빌드 PC 로 쓰기 위한 준비(한 번)**
- 메모리 32GB(빌드 하나 최대 11.6GB, 빌드 컨테이너 상한 14GB — 10GB 아래로 낮추지 않는다). 빌드 중에는 다른 컨테이너·무거운 프로그램을 끈다.
- 디스크: 빌더 약 2.5GB + Gradle 캐시·작업 볼륨(`pmh-gradle`·`pmh-work`, PC 1 에서 약 21GB) + 이미지(약 32GB). 여유 80GB 이상 권장.
- `pmart-native/.env`(Git 제외): `BACKEND_DIR=<pmart-backend 경로>`(예 `D:/development/pmart-project/pmart-backend`), 필요하면 `BACKEND_REF`·`CONFIG_REF`(기본 HEAD). `CONFIG_DIR` 기본은 `$BACKEND_DIR/deploy/lan/.config-repo`.
- Docker Hub 푸시: `docker login` 을 **heeji4445** 계정으로(푸시 권한). 푸시는 사용자가 요청할 때만, `pmart-native-*` 저장소에만.
- 빌더 이미지(`pmh/builder:25`)는 `scripts/build-all.sh` 가 처음에 만든다. 첫 빌드는 Gradle 의존성을 새로 받아 PC 1 보다 오래 걸릴 수 있다.

**빌드할 때마다**
```bash
git -C ../pmart-backend pull && git -C ../pmart-backend/deploy/lan/.config-repo pull && git pull   # 원본 갱신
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
