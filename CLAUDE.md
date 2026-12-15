# CLAUDE.md — PMart 개인 저장소 (piaa1004/pmart)

PMart 팀 프로젝트(code-and-pick)의 저장소들을 폴더로 합친 **개인 저장소**(private, 2026-12-04~). 이 루트에서 모든 폴더를 함께 고친다.

> **새 세션은 먼저 `pmart-native/docs/handover/` 의 가장 최근 인수인계서를 읽는다**(지금: `2026-12-15-handoff.md` — 서버 반영 끝·실서버 앱 설치·녹화 직전. 그 앞 `2026-12-13-phone-check.md`, `2026-12-12-return-fixes.md`·`2026-12-12-return-deploy.md` — 그 앞 한 저장소 구조는 `2026-12-05-monorepo.md`). 그다음 `pmart-native/docs/worklog/` 최신 일지.

## 폴더
| 폴더 | 무엇 | 폴더 규칙 |
|---|---|---|
| `pmart-backend/` | 백엔드(Spring Boot 마이크로서비스) | `pmart-backend/CLAUDE.md`, `.claude/rules/` |
| `pmart-clients/` | 앱(고객·MFC PDA·라이더, Flutter) · 웹(백오피스 5종, React) | `pmart-clients/CLAUDE.md`, `.claude/rules/` |
| `pmart-config/` | config-server 설정 | — |
| `pmart-mfc-simulation/` · `pmart-rider-simulation/` · `pmart-cdc-simulation/` | 시뮬레이터 | 각 `CLAUDE.md` |
| `pmart-native/` | GCP VM 실행 · Native 이미지 빌드 · 서버 반영 도구(`ops/`·`scripts/`·`runtime/`·`launcher/`) · 작업 일지 · 인수인계 | `pmart-native/CLAUDE.md` |
| `pmart-all-docs/` | AI 상담(RAG) 문서 원본 — 색인은 `pmart-native/launcher/8-rag-docs.sh` | — |
| `pmart-native-check/` | Native 검증(팀 저장소 2026-11 실측 기록, 2026-12-07 추가) | — |

- 폴더 CLAUDE.md 의 개발 규칙(서비스 경계·계약·시험·비밀값 등)은 그대로 따른다. **팀 시절 규칙(PC 나누기·포크 PR·다른 폴더 읽기 전용)은 2026-12-05 에 없앴다** — 남아 있는 것이 보이면 이 파일이 우선한다.
- 백엔드 계약(`pmart-backend/contracts/`)을 바꾸면 쓰는 앱·웹·시뮬레이터도 같은 작업에서 맞춘다.

## Git
- 반영 대상은 **`piaa1004/pmart` main** 하나. 팀(code-and-pick) 저장소에는 푸시·PR 하지 않는다. 팀 변경을 받을 때만 `pmart-native/ops/upstream-pull.sh <폴더>`(git subtree pull).
- 커밋은 해도 되지만 **푸시는 사용자가 시킬 때만**. 푸시 전에 비밀값 검사를 따로 한다(`docker run zricethezav/gitleaks … git /repo --redact --log-opts=<origin/main..HEAD>`).
- 커밋하지 않는 것: `pmart-clients/contracts.lock`(로컬 수정), `pmart-native/colab/`. 비밀값(`.pmart-vault/`·`.env`·토큰·키)은 Git·채팅·문서·명령 인자에 넣지 않는다.
- 검사: GitHub Actions CI 는 2026-12-12 에 뺐다(푸시 이벤트가 안 생겨 자동 실행이 안 되고, 실패 배지가 공개로 보여서). 푸시 전에 노트북에서 `pmart-check` 스킬로 웹 5종+공용(타입 생성·typecheck·lint·vitest)과 백엔드(spotless·단위 시험)를 돌린다. 통합 시험(Testcontainers)·이미지 빌드·배포는 하지 않는다.
- 작업 일지: `pmart-native/docs/worklog/YYYY-MM-DD.md`(규칙 `pmart-native/docs/worklog/README.md`) — 커밋할 때 같은 커밋에. 폴더별 `docs/worklog/` 는 예전 팀 기록.
- 이 저장소는 code-and-pick 에서 아무것도 불러오지 않는다(그림·파일은 저장소 안에, 루트에 새 폴더를 만들지 않는다). 큰 파일은 둘 곳을 먼저 묻는다.

## 서버(VM) 반영
VM 은 GitHub 코드가 아니라 Docker Hub `piaa73` 이미지로 돈다. 고친 것마다 반영 순서가 다르다 — 자세히 인수인계서 §9, `pmart-native/README.md`, `pmart-native/docs/vm-setup.md`.
- 백엔드: `pmart-native/runtime/versions.env` 고정 커밋 갱신 → `PLAN=1 scripts/build-all.sh` → 빌드 VM(비용 — 가격 먼저 알리고 승인) → push(요청 때만) → VM 에 바뀐 파일만 tar 로 올리고 그 앱만 다시 켬.
- 백오피스 웹·시뮬레이터: 노트북 docker 로 `scripts/web-build.sh`·`sim-build.sh` → push → VM `launcher/7-web.sh`·`7-sim.sh`.
- 앱(고객·MFC PDA·라이더): 폰 설치 — 노트북 APK 빌드, `pmart-native/ops/app.sh`.
- VM 은 쓸 때만 켜고(`ops/run-vm.sh start/stop`), 컨테이너는 `down` 만(`down -v` 금지). 안내는 도메인 `pmart-seo.duckdns.org`(Tailscale) — localhost·SSH 터널로 안내하지 않는다.

## 작업 방식
- 서브에이전트(Agent·Workflow·fork)를 쓰지 않는다. 명령은 포그라운드 10분 안. 사용자가 끊으면 멈추고 기다린다.
- 무거운 작업(gradle·flutter test·docker 빌드) 전에 노트북 남은 메모리를 본다(4GB 아래면 미루고 알림).
- 실행하지 않은 시험·빌드·배포를 했다고 보고하지 않는다.
