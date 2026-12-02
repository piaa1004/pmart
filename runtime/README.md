# runtime/ — docker compose 로 VM 환경 띄우기 (GCP VM 42GB, 2026-12-02~)

이 폴더만 있으면 `docker compose` 로 환경을 띄울 수 있다. 명령은 모두 **VM 의 이 폴더(`~/pmart/pmart-native/runtime`)에서** 한다.
VM 만들기·HTTPS 인증서·브라우저 주소·빌드 VM 은 [`../docs/vm-setup.md`](../docs/vm-setup.md). `../launcher/` 는 아래 명령을 번호 순서로 묶어 둔 단축 스크립트다.

## 1. 처음 한 번

```bash
cd ~/pmart/pmart-native/runtime
cp .env.example .env         # PMART_PUBLIC_HOST=<VM 고정 IP> 는 꼭. 외부 키 폴더 기본 ~/pmart/pmart-keys
[ -d pmart-config ] || ./fetch-config.sh     # versions.env 의 커밋으로 pmart-config(→ pmart-config/, Git 밖)
tls/tls.sh issue             # VM 전용 CA(처음 한 번) + 서버 인증서(SAN = PMART_PUBLIC_HOST) → ~/pmart/.pmart-tls
./gen-apps.sh && ./gen-compose.sh
docker login                 # 익명 pull 횟수 제한 피하기(받기만 하므로 읽기 전용 토큰이면 된다)
```

## 2. 켜기 — 묶음 compose 파일 하나로

```bash
docker compose -f compose.first.yml up -d                  # 처음 — 시험 데이터 넣을 묶음(setup·backoffice·mfc·mail·cdc)
docker compose -f compose.shop.yml up -d --remove-orphans  # 평소 — 묶음 하나(Vault 준비 + 인프라 전부 + 그 묶음 앱)
docker compose -f compose.web.yml up -d                    # 화면(백오피스 5개 + Swagger UI) — 덧붙여 켠다(--remove-orphans 없이)
./check-apps.sh                                            # 앱 상태·헬스(모두 UP 까지 1~2분)
```
- 인프라는 모든 묶음 파일에 다 들어 있다(42GB — 끄는 옵션 없음): netns·postgres·kafka·connect·vault·config-server·redis·s3·elasticsearch·keycloak·ai-postgres·zipkin + **감시**(prometheus·alertmanager·grafana·es-exporter·kafka-exporter) + **로그**(kibana·logstash-logs·log-shipper(filebeat)·log-janitor). logstash(검색 색인)는 상품 색인이 도는 묶음에만.
- Vault 준비도 파일 안에 있다: `vault-keys`(로컬 라이더 서명키 처음 한 번) → `vault-setup`(처음이면 init — 열쇠는 `~/pmart/.pmart-vault/`, **지우지 않는다** · 풀기 · 키 폴더의 값을 Vault 에 채우기)가 끝난 뒤 config-server·앱이 뜬다.

| 파일 | 서비스 | 쓰임 |
|---|---|---|
| `compose.setup.yml` | 42 | 센터·상품 등록(시험 데이터 넣기) |
| `compose.shop.yml` | 43 | 고객앱 로그인·상품·검색·장바구니 |
| `compose.checkout.yml` | 53 | + 주문·결제·취소 |
| `compose.delivery.yml` | 58 | + 배송(라이더) |
| `compose.mfc.yml` | 39 | MFC 직원 업무 |
| `compose.cdc.yml` | 40 | CDC·운송 |
| `compose.backoffice.yml` | 36 | 백오피스·승인 |
| `compose.search.yml` | 34 | 상품 검색·색인 사본 |
| `compose.ai.yml` | 36 | RAG 질문·문서 청크·임베딩 |
| `compose.mail.yml` | 32 | 직원 계정 발급 메일(새 직원 등록 때만) |
| `compose.first.yml` | 61 | **첫 기동·시험 데이터 넣기**(setup·backoffice·mfc·mail·cdc) |
| `compose.all.yml` | 83 | 전부 |
| `compose.web.yml` · `compose.sim-{mfc,rider,cdc}.yml` | 2 | 덧붙여 켜는 화면(netns + 그 컨테이너 하나) |

