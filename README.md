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

<<<<<<< HEAD
> **가장 쉬운 길: [`launcher/`](launcher/README.md)** (2026-11-30) — 번호 순서대로 부르는 실행 모음. **준비**(처음 한 번·키가 바뀔 때, 컨테이너를 띄우지 않음) `0-keys-save` → `1-keys-fetch`(드라이브 묶음 → 키 폴더) → **실행** `2-up <묶음>` → `4-staff` → `5-seed`, 평소 `2-up`·`3-status`·`9-down`. 비밀은 모두 저장소 밖(키 폴더 `C:\pmart-keys`, Vault 열쇠 `<pmart-project>\.pmart-vault`).
=======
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
- 로컬 공개 고정값(비밀 아님 — 파일 없어도 됨): 라이더 면허·검색·직원 CSRF 해시 키 3개는 `vault-local.sh` 기본값.

#### 경우에 따라 필요한 것
| # | 필요한 것 | 둘 곳 | 받는 법 | 언제 |
|---|---|---|---|---|
| 4 | 시험 데이터 원본 `pmart-seed\`(약 1GB) | `<pmart-project>\pmart-seed\` | 빌드 PC(PC 6)에서 폴더째 복사(Git 저장소 아님). 없으면 `pmart-backend` clone 에서 꺼낸다 | 시험 데이터를 넣을 때만 필요 |
| 5 | 상품 일괄 등록 zip 4개 | `<pmart-project>\pmart-product-seed\` | 빌드 PC 에서 폴더째 복사 | 상품 504개 넣을 때만 필요 |
| 6 | 앱 키 파일 — 고객앱 `customer.env`, **라이더앱 `rider.env`**, 두 앱의 `google-services.json`, `debug.keystore` + Android Studio | 고객 `pmart-clients\apps\customer_app\.secrets\`, 라이더 `pmart-clients\.secrets\` | PC1 프론트 | 폰에 고객·라이더 앱을 설치할 때만(`launcher/app-connect.md`). 앱 키는 로컬 Vault·드라이브 키 묶음에 없다(빌드 때 앱 안에 들어감) |

- **저절로 생기는 것**(준비 안 함): `<pmart-project>\.pmart-vault\`(Vault 열쇠 — 처음 켤 때 생긴다. **생긴 뒤에는 지우지 않는다**), `runtime/apps.yml`, Docker 볼륨 `pmart-home_*`, `logs/`·`out/`, 시뮬레이터 `node_modules`(`npm ci`).
- **선택**: `runtime/.env`(`cp .env.example .env` — 키 폴더가 `D:\pmart-keys` 가 아닐 때 `SECRETS_DIR=` 한 줄).
- **빌드 PC 에만 있는 것 — 팀원은 필요 없다**: `pmart-native/.env`(빌드 설정), Docker 볼륨 `pmh-work`·`pmh-gradle`.
- **다른 PC 에서 가져오지 않는다**: 남의 `.pmart-vault`(그 PC 의 Vault 볼륨 전용이라 쓸 수 없다)·`runtime/.env` 의 키 값·`D:\pmart-keys` 내용 — 키는 각자 드라이브 묶음에서 받는다.

> **가장 쉬운 길: [`launcher/`](launcher/README.md)** (2026-11-30) — 번호 순서대로 부르는 실행 모음. **준비**(처음 한 번·키가 바뀔 때, 컨테이너를 띄우지 않음) `0-keys-save` → `1-keys-fetch`(드라이브 묶음 → 키 폴더) → **실행** `2-up <묶음>` → `4-staff` → `5-seed`, 평소 `2-up`·`3-status`·`9-down`. 비밀은 모두 저장소 밖(키 폴더 `D:\pmart-keys`, Vault 열쇠 `<pmart-project>\.pmart-vault`).
>>>>>>> fc7a3cf13d1200473955bee754052741639fdc84
기동 구조와 순서(netns → postgres·kafka → config-server → 앱, Vault 를 붙일 때의 자동 unseal·순서)는 `docs/pc6-setup.md` §4-1.

> **2026-11-29 구조 변경**: 인프라(postgres·kafka·connect·redis·s3·elasticsearch·pgvector·keycloak·zipkin)는 **기본으로 항상 켜고**, profile 은 **앱 묶음**만 고른다. 아래 표와 상태 줄의 메모리 값은 그 전(인프라를 묶음마다 켜던) 실측이다 — 새 구조 실측은 mfc 하나(anon 약 5.0GiB, PC 6, [`docs/compose-profiles.md` §3-0](docs/compose-profiles.md)). **[경고]** 16GB PC 기본값(Docker 8GB)에서는 끄기 옵션 `PMART_OFF` 를 쓴다.

PC 메모리별(WSL2 는 `.wslconfig` 가 없으면 PC 메모리의 50% 를 Docker 에 준다):
| PC | Docker 상한 | 쓰는 법 |
|---|---|---|
| 32GB(기본값) | 약 16GB | 기능 profile 어느 것이든, 두 개 같이 켜기·keycloak 도 된다 |
| 32GB, `.wslconfig` `memory=22GB` | 22GB | **[경고]** 된다. 다만 Windows 쪽 여유가 약 10GB 로 줄어든다 |
| 16GB(기본값) | 약 8GB | 기능 profile 을 **하나씩**. delivery(약 5.6GiB, 캐시 포함 6.8GiB)는 빠듯하다 |
| 16GB, `.wslconfig` `memory=10GB` | 10GB | **[경고]** delivery·두 개 같이 켜기·keycloak(+0.5GiB) 할 때. Windows 여유가 약 6GB 로 줄어든다 |

`.wslconfig` 는 `%UserProfile%\.wslconfig` 에 `[wsl2]` 다음 줄 `memory=10GB` 처럼 적고 `wsl --shutdown` 후 Docker Desktop 을 다시 켠다. 16GB 값은 32GB PC 실측으로 본 추정이다(16GB PC 에서 아직 재지 않았다).
```bash
cd runtime
./fetch-config.sh                       # versions.env 의 CONFIG_SHA 로 pmart-config 받기
cp .env.example .env                    # 키는 있는 것만(없으면 그 기능만 안 됨)
docker login                            # 익명 pull 횟수 제한 피하기(ADR-0012)
COMPOSE_PROFILES=checkout ./up.sh up -d # profile 은 runtime/profiles.txt
./check-apps.sh                         # 상태·헬스·기동 시간
./switch.sh mfc                         # 인프라는 둔 채 앱 묶음만 바꾸기(예 mfc / shop,search)
./up.sh down                            # 전부 중지(데이터 유지, 지우려면 down -v)
```

### 묶음별 docker compose 파일로 실행 (2026-12-01)
> **묶음별 켜기·끄기 명령 전부(파일 12개)**: [`runtime/README.md` §2-1](runtime/README.md#2-1-묶음별-켜기끄기-명령-전부)

스크립트 대신 `docker compose` 를 바로 쓰고 싶으면 `runtime/compose.<묶음>.yml` 을 고른다. 묶음마다 파일 하나에 **그 묶음의 앱 + 늘 켜는 인프라**(postgres·kafka·connect·vault·config-server·keycloak·elasticsearch·logstash·pgvector·zipkin 등)가 다 들어 있다 — profile 을 고를 필요 없다.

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

서비스 수는 지금 커밋된 파일 기준(Vault 준비 컨테이너 2개 포함, 이미지는 Docker Hub 에 있는 `1e70bed` 판 — RAG·hybrid-query 없음). 새 이미지를 push 한 뒤 다시 만들면 shop·checkout·delivery·search 는 +1, ai 는 +4 가 된다(`docs/compose-profiles.md` §3).

```bash
cd runtime
./fetch-config.sh                                          # 처음 한 번 — pmart-config 받기(위와 같음)
cp .env.example .env                                       # 처음 한 번 — 키는 있는 것만
docker compose -f compose.shop.yml up -d --remove-orphans  # 묶음 켜기. 다른 묶음 앱은 내려간다(데이터는 볼륨에 남는다)
./check-apps.sh                                            # 상태·헬스
docker compose -f compose.shop.yml down                    # 끄기(데이터 유지)
```
- 묶음 바꾸기: 다른 파일로 `up -d --remove-orphans` 만 다시. 인프라는 그대로 두고 앱만 바뀐다(설정이 같아 다시 만들지 않는다).
- `launcher/2-compose.sh <묶음>` 이 compose 기동과 UP 기다리기를 한 번에 한다(`launcher/2-compose.sh down <묶음>` 끄기).
- 여러 묶음을 함께(예 shop + mfc)는 파일을 둘 주지 말고 `COMPOSE_PROFILES=shop,mfc ./up.sh up -d` 또는 `launcher/2-up.sh shop,mfc`.
- Vault 준비도 파일 안에 있다(2026-12-01): `vault-keys`(로컬 라이더 서명키 처음 한 번) → `vault-setup`(처음이면 init — 열쇠는 `<pmart-project>/.pmart-vault/`, **지우지 않는다** · 풀기 · 키 폴더 `SECRETS_DIR`(기본 `D:/pmart-keys`, `runtime/.env` 로 바꿈)의 값을 Vault 에 채우기)가 먼저 돌고 끝난 뒤 config-server·앱이 뜬다. 외부 키는 앱 환경변수가 아니라 Vault → config-server 로 들어간다. 그래서 compose 파일 하나로 처음 기동부터 된다.
### 처음 구동 순서 (새 PC — 한 번)
두 가지 방법이 있다 — **A. compose 파일로** 또는 **B. 스크립트(`launcher/`)로**. 결과는 같다(같은 compose 설정 — 2026-12-01 비교 차이 0). 준비 0~4 는 같다.

| 순서 | 할 일 | 명령(별도 표시 없으면 `pmart-native` 폴더) | 비고 |
|---|---|---|---|
| 0 | 준비 | Docker Desktop + WSL2, Git Bash, `docker login` | 32GB PC 기준(위 메모리 표) |
| 1 | 저장소 받기 | `<pmart-project>` 폴더에 `pmart-native`·`pmart-backend`(키 받기·시험 데이터용)·`pmart-seed`(시험 데이터 원본 — Git 저장소가 아니라 폴더 복사) | pmart-backend 는 읽기만 한다 |
<<<<<<< HEAD
| 2 | 외부 키 받기(**준비 단계** — 컨테이너를 띄우지 않음) | `launcher/0-keys-save.sh`(선택) → `launcher/1-keys-fetch.sh` | `C:\pmart-keys` 에 키 파일만 내려받는다(Vault 에는 5단계에서 들어간다). 다시 할 일은 키가 바뀔 때뿐. 없으면 그 기능(카카오·토스 등)만 안 된다 |
=======
| 2 | 외부 키 받기(**준비 단계** — 컨테이너를 띄우지 않음) | `launcher/0-keys-save.sh`(선택) → `launcher/1-keys-fetch.sh` | `D:\pmart-keys` 에 키 파일만 내려받는다(Vault 에는 첫 기동 때 들어간다). 다시 할 일은 키가 바뀔 때뿐. 없으면 그 기능(카카오·토스 등)만 안 된다 |
>>>>>>> fc7a3cf13d1200473955bee754052741639fdc84
| 3 | 설정 받기 | `cd runtime && ./fetch-config.sh` | `versions.env` 의 커밋으로 pmart-config |
| 4 | `.env` | `cp .env.example .env` | 키는 있는 것만(키 폴더가 `D:\pmart-keys` 가 아니면 `SECRETS_DIR=`) |

**A. compose 파일로**(`runtime` 폴더에서 — 명령 전부는 [`runtime/README.md` §2-1](runtime/README.md#2-1-묶음별-켜기끄기-명령-전부))
| 순서 | 할 일 | 명령 | 비고 |
|---|---|---|---|
| 5 | 첫 기동(시험 데이터용 묶음) | `docker compose -f compose.first.yml up -d` | setup·backoffice·mfc·mail·cdc 를 합친 파일. 처음이면 Vault init 이 저절로 되고 열쇠가 `<pmart-project>\.pmart-vault\` 에 생긴다(**지우지 않는다**). 이미지 받기 포함 몇 분. `./check-apps.sh` 로 모두 UP 확인 |
| 6 | 시험 데이터 | `../launcher/6-seed-all.sh` | LAN 과 같은 전체 데이터, 몇 시간(작게는 `../launcher/5-seed.sh`). 끝나면 `docker compose -f compose.first.yml down` |
| 7 | 평소 | `docker compose -f compose.<묶음>.yml up -d --remove-orphans` · 끄기 `… down` | PC 를 다시 켜도 같은 명령(Vault 준비가 파일 안에서 다시 돈다) |

**B. 스크립트(`launcher/`)로**(`launcher` 폴더에서 — 자세히 [`launcher/README.md`](launcher/README.md))
| 순서 | 할 일 | 명령 | 비고 |
|---|---|---|---|
| 5 | 첫 기동(시험 데이터용 묶음) | `./2-up.sh setup,backoffice,mfc,mail,cdc` | 여러 묶음을 쉼표로. `runtime/up.sh` 로 켜고 앱이 UP 될 때까지 기다린다. Vault init 은 A 와 같이 저절로. `./3-status.sh` 로 확인 |
| 6 | 시험 데이터 | `./6-seed-all.sh` | 작게는 `./5-seed.sh`. 끝나면 `./9-down.sh` |
| 7 | 평소 | `./2-up.sh <묶음>`(여러 개는 쉼표) · 묶음 하나를 compose 파일로 `./2-compose.sh <묶음>` · 끄기 `./9-down.sh` | 상태 `./3-status.sh`, 시뮬레이터 `./7-sim.sh`, 폰 앱 `./8-app.sh` |

**컨테이너가 뜨는 순서**(compose `depends_on` 이 지킨다 — 파일 하나로 올려도 같다):
1. `netns` — 모든 컨테이너가 같은 네트워크(같은 localhost)를 쓴다. 호스트 포트는 여기만, `127.0.0.1` 에만.
2. `vault` — 다시 켜면 `.pmart-vault\unseal-keys` 로 스스로 풀린다(healthy). 비밀 채우기는 5단계 `up.sh`.
3. 저장소 — `postgres`(15432)·`kafka`(19092) healthy 까지. `redis`·`s3`·`elasticsearch`·`ai-postgres`(pgvector)·`keycloak`(postgres 뒤, 약 40초)·`zipkin` 은 같이 뜬다.
4. `config-server`(8888) — vault healthy 뒤. 설정은 `runtime/pmart-config` + `config-home`, 비밀은 Vault.
5. `connect`(kafka·postgres 뒤) → `connector-registrar`(connect healthy 뒤 — Outbox 커넥터 등록). `es-init`(elasticsearch 뒤 — 색인) → `logstash`(es-init 끝난 뒤).
6. 앱(Native) — config-server 가 뜨고 postgres·kafka 가 healthy 일 때. 처음에 늦게 뜨면 `restart: on-failure:5` 로 다시 시도한다. api-gateway(18080)도 이 단계.
- 메일 묶음: `mail-accounts-init` 끝 → `mailserver` → 웹메일.
- 자세한 근거와 LAN 10단계 대응은 `docs/pc6-setup.md` §4-1.

- **생성 파일이다 — 손으로 고치지 않는다.** 정본은 `infra.yml`·`profiles.txt` 이고 `gen-compose.sh` 가 만든다. 이미지 태그는 커밋된(Docker Hub 에 올린) 판. 자동으로 다시 만들지 않는다 — 빌드 중의 새 태그(아직 push 전)가 들어가지 않게, 이미지를 push 한 뒤 `runtime/gen-apps.sh && runtime/gen-compose.sh` 로 갱신해 그 판 `images.env` 와 함께 커밋한다(2026-12-01 사용자 "지금 빌드하는 거 기준 말고"). `up.sh` 로 띄운 것과 설정이 같다(11개 모두 `docker compose config` 비교 차이 0, PC 6 실측 2026-12-01 — 이 파일로 실제 기동은 아직 안 해 봄).
- 비밀(2026-11-30, **실행 확인 전**): 로컬 Vault 가 항상 켜진다. `up` 때마다 `SECRETS_DIR`·`.env` 의 키를 Vault 에 다시 채우고 config-server 가 내려준다. Vault 키·토큰은 `<pmart-project>/.pmart-vault/`(Git 밖, 지우지 않는다). 자세히 `docs/pc6-setup.md` §4-1.
- 끄기 옵션: `PMART_OFF=es,keycloak,zipkin,pgvector`(셸 또는 `runtime/.env`) — 필요한 것만 적는다. 고른 묶음이 꼭 쓰는 것은 켠다(`search` → elasticsearch, `ai` → pgvector). logstash(검색 색인)는 product-content 가 있는 묶음에서만 뜬다. `infra.yml`·`apps.yml` 로 compose 를 직접 부르지 말고 `up.sh` 를 쓴다(직접 부를 때는 아래 묶음별 파일 — 끄기 옵션은 그 파일에는 없다).
- 게이트웨이 `http://localhost:18080`, zipkin `http://localhost:19411`(observability). 호스트 포트는 **127.0.0.1 에만** 연다 — 그 PC 안에서만 열리고 같은 네트워크의 다른 PC 에서는 열리지 않는다(다른 PC 에서 봐야 하면 `runtime/infra.yml` netns `ports` 의 `127.0.0.1:` 을 지운다).
- profile(묶음): `setup` `shop` `checkout`(주문·결제·취소) `delivery` `mfc` `cdc` `backoffice` `search` `ai` `mail` `all` — 묶음마다 뜨는 앱·흐름·켜는 법은 `docs/compose-profiles.md` §3. 여러 개는 `COMPOSE_PROFILES=checkout,search`. 시뮬레이터는 `sim-mfc`·`sim-cdc`·`sim-rider`(따로 고른다).
- 직원 토큰: 기본은 Keycloak 없이 employee-auth `local` 의 `POST http://localhost:8511/api/v1/internal/dev-tokens`(같은 netns 안에서, `./keycloak-staff.sh` 가 대신 부른다).

