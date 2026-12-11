# launcher/ — PMart Native 실행기 (GCP VM, 2026-12-02~)

**VM 의 SSH 창에서** 이 폴더로 와서 번호 순서대로 실행한다(개발자 PC 에서 `ops/run-vm.sh ssh`). VM 만들기·인증서·주소는 [`docs/vm-setup.md`](../docs/vm-setup.md).

```bash
cd ~/pmart/pmart-native/launcher
./2-compose.sh backoffice
```

실제 일은 `../runtime` 의 스크립트가 한다. 이 폴더의 파일은 그것을 순서대로 부르기만 한다. `runtime/` 의 파일별 역할은 [`../runtime/README.md`](../runtime/README.md).
개발자 PC 에서 도는 것(VM 만들기·터널·폰 앱·CA 신뢰)은 [`../ops/`](../ops) 에 있다.

## 이 폴더 (번호 = 쓰는 순서)

| 파일 | 언제 | 하는 일 |
|---|---|---|
| `0-keys-save.sh` · `1-keys-fetch.sh` | **준비** — 처음 한 번·키가 바뀔 때 | 드라이브 묶음 → 키 폴더 `~/pmart/pmart-keys`(컨테이너 안 띄움). 키는 켤 때 Vault 에 채운다 |
| `2-compose.sh <묶음>` · `2-compose.sh down [묶음]` | 켤 때 | `docker compose -f runtime/compose.<묶음>.yml up -d --remove-orphans` + 앱 UP 기다림. 묶음 하나만 |
| `2-up.sh <묶음[,묶음]>` | 켤 때(여러 묶음) | `runtime/up.sh` 로 켜기 + 앱 UP 기다림 |
| `3-status.sh` | 아무 때 | 앱 상태·메모리·시뮬레이터 |
| `4-staff.sh` | 필요할 때 | 시험 직원·로그인 확인(`login` — 게이트웨이 HTTPS 로 끝까지) |
| `5-seed.sh` · `6-seed-all.sh` | 처음 한 번 | 작은/전체 시험 데이터 |
| `7-web.sh up`·`down`·`status` | 필요할 때 | 백오피스 웹 5개 + Swagger UI(nginx 하나, 정적만) → `https://<IP>` · `:8444`~`:8447` · `:8090` |
| `7-sim.sh up`·`down`·`status` | 필요할 때 | 시뮬레이터 컨테이너(MFC·라이더·CDC) → VM 127.0.0.1:15180~15182(PC 에서는 터널로) |
| `8-rag-docs.sh` | 문서를 고쳤을 때 | RAG 문서(`pmart-all-docs`)를 chunking-service 로 보내 색인(웹훅 대신, 다시 돌려도 됨). 먼저 PC 에서 `ops/run-vm.sh upload`, VM 에서 `./2-up.sh ai` |
| `9-down.sh` | 끌 때 | 전부 끄기(데이터 남음) |
| `_common.sh` | — | 경로·공통 확인(직접 부르지 않음) |
| `app-connect.md` | — | 폰 앱 연결 안내(PC 의 `ops/app.sh`) |
| `native-secrets.sh` | — | 백엔드 파일 사본(있을 때만, Git 제외) |

## 명령어 모음 (VM)

