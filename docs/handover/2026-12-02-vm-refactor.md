# 인수인계서 — 2026-12-02 세션 전체 (fork clone → GCP VM 전용 리팩토링)

이 문서는 2026-12-02 한 세션에서 한 일을 **처음부터 끝까지 빠짐없이** 적은 것이다. 다음 세션은 이 문서 → `docs/vm-setup.md` → `docs/vm-refactor-2026-12-02.md` 순서로 읽는다.

- 작업 폴더: `C:\development\pmart\pmart_app`(개발자 PC, Windows 11, Git Bash·PowerShell)
- 이 PC: 메모리 18GB(남은 메모리 약 2.4GB였음) — Native 빌드 불가. **로컬 Python 없음**(Microsoft Store 별칭만 있음 → 검사는 docker `python:3.12-alpine`), Node v24.18.1 있음
- **커밋 0건, Docker Hub push 0건, GCP 리소스 생성 0건.** 모든 변경은 `pmart-native` 작업 트리에만 있다(커밋 안 됨)

---

## 0. 한눈에

| 항목 | 상태 |
|---|---|
| fork 6개 clone | 완료(`origin`=SOS040 fork, `upstream`=code-and-pick) |
| 인수인계서 `HANDOVER-2026-12-02.md` 읽고 VM용 compose 만들기 | 1차로 `infra.vm.yml`+`compose.vm.*` 를 만들었다가 → 리팩토링에서 **없애고 `infra.yml` 에 합침** |
| 이미지 | `images.env` 태그 57개가 `soyeong111` 에 **없음**. 빌드 VM 으로 전부 다시 빌드해야 함(승인 대기) |
| nginx 단일화 문서 검토 | 완료(파일 수정 없음) — §4 |
| pmart-native → GCP VM 42GB 전용 리팩토링 | 코드·설정 **완료**, 문서 **일부 남음**(§9) |
| 검증 | 정적 검사만(bash -n, compose config, nginx -t·기능 시험). **실제 빌드·VM 기동 안 함** |

---

## 1. 대화 순서 (사용자 메시지 원문과 한 일)

1. **"이 파일 안에 내 깃허브에 fork 해둔 파일 전부 가져와줘."**
   - GitHub 계정 **SOS040** 의 fork 6개를 `C:\development\pmart\pmart_app` 에 clone. 원본은 모두 `code-and-pick` 조직.
   - 각 저장소: `origin` = 내 fork, `upstream` = 원본(`git fetch upstream` 가능).

   | 폴더 | HEAD(세션 끝) | 작업 트리 변경 |
   |---|---|---|
   | `pmart-backend` | `e2cbaed` | 없음(단, `deploy/lan/.config-repo` 에 pmart-config clone 추가 — 아래 3) |
   | `pmart-clients` | `56491a8` | 없음 |
   | `pmart-native` | `4ddd865` | **82개**(§6 목록) |
   | `pmart-mfc-simulation` | `4f08c7f` | 없음 |
   | `pmart-rider-simulation` | `dd1eec7` | 없음 |
   | `pmart-cdc-simulation` | `999ecf4` | 없음 |

2. **"그리고 내가 이 폴더 안에 md 파일 하나 올려뒀어. 인수인계서거든? 확인해서 진행해줘."**
   - `pmart_app/HANDOVER-2026-12-02.md`(GCP 42GB VM 용 묶음별 compose 다시 쓰기) 를 읽음. 목차: §1 목표, §2 시작 전 확인, §3 규칙, §4 원래 폴더 상태, §5 compose 구조, §6 실측 메모리, §7 VM 운용(미확정), §8 끝 모습, §9 Native 빌드 기록(2026-12-01 GCP VM, 922a386 판 49개 → soyeong111 push 12:02~12:08 UTC), §10 gcloud 기록(프로젝트·크레딧·주의).
   - §2 에 따라 질문 4개 → 사용자 답:
     - "**내가 fork한 것을 기준삼고, 이제 작업은 fork된 나의 깃허브를 참조하여 진행한다.**"
     - "**fork된 파일 기준**"
     - "**생성기 고치기 (Recommended)**"
     - "**인수인계서대로 해줘**"
   - 1차 결과(나중에 리팩토링으로 대체됨): `runtime/infra.vm.yml`(VM 힙·mem_limit·`SECRETS_DIR=../../pmart-keys`), `gen-compose.sh` 에 `PMART_TARGET=vm` → `compose.vm.<묶음>.yml` 16개, `up.sh` 에 같은 처리, 문서 §3-2. 서비스 수 shop 33·all 73(옛 구조).
   - **Docker Hub API 확인**: fork `images.env` 태그 57개가 **heeji4445 에만 있고 soyeong111 은 57/57 404**. soyeong111 에는 922a386 판 49개뿐(저장소 52개, 마지막 변경 2026-12-01 12:08 UTC). 선택지 3개를 제시함.

3. **"그냥 1번으로 해. 도커 허브는 본인 계정으로 해야한다니까??"**
   - 1번 = fork 판을 soyeong111 로 빌드·push. 이 PC 로는 불가(메모리) → 인수인계서 §9 처럼 GCP 빌드 VM 으로 하려 함.
   - 한 것: `pmart-backend/deploy/lan/.config-repo` 에 **`code-and-pick/pmart-config` clone**(빌드에 필요한 config 커밋 `7fb2c63` 을 받으려고 — 백엔드 git 에서 제외되는 폴더). 스크래치 폴더에 VM 시작 스크립트 `startup.sh` 작성.
   - GCP VM 생성은 **권한 확인에서 막혀 만들어지지 않음**. 저장소 tar 만들기는 사용자가 거절.
   - 계획했던 것: 고정 판(백엔드 `4b03ac0`, config `7fb2c63`)으로 앱 53 + web + sim 3 빌드, 약 6시간·크레딧 $3 안팎.