### 직원 로그인 Keycloak (기본 켬)
브라우저 직원 로그인(백오피스 화면)용 Keycloak 은 기본으로 뜬다. `PMART_OFF=keycloak` 으로 끄면 employee-auth 는 Keycloak 없이 뜬다.
```bash
COMPOSE_PROFILES=mfc ./up.sh up -d             # 직원 profile(mfc·cdc·backoffice·ai). Keycloak 기동 약 40초
./keycloak-staff.sh                            # 시험 직원 계정 HOME-STAFF-1(역할 MD) — 역할·센터는 인자로: ./keycloak-staff.sh HOME-STAFF-2 <역할> <센터>
python keycloak-login-test.py                  # 로그인 전체 확인: staff1@pmart.com / pmart-local → PMart 직원 토큰
PMART_OFF=keycloak COMPOSE_PROFILES=mfc ./up.sh up -d   # 끄기
```
- 로그인 화면 `http://localhost:18180`(Keycloak, 관리 화면 `/admin` — admin / pmart-local). 시험 직원 `staff1@pmart.com`(HOME-STAFF-1)·`staff2@pmart.com`(HOME-STAFF-2), 비밀번호 `pmart-local`. 앱 콜백은 게이트웨이 `http://localhost:18080`, 앱 복귀 주소는 local 설정의 `http://localhost:5173~5177/auth/callback`.
- 메모리 약 0.5GiB 더(실측 anon 494MiB, 캐시 포함 0.9GiB).
- 안 되는 것: 메일 서버가 없어 **hr 의 직원 계정 발급**(사서함 → Keycloak 사용자 → 비밀번호 설정 메일)과 비밀번호 재설정 메일. 새 직원은 Keycloak 관리 화면에서 사용자를 만들고 속성 `pmart_operator_id` 를 넣은 뒤 `./keycloak-staff.sh <그 ID> ...`.