```bash
cd ~/pmart/pmart-native/launcher   # 항상 여기서

# --- 처음 한 번 ---
./0-keys-save.sh                      # (선택) 드라이브 링크·묶음 암호 저장 — 직접 입력, 안 보임
./1-keys-fetch.sh                     # 드라이브 묶음 → ~/pmart/pmart-keys
./2-compose.sh first                  # 첫 기동(setup,backoffice,mfc,mail,cdc + 인프라 전부, Vault init 자동)
./7-web.sh up                         # 백오피스 화면
./6-seed-all.sh                       # LAN 과 같은 전체 시험 데이터(몇 시간, 다시 돌려도 된다)
./4-staff.sh                          # (선택) 백오피스 시험 직원 staff1@pmart.com(HOME-STAFF-1, MD)

# --- 켜기 / 상태 / 끄기 ---
./2-compose.sh shop                   # 묶음 하나(다른 묶음 앱은 내려감 — 인프라·데이터는 그대로)
./2-up.sh checkout,backoffice         # 여러 묶음
./3-status.sh
./9-down.sh

# --- 직원 로그인 ---
./4-staff.sh HOME-STAFF-2 MFC_MANAGER MFC-BJG-01   # 운영자ID 역할 센터
./4-staff.sh login mfc-backoffice     # 로그인 끝까지 시험(https://<IP>:8443 — VM CA 로 확인)

# --- 키가 바뀌었을 때 ---
rm ~/pmart/pmart-keys/<바뀐 파일> && ./1-keys-fetch.sh && ./2-compose.sh <묶음>

# --- 로그 ---
docker logs --tail 100 pmart-home-<앱>-1          # 모아 보기는 Kibana https://<IP>:5601
```

- 묶음: `setup` `shop` `checkout` `delivery` `mfc` `cdc` `backoffice` `search` `ai` `mail` `all`, `first`(= setup,backoffice,mfc,mail,cdc). 자세히 `docs/compose-profiles.md` §3
- 인프라는 늘 켠다(42GB — 끄는 옵션 없음): DB·Kafka·Vault·Keycloak·ES·Zipkin·pgvector + 감시(Prometheus·Alertmanager·Grafana·지표 수집기) + 로그(Kibana·logstash-logs·filebeat·log-janitor)
- `mail` 묶음: 메일 서버·mail-provisioner·웹메일. **새 직원을 등록할 때만** 켠다
- 시뮬레이터가 쓰는 관리자 계정(`<MFC 센터 관리자>`·`<시험 관리자>`·센터 관리자)은 `6-seed-all.sh staff` 끝의 `sim_accounts.py` 가 만든다

## 전체 시험 데이터 (`6-seed-all.sh`) — 2026-11-30 PC 6 실측(VM 에서는 아직 안 잼)

LAN 과 같은 데이터를 승인·정식 입고·인사 등록 경로(API)로 넣는다. DB 에 직접 넣지 않는다. 원본은 `~/pmart/pmart-seed/`(PC 에서 `ops/run-vm.sh upload` 가 같이 올린다).

| 단계 | 넣는 것 | 결과(PC 6) |
|---|---|---|
| `base` | 부산진구 센터·카테고리·권역·시험 상품 7 | 승인 |
| `products` | LAN 상품 정본 seed-v2 — 카테고리 76노드·상품 504·이미지 4,006·가격 504·부산진구 취급 | 게시 |
| `display` | 홈 진열 편성 v18·배너 15·진행 중 행사 8(LAN 게시 편성 사본, `runtime/seed-display.sh` — 원본 2026-12-03 추가) | 게시 |
| `centers` | MFC 4곳(목포·세종·춘천·부산남구)·CDC01 + 시간표·배송 권역 5·MFC 5곳 취급 504, Keycloak 메일 설정 | 승인 |
| `mfc-cells` | MFC 칸(부산진구 11-24 고정본·목포 복사·세종/춘천/부산남구 위치 파일·넓은 칸 랙) | 15,529 · 15,529 · 18,056 · 9,804 · 13,540 |
| `mfc-stock` | MFC 재고 503 SKU(예정 → 수령 → 품질검사 → 적치) | 센터마다 약 9,671 |
| `staff` | 직원 235 — MFC 작업자 202·센터 관리자 4·CDC 29. **mail 묶음 필요** | 발급 DONE 235 |
| `cdc` | 칠곡 CDC 위치 43,958·피킹면 21,846·통로 피킹 방식 87·취급·안전량 0·시작 재고 | 1,060줄·188,180개 |
| `tms` | 칠곡 간선 운송사·정규차·기사 25·고정 노선 RT-01~10 | 등록 |

