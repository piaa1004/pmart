# PC 6 기본 환경 세팅

> 상태: 2026-11-28 PC 1 에서 작성 — **PC 6 에서 아직 해 보지 않았다.** 해 보며 고치고 결과를 `docs/worklog/` 에 적는다.
> PC 6 = 사무실 LAN(192.168.0.x)에 연결된 적 없는 PC. LAN 설정·LAN 비밀(`deploy/lan/.secrets`) 없이 집 Native 환경(이 저장소)을 띄우고 그 위에서 백엔드·클라이언트·시뮬레이터 작업을 한다.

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

## 6. 빌드는 어디서 — 제안: PC 1 빌드 → Docker Hub → PC 6 시험 (결정 대기)
2026-11-28 사용자 제안. 원래 설계(CLAUDE.md "PC 1 이 빌드·푸시, 팀원은 받아서 실행")와 같다.
- PC 1: 다시 빌드(`scripts/native-build.sh <앱>`, AOT `local,home`) → `scripts/push.sh <앱>`. 빌더·Gradle 캐시·작업 볼륨이 이미 PC 1 에 있다.
- PC 6: `git pull`(versions.env·config-home) → `./up.sh pull` → `up -d` → 시험. 빌드 도구·빌드 메모리가 필요 없다.
- 바꿀 것(제안): **태그에 pmart-native 커밋을 넣는다.** 지금 태그는 `<백엔드 sha7>-c<config sha7>` 뿐이라 config-home·패치만 바꿔 다시 빌드하면 같은 태그가 된다 — `push.sh` 는 같은 태그가 있으면 건너뛰고(고의, 태그를 덮어쓰지 않음), 덮어쓰면 다른 PC 가 쓰던 이미지가 바뀐다.
- 주고받기: PC 6 에서 "어느 앱을 무엇 때문에 다시 빌드" → PC 1 세션(또는 사용자)이 빌드·푸시 → 새 태그가 든 커밋을 push → PC 6 이 pull. 요청·결과는 양쪽 일지에.
- PC 1 조건: 빌드 하나 최대 11.6GB — 빌드 전 여유 메모리 확인(4GB 아래면 미룸), pmart-lan 등은 사용자가 내린다.
- PC 6 에서 빌드까지 하려면: 메모리 32GB, `.env` 의 `BACKEND_DIR`, `scripts/sync-runtime.sh`·`setup-workspace.sh`, 빌더 이미지는 `build-all.sh` 가 처음에 만든다(약 2.5GB) — README "빌드 PC".

## 7. 다음
- `docs/worklog/2026-11-28.md` 맨 아래 "PC 6 에서 이어 할 일".
- `docs/home-operation.md` — 시드·클라이언트·시뮬레이터 연결(초안).
