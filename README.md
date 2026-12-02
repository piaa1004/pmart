# pmart-native

PMart 백엔드를 **GCP VM 한 대(e2 맞춤형 6 vCPU · 42GB, Ubuntu)** 에서 기능별 compose 파일로 띄우는 개발 환경. 서비스는 GraalVM **Native 이미지**(기본 musl 정적 + `FROM scratch`, 정적이 안 되는 앱만 glibc + Distroless cc)로 돌린다. OR-Tools 서비스 2개만 JVM(ADR-0053).

> **2026-12-02 사용자 결정: 실행 대상이 32GB Windows PC → GCP VM(42GB) 으로 바뀌었다(VM 전용).** LAN 에 있던 것(앱·DB·인프라·감시·로그·API 문서)을 전부 VM 한 대에서 띄운다. 접속은 고정 공개 IP + HTTPS(VM 전용 사설 CA, 방화벽은 사용자 IP 만). 이미지는 **별도 빌드 VM** 에서 빌드해 `docker.io/piaa73` 에 올린다.
> 시작은 **[`docs/vm-setup.md`](docs/vm-setup.md)**. 지난 PC 방식은 `docs/archive/`.

설계·결정: [`docs/compose-profiles.md`](docs/compose-profiles.md)(§3-2 가 VM), 기획: [`docs/pmart-home-native.md`](docs/pmart-home-native.md).

## 폴더 구조

| 폴더 | 어디서 | 무엇 |
|---|---|---|
| **[`ops/`](ops)** | 개발자 PC(Windows Git Bash) | VM 만들기·켜기·끄기·올리기·터널(`run-vm.sh`), 빌드 VM(`build-vm.sh`), CA 신뢰(`trust-ca.ps1`), 폰 앱(`app.sh`) |
| **[`launcher/`](launcher/README.md)** | 실행 VM | 번호 순서대로 부르는 실행기(키 받기 → 켜기 → 상태 → 시험 데이터 → 화면 → 끄기) |
| **[`runtime/`](runtime/README.md)** | 실행 VM | compose 파일(`infra.yml`·`apps.yml`·`compose.<묶음>.yml`), 설정(`config-home/`), Vault·TLS·감시·로그·시험 데이터 스크립트 |
| `webs/` · `simulators/` | 빌드 VM | 백오피스 웹 5개 + Swagger UI(nginx, 정적만)·시뮬레이터 3개 이미지 — `docs/web-containers.md`·`docs/simulator-containers.md` |
| `scripts/` · `builder/` · `patches/` · `native-config/` | 빌드 VM | 백엔드 고정·Native 이미지 빌드·push |
| `docs/` | 모두 | 설계·결정, VM 운용(`vm-setup.md`), 일지(`worklog/`), 인수인계(`handover/`), 지난 문서(`archive/`) |

## 빠른 시작

```bash
# 개발자 PC (Git Bash) — VM 생성은 비용이 든다(사용자가 정해서)
ops/run-vm.sh create && ops/run-vm.sh upload && ops/run-vm.sh ssh

# 실행 VM
cd ~/pmart/pmart-native/runtime
cp .env.example .env                   # PMART_PUBLIC_HOST=<VM 고정 IP>
[ -d pmart-config ] || ./fetch-config.sh
tls/tls.sh issue                       # VM 전용 CA + 서버 인증서
./gen-apps.sh && ./gen-compose.sh
cd ../launcher && ./1-keys-fetch.sh && ./2-compose.sh first && ./7-web.sh up

# 개발자 PC — 브라우저 경고 없이
ops/run-vm.sh ca && powershell -NoProfile -File ops/trust-ca.ps1
```
브라우저: `https://<IP>`(백오피스) · `:8444`~`:8447`(인사·MFC·라이더·DC) · `:8443`(게이트웨이) · `:8090`(Swagger UI) · `:3000`(Grafana) · `:5601`(Kibana). 나머지는 `ops/run-vm.sh tunnel` 로 PC localhost(18080·18180·19090·19411·15180~15182 등). 표 전체는 `docs/vm-setup.md` §1.

