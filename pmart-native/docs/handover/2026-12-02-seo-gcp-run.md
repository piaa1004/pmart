# 인수인계 2026-12-02 — 노트북 seo(16GB) · GCP 에서 만든 Native 이미지(piaa73) · 42GB GCP VM 용 compose 다시 쓰기

다음 세션은 이 문서 → `docs/worklog/2026-12-02.md`(맨 아래 "GCP 빌드 VM" 절) → `launcher/README.md`·`launcher/app-connect.md` 순서로 읽는다.
수치는 실측이고, 추정이면 그렇게 적었다. 시각은 따로 적지 않으면 **UTC**(GCP VM 시계·세션 기록 기준, 한국 = +9시간).

## 이 문서의 목적 — 다음 세션이 할 일
> **포크한 저장소(`piaa1004/pmart-native`) 폴더에서, 메모리 42GB 짜리 GCP VM 에서 실행할 Docker Compose 파일들을 profile(묶음)별로 다시 작성한다.**
> (사용자 2026-12-02: "pmart 프로젝트 포크해서 내 계정에 푸시해야해. GCP VM 42기가에서 돌릴 수 있게", "목적이 포크한 폴더에서 42기가바이트짜리 gcp VM 에서 실행될 도커 컴포즈 파일들을 프로파일별로 재작성하는 것")

- 이미지는 이미 다 있다: 백엔드 53개 + web·sim 4개 = **Docker Hub `piaa73`(공개)**. 다시 빌드하지 않는다(빌드 기록은 아래 "Native 이미지 빌드 기록").
- 지금 `runtime/compose.*.yml` 은 **팀원 노트북(Windows, Docker 8~16GB)** 기준으로 만든 것이다 → 42GB Linux VM 에 맞게 묶음별로 다시 쓴다. 자세한 출발점·바꿀 후보·정할 것은 맨 아래 **"다음 일: 42GB GCP VM 용 compose 다시 쓰기"**.
- 결과물(piaa73 태그·VM 용 compose)은 **사용자 개인 계정 전용** — fork 에만 두고, 팀 저장소(code-and-pick) main·PR 에는 넣지 않는다.
- 아직 **아무것도 시작하지 않았다**. VM 도 없다(빌드 VM 은 삭제, GCP 에 VM 0대).
- **진행(2026-12-02, 이 fork main)**: 사용자 결정 — fork main 에 바로 / 생성기를 고쳐서 / 묶음 12개 그대로. `gen-compose.sh` 가 **`runtime/compose.vm.<묶음>.yml` 16개**를 같이 만든다(`config -q` 16/16). VM 에서 켜는 절차는 **`docs/gcp-vm-run.md`**. VM 에서 켜 보는 것은 아직.

## 지금 상태 한 줄
이 PC 는 **노트북 `seo`(메모리 16GB, 드라이브 C: 하나)** 다. Native 이미지 53개를 GCP VM 에서 빌드해 Docker Hub `piaa73` 에 올렸고 VM 은 백업 후 삭제했다. 노트북에서 직접 켜기엔 메모리가 빠듯해서(Docker 상한 8GB) GCP VM(42GB)에서 돌리기로 했다.

## 사용자 규칙(이번 세션들에서 받은 것)
- 이미지·태그는 **"내 계정에만"**: 저장소 `runtime/images.env`(팀 기본 heeji4445 태그)를 piaa73 으로 커밋하지 않는다. 팀 저장소(code-and-pick)로 가는 PR 에도 넣지 않는다.
- GCP VM 은 **할 일이 없거나 사용자 답을 기다릴 때는 먼저 끄고** 묻는다. 시작한 작업은 "계속할까요?" 묻지 않고 끝까지 하고, 끝나면 끈다(메모리 `gcp-vm-idle-stop`). 꺼진 VM 도 디스크 요금이 나가서, 오래 안 쓰면 사용자 결정으로 삭제한다.
- VM 을 만들기 직전에 시간당 가격을 조회해 사용자에게 알리고 확인받는다. 무료 체험 크레딧이 결제 계정에 **없다** — 유료로 나간다.
- `git push` 는 사용자가 시킬 때만. 이 PC 의 GitHub 계정(piaa1004)은 code-and-pick/pmart-native 에 쓰기 권한이 없다(TRIAGE) → **fork `piaa1004/pmart-native`(비공개) + PR** 로 한다.
- 명령은 포그라운드로, 도구 한 번 10분 한도 안에서 나눠 돌린다(CLAUDE.md).
- 비밀값(토큰·키·Vault 열쇠·`.env`)은 Git·대화·문서에 넣지 않는다. 파일 위치만 적는다. Google 계정 메일·결제 계정 ID 도 문서에 적지 않았다.

