# VM 전용 리팩토링 작업 내역 (2026-12-02)

32GB Windows PC 기준이던 pmart-native 를 **GCP VM(42GB, Ubuntu) 전용**으로 바꾼 작업의 내역이다.
백엔드·pmart-clients·pmart-config 파일은 고치지 않았다. **커밋·이미지 빌드·푸시·VM 생성은 하지 않았다**(사용자 승인 전).

## 사용자 결정
- VM 전용(PC 실행 경로 제거), 접속은 고정 공개 IP + HTTPS(VM 전용 사설 CA, 방화벽은 사용자 IP 만)
- CORS 는 api-gateway 가 처리하고 **nginx 는 정적 파일만**(프록시 금지)
- 추가: 감시(Prometheus·Alertmanager·Grafana), 로그(Kibana·logstash-logs·filebeat), Swagger UI. Ollama 제외
- 빌드는 별도 빌드 VM, 이미지 계정은 `docker.io/soyeong111`

## 1. compose·실행 스크립트 (`runtime/`)
| 파일 | 수정 |
|---|---|
| `infra.yml` | **VM 기준 전면 재작성**. 힙·메모리(Postgres shared_buffers 1GB, Kafka 2g, Connect 1.5g, ES 2g, Keycloak 2g), 키 폴더 `../../pmart-keys`, 레지스트리 기본 soyeong111. netns 포트: 공개(443·8443~8447·8090·3000·5601)는 0.0.0.0, 나머지는 127.0.0.1. Keycloak 늘 켬 + `KC_HOSTNAME=https://${PMART_PUBLIC_HOST}:8443/iam`. **새 서비스**: prometheus, alertmanager(9095), grafana(HTTPS), es-exporter, kafka-exporter, kibana(HTTPS), kibana-init, logstash-logs(API 9601), log-shipper(filebeat), log-janitor. web 에 TLS·Swagger 명세 마운트 |
| `infra.vm.yml`, `compose.vm.*.yml` | 삭제(`infra.yml` 에 합침) |
| `gen-compose.sh` | `PMART_TARGET` 제거, `compose.<묶음>.yml` 만 생성. 색인이 필요한 묶음에 `indexer` profile 자동 추가 |
| `up.sh` | `PMART_OFF`·`PMART_TARGET` 제거, `PMART_PUBLIC_HOST` 없으면 중단 |
| `gen-apps.sh` | 모든 앱에 `PMART_PUBLIC_HOST`, 힙 512m / JVM 1g, employee-auth 늘 `local,home,keycloak`, 게이트웨이 TLS 볼륨, Prometheus 수집 목록 `monitoring/targets-apps.yml` 생성 |
| `es-init.sh` | `kibana` 모드(데이터 뷰) 추가 |
| `apps.yml`, `compose.*.yml` 16개 | 다시 생성 |
| `seed-*.sh`, `lan-seed.sh`, `mail-local.sh`, `mem-snapshot.sh` | Windows 처리(winpath·MSYS) 제거, `python3` |
| `keycloak-login-test.py` | `https://<IP>:8443`, VM CA 로 인증서 확인 |

## 2. 새 설정
- `runtime/tls/tls.sh` — VM 전용 사설 CA + 서버 인증서(SAN = 공개 IP), 출력 `~/pmart/.pmart-tls`
- `runtime/config-home/api-gateway-home.yml` — 게이트웨이 HTTPS 8443 + **CORS 허용 출처**(백오피스 5개 + Swagger)
- `runtime/config-home/employee-auth-service-keycloak.yml`, `-home.yml` — issuer·콜백·복귀 주소를 `https://${PMART_PUBLIC_HOST}` 기준으로
- `runtime/monitoring/` — prometheus.yml·alert-rules.yml·alertmanager.yml·Grafana 데이터소스·대시보드(LAN 에서 복사해 고침)
- `runtime/logging/` — filebeat·logstash·파이프라인·log-janitor(LAN 에서 복사해 고침)
- `runtime/keycloak/import/pmart-staff-realm.json`, `scripts/home-realm.py` — 콜백을 HTTPS 공개 IP 기준으로

## 3. 웹 이미지 (`webs/`) — nginx 는 정적만
- `default.conf` 재작성: `/api` 프록시 제거. 443·8444~8447 SSL 로 앱 5개, 8090 Swagger UI
- `pmart/tls.conf`·`host.conf`·`headers.conf` 신규: 인증서, 자리 `__PMART_PUBLIC_HOST__` → 접속 호스트 치환, 보안 헤더
- `swagger-initializer.js` 신규
- `Dockerfile`: `VITE_PMART_API_BASE=https://__PMART_PUBLIC_HOST__:8443/api/v1` 로 빌드 + swagger-ui-dist 5.17.14