4. **"너 지금 뭐하고 있어?"** → 멈추고 한 것·하려던 것 보고(위 3).

5. **"지금 도커 허브에 새로 푸시한 이미지 있어?"** → **없음.** Hub API 로 확인: soyeong111 저장소 52개, 마지막 변경 2026-12-01 12:08 UTC(인수인계서 §9 push 와 일치). 이 세션은 읽기만.

6. **"nginx-단일화-백오피스-정적서빙.md 파일 확인해서 검토만 해봐."** → §4 검토 결과(파일 수정 없음).

7. **"엔진X서버는 한 대로 백오피스 5대를 동시에 열수있는건지 알려줘."** → 된다. nginx 한 프로세스가 `listen` 5개(443·8444~8447)를 받고 포트별 `server`/`map` 으로 앱 폴더를 고른다. 이벤트 방식(워커=코어 수, 워커당 1024 연결)이라 정적 파일 부하는 작다. 함께 멈추는 것(재시작 시 5개 화면 새로 받기가 잠깐 끊김), 포트가 달라 localStorage 는 앱마다 분리·쿠키는 호스트 단위(지금과 같음).

8. **"지금 구조가 그거인지 알려줘."** → LAN(PC 4)은 nginx **5대**(`render.sh` 408~503행, 컨테이너마다 80/443, compose 가 8081:80·8444:443 처럼 나눔, 같은 `backoffice/nginx.conf`, API 는 브라우저 → 게이트웨이 8443 직접, CORS 는 게이트웨이). 그때 pmart-native 는 nginx **1대**(5173~5177, `map $server_port`, **`/api/` 를 게이트웨이 localhost:8080 으로 프록시하고 Origin 을 지움**).

9. **"지금 pmart-native 정책이 단 하나의 엔진엑스 서버가 다섯개의 리액트 spa 앱을 호스팅하는 구조이니?"** → 예(근거: 그때 CLAUDE.md·`docs/web-containers.md`·`infra.yml` 의 `web` 하나·`webs/default.conf`). 개발 서버(`npm run dev:local`)와는 포트가 겹쳐 하나만.

10. **"그렇다면 이와 관련된 이 부분이 api-gateway의 cors에 적용되어 있니?"** → **아니오.** `pmart-config/api-gateway-local.yml`(7fb2c63 과 최신 147f141 같음): `allowed-origins: http://localhost:5173,http://localhost:3000`, `credentialed-origins: http://localhost:5173,http://localhost:5174`. 5175~5177 없음. CORS 판단은 `GatewaySecurityConfig.corsSource()`(154행) 하나. pmart-native 는 nginx 프록시 + Origin 제거로 피해 갔음. LAN `api-gateway-lan.yml` 30행에는 HTTPS 출처 5개 + 개발용 localhost:5173~5176(**5177 없음**).

11. **"미쳤냐? 왜 nginx을 프럭시로 사용하는데 미친놈아!!!!"**
    - 그 프록시는 이 세션이 만든 게 아니라 2026-12-01 커밋 `fc7a3cf`("백오피스 웹 5개 컨테이너")에서 들어온 것임을 설명.
    - **사용자 결정: nginx 는 프록시로 쓰지 않는다 — 정적만, CORS 는 게이트웨이.** (메모리에 저장)

12. **"이제 api-gateway에 cors를 적용할껀데....이 api-gateway는 gcp vm의 도커 컨테이너에서 실행이 될것이고...어쩌면 이 nginx도 동일한 vm에서 동일한 도커 컴포우즈로 실행이 될꺼야..."** → 같은 VM·같은 compose 여도 포트가 다르면 교차 출처라 CORS 필요. 허용 출처는 브라우저 주소창 기준.

13. **"브라우저 입장에서는 동일한 public ip address를 가진 vm에서 실행되는 api-gateway 그리고 nginx...물론 port 넘버가 다르겠지만...."** → 공개 IP 직접 접속으로 이해. 확인 결과:
    - **HTTP 로는 직원 로그인 세션이 안 된다**: `employee-auth-service` `RefreshCookies.java` 쿠키 이름 `__Secure-pmart_ea_rt`, `.secure(true)` → HTTPS(또는 localhost)에서만 저장. 백엔드 코드는 못 고치므로 **HTTPS 필요**(LAN 도 같은 이유, ADR-0057).
    - `return-uris` 가 localhost 고정 → config-home 으로 덮어써야. `KC_HOSTNAME` 변경. realm `sslRequired=none`.
    - API 주소가 웹 이미지에 굳음 → 고정 IP 필요(인수인계서 §9 에서 IP 가 실제로 바뀐 적 있음).
    - 포트 공개 + 방화벽(출발지 = 사용자 IP 권장). PKCE 는 HTTP 대체 구현(`web/core/src/sha256.ts`) 있어 문제없음.