- **nginx 는 정적 파일만 준다.** 화면은 게이트웨이 `https://<IP>:8443` 을 직접 부르고 CORS 는 게이트웨이(`runtime/config-home/api-gateway-home.yml`)가 처리한다.
- 주소는 `runtime/.env` 의 `PMART_PUBLIC_HOST` 하나에서 나온다(Keycloak·CORS·직원 로그인 콜백·인증서 SAN). 웹 이미지에는 IP 가 굳지 않는다.
- 인프라는 늘 켠다(끄는 옵션 없음). 묶음별 앱·서비스 수는 `runtime/README.md` §2, `docs/compose-profiles.md` §3.

## Git 으로 오지 않는 것

| # | 필요한 것 | 둘 곳(VM) | 받는 법 | 없으면 |
|---|---|---|---|---|
| 1 | **외부 API 키 파일**(토스·카카오·octomo·FCM 등) | `~/pmart/pmart-keys/` | `launcher/0-keys-save.sh` → `1-keys-fetch.sh`(드라이브 묶음 — 링크·묶음 암호는 팀에서 따로) | 그 기능만 안 된다 |
| 2 | **pmart-config 읽기 권한**(private) | `runtime/pmart-config/` | `runtime/fetch-config.sh`(또는 PC 에서 받은 것을 upload) | config-server 가 못 떠 아무것도 안 뜬다 |
| 3 | **Docker Hub 로그인** | — | `docker login` | 이미지 받기가 횟수 제한에 걸릴 수 있다 |
| 4 | 시험 데이터 원본 `pmart-seed/` | `~/pmart/pmart-seed/` | `ops/run-vm.sh upload` 가 PC 의 것을 같이 올린다 | 시험 데이터를 넣을 때만 필요 |

#### 키 폴더(`~/pmart/pmart-keys/`)에 들어 있는 것 (파일 이름·용도만 — **값은 문서·대화·Git 에 남기지 않는다**)
켤 때마다 `vault-setup` 이 이 폴더를 읽어 로컬 Vault(`config/<앱>,home`)에 넣는다. 빈 파일·없는 파일은 그 기능만 꺼진다(환경은 뜬다).
# pmart-native

PMart 백엔드를 **로컬 PC 1대(32GB)** 에서 기능별로 골라 띄우는 환경. 서비스는 GraalVM **Native 이미지**(기본 musl 정적 + `FROM scratch`, 정적이 안 되는 앱만 glibc + Distroless cc)로 돌린다. OR-Tools 서비스 2개만 JVM(ADR-0053).
설계·결정: [`docs/compose-profiles.md`](docs/compose-profiles.md), 기획: [`docs/pmart-home-native.md`](docs/pmart-home-native.md). 빌드·실행 방식은 `../pmart-native-check`(2026-11-06 실측)에서 가져왔다.

> 상태(2026-12-01): 빌드 PC 는 PC 6. 백엔드 `6f481c9`·pmart-config `db24632` 기준 이미지 53개(Native 51 + JVM 2, RAG 4개 포함)를 PC 6 에서 빌드했다 — **아직 Docker Hub 에 올리지 않았다**(올린 뒤 `images.env`·`versions.env`·`compose.<묶음>.yml` 을 커밋한다. 그 전까지 저장소의 태그는 Docker Hub 에 있는 `1e70bed…` 판). 묶음별 앱·켜는 법은 [`docs/compose-profiles.md` §3](docs/compose-profiles.md), 시험 데이터·시험 결과는 `docs/worklog/` 와 [`launcher/README.md`](launcher/README.md). (2026-11-28 첫 48개는 PC 1 에서 빌드해 `423e19f-cc55aaa9` 로 올렸다.)

## 폴더 구조