## 4. 빌드 스크립트 (`scripts/`) — Linux(빌드 VM) 전용
- `common.sh`·`scripts/*.sh`: winpath·cygpath·MSYS 제거, 레지스트리 기본 soyeong111
- `build-all.sh`: 남은 메모리를 `/proc/meminfo` 로
- `push.sh`: Docker Hub API 로 태그 확인(재작성), web·sim 포함
- `web-build.sh`: 태그에 webs 해시(`-w…`)
- `sync-runtime.sh`: Swagger 명세 `runtime/api-docs/` 생성 단계 추가

## 5. 실행기·운영 스크립트
- `launcher/`: `_common.sh` VM 경로·주소 출력(`pub`·`addrs`), `7-web.sh`·`7-sim.sh` 컨테이너 방식으로 재작성, 나머지 Windows 처리 제거. `8-app.sh` → `ops/app.sh` 로 이동
- `ops/` 신규(개발자 PC):
  - `_gcp.sh` — gcloud·SSH 공통
  - `run-vm.sh` — 실행 VM 생성·시작·중지·업로드·터널·CA·삭제, 방화벽은 내 IP 만
  - `build-vm.sh` — 빌드 VM 생성·업로드·빌드·푸시·결과 받기·삭제
  - `trust-ca.ps1` — PC 에 VM CA 신뢰 등록
  - `app.sh` — 폰 앱 연결(터널)
- `.env.example` 2개, `.gitignore`(인증서·키 제외)

## 6. 문서
- 새로: `docs/vm-setup.md`(VM 운용 중심 문서), 이 파일
- 다시 씀: `README.md`, `runtime/README.md`, `launcher/README.md`, `docs/web-containers.md`
- 고침: `docs/compose-profiles.md`(§3-2 를 VM 본문으로, 레지스트리·빌드 위치)
- 이동: `docs/pc6-setup.md`, `docs/local-compose-guide.*` → `docs/archive/`(링크 수정)

## 7. 확인한 것
- 모든 스크립트 `bash -n` 통과, compose 파일 16개 `docker compose config -q` 통과
- nginx `nginx -t` 통과. 기능 시험(임시 인증서): 자리표시 → 접속 IP 치환, `/api` 를 프록시하지 않음, CSP·Swagger 명세 서버 주소 치환
- **하지 않은 것**: 실제 이미지 빌드, VM 기동·실측, 브라우저 직원 로그인·CORS 사전 요청 시험, 커밋

## 8. 남은 일
1. `CLAUDE.md` — 실행 대상 VM 42GB, 빌드 VM, soyeong111, PC 6·powershell 메모리 규칙은 기록으로, 웹 설명 갱신
2. `launcher/app-connect.md` — `8-app.sh` → `ops/app.sh` + 터널(18080)
3. `docs/simulator-containers.md` — VM 127.0.0.1:15180~15182 + 터널
4. 일지 `docs/worklog/2026-12-02.md` 항목
5. 남은 흔적 검색(`cygpath|winpath|powershell|MSYS|D:/|taskkill|PMART_OFF|PMART_TARGET|heeji4445`, 일지·인수인계·archive·`ops/app.sh` 제외)

## 9. 이미지 다시 빌드 — 필요(전부)
| 이유 | 대상 |
|---|---|
| 지금 `images.env` 태그가 `soyeong111` 에 없다(2026-12-02 Hub API 57/57 404). 다른 계정 이미지는 쓰지 않는다 | 전부(앱 53 + web + sim 3) |
| HTTPS 8443 켜는 조건이 `api-gateway-home.yml`(새 파일)에 있고 Native AOT 가 빌드 때 굳힌다 | api-gateway |
| nginx 정적만·자리 치환·Swagger 로 바뀜 | web |
| `keycloak` 프로필 조건 빈이 AOT 에 굳었을 수 있다(확인 전) | employee-auth |
- 방법: 빌드 VM(`ops/build-vm.sh create → upload → login → run → push → fetch → delete`). 앱당 3.5~6분 × 53개, 몇 시간.
- 비용이 드는 일이라 사용자 승인 뒤에만.

## 10. 알아 둘 점
- ES 는 하나(검색 + 로그). LAN 은 둘(ADR-0038)
- 게이트웨이(AOT 가 HTTPS 조건을 굳힘)·웹·employee-auth 를 포함해 **전체 이미지를 soyeong111 로 다시 빌드**해야 한다(지금 `images.env` 태그는 soyeong111 에 없음)
- 폰 debug 앱은 VM CA 를 믿지 않아 MFC 앱의 Keycloak 로그인 화면이 안 열린다(고객·라이더 앱은 터널로 됨)
- Keycloak realm 은 처음 import 때만 들어간다 — IP 를 바꾸면 keycloak DB 를 다시 만든다
- 로컬에 `runtime/pmart-config/`·`runtime/api-docs/` 를 생성해 두었다(pmart-config 는 Git 제외)