## 빌드 PC (2026-11-28 부터 PC 6 — 처음 48개는 PC 1)
```bash
# 빌드 전에 원본을 pull: pmart-backend, pmart-backend/deploy/lan/.config-repo(pmart-config), pmart-native
cp .env.example .env                    # BACKEND_DIR·BACKEND_REF·CONFIG_REF
scripts/sync-runtime.sh                 # 커밋 고정 → runtime/versions.env + 실행 파일 복사(원본은 읽기만)
scripts/setup-workspace.sh              # Docker 볼륨에 복사본 + Native 설정(patches/apply-native.sh)
# ↓ 빌드 하나 최대 11.6GB · 앱당 3.5~6분(check 실측). 다른 컨테이너·무거운 프로그램은 사용자가 먼저 끈다
PLAN=1 scripts/build-all.sh             # 다시 빌드할 앱만 보기(빌드 없음)
scripts/build-all.sh [앱 ...]           # 빌더 → config-server → 다시 빌드가 필요한 앱만(OR-Tools 는 JVM). 결과 logs/summary.txt
# ↓ 백엔드 다음에 같이 만든다(2026-12-01 사용자 "웹도 빌드한다") — 원본 저장소는 git archive 로 읽기만, 가벼움(메모리 2GB 안팎 추정)
scripts/web-build.sh                    # 백오피스 웹 5개 → pmart-native-web:<clients 7자리>-b<백엔드 7자리>(nginx, docs/web-containers.md). pmart-clients 를 먼저 pull
scripts/sim-build.sh [mfc cdc rider]    # 시뮬레이터 3개 → pmart-native-sim-<이름>:<시뮬레이터 7자리>(docs/simulator-containers.md). 시뮬레이터 저장소를 먼저 pull
scripts/push.sh [앱 ...]                # $IMAGE_REGISTRY/pmart-native-<app>:<images.env 의 태그>(인자 없으면 백엔드 앱 + web + sim-* 모두) — 각자 본인 계정(.env 의 IMAGE_REGISTRY=docker.io/<본인 계정>, docker login -u <본인 계정>). 요청할 때만
runtime/gen-apps.sh && runtime/gen-compose.sh   # 푸시한 뒤에: 묶음 compose 파일(+ compose.web.yml·compose.sim-*.yml)을 새 태그로
git add runtime && git commit           # images.env(앱·web·sim 태그)·versions.env·복사 파일·compose 파일 — 다른 PC 가 같은 이미지를 쓴다
```
- 원본 백엔드·pmart-config 는 읽기만 한다. 복사본은 볼륨 `pmh-work` 안에 있고 `git remote` 가 없다.
- Native 에 필요한 변경(복사본에만): Native Build Tools 플러그인·AOT 인자(`local` + config-server), `@RefreshScope` 제거(실행 중 설정 갱신 대신 재시작).
- 이미지 저장소는 `pmart-native-*` 만 쓴다. LAN 저장소 `pmart-<app>` 에는 올리지 않는다.
- **태그는 앱마다**(`runtime/images.env`, 2026-11-28). 새 태그 = `<백엔드 sha7>-c<config sha7>-n<빌드 입력 해시>`(JVM 은 `-jvm`). 다시 빌드한 앱만 새 태그로 바뀌고 나머지는 그대로 쓴다. 다시 빌드 판단(`scripts/common.sh` `needs_build`): 빌드 입력(패치·빌더·실행 Dockerfile·그 앱 native-config·native-args·config-home)이 바뀜, 백엔드의 그 앱 폴더·공통(libraries·build-logic·gradle·루트 빌드 파일)·그 앱 API 계약·`_common`·그 앱 코드가 쓰는 이벤트 계약이 바뀜, 그 앱 설정(`<앱>.yml`·`-local.yml`·`application*.yml`)이 바뀜.