서비스 수는 2026-12-02 생성 기준(인프라 30여 개 포함). 묶음마다 뜨는 앱은 `../docs/compose-profiles.md` §3.

### 묶음 바꾸기·보기·끄기
```bash
docker compose -f compose.mfc.yml up -d --remove-orphans   # 다른 파일로 다시 up — 인프라는 그대로, 앱만 바뀐다(화면 컨테이너도 내려간다 → 다시 덧붙여)
docker compose -f compose.mfc.yml logs -f --tail 100 mfc-inventory-service
docker compose -f compose.mfc.yml down --remove-orphans    # 끄기 — 데이터(DB·Vault·검색 색인·지표·로그)는 볼륨에 남는다
```
- **`down -v` 는 쓰지 않는다** — 데이터 볼륨이 지워진다(시험 데이터를 몇 시간 다시 넣어야 한다).
- 여러 묶음을 함께: `COMPOSE_PROFILES=shop,mfc ./up.sh up -d`(아래 3).

### 화면 — 묶음 파일로 켠 뒤 덧붙여
| 화면 | 주소 | 켜기 | 그것만 끄기 |
|---|---|---|---|
| 백오피스 5개 + Swagger UI | `https://<IP>`·`:8444`~`:8447`·`:8090` | `docker compose -f compose.web.yml up -d` | `docker compose -f compose.web.yml rm -sf web` |
| MFC · 라이더 · CDC 시뮬레이터 | VM 127.0.0.1:15180 · 15181 · 15182(PC 는 `ops/run-vm.sh tunnel`) | `docker compose -f compose.sim-mfc.yml up -d` 등 | `… rm -sf sim-mfc` 등 |

## 3. 같은 일을 profile 로 — `up.sh`

`compose.<묶음>.yml` 은 `infra.yml` + `apps.yml` 을 묶음마다 펼친 것이다. 원래 두 파일을 profile 로 쓰려면:
```bash
COMPOSE_PROFILES=shop ./up.sh up -d          # = docker compose -f compose.shop.yml up -d
COMPOSE_PROFILES=shop,mfc,web ./up.sh up -d  # 여러 묶음 + 화면
./switch.sh mfc                              # 인프라는 둔 채 앱 묶음만 바꾸기
./up.sh down                                 # 전부 끄기(데이터 유지)
```

## 4. 주소와 HTTPS

- 공개(GCP 방화벽 — 사용자 IP 만): 443·8444~8447 백오피스, 8443 게이트웨이, 8090 Swagger UI, 3000 Grafana, 5601 Kibana. 인증서는 모두 `~/pmart/.pmart-tls/server`(→ 컨테이너 `/etc/pmart-tls`).
- 127.0.0.1 만: 18080 게이트웨이 HTTP · 18180 Keycloak 관리 · 19090 Prometheus · 19095 Alertmanager · 19411 Zipkin · 18190 웹메일 · 15180~15182 시뮬레이터.
- **nginx 는 정적 파일만 준다.** 브라우저는 게이트웨이 `https://<IP>:8443` 을 직접 부르고, CORS 는 게이트웨이(`config-home/api-gateway-home.yml`)가 처리한다.
- 직원 로그인: 게이트웨이 → Keycloak 화면(`https://<IP>:8443/iam`, 게이트웨이가 중계 — LAN 과 같은 방식) → employee-auth 콜백 → 백오피스. 주소는 모두 `PMART_PUBLIC_HOST` 에서.

## 5. 컨테이너가 뜨는 순서

compose `depends_on` 이 지킨다.
1. `netns` — 모든 컨테이너가 같은 네트워크(같은 localhost)를 쓴다. 호스트 포트는 여기만.
2. `vault` → `vault-keys` → `vault-setup`(한 번 돌고 끝).
3. `postgres`(15432)·`kafka`(19092) healthy 까지. `redis`·`s3`·`elasticsearch`·`ai-postgres`·`keycloak`·`zipkin`·감시·로그는 같이 뜬다.
4. `config-server`(8888) — vault healthy·vault-setup 끝 뒤.
5. `connect` → `connector-registrar`(Outbox 커넥터 등록), `es-init`(검색 색인 + 로그 ILM) → `logstash`·`logstash-logs`, `kibana` → `kibana-init`(데이터 뷰).
6. 앱(Native) — config-server 가 뜨고 postgres·kafka healthy 뒤. 늦게 뜨면 `restart: on-failure:5` 로 다시.