## 비밀·설정 파일 위치(값은 보지도 출력하지도 않는다)
| 파일 | 내용 |
|---|---|
| `C:\Users\piaam\.pmart-cloud\dockerhub-token\pmart-token.txt` | Docker Hub piaa73 토큰(`docker login -u piaa73 --password-stdin`) |
| `C:\Users\piaam\.pmart-cloud\github-token.txt` | GitHub piaa1004 토큰(fine-grained, owner code-and-pick — 조직 승인 대기였음) |
| `C:\Users\piaam\.pmart-cloud\images.piaa73.env` | piaa73 백엔드 태그 53줄(VM 빌드 결과) |
| `C:\pmart-keys\` | 외부 키 폴더(Toss·Kakao·FCM 등) — `SECRETS_DIR` |
| `runtime/.env`(Git 제외) | `IMAGE_REGISTRY=docker.io/piaa73`, `SECRETS_DIR=C:/pmart-keys` |
| `C:\Users\piaam\pmart-vm-backup\` | 지운 빌드 VM 의 Gradle·작업 볼륨 백업(6.4GB, `README.md` 에 되살리는 법) — 다시 빌드할 때만 |

GitHub CLI(`C:\Program Files\GitHub CLI\gh.exe`, 2.106.0)는 piaa1004 로 로그인돼 있다. git 전체 자격 설정은 바꾸지 않았다 — fork 에 push 할 때만
`git -c credential.helper= -c "credential.helper=!'<gh 경로>' auth git-credential" push fork <브랜치>`.
이 저장소의 remote: `origin` = code-and-pick/pmart-native, `fork` = piaa1004/pmart-native.

## 작업 사본 상태(커밋 안 됨 — 커밋 전에 나눌 것)
| 파일 | 어디로 |
|---|---|
| `runtime/up.sh` — `.env` 의 `IMAGE_REGISTRY` 를 읽게 고침(전에는 셸에서 heeji4445 로 export 해 `.env` 값이 무시됨 → piaa73 태그를 heeji4445 에서 찾다 not found) | **팀에도 필요** → main·PR |
| `runtime/.env.example` — `IMAGE_REGISTRY` 안내 줄 | main·PR |
| `launcher/app-connect.md` — Flutter 는 Dart 3.13.4 이상 필요(아래 "앱") | main·PR(팀 기준 3.47.5 로 맞추라고 적음) |
| `docs/worklog/2026-12-02.md` — 오늘 항목들 | main·PR |
| `docs/handover/2026-12-02-seo-gcp-run.md`(이 문서), `docs/handover/2026-12-02-gcp-scripts/`(VM 스크립트·gcloud 명령 기록) | main·PR(계정 이름 piaa73·piaa1004 가 들어 있음 — 팀 PR 에 넣을지 사용자에게 확인) |
| `runtime/images.env`(piaa73 53줄 + web·sim 4줄), `runtime/compose.*.yml` 12개(노트북용으로 다시 만든 것) | **내 계정 전용** — main 에 넣지 않는다. fork 의 작업 브랜치에서 VM 용으로 다시 쓴다 |
| `runtime/pmart-config/`(Git 제외, `fetch-config.sh` 로 받음, CONFIG_SHA 7fb2c63) | VM 으로 scp |

PR **code-and-pick/pmart-native#1**(브랜치 `fix/gcp-build-c-drive`, .sh 실행 권한·vault 폴더 권한·D:→C:)은 열려 있고 병합 전이다.

---

## Native 이미지 빌드 기록(GCP, 2026-12-01~02 전부)

### 왜·무엇을
- 사용자(2026-12-01): "16GB 노트북은 GCP 48GB VM 에서 빌드". Native 빌드 하나가 최대 11.6GB 라 16GB 노트북에서는 못 한다(CLAUDE.md). pmart-native 에는 GCP 설정이 따로 없었다 — 이번이 처음.
- 기준: 백엔드 **`4b03ac0`**(`4b03ac0e8`), config **`7fb2c63`**, pmart-native 당시 main. 태그 형식 `4b03ac0-c7fb2c63-n<해시>`(Native), `4b03ac0-c7fb2c63-jvm`(JVM).
- 대상: `FORCE=1 PLAN=1 scripts/build-all.sh` = **53개**(Native 51 + OR-Tools JVM 2: mfc-capacity·delivery-dispatch, RAG 4개 hybrid-query·embedding·chunking·integration 포함). piaa73 에 처음 올리므로 전부 새로 빌드(사용자 "원래 새로 빌드해야돼").
- 올린 곳: `docker.io/piaa73/pmart-native-<service>`(사용자 본인 Docker Hub 계정, 공개).

### GCP 자원
| 항목 | 값 |
|---|---|
| 프로젝트 | `pmart-123`(이름 Pmart). 사용자가 콘솔에서 결제 연결·Compute Engine API 사용을 켬(처음 확인 때는 결제 미연결·API 꺼짐) |
| 결제 | 선불 40,000원 뒤 무료 체험을 기대했으나 크레딧이 결제 계정에 보이지 않음 — 유료로 나감. 사용 금액은 기록 없음(gcloud 로는 못 봄, 콘솔 "결제 → 보고서"에서 확인) |
| 리전·영역 | 서울 `asia-northeast3` / `asia-northeast3-a` |
| VM 이름 | `pmart-builder`(지금은 삭제됨) |
| OS·디스크 | Ubuntu 24.04 LTS amd64(`ubuntu-2404-lts-amd64`), 부팅 디스크 200GB `pd-balanced` |
| 과금 방식 | **Spot**(`--instance-termination-action=STOP` — 회수되면 정지) |
| 할당량(실측) | `CPUS_ALL_REGIONS` 32, 서울 `E2_CPUS` 24. 처음 추천한 `n2-highmem-6` 은 서울에 없는 타입이었다 |
| VM 사용자 | `SEO`(gcloud 가 Windows 사용자 이름으로 만듦), 홈 `/home/SEO` |
| 방화벽 | 기본(SSH 만). 포트를 따로 열지 않았다 |

### VM 사양 바뀐 순서
| 기간(UTC) | 머신 타입 | 바꾼 이유 | 실측 |
|---|---|---|---|
| 12-01 14:09 ~ 15:51 | `e2-custom-8-49152`(8 vCPU·48GB) | 처음 만든 것 | config-server 595s, auth 553s — PC 6(약 250s)의 약 2.2배, 도구 한 번(10분)에 겨우 들어감 |
| 12-01 15:51 ~ 12-02 02:20 | `n2-custom-16-49152`(16 vCPU·48GB) | 사용자 "더 빠른 VM 으로" | Native 135~332s, 앱 하나(빌드+push) 약 4~6분 |
| 12-02 02:20 ~ 03:45(삭제) | `e2-custom-16-32768`(16 vCPU·32GB) | 사용자 "가격 저렴한 걸로 VM 바꾸고 빌드해"(남은 4개) | 180~272s, Peak RSS 최대 11.0GB — 32GB 로도 충분 |

사양을 바꿀 때는 정지 → `set-machine-type` → 시작(아래 gcloud 기록). 정지·시작하면 외부 IP 가 바뀐다(예 → 34.22.107.105) → ssh 에 `--strict-host-key-checking=no`.

### 시간 순서(UTC)
| 시각 | 한 일 |
|---|---|
| 12-01 05:41 | 노트북에서 gcloud 확인: Google Cloud SDK 594.0.1, 기본 프로젝트 pmart-123, 결제 계정 3개 모두 닫힘·프로젝트 결제 미연결, Compute API 꺼짐 |
| 13:55 | (사용자가 결제·API 켬) 다시 확인 → 할당량·머신 타입 조회 |
| 14:09 | VM 만들기(e2-custom-8-49152, Spot, 200GB) → ssh 로 nproc 8·47GiB·`/` 193G·x86_64 확인 |
| 14:25~14:36 | VM 준비(`vm-setup.sh`) — apt 가 `security.ubuntu.com` 에서 멈춤 → 정리(`vm-fix.sh`), security 주소를 GCE 서울 미러로, apt 대기 15초 → Docker 29.10.1·Compose v5.8.1·git 2.43·Python 3.12·zip·unzip·wget |
| 14:44 | VM 에서 Docker Hub 로그인(piaa73 — 토큰 파일을 scp → `--password-stdin` → 바로 지움) |
| 14:59~15:00 | GitHub 토큰으로 clone 시도(`vm-git.sh`) → 비공개 저장소 404(토큰이 조직 승인 대기) → 확인(`vm-ghcheck.sh`) |
| 15:05 | 대신 노트북에서 `git bundle`(native 3.4MB·backend 46MB·config 0.5MB) → scp → VM 에서 clone(`vm-bundle.sh`), origin 은 GitHub 주소로 |
| 15:06 | `sync-runtime.sh`(JVM 2개, ES 색인 products-v12 등) → `setup-workspace.sh`(apply-native 14 files) → `PLAN` 53개 |
| 15:12 | VM 의 `images.env`(heeji4445 태그)를 `images.env.heeji4445` 로 백업하고 비움 → 빌더 이미지 `pmh/builder:25` 108초 |
| 15:14~15:40 | config-server(실행 권한·vault 폴더 권한 문제 고치고 595s), auth-service 553s |
| 15:50 | push config-server·auth |
| 15:51 | 정지 → n2-custom-16-49152 → 시작. 이때부터 `PUSH=1 bash vm-build.sh <앱>` 로 앱 하나씩 빌드+push(사용자 "빌드할 때마다 바로") |
| 15:52~18:00 | api-gateway ~ claim-service(20개) |
| 18:00~22:55 | **VM 을 켜 둔 채 약 5시간 놀림**(도구 호출이 거절된 뒤 답을 기다림). 사용자 "아무 일 안 하고 있을 거면 VM을 껐어야지" → 기다릴 땐 먼저 끄기로 |
| 22:55~12-02 00:49 | audit-service ~ cdc-inbound-service(17개) |
| 00:48 | 사용자 "중단해" → "지금 빌드가 끝나면 스스로 shutdown" 걸어 둠(`vm-autostop.sh` — 처음 건 것은 대기 명령이 자기 자신을 잡아 안 끝나는 실수, `[.]` 패턴으로 다시) |
| 00:52 | 정지(TERMINATED). 38개 push 확인, cdc-inbound 는 빌드만 되고 push 전 |
| 01:01 | 결제 계정·프로젝트 연결 다시 조회(크레딧은 gcloud 로 안 보임) |
| 01:30 | 사용자 "그냥 계속 빌드 마저해" → 시작(IP 바뀜), cdc-inbound push, cdc-outbound ~ chunking(10개) |
| 02:13 | 사용자 "멈추고 VM도 멈춰" → 정지. 49개 완료 |
| 02:19 | 시작 → integration 빌드 시작 → 사용자가 사양 변경을 원해 곧바로 정지 → e2-custom-16-32768 → 시작 |
| 02:20~02:40 | integration·ai-assistant·customer-assistant·mail-provisioner |
| 02:40 | 53개 확인(`vm-verify.sh` — `push.sh` 로 모두 "이미 있음"), VM 의 `images.env` 를 노트북으로 scp(→ `.pmart-cloud\images.piaa73.env`) |
| 02:46 | 정지 |
| 03:04 | (gh) fork `piaa1004/pmart-native` 만듦 |
| 03:10~03:19 | 디스크 사용량 확인(`vm-du.sh`·`vm-vols.sh`): 200GB 중 67GB(이미지 23GB — 모두 Docker Hub 에 있음, 빌드 캐시 35GB, 볼륨 16.8GB) → 사용자 선택 "노트북에 내려받고 삭제" → 볼륨 2개를 `vm-pack.sh` 로 묶음 |
| 03:21~03:45 | 노트북으로 받기(gcloud scp 약 4.3MB/s, 동시에 받아도 합계 약 5MB/s). PowerShell `Start-Job` 이 호출 끝나며 같이 끊김 → VM 에서 `tail -c` 로 나머지만 잘라 받아 이어 붙임. SHA256 4개 OK |
| 03:45 | VM·디스크 삭제(`--delete-disks=all`) → 남은 VM·디스크·고정 IP·스냅샷 0 |
| 06:23 | 다시 확인: VM 0대 |

### 앱별 결과(VM 의 `logs/summary.txt`, 실측 — 실패 0)
A = e2-custom-8-49152, B = n2-custom-16-49152, C = e2-custom-16-32768. 형태: scratch = musl 정적 + scratch, distroless = 동적 + Distroless cc.

| # | 끝난 시각(UTC) | 앱 | VM | 빌드 | 형태 | 바이너리 | Peak RSS |
|---|---|---|---|---|---|---|---|
| 1 | 12-01 15:25 | config-server | A | 595s(Gradle 의존성 받기 포함) | scratch | 205MB | 6.89GB |
| 2 | 15:40 | auth-service | A | 553s | scratch | 251MB | 8.61GB |
| 3 | 15:57 | api-gateway | B | 260s | scratch | 249MB | 8.72GB |
| 4 | 16:03 | center-master-service | B | 275s | scratch | 249MB | 11.21GB |
| 5 | 16:09 | approval-service | B | 271s | scratch | 250MB | 10.75GB |
| 6 | 16:13 | backoffice-bff | B | 206s | scratch | 185MB | 7.23GB |
| 7 | 16:19 | product-service | B | 271s | scratch | 251MB | 9.23GB |
| 8 | 16:25 | product-content-service | B | 293s | distroless | 268MB | 11.23GB |
| 9 | 16:31 | pricing-service | B | 270s | scratch | 250MB | 11.03GB |
| 10 | 16:36 | promotion-service | B | 271s | scratch | 251MB | 10.71GB |
| 11 | 16:42 | storefront-service | B | 289s | distroless | 268MB | 11.01GB |
| 12 | 16:48 | delivery-serviceability-service | B | 270s | scratch | 250MB | 10.90GB |
| 13 | 16:55 | mfc-inventory-service | B | 287s | scratch | 260MB | 11.04GB |
| 14 | 17:00 | mfc-inbound-service | B | 282s | scratch | 254MB | 11.02GB |
| 15 | 17:06 | cdc-inventory-service | B | 278s | scratch | 254MB | 11.14GB |
| 16 | 17:12 | customer-service | B | 293s | scratch | 269MB | 11.39GB |
| 17 | 17:18 | cart-service | B | 272s | scratch | 250MB | 11.29GB |
| 18 | 17:29 | review-service | B | 291s | distroless | 267MB | 11.38GB |
| 19 | 17:40 | order-service | B | 282s | scratch | 253MB | 11.34GB |
| 20 | 17:46 | order-orchestration-service | B | 276s | scratch | 251MB | 11.11GB |
| 21 | 17:51 | payment-service | B | 275s | scratch | 250MB | 10.91GB |
| 22 | 18:00 | claim-service | B | 278s | scratch | 252MB | 11.56GB |
| 23 | 23:01 | audit-service | B | 268s | scratch | 248MB | 10.81GB |
| 24 | 23:07 | notification-service | B | 275s | scratch | 250MB | 10.99GB |
| 25 | 23:11 | fulfillment-routing-service | B | 204s | scratch | 186MB | 7.33GB |
| 26 | 23:17 | mfc-fulfillment-service | B | 288s | scratch | 255MB | 11.07GB |
| 27 | 23:20 | mfc-capacity-service | B | JVM(Jib) 1~2분 | JVM | — | — |
| 28 | 23:34 | delivery-capacity-service | B | 273s | scratch | 249MB | 11.10GB |
| 29 | 23:40 | rider-auth-service | B | 276s | scratch | 250MB | 10.77GB |
| 30 | 23:46 | rider-service | B | 300s | scratch | 268MB | 11.27GB |
| 31 | 23:48 | delivery-dispatch-service | B | JVM(Jib) 1~2분 | JVM | — | — |
| 32 | 23:54 | delivery-execution-service | B | 310s | scratch | 271MB | 10.65GB |
| 33 | 12-02 00:01 | delivery-tracking-service | B | 332s | scratch | 292MB | **12.15GB(최대)** |
| 34 | 00:07 | employee-auth-service | B | 278s | scratch | 251MB | 9.33GB |
| 35 | 00:13 | hr-service | B | 276s | scratch | 250MB | 9.75GB |
| 36 | 00:19 | mfc-location-service | B | 272s | scratch | 249MB | 10.95GB |
| 37 | 00:38 | mfc-quality-service | B | 295s | scratch | 267MB | 11.57GB |
| 38 | 00:43 | cdc-location-service | B | 275s | scratch | 250MB | 10.87GB |
| 39 | 00:49 | cdc-inbound-service | B | 276s(push 는 01:31) | scratch | 248MB | 11.05GB |
| 40 | 01:36 | cdc-outbound-service | B | 205s | scratch | 255MB | 9.60GB |
| 41 | 01:40 | cdc-quality-service | B | 184s | scratch | 251MB | 10.92GB |
| 42 | 01:44 | fleet-service | B | 185s | scratch | 248MB | 11.22GB |
| 43 | 01:48 | transport-planning-service | B | 187s | scratch | 249MB | 11.07GB |
| 44 | 01:53 | transport-execution-service | B | 221s | scratch | 250MB | 11.26GB |
| 45 | 01:57 | case-service | B | 206s | scratch | 270MB | 11.24GB |
| 46 | 02:01 | search-service | B | 189s | scratch | 250MB | 10.62GB |
| 47 | 02:05 | hybrid-query-service | B | 188s | scratch | 249MB | 11.00GB |
| 48 | 02:10 | embedding-service | B | 182s | scratch | 245MB | 10.60GB |
| 49 | 02:13 | chunking-service | B | 135s | scratch | 179MB | 6.89GB |
| 50 | 02:25 | integration-service | C | 206s | scratch | 179MB | 6.82GB |
| 51 | 02:30 | ai-assistant-service | C | 258s | scratch | 255MB | 10.77GB |
| 52 | 02:36 | customer-assistant-service | C | 272s | scratch | 255MB | 11.01GB |
| 53 | 02:40 | mail-provisioner | C | 180s | scratch | 178MB | 6.75GB |

- 합계: Native 51(scratch 48·distroless 3) + JVM 2. 전체 태그는 `C:\Users\piaam\.pmart-cloud\images.piaa73.env`.
- 정정: 일지 "integration 은 중단된 호출 때(n2) 이미 빌드돼 push 만"은 틀렸다 — 세션 기록상 n2 에서 시작한 빌드는 정지로 끊겼고, **C(e2-custom-16-32768)에서 다시 빌드(206s)·push** 했다(일지도 고침).
- web·sim 4개(`web` `f8b244c-b4b03ac0`, `sim-mfc` `c38ae86`, `sim-cdc` `999ecf4`, `sim-rider` `dd1eec7`)는 **빌드하지 않고** heeji4445 에서 받아 같은 태그로 piaa73 에 다시 올림(노트북에서 docker pull·tag·push). `docker manifest inspect` 4/4.

### 빌드 중 겪은 것과 고친 것
1. **`.sh` 실행 권한**: 44개 중 41개가 Git 에 100644(Windows 에서 커밋) → Linux 에서 `native-build.sh: Permission denied`. VM 은 `vm-chmod.sh`, 저장소는 `git update-index --chmod=+x`(전부 100755, PR #1).
2. **`SECRETS_DIR` 기본값 `D:/pmart-keys`**(다른 세션 커밋 c24d9ba 로 다시 들어옴) → Linux 에서 vault-setup `invalid volume specification`. VM 은 `runtime/.env` 에 `SECRETS_DIR=/home/SEO/pmart-keys`(빈 폴더 — 빌드 때는 실제 비밀이 필요 없음). 저장소는 C: 로 고침(7fd2b88). **VM 에서 실행할 때도 같은 문제 — Linux 경로를 꼭 넣는다.**
3. **config-server `AccessDeniedException: /run/secrets/config-server`**: vault-setup 이 `umask 077` 로 `.pmart-vault/config-server` 를 700 으로 만듦 → 사용자 1000 인 config-server 가 못 들어감(Windows Docker Desktop 은 권한을 안 봐서 안 드러났던 것). `vault-setup.sh` 에 `chmod 755 "$V/config-server"`(VM 은 `vm-step.sh` 로 같은 수정). **VM 실행에서도 관련 — 고친 판(PR #1 / main)을 써야 한다.**
4. **apt 가 `security.ubuntu.com` 에서 멈춤**(VM 에서 curl 타임아웃) → `ubuntu.sources` 의 security 주소를 `asia-northeast3.gce.archive.ubuntu.com` 으로, `/etc/apt/apt.conf.d/99pmart-timeout`(15초).
5. **비공개 저장소 clone 404**: GitHub fine-grained 토큰이 조직 관리자 승인 대기 → 노트북에서 `git bundle` 로 묶어 scp.
6. **SSH 가 가끔 늦게 붙거나 끊김**: 빌드는 VM 에서 계속 돈다 → `pgrep -f 'bash vm-build[.]sh'` 로 끝날 때까지 기다려 `logs/summary.txt` 로 확인. 대기 명령이 자기 자신을 잡지 않게 `[.]` 패턴.
7. **VM 을 켜 둔 채 놀림**(약 5시간) → 기다릴 땐 먼저 끈다(메모리 `gcp-vm-idle-stop`).
8. 큰 파일 받기: `gcloud compute scp`(Windows 는 pscp)가 약 4.3MB/s. `Start-Job` 으로 받으면 도구 호출이 끝날 때 같이 끊긴다.

### VM 에서 쓴 스크립트(원본 보관)
그 세션의 임시 폴더에만 있던 것을 **`docs/handover/2026-12-02-gcp-scripts/`** 에 그대로 복사했다(`vm-ghcheck.sh` 만 토큰 앞부분을 찍던 줄을 길이만 찍게 바꿈). 노트북에서 `gcloud compute scp` 로 올리고 `sed -i 's/\r$//' x.sh && bash x.sh` 로 돌렸다.

| 파일 | 하는 일 |
|---|---|
| `vm-setup.sh` | VM 첫 준비 — Docker 공식 apt 저장소, docker·compose·git·python-is-python3·zip·unzip·wget |
| `vm-fix.sh` | 멈춘 apt 정리, apt 대기 15초, 저장소 연결 확인 |
| `vm-git.sh` | GitHub 토큰을 `~/.git-credentials`(600)에 넣고 clone, 빌드용 `.env`(BACKEND_DIR·IMAGE_REGISTRY=piaa73) |
| `vm-ghcheck.sh` | 토큰이 어떤 저장소에 닿는지 HTTP 코드만 |
| `vm-bundle.sh` | 노트북에서 보낸 bundle 로 clone, origin 을 GitHub 주소로, 빌드용 `.env` |
| `vm-chmod.sh` | Git 의 `.sh` 모두 실행 권한 |
| `vm-step.sh` | vault-setup.sh 폴더 755 수정 → config-server 빌드 |
| `vm-build.sh` | **`bash vm-build.sh <앱 …>`** — `build-all.sh <앱>` 로그를 `/tmp/build-last.log` 에, 요약·images.env·summary 출력, `PUSH=1` 이면 성공한 앱을 `push.sh <앱>` |
| `vm-watch.sh` | 빌드 진행 보기(빌드 컨테이너·docker stats·최근 로그·summary) |
| `vm-autostop.sh` | 도는 빌드가 끝나면 `shutdown -h now` |
| `vm-verify.sh` | images.env 의 모든 앱이 Docker Hub 에 있는지(`push.sh`) |
| `vm-du.sh`·`vm-vols.sh` | 디스크·Docker·볼륨 사용량, zstd 설치 |
| `vm-pack.sh` | 볼륨 `pmh-gradle`·`pmh-work` → tar·zstd -3·2GB split·SHA256SUMS |

---

## gcloud CLI 사용 기록(전부)

### 환경
- **Google Cloud SDK 594.0.1**(core 2026.11.21), 설치 경로 `C:\Users\piaam\AppData\Local\Google\Cloud SDK\google-cloud-sdk\`. 설치·`gcloud auth login` 은 이 기록 전에 사용자가 해 둔 것(사용자 Google 계정 하나로 로그인, 기본 `core/project = pmart-123`, 영역 기본값은 없음 → 명령마다 `--zone`).
- **PowerShell 에서만** 부른다. Git Bash 의 gcloud 는 python3 가 WindowsApps 가짜 실행 파일이라 `--version`·`auth list` 정도만 되고 나머지는 실패.
- 명령을 그대로 모은 기록: **`docs/handover/2026-12-02-gcp-scripts/gcloud-commands.log`**(도구 호출 119번, 시각 UTC, 출력은 계정 메일·결제 ID 때문에 뺐다).
- 부른 횟수: `compute ssh` 97 · `compute scp` 28 · `instances describe` 9 · `instances start` 7 · `instances stop` 7 · `billing accounts list` 5 · `projects list` 4 · `instances list` 3 · `disks list` 3 · `billing projects describe` 3 · `config list` 2 · `regions describe` 2 · `project-info describe` 2 · `set-machine-type` 2 · `auth list` 2 · `services list`·`machine-types list`·`machine-types describe`·`instances create`·`instances delete`·`addresses list`·`snapshots list`·`--version` 각 1.

### 단계별 명령
공통 옵션은 `--project=pmart-123 --zone=asia-northeast3-a --quiet`(아래에선 `$Z` 로 줄임). IP 가 바뀐 뒤로는 ssh·scp 에 `--strict-host-key-checking=no`.

**1. 계정·결제·API 확인**
```powershell
gcloud --version; gcloud config list; gcloud auth list
gcloud projects list
gcloud billing accounts list --format="table(name,displayName,open)"
gcloud billing projects describe pmart-123 --format="value(billingAccountName,billingEnabled)"
gcloud services list --enabled --project=pmart-123 --filter="config.name:compute.googleapis.com"
gcloud compute instances list --project=pmart-123     # 처음엔 "Compute Engine API ... not enabled" → 사용자가 콘솔에서 켬
```

**2. 할당량·머신 타입 고르기**
```powershell
$r = gcloud compute regions describe asia-northeast3 --project=pmart-123 --format=json | ConvertFrom-Json
$r.quotas | Where-Object { $_.metric -in 'CPUS','N2_CPUS','E2_CPUS','N2D_CPUS','C3_CPUS','PREEMPTIBLE_CPUS','DISKS_TOTAL_GB','SSD_TOTAL_GB','IN_USE_ADDRESSES' } | Format-Table metric,limit,usage
$p = gcloud compute project-info describe --project=pmart-123 --format=json | ConvertFrom-Json
$p.quotas | Where-Object { $_.metric -eq 'CPUS_ALL_REGIONS' } | Format-Table metric,limit,usage
gcloud compute machine-types describe n2-highmem-6 --zone=asia-northeast3-a --project=pmart-123   # 없음
gcloud compute machine-types list --zones=asia-northeast3-a --project=pmart-123 --filter="memoryMb>=45000 AND memoryMb<=70000 AND guestCpus<=12" --format="table(name,guestCpus,memoryMb)"
```
(`--format=table ... --flatten=quotas | Select-String` 방식은 METRIC 만 나와 실패 → JSON 으로 바꿈.)

**3. VM 만들기·접속 확인**
```powershell
gcloud compute instances create pmart-builder --project=pmart-123 --zone=asia-northeast3-a `
  --machine-type=e2-custom-8-49152 --provisioning-model=SPOT --instance-termination-action=STOP `
  --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud --boot-disk-size=200GB --boot-disk-type=pd-balanced