14. **"현재 https 설정 부분 확인해봐...내가 알기론 local ca로 알고 있는데..."**
    - LAN: 사설 루트 CA `CN=PMart LAN Dev Root CA 2026`(10년, openssl, PC 1). 공개 인증서 `deploy/lan/tls/pmart-lan-root-ca.crt` 커밋, 개인키 `deploy/lan/.secrets/tls/`(git 제외, PC 1 만). 서버 인증서 `lan.sh tls-issue <pc>`(1년, SAN = LAN IP·이름·`tls/extra-sans.conf`), `render.sh` 가 `build/<pc>/tls/{cert,key}.pem`. HTTPS 는 입구만(게이트웨이 8443 `spring.ssl.bundle.pem.lan-tls`, nginx 443·8444~8447, Keycloak, Roundcube, 메일). 신뢰 등록 `lan.sh tls-trust`(LocalMachine\Root), 안드로이드는 lan/debug 빌드에만.
    - **pmart-native 에는 HTTPS 설정이 전혀 없었음**(모두 http://localhost). → VM 용 CA 를 **따로** 만들기를 권함("LAN 비밀과 섞지 않는다" 규칙).

15. **"아니 지금하는 작업은 메모리 사양제한 때문에 로컬 호스트 pc가 아니라 gcp vm(42GB)에서 프로파일별 도커 컴포우즈를 실행시켜서 개발을 이어 나가려고 해. 더 이상 LAN 구조가 아니라!!!"** → LAN 이야기를 빼고, 접속 방식 A(SSH 터널, HTTPS 불필요)·B(공개 IP, HTTPS 등 필요)를 제시.

16. **"기존의 LAN 환경에서의 모든 서비스들(데이터베이스, 인프로 모두 포함)은 단 한대의 GCP VM(42GB)에서 프로파일별 도커 컴포우즈 파일들을 개별로 실행시켜서 개발을 이어나가려고 하고 있어"** → LAN ↔ VM 대조표 작성:

    | LAN | VM(그때 pmart-native) |
    |---|---|
    | PC별 postgres | `postgres` 1개(+ `ai-postgres`), 서비스별 DB·계정은 나뉨 |
    | `kafka-1`~`3` | `kafka` 1노드 |
    | `es-search`·`logstash-search` | `elasticsearch`·`es-init`·`logstash` |
    | `rag-pgvector` | `ai-postgres` |
    | nginx 5대 | `web` 1대 |
    | `eureka-server` | 없음(netns `localhost:<포트>`, 의도된 설계) |
    | connect·redis·s3·config-server·keycloak·zipkin·메일 | 같음 |
    | (LAN 에 없음) | vault·vault-keys·vault-setup·connector-registrar·s3-forward |
    | **VM 에 없던 것** | Ollama, prometheus·alertmanager·grafana·kafka-exporter·host-disk·es 지표, es-logs·kibana·logstash-logs·log-shipper·log-janitor, api-docs(Swagger), config-relay, docs-relay |

17. **"아니야 pmart-native는 gcp vm 환경이 타겟이 아니라 메모라 사양이 32gb인 로컬 호스트 PC가 타겟으로 작성되었어...그러니 지금부터는 GCP VM(42GB) 환경으로 전폭적인 리팩토링 작업을 니가 해야해!"**
    - 계획 모드로 조사 → 질문 4개 → 사용자 답:
      - 접속: **공개 IP + HTTPS**
      - PC 지원: **VM 전용으로 전환 (Recommended)**
      - 추가: **감시(Prometheus·Grafana), 로그(Kibana·es-logs), API 문서(Swagger UI)** — Ollama 제외
      - 빌드: **별도 빌드 VM**
    - **"빌드 위치는 별도 빌드 VM 사용하는 것으로 설정하고 반영해줘."**
    - 계획 승인: `C:\Users\ds\.claude\plans\virtual-drifting-kettle-of-def6a7ea-4e49-4ef4-a122-b400b6971ae6.md`
    - 실행 → §5·§6.

18. **"니가 하려고 하는 작업 내역을 리스트업 해줘"** → 남은 문서 일 목록.
19. **"지금까지 니가 한 게 뭔데? … 코드 작업 내역 알려줘."** → 코드 작업 내역.
20. **"이런 내역들은 md 파일로 만들어야지. 앞으로도 그렇게 해줘. 지금 것도 md 로 만들어서줘"** → `docs/vm-refactor-2026-12-02.md` 작성 + 메모리 `work-log-as-md` 저장.
21. **"도커 이미지 새로 빌드해야해?"** → 예, 전부(§8). `vm-refactor` 문서 §9 에 추가.
22. **"지금까지 작업을 하나도 빠짐 없이 인수인계 md 파일로 만들어줘."** → 이 문서.

---

## 2. 사용자 결정·규칙 (모두 유효)

| 결정 | 내용 |
|---|---|
| 기준 저장소 | **SOS040 fork** 를 기준으로 작업 |
| Docker Hub | **`docker.io/soyeong111` 만**. heeji4445 는 pull 용도로도 제안하지 않는다 |
| 실행 대상 | **GCP VM 한 대(e2 맞춤형 6 vCPU · 42GB, Ubuntu 24.04) 전용**. PC 실행 경로 제거. LAN 구조가 아님 |
| 접속 | 고정 공개 IP + HTTPS(VM 전용 사설 CA), 방화벽은 사용자 IP 만 |
| nginx | **정적 파일만. 프록시 금지.** CORS 는 api-gateway |
| 추가 구성 | 감시·로그·Swagger. Ollama 없음 |
| 빌드 | 별도 빌드 VM(e2-highmem-8, 쓸 때만 만들고 지움) |
| 작업 보고 | **작업 내역은 md 파일로** 남긴다(2026-12-02) |

기존 규칙(인수인계서·CLAUDE.md): 백엔드·pmart-clients·pmart-config 파일 수정 금지 / 비밀(`.pmart-vault`, `runtime/.env`, `SECRETS_DIR`)을 채팅·문서·Git 에 넣지 않음 / 커밋·push 는 요청 시만 / VM 생성·push 는 명시적 승인 후, 쓰고 나면 VM·디스크 삭제 / VM 에는 clone 하지 않고 로컬 clone 을 tar 로 올림 / 태그 확인은 Hub API(`docker manifest inspect` 반복 금지) / 서브에이전트 금지 / 명령은 포그라운드.

메모리(`C:\Users\ds\.claude\projects\C--development-pmart-pmart-app\memory\`): `pmart-native-vm-target.md`, `work-log-as-md.md`.

---

## 3. 설계 (리팩토링 결과)

### 3-1. 주소
| 공개(0.0.0.0, 방화벽 사용자 IP) | 무엇 |
|---|---|
| 443 · 8444 · 8445 · 8446 · 8447 | backoffice · hr · mfc · rider · cdc 백오피스(nginx 1개, 정적, TLS) |
| 8443 | api-gateway HTTPS. Keycloak 로그인 화면도 `/iam` 으로 게이트웨이를 거침(백엔드 `keycloak-iam` 라우트) |
| 8090 | Swagger UI |
| 3000 | Grafana(HTTPS, admin / `pmart-local`) |
| 5601 | Kibana(HTTPS) |

| 127.0.0.1 만(PC 는 `ops/run-vm.sh tunnel`) | 컨테이너 포트 |
|---|---|
| 18080 | 게이트웨이 HTTP 8080(폰 앱·시험) |
| 18180 | Keycloak 8180(관리 `/admin`, admin / pmart-local) |
| 19411 | Zipkin |
| 18190 | 웹메일 80 |
| 19090 · 19095 | Prometheus 9090 · Alertmanager 9095 |
| 15180 · 15181 · 15182 | 시뮬레이터 MFC · 라이더 · CDC |

- 공유 netns 라서 포트 충돌을 피해 **Alertmanager 9095**(Kafka controller 가 9093), **logstash-logs API 9601** 로 옮김.

### 3-2. 공개 주소 하나 — `PMART_PUBLIC_HOST`
- `runtime/.env` 의 `PMART_PUBLIC_HOST=<고정 IP>`. compose 가 `:?` 로 요구.
- 쓰는 곳: Keycloak `KC_HOSTNAME=https://${PMART_PUBLIC_HOST}:8443/iam`, 모든 앱 환경변수(gen-apps) → config-home 의 `${PMART_PUBLIC_HOST}`(게이트웨이 CORS, employee-auth issuer·콜백·복귀), realm import 치환, 서버 인증서 SAN.
- 웹·Swagger: 빌드 때 자리 `__PMART_PUBLIC_HOST__`(`VITE_PMART_API_BASE=https://__PMART_PUBLIC_HOST__:8443/api/v1`), nginx `sub_filter` 가 `$host` 로 바꿈 → **IP 가 바뀌어도 웹 이미지 재빌드 불필요**.
- Keycloak realm 은 처음 import 때만 → IP 를 바꾸면 keycloak DB 를 다시 만들어야(방법 `docs/vm-setup.md` §1).

### 3-3. HTTPS
- `runtime/tls/tls.sh issue|show`: CA RSA3072 10년, 서버 1년, SAN `IP:$PMART_PUBLIC_HOST,DNS:localhost,IP:127.0.0.1`, 파일 644. 출력 `~/pmart/.pmart-tls/{ca/,server/cert.pem,key.pem,ca.crt}` → 컨테이너 `/etc/pmart-tls`(ro).
- 게이트웨이: `spring.ssl.bundle.pem.vm-tls` + `pmart.gateway.https.port 8443`. **이 조건은 AOT 가 빌드 때 굳힘 → 게이트웨이 재빌드 필요.** gen-apps 가 게이트웨이에만 TLS 볼륨.
- PC 신뢰: `ops/run-vm.sh ca` → `ops/trust-ca.ps1`(CurrentUser\Root).

### 3-4. 메모리 값(VM)
Native `APP_XMX` 512m · JVM `JVM_XMX` 1g · product-content 1g · Kafka 2g · Connect 1536m · ES 2g · logstash 512m · zipkin 512m · Postgres shared_buffers 1GB + shm 1g · Keycloak mem 2g · sim 1g · web 256m. `all`+감시·로그 ≈ 21~23GiB(**추정**, 실측 전).

### 3-5. ES 하나
검색 + 로그를 ES 하나로(`action.auto_create_index: "+pmart-logs-*,+.*,-*"`). LAN 은 둘(ADR-0038) — 차이로 문서화. log-janitor 가 색인 1GB·전체 4GB 로 제한.

---

## 4. nginx 단일화 문서 검토 결과 (`pmart_app/nginx-단일화-백오피스-정적서빙.md`, 수정 없음)

fork `pmart-backend`(e2cbaed) `deploy/lan` 과 대조.
- **맞는 것**: 현재 PC 4 nginx 5개(`nginx:1.27-alpine`, 같은 `backoffice/nginx.conf`, 포트 443/80·8444/8081·8445/8082·8446/8084·8447/8085 — `render.sh` 408~503행). CORS 는 api-gateway 에만(`GatewaySecurityConfig.java`·`GatewayProperties.java`·`api-gateway-lan.yml`/`-local.yml`), nginx 에 `Access-Control-*` 없음. 고칠 위치(`render.sh` 1457행 조건, `INFRA`/`NO_EXTRA_HOST`/`LATE` 목록, `placement.conf` 54행, `lan.sh` `publish-*` 5개) 일치. 경로로 나누지 않는 이유도 타당.
- **보완**:
  1. include 파일(`snippets/pmart-spa.conf`)을 컨테이너에 연결하지 않으면 nginx 가 안 뜸 — 마운트 + `render.sh` 1489~1530행 복사 단계에 추가.
  2. `watch.sh` 61~64행(5개 서비스 HTTPS 200 점검)도 `backoffice-web` 하나로 바꿔야.
  3. `render.sh` 237~239행이 `placement.conf` 순서로 고정 IP(`172.28.0.10`~)를 매김 → 54행 4개를 지우면 뒤의 integration·chunking·hybrid-query·docs-relay 등 IP 가 당겨져 재생성됨(동작 문제는 없음, 저장소가 피해 온 상황 102~104행, 2026-11-17).
  4. 부작용: `publish-hr-backoffice` 등이 결국 `backoffice-web` 전체를 배포.

---

## 5. 리팩토링 — 단계별로 한 일

계획 단계 1~7 순서. 원본(백엔드 `deploy/lan` 의 `render.sh`·`monitoring/`·`elastic/`·`tls/tls.sh`·`backoffice/nginx.conf`)은 **읽기만** 하고 복사해 고침.

### 5-1. runtime
- `infra.yml` 전면 재작성(§3 값). `x-tls` 앵커 `"${PMART_TLS_DIR:-../../.pmart-tls}/server:/etc/pmart-tls:ro"`. `SECRETS_DIR` 기본 `../../pmart-keys`, 레지스트리 기본 soyeong111. 볼륨 promdata·grafanadata·lslogs·fbdata 추가.
  - 새 서비스: prometheus(v3.5.0), alertmanager(v0.28.1, :9095, cluster off), grafana 12.0.2(HTTPS), es-exporter(9114), kafka-exporter(9308, kafka.version 3.9.0), kibana 8.18.0(SSL), kibana-init(es-init `kibana` 모드), logstash-logs(`./logging/*`, lslogs), log-shipper(filebeat, `/var/lib/docker/containers`, `PMART_PC=vm`), log-janitor.
  - es-init `PMART_ES_INIT: all`, `PMART_KIBANA_URL: ""`. logstash profile `[indexer, search, all]`. mail 은 profile mail, web 은 profile web(+ `./api-docs:/usr/share/nginx/html/api-docs/specs:ro`).
  - Keycloak: 늘 켬, `KC_HOSTNAME`, `KC_HOSTNAME_ADMIN=http://localhost:18180`, `KC_HOSTNAME_BACKCHANNEL_DYNAMIC`, `KC_PROXY_HEADERS=xforwarded`, `PMART_PUBLIC_HOST`.
- `infra.vm.yml`, `compose.vm.*.yml` **삭제**.
- `gen-compose.sh` 재작성: `PMART_TARGET` 없음, `compose.<묶음>.yml`. `dc()` 가 `PMART_PUBLIC_HOST="${PMART_PUBLIC_HOST:-x}"`. setup/shop/checkout/delivery/search/all 에 `indexer` 추가. 경로 bind 처리에 `PMART_TLS_DIR` 포함.
- `up.sh` 재작성: `PMART_PUBLIC_HOST` 필수, `PMART_OFF`·`PMART_TARGET` 없음, 태그 export, `down` 은 `all,web,sim-*`, `exec docker compose -f infra.yml -f apps.yml "$@"`.
- `gen-apps.sh` 재작성: 위 §3, `targets-apps.yml` 생성(`pmart-config/<앱>.yml` 의 `server.port`, config-server 8888).
- 다시 생성: `apps.yml` + `compose.*.yml` 16개 — 서비스 수 setup 42, shop 43, checkout 53, delivery 58, mfc 39, cdc 40, backoffice 36, search 34, ai 36, mail 32, all 83, first 61, web·sim-* 2.
- `es-init.sh`: `kibana` 모드, `KB="${PMART_KIBANA_URL-http://kibana:5601}"`(빈 값이면 Kibana 단계 건너뜀), ES 부분 `if [ "$PART" != kibana ]`, Kibana curl `-k`.
- `seed-*.sh`, `lan-seed.sh`: winpath·이중 따옴표(`-v ""$X":/p"`) 고침, `python3`. `mail-local.sh`, `mem-snapshot.sh`: MSYS 제거.
- `keycloak-login-test.py` 앞부분 재작성: HOST 는 env 또는 `.env`, CA `PMART_CA`(기본 `../../.pmart-tls/ca/pmart-vm-root-ca.crt`), `GW=https://HOST:8443/api/v1`, 리다이렉트가 `https://{HOST}:8443/iam/` 로 시작하는지 확인, cookie-secure 우회 제거.
- `images.env`: 머리 주석을 soyeong111 로(태그 값은 그대로).
- `vault-home/vault-setup.sh`: 주석의 문서 링크만(`docs/archive/pc6-setup.md`).
- **생성만(Git 제외)**: `runtime/pmart-config/`(`.config-repo` 에서 `CONFIG_SHA` git archive). **생성(커밋 대상)**: `runtime/api-docs/`(63개, `BACKEND_SHA` 의 contracts/openapi, servers = `https://__PMART_PUBLIC_HOST__:8443…`, `swagger-config.json`).

### 5-2. 감시·로그 설정(새로)
- `runtime/monitoring/prometheus.yml`: localhost 정적 대상(prometheus 9090, ES 9114 `pc: vm, es: search`, kafka 9308), job `apps` = file_sd `/etc/prometheus/targets-apps.yml`, alerting → localhost:9095.
- `alertmanager.yml`: receiver none.
- `alert-rules.yml`: LAN 3~16행·25~84행. AppMissingFromDiscovery·watch.sh 지표·디스크·Kafka 3노드 규칙 제거. AppDown = `up{job!="prometheus"} == 0 and max_over_time(up{job!="prometheus"}[1h]) == 1`.
- `grafana/provisioning/datasources/datasources.yml`(localhost 9090·9095·9200·9411), `provisioning/dashboards/dashboards.yml`, `grafana/dashboards/*.json` 복사.
- `runtime/logging/`: `filebeat.yml`·`logs.conf`·`pipelines-logs.yml` 복사, `logstash.yml` 복사 + `api.http.port: 9601`, `log-janitor.sh` 기본 ES localhost:9200.

### 5-3. 로그인·CORS 설정
- `config-home/api-gateway-home.yml`(새): ssl bundle `vm-tls`(`/etc/pmart-tls/{cert,key}.pem`), `pmart.gateway.https {port: 8443, bundle: vm-tls}`, `trusted-proxies: 0`, `credentialed-origins` = `https://${PMART_PUBLIC_HOST}` + `:8444`~`:8447`, `allowed-origins` = 그것 + `:8090`.
- `config-home/employee-auth-service-keycloak.yml`: issuer `https://${PMART_PUBLIC_HOST}:8443/iam/realms/pmart-staff`, token·jwk·logout 은 `http://localhost:8180/...`, redirect-uri `https://${PMART_PUBLIC_HOST}:8443/api/v1/employee-auth/logins/callback`.
- `config-home/employee-auth-service-home.yml`: 앱별 `return-uris` `https://${PMART_PUBLIC_HOST}[:844x]/auth/callback`, `refresh-cookie: true`, csrf-key, `dev-token-exchange`.
- `scripts/home-realm.py`: `HOST="${PMART_PUBLIC_HOST}"`, CALLBACK https :8443, LOGOUT_BACK = 5개 포트 /login. → `runtime/keycloak/import/pmart-staff-realm.json` 도 맞춰 갱신.

### 5-4. 웹 이미지
- `webs/default.conf` 재작성: `map $server_port` → 앱, 443·8444~8447 ssl, `include pmart/tls.conf`·`pmart/host.conf`, 각 server 에 `sub_filter_types application/javascript`(중복 방지로 host.conf 밖에), `/assets/` immutable, `location /` SPA + CSP(`https://$host:8443`) + `headers.conf`. 8090: root `/usr/share/nginx/html/api-docs`, `default_type application/yaml`, js·json·yaml 치환. **`/api` 없음.**
- `webs/pmart/{tls.conf,host.conf,headers.conf}`(새). host.conf = `sub_filter '__PMART_PUBLIC_HOST__' '$host'; sub_filter_once off; sub_filter_last_modified on;`
- `webs/swagger-initializer.js`(새): `configUrl /specs/swagger-config.json`.
- `webs/Dockerfile`: `ENV VITE_PMART_API_BASE=https://__PMART_PUBLIC_HOST__:8443/api/v1`, dist 에 자리가 없으면 실패(grep), swagger 단계 `npm pack swagger-ui-dist@5.17.14`, dist·pmart/·initializer 복사.

### 5-5. 빌드 스크립트(Linux 빌드 VM 용)
- `scripts/common.sh`: `WW`/`winpath`/MSYS 제거, `IMAGE_REGISTRY` 기본 soyeong111.
- `native-build.sh`, `jvm-build.sh`, `setup-workspace.sh`(따옴표 고침), `sim-build.sh`, `web-build.sh`, `sync-runtime.sh`(`python3`): winpath 제거. web·sim-build `PROJ=$(cd "$W/.." && pwd)`.
- `web-build.sh`: 태그 `$ref-b${BACKEND_SHA:0:7}-w<webs sha1 7>`, `cp -r "$W/webs/." "$ctx/"`.
- `sync-runtime.sh`: 1-3 단계 — `runtime/api-docs` 생성.
- `build-all.sh`: `free_mb` = `/proc/meminfo` MemAvailable, up.sh 호출 시 `PMART_PUBLIC_HOST=${PMART_PUBLIC_HOST:-127.0.0.1}`.
- `push.sh` 재작성: Hub API `https://hub.docker.com/v2/repositories/$ns/pmart-native-$1/tags/$2` 로 있는 태그 건너뜀, web·sim 포함.

### 5-6. launcher(VM 에서 실행)
- `_common.sh`: VM 경로, `KEYS=$PROJ/pmart-keys`, MSYS 제거, `pub()`·`addrs()` 추가.
- `0-keys-save.sh`, `1-keys-fetch.sh`: `env -u MSYS` 제거. `2-compose.sh`, `2-up.sh`: 끝에 주소 출력. `3-status.sh` 문구. `4-staff.sh` `python3`. `6-seed-all.sh` cygpath 제거.
- `7-web.sh`, `7-sim.sh` 재작성(컨테이너만, VM 주소).
- `8-app.sh` → **`ops/app.sh`** 로 이동(PC 쪽 + 터널, `_gcp.sh` 사용, Windows 쪽이라 cygpath 유지).

### 5-7. ops(개발자 PC, 새)
- `_gcp.sh`: gcloud 전체 경로, 프로젝트 `project-48e5fe42-86e6-4bbc-b82`, 존 `asia-northeast3-a`, OpenSSH(`~/.ssh/google_compute_engine`, 사용자 `ds`) `sshv`/`scpv`, `startup_file`(docker, python-is-python3, python3-yaml, openssl), tar `upload`.
- `run-vm.sh create|start|stop|ip|myip|upload|ssh|tunnel|ca|delete`: VM `pmart-run`(custom 6 vCPU / 42GB, 100GB), 고정 IP `pmart-run-ip`, 방화벽 `pmart-run-allow`(공개 포트, 출발지 = 내 IP(checkip.amazonaws.com 또는 `PMART_MY_IP`) + VM IP).
- `build-vm.sh create|upload|login|run|status|push|fetch|delete`: `pmart-build` e2-highmem-8 / 200GB, 빌드 .env 의 `IMAGE_REGISTRY` soyeong111, 토큰은 PC `~/.docker-hub-token` 에서 stdin.
- `trust-ca.ps1`: CA → CurrentUser\Root.

### 5-8. 그 밖
- `.env.example`(루트, 빌드 VM 용), `runtime/.env.example`(실행 VM 용) 재작성.
- `.gitignore`: `runtime/monitoring/targets-apps.yml`, `.pmart-tls/`, `*.key`, `*.pem`.

### 5-9. 문서
- 새로: `docs/vm-setup.md`(중심 문서 — 주소·PMART_PUBLIC_HOST·생성·첫 기동·CA·평소·빌드 VM·메모리·끝내기·한계), `docs/vm-refactor-2026-12-02.md`(작업 내역), 이 문서.
- 다시 씀: `README.md`, `runtime/README.md`, `launcher/README.md`, `docs/web-containers.md`.
- 고침: `docs/compose-profiles.md`(맨 위 안내, §1 올리기·빌드 위치, §3-0 PC 기록 표시, §3 공통 목록·Keycloak·웹·시뮬레이터 줄, §3-2 를 VM 본문으로 교체), `docs/native-secrets.md`·`docs/vault.md`(archive 링크).
- 이동: `docs/pc6-setup.md`, `docs/local-compose-guide.html`, `.pdf` → `docs/archive/`.

---

## 6. pmart-native 변경 파일 전체 (`git status`, 커밋 안 됨)

```
 M .env.example  .gitignore  README.md
R  docs/local-compose-guide.html|.pdf, docs/pc6-setup.md -> docs/archive/
 M docs/compose-profiles.md  docs/native-secrets.md  docs/vault.md  docs/web-containers.md
 M launcher/0-keys-save.sh 1-keys-fetch.sh 2-compose.sh 2-up.sh 3-status.sh 4-staff.sh 6-seed-all.sh 7-sim.sh 7-web.sh README.md _common.sh
RM launcher/8-app.sh -> ops/app.sh
 M runtime/.env.example README.md compose.{ai,all,backoffice,cdc,checkout,delivery,first,mail,mfc,search,setup,shop,sim-cdc,sim-mfc,sim-rider,web}.yml
 M runtime/config-home/employee-auth-service-home.yml employee-auth-service-keycloak.yml
 M runtime/es-init.sh gen-apps.sh gen-compose.sh images.env infra.yml keycloak-login-test.py keycloak/import/pmart-staff-realm.json
 M runtime/lan-seed.sh mail-local.sh mem-snapshot.sh seed-centers.sh seed-local.sh seed-products.sh up.sh vault-home/vault-setup.sh
 M scripts/build-all.sh common.sh home-realm.py jvm-build.sh native-build.sh push.sh setup-workspace.sh sim-build.sh sync-runtime.sh web-build.sh
 M webs/Dockerfile default.conf
?? docs/vm-refactor-2026-12-02.md docs/vm-setup.md docs/handover/2026-12-02-vm-refactor.md
?? ops/_gcp.sh build-vm.sh run-vm.sh trust-ca.ps1
?? runtime/api-docs/ runtime/config-home/api-gateway-home.yml runtime/logging/ runtime/monitoring/ runtime/tls/
?? webs/pmart/ webs/swagger-initializer.js
(삭제: runtime/infra.vm.yml, runtime/compose.vm.*.yml — 이 세션에서 만들었다 지운 것이라 git 에는 안 보임)
(Git 제외 생성물: runtime/apps.yml, runtime/pmart-config/, runtime/monitoring/targets-apps.yml)
```

pmart-native 밖에서 바뀐 것:
- `pmart-backend/deploy/lan/.config-repo/` — `code-and-pick/pmart-config` clone(HEAD `147f141`, 백엔드 git 제외 폴더). 필요 없으면 지워도 됨(단 `runtime/pmart-config` 재생성·빌드 VM upload 에 쓰임).
- 스크래치 `…\scratchpad\startup.sh`(초기 VM 시작 스크립트 — 지금은 `ops/_gcp.sh` 가 대신함).
- 메모리 파일 2개(§2).

---

## 7. 검증 (이 PC, 정적)

| 검사 | 결과 |
|---|---|
| 모든 `.sh` `bash -n`, es-init·log-janitor `sh -n` | 통과 |
| Python(`home-realm.py`, `keycloak-login-test.py` 등) | `ast.parse` 통과(py_compile 은 읽기 전용 마운트라 대신) |
| `compose.*.yml` 16개 `docker compose config -q` | 통과 |
| `up.sh config -q` | `PMART_PUBLIC_HOST` 있으면 통과, 없으면 의도대로 오류 |
| `nginx -t`(임시 인증서) | 통과 |
| nginx 기능 시험 | JS 자리 → Host(예 34.1.2.3) 치환, SPA fallback, **`/api` 는 프록시 안 됨(index.html 200)**, CSP `https://<host>:8443`, Swagger yaml servers 치환 |
| `home-realm.py` 출력 | 확인 |
| 흔적 grep | 코드 쪽 깨끗. 남은 것은 문서(CLAUDE.md 등)와 PC 쪽 `ops/app.sh` |

**하지 않은 것**: 이미지 빌드, VM 생성·기동·메모리 실측, 브라우저 직원 로그인, CORS 사전 요청(`curl -X OPTIONS -H 'Origin: https://<IP>:8445' https://<IP>:8443/api/v1/...`), Grafana·Kibana·Swagger 실제 확인, 폰 앱, 커밋.

작업 중 생긴 문제와 처리: 로컬 python 없음 → Edit 도구·docker python. sed 루프가 `alert-rules.yml` 을 비움 → LAN 행 범위로 다시 만듦. 특수문자 sed 실패 → Edit. `sub_filter_types` 중복 → server 블록으로 옮김. winpath 제거 뒤 이중 따옴표 → sed 로 고침.

---

## 8. 이미지 — 전부 다시 빌드해야 함

| 이유 | 대상 |
|---|---|
| `images.env` 태그 57개가 soyeong111 에 없음(Hub API 57/57 404) | 전부: 앱 53 + web + sim 3 |
| HTTPS 8443 조건을 AOT 가 굳힘 | api-gateway |
| 정적 전용·자리 치환·Swagger | web |
| `keycloak` 프로필 조건 빈이 굳었을 수 있음(**확인 전**) | employee-auth |

고정 판: `BACKEND_SHA=4b03ac0e8407…`, `CONFIG_SHA=7fb2c63d5cdb…`, `JVM_APPS="delivery-dispatch-service mfc-capacity-service"`. 방법: `ops/build-vm.sh create → upload → login → run → status → push(요청 시) → fetch → delete` → PC 에서 `runtime/gen-apps.sh && gen-compose.sh` → `ops/run-vm.sh upload`. 앱당 3.5~6분, 몇 시간. **비용 — 사용자 승인 후.**

---

## 9. 남은 일 (순서)

1. **`CLAUDE.md` 수정**: 실행 대상 VM 42GB, 빌드 VM, soyeong111(heeji4445 문구 제거), PC 6·powershell 메모리 확인 규칙은 기록으로·VM 은 `/proc/meminfo`, 웹 설명을 "정적만, CORS 는 게이트웨이"로, 인수인계서 포인터를 이 문서로.
2. `launcher/app-connect.md`: `8-app.sh` → `ops/app.sh` + 터널(18080).
3. `docs/simulator-containers.md`: VM 127.0.0.1:15180~15182 + 터널.
4. 일지 `docs/worklog/2026-12-02.md` 항목.
5. 흔적 grep `cygpath|winpath|powershell|MSYS|D:/|taskkill|PMART_OFF|PMART_TARGET|heeji4445`(일지·인수인계·archive·`ops/app.sh` 제외).
6. (승인 후) 커밋 — 사용자가 요청할 때.
7. (승인 후) 빌드 VM 빌드·push → 결과 받기 → VM 삭제·`instances`/`disks`/`addresses` 목록 비었는지 확인.
8. (승인 후) 실행 VM: `ops/run-vm.sh create` → upload → `.env`·fetch-config·`tls.sh issue`·gen → `launcher/2-compose.sh first`(또는 all) → 계획의 검증 항목(check-apps 전부 UP·재시작 0, `curl --cacert` 게이트웨이 health, CORS 사전 요청, 5개 백오피스 직원 로그인 + 새로고침 유지, Grafana 지표·Kibana 로그·Swagger, 폰 고객앱, `measure-profiles.sh` 실측) → 문서에 실측 기록 → VM stop.

## 10. 알아 둘 한계
- 폰 debug 빌드는 VM CA 를 믿지 않음 → 폰은 터널 게이트웨이 HTTP(18080). **MFC 직원 앱의 Keycloak 로그인 화면은 폰에서 안 열림**(고객·라이더 앱은 됨).
- Alertmanager 수신처 없음. LAN watch.sh 지표·Windows 디스크·Kafka 3노드 경보 미이전.
- ES 1개(LAN 2개).
- 고정 IP 는 VM 을 꺼도 요금(시간당 약 $0.01). 실행 VM 약 $0.31/시간, 디스크 100GB 월 약 $12(인수인계서 §10-3).

---

## 11. 이어서 한 일 — 빌드 VM 빌드 (2026-12-02, 사용자 "인수인계대로 작업 시작해. 빌드도 … 빌드 끝나면 VM 정리")
- 문서 남은 일 1~5 끝: `CLAUDE.md`(VM 기준 머리·메모리·웹·soyeong111·md 보고 규칙·저장소 경로), `launcher/app-connect.md`(ops/app.sh + 터널), `docs/simulator-containers.md`(VM 포트·터널), `docs/native-secrets.md`(VM 키 경로), `ops/app.sh` 사용법 주석, 일지 항목, 흔적 grep(남은 것은 기록 문서와 다른 변수 `PMART_TARGET_MFC` 뿐).
- `ops/_gcp.sh`: gcloud 가 이 PC 의 Python 별칭에 걸려 실패 → gcloud 딸린 Python(`CLOUDSDK_PYTHON=…/platform/bundledpython/python.exe`), gcloud.cmd 판정 `-x` → `-f`.
- `ops/build-vm.sh`: upload 가 빌드 판을 PC `runtime/versions.env`(백엔드 `4b03ac0`·config `7fb2c63`)로 고정(전에는 HEAD), run 에 `FORCE=1`(새 계정이라 모든 앱 태그가 있어야 함).
- 빌드 VM `pmart-build` 생성(34.158.197.247 — 옛 VM 과 같은 IP 라 known_hosts 의 옛 키를 지움) → upload(56초) → Docker Hub 로그인 soyeong111 → run 08:54 UTC.
- **고친 버그**: `runtime/vault-home/vault-setup.sh` 가 `umask 077` 로 `.pmart-vault/config-server` 를 700(root)으로 만들어 config-server(사용자 1000)가 `AccessDeniedException: /run/secrets/config-server` 로 재시작 → build-all 이 "config-server 가 UP 이 아니다" 로 멈추고 web·sim 만 빌드됨. `chmod 755 "$V/config-server"` 추가(Windows Docker Desktop 에서는 안 드러나던 문제 — 실행 VM 에서도 막혔을 것).
  - 빌드 VM 에 고친 파일을 올리고, VM `runtime/images.env` 를 config-server·web·sim 3개만 남겨(앱 태그가 비어 있으면 빌드 대상) `build-all.sh` 를 다시 시작 09:08 UTC(로그 `logs/run-apps.log`). PC 의 images.env 는 fetch 로 바뀐다.
- 빌드 결과(실측, 진행 중): config-server 434s·Peak RSS 7.39GB `4b03ac0-c7fb2c63-n6f0789e`, web 41s 140MB `56491a8-b4b03ac0-wc5a5f81`, sim-mfc `4f08c7f` 532MB · sim-cdc `999ecf4` 549MB · sim-rider `dd1eec7` 762MB, auth-service 388s 8.93GB, api-gateway 327s 8.31GB `…-n2948789`.
- 참고: VM 에 tar 로 올린 clients·시뮬레이터 저장소가 "커밋하지 않은 변경"으로 보이지만(줄 끝·파일 모드 추정) 이미지는 `git archive HEAD` 라 영향 없음.
- 남은 순서: 빌드 끝 → `ops/build-vm.sh push` → `fetch` → **`delete`(VM·디스크) + 목록 확인** → PC `runtime/gen-apps.sh && gen-compose.sh` → 문서·일지 갱신.