| 폴더 | 누가 쓰나 | 무엇 |
|---|---|---|
| **[`launcher/`](launcher/README.md)** | 사람(팀원) | 번호 순서대로 누르는 **실행기**. 준비(`0-keys-save`·`1-keys-fetch` — 키 파일만 받음, 컨테이너 안 띄움) → 실행(`2-up`·`2-compose` 켜기, `3-status`, `4-staff`, `5`·`6-seed`, `7-sim`, `8-app`, `9-down`). 실제 일은 `runtime/` 을 부른다. **2026-12-01 `run/` 에서 이름 바꿈**(`runtime/` 과 헷갈려서) |
| **[`runtime/`](runtime/README.md)** | 실행 본체 | compose 파일(`infra.yml`·`apps.yml`·`compose.<묶음>.yml`), `up.sh`, 설정·Vault·시험 데이터 스크립트. 파일별 역할은 `runtime/README.md` |
| `simulators/` · `webs/` | 빌드 PC | 시뮬레이터 3개·백오피스 웹 5개 컨테이너 이미지(Dockerfile). 켜기는 `launcher/7-sim.sh`·`7-web.sh` — `docs/simulator-containers.md`·`docs/web-containers.md` |
| `scripts/` · `builder/` · `patches/` · `native-config/` | 빌드 PC(PC 6)만 | 백엔드 고정·Native 이미지 빌드·push. 팀원 PC 에는 필요 없다 |
| `docs/` | 모두 | 설계·결정(`compose-profiles.md`), 기동 순서(`pc6-setup.md` §4-1), 일지(`worklog/`), 인수인계(`handover/`) |

- 이미 clone 한 PC: pull 하면 `run/` 이 `launcher/` 로 바뀐다 — `cd …/pmart-native/launcher` 로. Git 밖 사본 `run/native-secrets.sh` 가 있었다면 `launcher/` 로 옮긴다(없으면 백엔드 clone 판을 쓴다).
- 지난 일지·인수인계서의 `run/` 은 기록이라 그대로 둔다(= 지금 `launcher/`).

## 팀원 PC — 받아서 실행
준비: Docker Desktop + WSL2, Git Bash, pmart-config 읽기 권한.

### 꼭 필요한 것 — Git 으로 오지 않는 것 3개 (2026-12-01)
clone 한 뒤 이 셋만 준비하면 띄울 수 있다. 나머지는 처음 켤 때 저절로 생긴다.

