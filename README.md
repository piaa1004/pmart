# pmart-native

PMart 백엔드를 **집 PC 1대(32GB)** 에서 기능별로 골라 띄우는 환경. 서비스는 GraalVM **Native 이미지**(기본 musl 정적 + `FROM scratch`, 정적이 안 되는 앱만 glibc + Distroless cc)로 돌린다. OR-Tools 서비스 2개만 JVM(ADR-0053).
설계·결정: [`docs/compose-profiles.md`](docs/compose-profiles.md), 기획: [`docs/pmart-home-native.md`](docs/pmart-home-native.md). 빌드·실행 방식은 `../pmart-native-check`(2026-11-06 실측)에서 가져왔다.

> 상태(2026-11-28): 이미지 48개(Native 46 + JVM 2)를 PC 1 에서 빌드했고, profile 9개(`all` 제외)를 띄워 앱이 모두 UP 인 것을 확인했다(가장 큰 delivery 약 8.7GiB, checkout 약 5.5GiB — [`docs/compose-profiles.md` §0](docs/compose-profiles.md)). 헬스까지만 봤고 업무 흐름은 아직 시험하지 않았다. **Docker Hub `heeji4445/pmart-native-*:423e19f-cc55aaa9` 에 48개를 올렸다**(2026-11-28, 공개 저장소 — 로그인 없이 받을 수 있다).

## 팀원 PC — 받아서 실행
준비: Docker Desktop + WSL2, Git Bash, pmart-config 읽기 권한. Docker VM 메모리 10GB 이상 권장(`.wslconfig`).
```bash
cd runtime
./fetch-config.sh                       # versions.env 의 CONFIG_SHA 로 pmart-config 받기
cp .env.example .env                    # 키는 있는 것만(없으면 그 기능만 안 됨)
docker login                            # 익명 pull 횟수 제한 피하기(ADR-0012)
COMPOSE_PROFILES=checkout ./up.sh up -d # profile 은 runtime/profiles.txt
./check-apps.sh                         # 상태·헬스·기동 시간
COMPOSE_PROFILES=checkout ./up.sh down  # 중지(데이터 유지, 지우려면 down -v)
```
- 게이트웨이 `http://localhost:18080`, zipkin `http://localhost:19411`(observability).
- profile: `setup` `shop` `checkout`(주문·결제·취소) `delivery` `mfc` `cdc` `backoffice` `search` `ai` `observability` `all`. 여러 개는 `COMPOSE_PROFILES=checkout,search`.
- 직원 토큰은 Keycloak 대신 employee-auth `local` 의 `POST http://localhost:8511/api/v1/internal/dev-tokens`(같은 netns 안에서).

## 빌드 PC (지금은 PC 1 만)
```bash
cp .env.example .env                    # BACKEND_DIR·BACKEND_REF·CONFIG_REF
scripts/sync-runtime.sh                 # 커밋 고정 → runtime/versions.env + 실행 파일 복사(원본은 읽기만)
scripts/setup-workspace.sh              # Docker 볼륨에 복사본 + Native 설정(patches/apply-native.sh)
# ↓ 빌드 하나 최대 11.6GB · 앱당 3.5~6분(check 실측). 다른 컨테이너·무거운 프로그램은 사용자가 먼저 끈다
scripts/build-all.sh [앱 ...]           # 빌더 → config-server → 나머지(OR-Tools 는 JVM). 결과 logs/summary.txt
scripts/push.sh [앱 ...]                # docker.io/heeji4445/pmart-native-<app>:<sha7>-c<config sha7> (요청할 때만)
git add runtime && git commit           # versions.env·복사 파일을 커밋해야 팀원이 같은 버전을 쓴다
```
- 원본 백엔드·pmart-config 는 읽기만 한다. 복사본은 볼륨 `pmh-work` 안에 있고 `git remote` 가 없다.
- Native 에 필요한 변경(복사본에만): Native Build Tools 플러그인·AOT 인자(`local` + config-server), `@RefreshScope` 제거(실행 중 설정 갱신 대신 재시작).
- 이미지 저장소는 `pmart-native-*` 만 쓴다. LAN 저장소 `pmart-<app>` 에는 올리지 않는다.