gcloud compute ssh pmart-builder $Z --strict-host-key-checking=no --command "nproc; free -g | head -2; df -h / | tail -1; uname -m; . /etc/os-release; echo \$PRETTY_NAME"
```

**4. 스크립트 올려 돌리기(거의 모든 VM 작업의 형태)**
```powershell
gcloud compute scp <scratchpad>\vm-x.sh pmart-builder:vm-x.sh $Z
gcloud compute ssh pmart-builder $Z --command "sed -i 's/\r$//' vm-x.sh && bash vm-x.sh"
```
긴 명령을 `--command` 에 바로 쓰면 PowerShell·bash 따옴표가 꼬여서 이렇게 했다(`$` 는 `\$` 로).

**5. 비밀 파일 넣기(값은 화면에 안 나오게, 쓰고 바로 지움)**
```powershell
gcloud compute scp C:\Users\piaam\.pmart-cloud\dockerhub-token\pmart-token.txt pmart-builder:.dh-token $Z
gcloud compute ssh pmart-builder $Z --command "chmod 600 .dh-token; tr -d '\r\n ' < .dh-token | docker login -u piaa73 --password-stdin; rm -f .dh-token"
gcloud compute scp C:\Users\piaam\.pmart-cloud\github-token.txt pmart-builder:.gh-token $Z   # → vm-git.sh 가 ~/.git-credentials 로 옮기고 지움
```

**6. 저장소 보내기(bundle)**
```powershell
gcloud compute ssh pmart-builder $Z --command "mkdir -p bundles"
gcloud compute scp <scratchpad>\bundles\pmart-native.bundle <scratchpad>\bundles\pmart-backend.bundle <scratchpad>\bundles\pmart-config.bundle pmart-builder:bundles/ $Z
# → vm-bundle.sh
```

**7. 빌드 준비·빌드**
```powershell
gcloud compute ssh pmart-builder $Z --command "cd ~/pmart-project/pmart-native && bash scripts/sync-runtime.sh 2>&1 | tail -25"
gcloud compute ssh pmart-builder $Z --command "cd ~/pmart-project/pmart-native && bash scripts/setup-workspace.sh 2>&1 | tail -15"
gcloud compute ssh pmart-builder $Z --command "cd ~/pmart-project/pmart-native && FORCE=1 PLAN=1 bash scripts/build-all.sh > /tmp/plan.txt 2>&1; grep -c '^build' /tmp/plan.txt"
gcloud compute ssh pmart-builder $Z --command "... && docker build -q -t pmh/builder:25 builder"     # 빌더 이미지 108초
gcloud compute ssh pmart-builder $Z --command "PUSH=1 bash vm-build.sh <앱>" 2>&1 | Select-String -Pattern " OK |FAIL|pushed docker.io/piaa73/pmart-native-<앱>|exit=" | Select-Object -Last 3
#   ↑ 앱 하나에 한 번(도구 10분 한도 안). 앱 순서는 위 "앱별 결과" 표
gcloud compute ssh pmart-builder $Z --command "cd ~/pmart-project/pmart-native && bash scripts/push.sh config-server auth-service"
```
끊겼을 때 확인:
```powershell
gcloud compute ssh pmart-builder $Z --command "for i in \$(seq 1 50); do pgrep -f 'vm-build.sh <앱>' >/dev/null || break; sleep 10; done; grep <앱> ~/pmart-project/pmart-native/logs/summary.txt | tail -3"
gcloud compute ssh pmart-builder $Z --command "docker logs --tail 40 pmart-home-config-server-1; docker logs pmart-home-vault-setup-1 | tail -8"
$t = Measure-Command { gcloud compute ssh pmart-builder $Z --command "echo ok; uptime" }   # SSH 가 늦을 때 걸린 시간 재기
```

**8. 정지·시작·사양 바꾸기·상태**
```powershell
gcloud compute instances stop  pmart-builder $Z
gcloud compute instances set-machine-type pmart-builder --project=pmart-123 --zone=asia-northeast3-a --machine-type=n2-custom-16-49152   # 두 번째엔 e2-custom-16-32768
gcloud compute instances start pmart-builder $Z
gcloud compute instances describe pmart-builder --project=pmart-123 --zone=asia-northeast3-a --format="value(status,machineType.basename())"
gcloud compute ssh pmart-builder $Z --command "nohup bash -c 'while pgrep -f \"bash vm-build[.]sh\" >/dev/null; do sleep 15; done; sudo shutdown -h now' >/dev/null 2>&1 &"   # vm-autostop.sh
```

**9. 결과 받기·확인**
```powershell
gcloud compute scp pmart-builder:pmart-project/pmart-native/runtime/images.env <scratchpad>\images.piaa73.env $Z   # → .pmart-cloud\images.piaa73.env
# vm-verify.sh — 53개 모두 "이미 있음"
```

**10. 디스크 확인·백업 받기·삭제**
```powershell
gcloud compute disks list --project=pmart-123 --format="table(name,sizeGb,type.basename(),zone.basename(),status)"
# vm-du.sh · vm-vols.sh · vm-pack.sh
gcloud compute scp pmart-builder:export/SHA256SUMS C:\Users\piaam\pmart-vm-backup\SHA256SUMS $Z
gcloud compute scp pmart-builder:export/pmh-gradle.tar.zst.part00 C:\Users\piaam\pmart-vm-backup\pmh-gradle.tar.zst.part00 $Z
# 끊긴 파일 이어 받기: VM 에서 tail -c +<받은 크기+1> export/<파일> > export/<파일>.rest → .rest 만 scp → 노트북에서 이어 붙임
gcloud compute instances delete pmart-builder --project=pmart-123 --zone=asia-northeast3-a --delete-disks=all --quiet
gcloud compute instances list --project=pmart-123; gcloud compute disks list --project=pmart-123
gcloud compute addresses list --project=pmart-123; gcloud compute snapshots list --project=pmart-123   # 모두 0
```

### 이 PC 에서 gcloud 다룰 때(겪은 것)
- PowerShell 에서만. 긴 명령은 스크립트 파일 → scp → ssh 로 CRLF 지우고 실행.
- 정지·시작하면 IP 가 바뀐다 → `--strict-host-key-checking=no`. 막 켠 직후 scp 가 실패하면 10초 간격으로 다시(최대 12번 돌렸음).
- 도구 한 번에 10분 한도 — 길면 나누거나 VM 쪽 nohup + `pgrep` 으로 끝을 기다린다.
- 노트북 메모리: Docker VM 기본 상한 8GB(실측 MemTotal 8.16GB). 이미지를 받는 동안 Docker 디스크 캐시로 Windows 여유가 0.4GB 까지 떨어졌다 → `wsl -d docker-desktop sh -c "sync; echo 3 > /proc/sys/vm/drop_caches"`.

---

## 다음 일: 42GB GCP VM 용 compose 다시 쓰기

### 작업 장소
- **fork `piaa1004/pmart-native`** 를 받은 폴더에서 한다. 이 PC 의 이 저장소에는 이미 `fork` remote 가 있다(origin = code-and-pick). 따로 clone 할지, 이 폴더에서 fork 용 브랜치(예 `run/piaa73`)로 할지는 사용자에게 확인.
- fork 의 main 은 팀 main 과 같게 두고, VM 용 결과물은 별도 브랜치에 — 팀 PR 에 섞이지 않게.

### 지금 compose 가 만들어지는 구조(출발점)
- 정본은 손으로 쓴 것 두 개: **`runtime/profiles.txt`**(앱 ↔ 묶음 이름, 동기 호출 대상은 같은 묶음) 와 **`runtime/infra.yml`**(netns·postgres·kafka·connect·config-server·vault·keycloak·es 등 인프라, web·sim).
- `runtime/gen-apps.sh` → `apps.yml`, `runtime/gen-compose.sh` → **`runtime/compose.<묶음>.yml` 12개**(setup·shop·checkout·delivery·mfc·cdc·backoffice·search·ai·mail·first·all) + 덧붙임 4개(web·sim-mfc·sim-cdc·sim-rider). 이미지 태그는 `images.env`, 레지스트리는 `.env` 의 `IMAGE_REGISTRY`.
- 생성 파일 첫 줄에 "고치려면 profiles.txt·infra.yml 을 고치고 gen-apps·gen-compose" 라고 적혀 있다 → **생성기를 고칠지, VM 용 파일을 손으로 쓸지**부터 정한다(아래 정할 것 1).
- 묶음별 서비스 수·메모리 실측은 `docs/compose-profiles.md` §3, `runtime/README.md` §2-1(켜기·끄기 명령 전부). 노트북 실측 묶음 하나 3~7GB, delivery+ai(컨테이너 46개) `docker stats` 합계 13,047MiB(2026-12-01). `all`(앱 50개)은 잰 적 없음 — **추정 12~16GB**.
- 노트북 seo 에서 piaa73 로 다시 만든 compose 12개는 `config -q` 통과, compose.all 앱 이미지 53개 모두 `docker.io/piaa73/…`, `docker manifest inspect` 53/53(웹·sim 포함 69개 모두 받을 수 있음). **켜 본 적은 없다**(shop 이미지 pull 만 1358초).

### VM 에서 바뀌어야 할 것(후보 — 사용자와 정한다)
| 항목 | 지금(노트북 기준) | VM 에서 |
|---|---|---|
| 비밀 폴더 | `${SECRETS_DIR:-C:/pmart-keys}`(compose·infra.yml 기본값) | Linux 경로(`/home/<VM 사용자>/pmart-keys`) — 빌드 때 이것 때문에 vault-setup 이 실패했다(위 ②) |
| 이미지 | 팀 기본 heeji4445 / 이 노트북만 piaa73 | piaa73 고정(공개라 로그인 불필요) |
| 메모리 상한(`mem_limit`, 힙) | Docker 8~16GB 에 맞춘 값(`mem_limit` 은 compose.all 에 5곳 — 인프라 일부만) | 42GB 기준으로 다시 볼지 |
| 묶음 나누기 | 8GB 에서 기능 하나씩 켜도록 잘게 | 42GB 면 `all` 한 번에 켤 수 있을지(추정 12~16GB) — 묶음을 합치거나 그대로 둘지 |
| 포트 | `127.0.0.1` 에만, 1xxxx(netns) | 그대로 두고 노트북에서 SSH 터널(방화벽 안 엶) |
| 파일 권한 | Windows 라 안 드러남 | `.sh` 실행 권한·vault 폴더 755 가 들어간 판(PR #1 / main 7fd2b88 이후) 필요 |
| 첫 기동 | `compose.first.yml`(setup,backoffice,mfc,mail,cdc) → 6-seed-all → 묶음 | 같은 순서로 할지 |

### 정할 것(사용자에게 먼저 받는다)
1. compose 를 **생성기(profiles.txt·infra.yml·gen-compose.sh)를 고쳐** 만들지, **VM 용 파일을 따로 손으로** 쓸지.
2. 묶음을 지금 12개 그대로 둘지, 42GB 에 맞춰 다시 나눌지(합칠지).
3. VM 메모리 42GB 그대로 할지(사용자는 42GB 라고 함. `all` 추정 12~16GB 라 24GB 로도 될 수 있음 — 비용).
4. 처음 켤 묶음(`first` → seed → `all`, 또는 `shop`·`checkout`·`delivery` …).

### 그 뒤 단계(계획 — 해 본 적 없음)
1. fork 에 올리기 — 팀에도 필요한 파일(up.sh·.env.example·app-connect.md·일지·이 문서)은 main·PR, VM 용 compose·piaa73 `images.env` 는 fork 의 작업 브랜치에만.
2. VM 만들기 — 만들기 직전에 시간당 가격을 조회해 사용자에게 알리고 확인받는다.
   ```powershell
   gcloud compute instances create pmart-run --project=pmart-123 --zone=asia-northeast3-a `
     --machine-type=e2-custom-6-43008 --provisioning-model=SPOT --instance-termination-action=STOP `
     --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud --boot-disk-size=60GB --boot-disk-type=pd-balanced
   ```
   e2-custom 은 vCPU 하나에 최대 8GB → 42GB 는 6 vCPU 이상(43008MB = 42GB). 할당량 E2 24 안. 실행만 하므로 디스크 60GB 면 될 것(추정 — 이미지 69개를 다 받으면 빌드 VM 에서 이미지 23GB 였다).
3. VM 준비 — `docs/handover/2026-12-02-gcp-scripts/vm-setup.sh`(apt 멈춤이면 `vm-fix.sh` 의 미러·대기 설정 먼저). 그 뒤 fork 받기: `gh auth login --with-token`(github-token.txt 를 scp 로 올려 넣고 바로 지움) → `gh repo clone piaa1004/pmart-native -- -b <브랜치>`(gh 가 Ubuntu 저장소에 없으면 GitHub CLI apt 저장소를 더하거나 `git bundle` 로). scp: `C:\pmart-keys` → `~/pmart-keys`, `runtime/pmart-config` → 같은 자리, `runtime/.env`(VM 용: `IMAGE_REGISTRY=docker.io/piaa73`, `SECRETS_DIR=/home/<VM 사용자>/pmart-keys`).
4. 켜기 — 정한 compose 로 `docker compose -f compose.<묶음>.yml up -d`(처음이면 Vault init 이 저절로). 첫 pull 은 노트북 실측 shop 23분(집 회선) — VM 은 더 빠를 것(추정).
5. 노트북·폰에서 쓰기 — 포트는 VM 의 127.0.0.1 에만. 노트북에서 터널:
   `gcloud compute ssh pmart-run --zone=asia-northeast3-a -- -N -L 18080:localhost:18080 -L 18180:localhost:18180 -L 5173:localhost:5173 …(5177 까지)`
   → 웹은 노트북 브라우저 `localhost:5173~5177`, 폰은 노트북에 무선 adb + `./8-app.sh reverse`(폰 → 노트북 → 터널 → VM). **이 경로는 아직 해 보지 않았다.**
6. 실측해서 적기 — 묶음별 메모리(`runtime/measure-profiles.sh`), 기동 시간. 실측과 추정을 나눠 적는다.
7. 끄기 — 안 쓰면 `gcloud compute instances stop pmart-run`. 오래 안 쓰면 사용자에게 묻고 삭제(디스크 요금).

---

## 앱(폰) — 주의
- **Flutter 는 3.47.5(Dart 3.13.4)** — pmart-clients 의 팀 기준(clients `CLAUDE.md`). 지금 `C:\development\tools\flutter` 를 `git checkout 3.47.5`(detached, "user-branch" 로 보임)로 맞춰 두었다.
  - 3.47.2: `pub get` 실패("requires SDK version ^3.13.4"). 3.50.1: 앱 빌드 실패("AGP 9.1.0 is lower than Flutter's minimum 9.1.1"). pmart-clients 는 고치지 않는다.
- 3.47.5 로 고객앱 빌드(`PMART_ADB_SERIAL=192.168.10.28:35499 ./8-app.sh customer install`)를 돌리다 **사용자가 중단** — 결과 모름. 남았던 Gradle·Kotlin 데몬(약 3.8GB)은 사용자 "응 꺼"로 껐다(여유 메모리 5.7GB).
- Android SDK `C:\development\Tools\android-sdk`(2.7GB, ANDROID_HOME·PATH 설정), API 생성 코드(`pmart-clients/packages/pmart_api/gen`, customer 22·rider 9·mfc 12 계약과 같음). 폰(S23) 무선 디버깅 페어링 끝(`192.168.10.28:35499` — 폰을 다시 켜면 포트가 바뀜).
- `adb devices` 에 같은 폰이 두 줄(IP:포트, mDNS 이름)로 나온다 → `PMART_ADB_SERIAL=<IP:포트>` 를 붙인다.
- pmart-clients 작업 사본의 `contracts.lock` 이 바뀌어 있다(생성기가 backendCommit 을 4b03ac0 으로 씀) — 커밋하지 않는다. 백엔드·clients 는 일부러 pull 하지 않았다(이미지 판 4b03ac0 과 계약을 맞추려고. origin 은 백엔드 9·clients 19 커밋 앞).
- 사무실 LAN 용으로 깔린 기존 앱은 서버 주소가 `192.168.0.40:8443` 이라 로컬·VM 에 못 붙는다 → 위 명령으로 다시 깔아야 한다.

## 그 밖에 남은 것
- GCP 무료 체험 $300 크레딧이 결제 계정에 없음 — 사용자가 결제 지원 문의 또는 새 Google 계정으로 "무료로 시작하기" 가입을 고려 중. 빌드에 쓴 금액은 콘솔에서 확인해야 한다(기록 없음).
- PR #1 병합은 쓰기 권한 있는 사람이 한다. 병합 뒤 로컬 main 을 origin 에 맞춘다(squash 병합이면 같은 내용이 다른 커밋으로 들어오니 reset 여부를 사용자에게 묻는다).
- 다시 빌드할 일이 생기면: 새 VM(32GB 면 충분 — 실측 Peak RSS 최대 12.15GB) + `vm-setup.sh` → 백업 볼륨 되살리기(`C:\Users\piaam\pmart-vm-backup\README.md`, 안 해도 됨 — Gradle 의존성 약 10분 더) → `vm-build.sh`.
- `CLAUDE.md` 의 "빌드 PC = PC 6·heeji4445" 서술은 팀 기준이라 그대로 두었다. 이 노트북·piaa73·GCP 는 사용자 개인 환경이다.