| # | 꼭 필요한 것 | 둘 곳 | 받는 법 | 없으면 |
|---|---|---|---|---|
| 1 | **외부 API 키 파일**(토스·카카오·octomo·FCM 등) | `D:\pmart-keys\`(다르면 `PMART_KEYS_DIR=`) | `launcher/0-keys-save.sh` → `1-keys-fetch.sh`(드라이브 묶음 — **링크·묶음 암호는 팀에서 따로 받는다**) | 그 기능만 안 된다(결제·주소 검색·푸시 등) |
| 2 | **pmart-config 읽기 권한**(private 저장소) | `runtime/pmart-config/` 로 받아짐 | GitHub 계정 권한 → `runtime/fetch-config.sh` | config-server 가 못 떠 **아무것도 안 뜬다** |
| 3 | **Docker Hub 로그인**(본인 계정) | — | `docker login` | 이미지 받기가 횟수 제한에 걸릴 수 있다 |

#### `D:\pmart-keys\` 에 들어 있는 것 (파일 이름·용도만 — **값은 문서·대화·Git 에 남기지 않는다**)
켤 때마다 `runtime/vault-local.sh` 가 이 폴더를 읽어 로컬 Vault(`config/<앱>,home`)에 넣는다. 빈 파일·없는 파일은 그 기능만 꺼진다(환경은 뜬다). 2026-12-01 정리: **로컬에서 실제로 쓰는 12개만** 둔다(= 드라이브 묶음 12개). 안 쓰던 것은 복사본 폴더로(아래).

| 파일 | 쓰는 앱 | 기능 | 없으면 | 로컬에서 지금 |
|---|---|---|---|---|
| `toss-secret-key` · `toss-client-key` | payment-service | 토스 결제 | 실제 결제 승인이 안 된다(시험 자동 결제 `PMART_PAYMENT_TEST_AUTO` 는 기본 켬) | 씀 |
| `kakao-rest-api-key` | delivery-serviceability-service | 주소 → 좌표, 배송 가능 지역 확인 | 주소 등록·배송 가능 확인 실패 | 씀 |
| `kakao-mobility-rest-api-key` | delivery-tracking-service | 길찾기(카카오모빌리티) | 영향 없음 — 아직 읽는 코드 없음(설정 주석) | 넣어만 둠 |
| `kakao-admin-key.txt` | auth-service | 고객 탈퇴 뒤 카카오 앱 연결 끊기 | 탈퇴 때 카카오 연결 끊기만 안 됨 | 씀 |
| `kakao-rider-admin-key.txt` | rider-auth-service | 라이더 탈퇴 뒤 카카오 앱 연결 끊기 | 위와 같음(라이더) | 씀 |
| `octomo-api-key.txt` | customer-service · rider-service | 휴대폰 번호 확인(OCTOMO 문자) — 고객·라이더 같은 키 | 번호 확인 단계 실패(월 무료 한도 1만 건 — 시험 때 아낀다) | 씀 |
| `*-firebase-adminsdk-*.json` | notification-service | 앱 푸시(FCM 서비스 계정) | 푸시만 안 감 | 씀 |
| `rag-db-embedding-password` | embedding-service | RAG 벡터 DB 계정 | — | RAG 앱을 넣을 때부터 |
| `rag-docs-github-token` · `rag-docs-webhook-secret` · `rag-docs-smee-url` | integration-service | 문서 저장소(GitHub) 웹훅 → RAG 문서 갱신 | 문서 자동 갱신만 안 됨 | RAG 앱을 넣을 때부터 |

- 받는 법: 12개 모두 `launcher/1-keys-fetch.sh`(드라이브 묶음). 값이 바뀌면 그 파일을 지우고 다시 받는다(이미 있는 파일은 덮어쓰지 않는다). 자세히 `launcher/README.md` "키는 어디서 오나".
- **쓰지 않아 뺀 것**(2026-12-01, 사용자 "실제로 쓰는 것 기준으로, 기존 내용은 복사본 폴더에"): `es-search-*-password` 9개(LAN 검색 ES 계정 — 로컬 ES 는 인증을 켜지 않아 안 씀, 드라이브 묶음에 없고 PC 1 이 직접 옮겨 준 것)와 PC1 설명서 `README-pmart-key-pc6-ver3.md`. 정리 전 폴더 전체(22개)는 **`D:\pmart-keys-old-2026-12-01\`** 에 그대로 있다(해시 대조 일치). 로컬 ES 인증을 켜게 되면 거기서 다시 가져온다 — **복사본 폴더는 지우지 않는다.**
- 로컬 공개 고정값(비밀 아님 — 파일 없어도 됨): 라이더 면허·검색·직원 CSRF 해시 키 3개는 `vault-setup.sh` 기본값.

- **저절로 생기는 것**: `~/pmart/.pmart-vault/`(Vault 열쇠 — **생긴 뒤 지우지 않는다**), `runtime/apps.yml`, `runtime/monitoring/targets-apps.yml`, Docker 볼륨 `pmart-home_*`.
- **직접 만드는 것**: `runtime/.env`(`PMART_PUBLIC_HOST`), `~/pmart/.pmart-tls/`(`runtime/tls/tls.sh issue`).

## 빌드 (별도 빌드 VM — `ops/build-vm.sh`)
빌드는 실행 VM 에서 하지 않는다(Native 빌드 하나 최대 11.6GB). 빌드할 때만 e2-highmem-8 빌드 VM 을 만들고 끝나면 지운다.
```bash
ops/build-vm.sh create && ops/build-vm.sh upload && ops/build-vm.sh login
ops/build-vm.sh run       # sync-runtime → setup-workspace → build-all → web-build → sim-build
ops/build-vm.sh push      # 사용자가 요청할 때만 — docker.io/piaa73, Hub API 로 이미 있는 태그는 건너뜀
ops/build-vm.sh fetch && ops/build-vm.sh delete
cd runtime && ./gen-apps.sh && ./gen-compose.sh   # 그다음 ops/run-vm.sh upload
```
- 원본 백엔드·pmart-config·pmart-clients 는 읽기만 한다. 복사본은 볼륨 `pmh-work` 안에 있고 `git remote` 가 없다.
- 이미지 저장소는 `pmart-native-*` 만. **태그는 앱마다**(`runtime/images.env`) = `<백엔드 sha7>-c<config sha7>-n<빌드 입력 해시>`(JVM 은 `-jvm`). 다시 빌드한 앱만 새 태그로 바뀐다.
- api-gateway 는 `config-home/api-gateway-home.yml`(HTTPS 8443)을 AOT 가 굳힌다 — 바뀌면 다시 빌드.
