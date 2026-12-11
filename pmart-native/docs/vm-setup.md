# GCP VM 실행 환경 (2026-12-02~)

pmart-native 의 실행 대상은 **GCP VM 한 대**다(2026-12-02 사용자 결정 — 32GB Windows PC 는 메모리가 모자라 그만둠, 지난 방식은 `docs/archive/`).
LAN 에 있던 것(앱 53개, DB·Kafka·Vault·Keycloak·ES, 감시·로그·API 문서)을 전부 이 VM 에서 묶음별 compose 파일로 띄운다. LAN 구조를 옮긴 것이 아니다 — 모든 것이 한 netns 를 같이 쓴다.

| 항목 | 값 |
|---|---|
| 실행 VM | `pmart-run` — e2 맞춤형 6 vCPU · 42GB, Ubuntu 24.04, 디스크 100GB, 서울(asia-northeast3-a), **기본 Spot**(`PMART_SPOT=0` 이면 일반) |
| 빌드 VM | `pmart-build` — 기본 c3-highcpu-22(22 vCPU·44GB, 약 $0.40/h) · 디스크 100GB(`PMART_BUILD_DISK`), **기본 Spot**. **빌드할 때만 만들고 끝나면 지운다**(`ops/build-vm.sh`) |
| GCP | 프로젝트 `pmart-123`(`PMART_GCP_PROJECT`), SSH 사용자 `SEO`(`PMART_VM_USER`), 키 `~/.ssh/google_compute_engine` |
| 이미지 | `docker.io/piaa73/pmart-native-<앱>`(사용자 본인 Docker Hub 계정) |
| 접속 | **DuckDNS 도메인 + HTTPS(Let's Encrypt, DNS-01 발급·하루 한 번 갱신)** — 공개 IP 는 임시(켤 때마다 바뀜). 기기 Tailscale 을 켜야 열림. 2026-12-02 의 고정 IP·VM 전용 사설 CA 는 쓰지 않음(아래 "임시 IP + DuckDNS 도메인 + Let's Encrypt") |
| 운영 스크립트 | 개발자 PC(Windows Git Bash)에서 `ops/`, VM 안에서 `launcher/`·`runtime/` |

## 0. 노트북 seo 에서 — 무료 크레딧 전에는 0원으로 (2026-12-02)

다른 PC(SOS040·soyeong111·`ds`)에서 만든 리팩토링을 이 PC 설정으로 바꿨다: fork `piaa1004`, Docker Hub `piaa73`, GCP `pmart-123`, SSH `SEO`,
작업 폴더 `C:\development\pmart-project`, Docker Hub 토큰 `~/.pmart-cloud/dockerhub-token/pmart-token.txt`(`PMART_DH_TOKEN_FILE`).

**무료 체험 크레딧이 결제 계정에 붙기 전에는 GCP 에 아무것도 만들지 않는다**(2026-12-02 `pmart-123` 자원 0 — VM·디스크·고정 IP·스냅샷·이미지·버킷 확인).
돈이 드는 것은 아래 §2·§5 의 `create`·`start` 와, **켜 두지 않아도** 나가는 디스크·고정 IP 다. 코드·설정 확인(`config -q`, `bash -n`)은 PC 에서 하므로 무료다.

크레딧이 생긴 뒤 가장 적게 쓰는 순서:
1. `pmart-123` 을 크레딧이 붙은 결제 계정에 연결(콘솔 → 결제). 크레딧은 그 결제 계정에 연결된 프로젝트에만 쓰인다.
2. **다시 빌드할 것은 2~3개뿐** — piaa73 에 같은 판(`4b03ac0`·`7fb2c63`) 57개가 이미 있다. 이 리팩토링 때문에 바뀌는 것만:
   `api-gateway`(HTTPS 8443 조건을 AOT 가 굳힘), `web`(정적 전용·자리 치환·Swagger), `employee-auth-service`(keycloak 조건 — **필요한지 아직 확인 전**).
   `ops/build-vm.sh create → upload → login → run api-gateway web → status → push → fetch → delete`(빌드 VM 은 끝나면 바로 지운다).
   - **2026-12-02 실제로 함**(무료 크레딧 전, 사용자 지시): `PMART_BUILD_TYPE=e2-standard-8`(Spot, 약 $0.19/h) → api-gateway 606s·employee-auth 495s·web 50s → push → 삭제, VM 약 29분. 이제 piaa73 에 57개 모두 있다.
3. 실행 VM `ops/run-vm.sh create` → §3. 안 쓰면 `stop`, 오래 안 쓰면 `delete`(고정 IP·디스크 요금 0 으로).
- 무료 체험에는 동시에 켤 수 있는 vCPU 수 한도가 있다(알려진 값 8개 — 승인되면 할당량에서 확인). 그러면 빌드 VM(8)과 실행 VM(6)을 **동시에 켜지 않는다**.
- Spot 이 무료 체험에서 막혀 있으면 `PMART_SPOT=0` 으로 만든다.
- 리팩토링 이전 방식(SSH 터널·HTTP, 다시 빌드 없음)은 fork **main** 의 `runtime/compose.vm.<묶음>.yml` + `docs/gcp-vm-run.md` 에 그대로 있다.


## 1. 브라우저 주소 (https://<고정 IP>)

| 포트 | 무엇 | 비고 |
|---|---|---|
| 443 · 8444 · 8445 · 8446 · 8447 | 백오피스 · 인사 · MFC · 라이더 · DC 백오피스 | nginx 하나가 **정적 파일만** 준다(API 중계 없음). LAN 과 같은 포트 배치 |
| 8443 | api-gateway HTTPS | 브라우저가 직접 부른다. **CORS 는 게이트웨이**(`runtime/config-home/api-gateway-home.yml`). 직원 로그인 Keycloak 화면도 `/iam` 으로 여기를 거친다 |
| 8090 | Swagger UI | 명세의 servers = 게이트웨이 8443 |
| 3000 | Grafana | admin / `pmart-local`(`GRAFANA_ADMIN_PASSWORD`) |
| 5601 | Kibana | 앱 로그 `pmart-logs-*` |
| 15180 · 15181 · 15182 | 시뮬레이터 MFC · 라이더 · CDC(**HTTPS** — socat TLS + Let's Encrypt → vite, `runtime/sim/entrypoint-tls.sh`, `launcher/7-sim.sh up …`) | 2026-12-03 사용자 "로컬 안 씀" → 도메인으로. **2026-12-11 부터 VM Tailscale 주소에만 열고 공개 방화벽에서 뺐다**(시뮬레이터는 127.0.0.1 요청이면 직원·라이더 토큰을 주는데 socat 뒤에서는 밖의 요청도 127.0.0.1 로 보인다 — `PMART_SIM_BIND`, `launcher/_common.sh`). 라이더 시뮬레이터 카카오 지도 = 시뮬레이션 카카오 앱 JavaScript SDK 도메인에 `https://<도메인>:15181` |

공개하지 않는 포트(VM 127.0.0.1 만) — PC 에서 `ops/run-vm.sh tunnel` 을 켜 두면 PC localhost 로 닿는다:

| PC localhost | 무엇 |
|---|---|
| 18080 | 게이트웨이 HTTP(시험 스크립트. 폰 앱은 2026-12-03 부터 도메인 `https://<도메인>:8443` — `.pmart-vault/vm-host`) |
| 18180 | Keycloak 관리 화면 `/admin`(admin / pmart-local) |
| 19090 · 19095 | Prometheus · Alertmanager |
| 19411 | Zipkin |
| 18190 | 웹메일(Roundcube, mail 묶음) |

### 주소가 하나로 정해지는 곳
- `runtime/.env` 의 **`PMART_PUBLIC_HOST=<고정 IP>`** 하나. compose(Keycloak `KC_HOSTNAME`), 앱 환경변수(config-home 의 `${PMART_PUBLIC_HOST}` — 게이트웨이 CORS, employee-auth 의 issuer·콜백·복귀 주소), 서버 인증서 SAN(`runtime/tls/tls.sh`)이 모두 이 값을 쓴다.
- 웹 이미지·Swagger 명세에는 IP 가 굳지 않는다: 빌드 때 자리 `__PMART_PUBLIC_HOST__` 를 넣고, nginx 가 내줄 때 접속 호스트로 바꾼다(`webs/pmart/host.conf`). IP 가 바뀌어도 웹 이미지를 다시 빌드하지 않는다.
- Keycloak realm 은 **처음 import 때만** 들어간다(콜백 주소의 `${PMART_PUBLIC_HOST}` 는 그때 채워진다). IP 를 바꾸면 Keycloak DB 를 지우고 다시 띄운다: `docker compose … rm -sf keycloak` → `docker exec pmart-home-postgres-1 psql -U pmart -p 15432 -c 'DROP DATABASE keycloak' -c 'CREATE DATABASE keycloak'` → 다시 `up`. 고정 IP 를 쓰므로 보통은 없는 일이다.

### 임시 IP + DuckDNS 도메인 + Let's Encrypt (2026-12-03 — 고정 IP 를 쓰지 않는다)
사용자 결정(2026-12-03): 고정 IP 는 VM 을 꺼 둔 동안에도 요금이 나가 쓰지 않는다 → **공개 IP 는 임시(켤 때마다 바뀜)**, 주소는 **DuckDNS 무료 도메인**으로 고정한다.
- DNS: VM 이 켜질 때 + 5분마다 DuckDNS 에 지금 IP 를 알린다(`runtime/tls/ddns.sh`, systemd 타이머). TTL 60초 — 켠 뒤 1~2분이면 반영(앱이 뜨는 시간과 겹친다). 안 열리면 PC 에서 `ipconfig /flushdns`.
- HTTPS: **Let's Encrypt**(무료 공인 CA — 브라우저·폰이 이미 믿는다) 인증서를 DNS 확인(DuckDNS TXT)으로 받는다 → 방화벽을 열지 않고, PC·폰에 CA 를 넣을 필요가 없다. 90일 — 하루 한 번 자동 갱신(`tls/tls.sh renew`).
- 네이버 Callback URL·카카오 웹 사이트 도메인은 **도메인으로 한 번만** 등록. 카카오 "허용 IP" 는 비워 둔다(IP 가 바뀜).
- 서버끼리(Keycloak token·jwks 등)는 netns 안 localhost 라 IP 가 바뀌어도 상관없다.

처음 한 번(사용자: duckdns.org 로그인 → 서브도메인 만들기 → 토큰을 키 폴더 `duckdns-token` 파일로):
```bash
# VM — runtime/.env: PMART_PUBLIC_HOST=<이름>.duckdns.org, PMART_DUCKDNS_DOMAIN=<이름>
runtime/tls/ddns.sh update && runtime/tls/ddns.sh wait   # 도메인 → 지금 IP
runtime/tls/ddns.sh install                              # 부팅·5분마다 DNS 갱신 + 하루 한 번 인증서 갱신(systemd)
runtime/tls/tls.sh public                                # Let's Encrypt 발급 → ~/pmart/.pmart-tls/server(사설 CA 인증서는 private-ca-backup/ 에)
launcher/2-up.sh <묶음>                                   # Keycloak KC_HOSTNAME·CORS·콜백이 도메인으로
runtime/keycloak/set-host.sh                             # 이미 들어간 realm 의 redirect·로그아웃 주소를 도메인으로(realm 은 다시 import 하지 않는다)
# PC — 도메인으로 잘 되면 예약해 둔 고정 IP 반납(되돌릴 수 없음): ops/run-vm.sh release-static
```

## 2. 처음 한 번 — VM 만들기 (개발자 PC, Git Bash)

비용이 드는 명령이다 — 사용자가 정해서 돌린다(Claude 는 승인 없이 VM·IP 를 만들지 않는다).

```bash
cd /c/development/pmart-project/pmart-native
ops/run-vm.sh create     # 고정 IP 예약 + 방화벽(내 IP 만: 443 8443~8447 8090 3000 5601) + VM. 시작 스크립트가 Docker·python3·openssl 을 넣는다
ops/run-vm.sh upload     # pmart-native(+ pmart-seed)를 tar 로 올린다 — VM 에서 clone 하지 않는다(인수인계서 §9-3)
ops/run-vm.sh ssh
```

키 파일(외부 API)은 VM 에서 받는다: `~/pmart/pmart-native/launcher/0-keys-save.sh`(선택) → `1-keys-fetch.sh` → `~/pmart/pmart-keys`.

## 3. 처음 한 번 — VM 안에서

```bash
cd ~/pmart/pmart-native/runtime
cp .env.example .env && sed -i "s/^PMART_PUBLIC_HOST=.*/PMART_PUBLIC_HOST=<고정 IP>/" .env
[ -d pmart-config ] || ./fetch-config.sh   # pmart-config(versions.env 의 CONFIG_SHA). PC 에 runtime/pmart-config 가 있으면 upload 로 이미 왔다
tls/tls.sh issue             # VM 전용 CA(처음 한 번, ~/pmart/.pmart-tls/ca) + 서버 인증서(SAN = 고정 IP)
./gen-apps.sh && ./gen-compose.sh
cd ../launcher
./2-compose.sh first         # setup,backoffice,mfc,mail,cdc + 인프라 전부(감시·로그 포함). 처음이면 Vault init 이 저절로
./7-web.sh up                # 백오피스 5개 + Swagger UI
./6-seed-all.sh              # 전체 시험 데이터(몇 시간)
```

PC 에서 CA 를 믿게 한다(브라우저 경고 없이 HTTPS):

```bash
ops/run-vm.sh ca                                      # VM CA 인증서 → ~/.pmart-vm-ca.crt
powershell -NoProfile -File ops/trust-ca.ps1          # 현재 사용자 "신뢰할 수 있는 루트"에 넣는다(관리자 권한 불필요)
```

## 4. 평소

| 할 일 | 어디서 | 명령 |
|---|---|---|
| VM 켜기·끄기 | PC | `ops/run-vm.sh start`(새 임시 IP — 방화벽 갱신·DuckDNS 반영까지 기다림) · `stop`(끄면 VM·IP 요금 없음 — 디스크 요금만) |
| 묶음 바꾸기 | VM | `launcher/2-compose.sh <묶음>`(다른 묶음 앱은 내려감) 또는 `launcher/2-up.sh shop,mfc` |
| 상태 | VM | `launcher/3-status.sh` |
| 내 IP 가 바뀜 | PC | `ops/run-vm.sh myip` |
| 터널(폰·시뮬레이터·Prometheus) | PC | `ops/run-vm.sh tunnel`(창 하나를 쓴다) |
| 폰 앱 | PC | `ops/app.sh customer`(터널을 켠 상태에서 — `launcher/app-connect.md`) |
| 저장소 갱신 | PC | `ops/run-vm.sh upload`(같은 파일은 덮어쓴다. VM 의 `runtime/.env` 는 올리지 않는다) |

## 5. 이미지 빌드 (별도 빌드 VM)

빌드는 실행 VM 에서 하지 않는다(Native 빌드 하나가 최대 11.6GB). 빌드할 때만 빌드 VM 을 만들고, 이미지를 확인하면 지운다.

```bash
ops/build-vm.sh create       # c3-highcpu-22 · 100GB · Spot  ※ 비용(머신 바꾸기 PMART_BUILD_TYPE=)
ops/build-vm.sh upload       # pmart-native·pmart-backend(.config-repo 포함)·pmart-clients·시뮬레이터 → ~/pmart, 빌드 .env
ops/build-vm.sh login        # Docker Hub(piaa73) — 토큰은 PC 의 ~/.pmart-cloud/dockerhub-token/pmart-token.txt 에서 stdin
ops/build-vm.sh run api-gateway web   # 고른 것만 다시 빌드(§0). 인자 없이 run = 전부(53 + web + sim, 몇 시간)
ops/build-vm.sh status       # 진행
ops/build-vm.sh push         # 사용자가 요청할 때만 — Hub API 로 이미 있는 태그는 건너뜀
ops/build-vm.sh fetch        # images.env·versions.env·runtime 파일 → PC
ops/build-vm.sh delete       # VM·디스크 삭제 + instances·disks·addresses 목록 확인
cd runtime && ./gen-apps.sh && ./gen-compose.sh      # PC 에서 — 그다음 ops/run-vm.sh upload
```

- api-gateway 는 `config-home/api-gateway-home.yml`(HTTPS 8443 조건)을 AOT 가 굳히므로, 이 파일이 바뀌면 **다시 빌드**해야 한다(태그 입력 해시에 들어간다).
- 웹 이미지 태그는 `<clients>-b<backend>-w<webs 해시>` — nginx 설정만 바뀌어도 새 태그.

## 6. 메모리 (42GB)

인프라는 늘 켠다(끄는 옵션 없음). 앱 힙 기본은 Native 512m · JVM 1g, ES 2g, Kafka 2g, PostgreSQL 공유 버퍼 1GB.
`all` + 감시·로그 ≈ 21~23GiB 는 **추정치**다 — VM 에서 `runtime/measure-profiles.sh all` 로 잰 값을 `docs/compose-profiles.md` 에 적는다.

## 7. 끝낼 때

- 잠깐 안 쓸 때: `ops/run-vm.sh stop`.
- 완전히 그만둘 때: `ops/run-vm.sh delete`(VM·디스크·고정 IP·방화벽, **DB 데이터도 지워진다**). 그 뒤 `instances`·`disks`·`addresses` 목록이 비었는지 본다.
- 비용 추정(인수인계서 §10-3, 일반 요금 기준 — 조회한 값 아님): 실행 VM 시간당 약 $0.31(Spot 이면 더 쌈), 디스크 100GB 한 달 약 $12, 고정 IP 는 VM 을 끈 동안 시간당 약 $0.01. 만들기 직전에 가격을 다시 조회한다.

## 8. 알려진 한계

- 폰 debug 빌드는 VM CA 를 믿지 않는다 → 폰은 SSH 터널의 게이트웨이 HTTP(18080)를 쓴다. 직원 앱(MFC 앱)의 Keycloak 로그인 화면은 `https://<IP>:8443/iam` 이라 폰에서 열리지 않는다(고객·라이더 앱은 된다).
- Alertmanager 는 받는 곳이 없다(화면에서만). LAN 의 watch.sh 지표(`pmart_kafka_*`·`pmart_search_index_*`)와 Windows 디스크·Kafka 3노드 경보는 옮기지 않았다.
- Elasticsearch 는 하나다(상품 검색 + 로그). LAN 은 둘(es-search·es-logs, ADR-0038). 로그 크기는 log-janitor 가 색인 1GB·전체 4GB 로 막는다.