## 6. 시험 데이터

빈 DB 로 뜬다. 데이터는 API 로 넣는다(DB 에 직접 넣지 않음): 전체는 `../launcher/6-seed-all.sh`(`compose.first.yml` 로 띄운 뒤, 몇 시간), 작게는 `../launcher/5-seed.sh`. 원본은 `~/pmart/pmart-seed/`(Git 밖).

## 7. 이 폴더의 파일

```
runtime/
├─ ① 띄우기(compose)
│  ├─ compose.<묶음>.yml        묶음 하나 = 파일 하나(앱 + 인프라 전부, profiles 없음)                [생성·커밋]
│  ├─ infra.yml                 인프라 정본: netns(포트)·DB·Kafka·Vault·config-server·ES·Keycloak·감시·로그·메일·web·시뮬레이터
│  ├─ apps.yml                  앱(profiles 붙음) — profiles.txt 에서 만든다                          [생성·Git 제외]
│  ├─ up.sh · switch.sh         docker compose -f infra.yml -f apps.yml 래퍼 · 앱 묶음만 바꾸기
│  └─ check-apps.sh             떠 있는 앱의 상태·재시작·헬스·기동 시간
├─ ② 무엇을 어떤 판으로
│  ├─ profiles.txt              <앱> <묶음...> — 앱 묶음의 정본
│  ├─ images.env                앱마다 이미지 태그(빌드 VM 이 갱신 — ops/build-vm.sh fetch)
│  ├─ versions.env              고정한 백엔드·pmart-config 커밋, JVM 앱(scripts/sync-runtime.sh 가 만듦)
│  ├─ gen-apps.sh               profiles.txt + images.env → apps.yml + monitoring/targets-apps.yml
│  └─ gen-compose.sh            infra.yml + apps.yml → compose.<묶음>.yml — 이미지 push 뒤
├─ ③ 설정(config-server 가 앱에 내려줌)
│  ├─ pmart-config/             고정 커밋의 pmart-config 사본                                         [생성·Git 제외]
│  ├─ config-home/              VM 덧붙임 <앱>-home.yml 등 — 게이트웨이 HTTPS·CORS, employee-auth 주소(${PMART_PUBLIC_HOST})
│  └─ fetch-config.sh
├─ ④ 비밀(Vault)  vault/ · vault-home/(listener·vault-setup.sh·rider-key.sh) · vault-local.sh
├─ ⑤ HTTPS        tls/tls.sh — VM 전용 사설 CA·서버 인증서(LAN CA 와 섞지 않는다)
├─ ⑥ 인프라가 처음 뜰 때 붙이는 것
│  ├─ init/ · connectors/ + connector-registrar.sh · es-indices/ + es-init.sh · logstash/(검색 색인)
│  ├─ keycloak/                 직원 로그인 realm(VM 판 — 콜백 = ${PMART_PUBLIC_HOST})·로그인 화면 테마
│  ├─ monitoring/               prometheus.yml·alert-rules.yml·alertmanager.yml·grafana/(LAN 에서 옮김) + targets-apps.yml[생성]
│  ├─ logging/                  filebeat.yml·logstash.yml·pipelines-logs.yml·logs.conf·log-janitor.sh(LAN 에서 옮김)
│  └─ api-docs/                 Swagger 명세(백엔드 contracts/openapi, servers = 게이트웨이 자리) — sync-runtime.sh
├─ ⑦ 시험 데이터    seed-*.sh·*.py · lan-seed.sh + lan-seed-*.py · mail-local.sh
├─ ⑧ 직원 로그인 확인  keycloak-staff.sh · keycloak-login-test.py(https://<IP>:8443, VM CA 로 확인)
├─ ⑨ 측정           measure-profiles.sh · mem-snapshot.sh(VM cgroup v2)
└─ ⑩ 빌드 VM 만     Dockerfile.scratch · Dockerfile.distroless
```
- 생성 파일(`apps.yml`·`compose.*.yml`·`pmart-config/`·`monitoring/targets-apps.yml`)은 손으로 고치지 않는다.