- 시험 직원 로그인: `<아이디>@pmart.com` / `pmart-local`(로컬 공개 시험값). 사서함은 웹메일(터널 http://localhost:18190)에서 같은 아이디로.
- 업무 흐름 시험: 백엔드 LAN 확인 스크립트(`deploy/lan/checks/*_e2e.py`)도 `runtime/lan-seed.sh <스크립트>` 로 돌린다.
  - 반품·교환 스모크(서버 반영 직후): `runtime/lan-seed.sh return_exchange_e2e.py --account <시험 고객ID>` — 기본은 아무것도 만들지 않고(자격 조회 0.21.0 칸·거절 검사·사진 버킷), `--create` 를 붙이면 하자·변심 반품을 실제로 만든다. 계정은 auth 허용 목록(`PMART_DEV_CUSTOMER_ACCOUNTS`)에 있어야 한다.

## 키는 어디서 오나

```
구글 드라이브 묶음(.enc) ──1-keys-fetch.sh──▶ ~/pmart/pmart-keys ──켤 때마다(vault-setup)──▶ 로컬 Vault ──▶ config-server ──▶ 앱
```

- 원본은 키 폴더의 파일이다. `up` 은 인터넷·드라이브를 쓰지 않는다. 키 폴더가 비어 있어도 환경은 뜬다 — 결제(Toss)·카카오 같은 외부 연동만 안 된다.
- 이미지 빌드(빌드 VM)에는 키를 쓰지 않는다(이미지는 공개).
- 이미 있는 **다른 내용의** 파일은 덮어쓰지 않는다 — 새 값을 받으려면 그 파일을 지우고 다시 받는다.

### 비밀값 위치 (모두 Git 밖, VM ~/pmart 아래)

| 위치 | 들어 있는 것 | 지우면 |
|---|---|---|
| `~/pmart/pmart-keys/` | 외부 API 키 파일 12개(= 드라이브 묶음) | `1-keys-fetch.sh` 로 다시 받는다 |
| `~/pmart/.pmart-vault/` | Vault 열쇠(`unseal-keys`·`root-token`·`init.json`·`config-server/`) + 드라이브 링크·암호 + 라이더 토큰 서명키(`rider-auth/`) + 시뮬레이터 비밀(`sim-secrets/`) | Vault 데이터를 못 연다 — Docker 볼륨 `pmart-home_vaultdata` 만 지우고 다시 켠다(새로 init, 키 파일에서 다시 채움) |
| `~/pmart/.pmart-tls/` | VM 전용 CA 개인키·인증서(`ca/`), 서버 인증서(`server/`) | CA 를 지우면 PC 마다 CA 를 다시 넣어야 한다(`ops/trust-ca.ps1`) |
| `runtime/.env` | `PMART_PUBLIC_HOST`, (선택) 키 파일에 없는 값 | `.env.example` 에서 다시 |

비밀이 아닌 것(공개된 로컬 고정값): Keycloak 시험 계정 비밀번호 `pmart-local`, Grafana `admin`/`pmart-local`, 로컬 전용 해시 키 3개(라이더 면허·검색·직원 CSRF).

### 링크 두 가지 — 헷갈리지 않기

| 드라이브 파일 | 쓰는 곳 | 넣는 명령 |
|---|---|---|
| `pmart-native-secrets…enc` | 이 VM 환경 | `./0-keys-save.sh` |
| `pmart-vault-…snap` | LAN Vault 복원(PC 1) | 백엔드 `vault-remote.sh snapshot-url-save` |

## 문제가 생기면

- 앱이 UP 이 아니다: `./3-status.sh` 로 어느 앱인지 보고 `docker logs pmart-home-<앱>-1`, 또는 Kibana·Grafana
- 브라우저가 인증서 경고: PC 에 VM CA 를 넣었는지(`ops/trust-ca.ps1`), 서버 인증서 SAN 이 지금 IP 인지(`runtime/tls/tls.sh show`)
- 브라우저 콘솔에 CORS 오류: 연 주소가 `https://<PMART_PUBLIC_HOST>[:844x]` 인지(IP 가 다르면 게이트웨이가 거절한다 — `config-home/api-gateway-home.yml`)
- 화면이 안 열린다(시간 초과): 내 IP 가 바뀌었다 → PC 에서 `ops/run-vm.sh myip`
