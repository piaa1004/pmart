# runtime/ — 로컬 환경을 실제로 띄우는 파일 (본체)

`launcher/` 은 사람이 번호 순서대로 부르는 단축 스크립트이고, 실제 일은 이 폴더의 파일이 한다(`launcher/2-up.sh` → `up.sh`, `launcher/2-compose.sh` → `compose.<묶음>.yml`).
파일은 옮기지 않았다 — compose 가 `./init` 처럼 이 폴더 기준 상대 경로로 붙이고, `launcher/`·`scripts/`·시험 데이터 스크립트가 서로 이름으로 부른다(2026-12-01 사용자 "옮기지 말고 문서만").

## 한눈에

```
runtime/
├─ ① 띄우기(compose)
│  ├─ compose.<묶음>.yml ×11   묶음 하나 = 파일 하나(앱 + 기본 인프라, profiles 없음) — docker compose -f 로 바로   [생성·커밋]
│  ├─ infra.yml                 인프라 정본: netns·postgres·kafka·connect·vault·config-server·redis·s3·ES·logstash·keycloak·pgvector·zipkin·메일
│  ├─ apps.yml                  앱 47개(profiles 붙음) — profiles.txt 에서 만든다                                   [생성·Git 제외]
│  ├─ up.sh                     compose 래퍼: Vault 채우기 → docker compose -f infra.yml -f apps.yml (여러 묶음·PMART_OFF 는 이쪽)
│  ├─ switch.sh                 인프라는 둔 채 앱 묶음만 바꾸기
│  └─ check-apps.sh             떠 있는 앱의 상태·재시작·헬스·기동 시간
│
├─ ② 무엇을 어떤 판으로(정본 목록)
│  ├─ profiles.txt              <앱> <묶음...> — 앱 묶음의 정본
│  ├─ images.env                앱마다 이미지 태그(빌드가 갱신)
│  ├─ versions.env              고정한 백엔드·pmart-config 커밋, JVM 앱(scripts/sync-runtime.sh 가 만듦)
│  ├─ gen-apps.sh               profiles.txt + images.env → apps.yml(up.sh 가 필요할 때 부름)
│  └─ gen-compose.sh            infra.yml + apps.yml → compose.<묶음>.yml 11개 — 손으로만, 이미지 push 뒤(빌드 중 새 태그가 안 들어가게)
│
├─ ③ 설정(config-server 가 앱에 내려줌)
│  ├─ pmart-config/             고정 커밋의 pmart-config 사본(fetch-config.sh·sync-runtime.sh)                       [생성·Git 제외]
│  ├─ config-home/ (25)         로컬 전용 덧붙임 <앱>-home.yml 등 — LAN 기능·규칙 중 주소·비밀이 아닌 것
│  └─ fetch-config.sh           팀원 PC: versions.env 의 커밋으로 pmart-config 받기
│
├─ ④ 비밀(Vault)
│  ├─ vault/                    백엔드 deploy/vault 사본: vault.hcl·자동 unseal entrypoint·정책(sync-runtime.sh)
│  ├─ vault-home/               로컬만: listener-netns.hcl(클러스터 포트 8291 — order-service 8201 과 겹침 피함)
│  └─ vault-local.sh            init(처음)·unseal·AppRole·키 폴더 → Vault 채우기. up.sh 가 up 때마다 부른다
│                               열쇠는 저장소 밖 <pmart-project>/.pmart-vault/ (지우지 않는다)
│
├─ ⑤ 인프라가 처음 뜰 때 붙이는 것(compose 마운트 — 백엔드 사본은 sync-runtime.sh 가 갱신)
│  ├─ init/                     postgres 처음 생성: init-db.sql(서비스별 DB·계정)·init-db-home.sql·init-customer-db.sql(pgvector)
│  ├─ connectors/ + connector-registrar.sh   Debezium Outbox 커넥터 등록
│  ├─ es-indices/ + es-init.sh  Elasticsearch 색인·별칭 만들기
│  ├─ logstash/                 검색 색인 파이프라인
│  └─ keycloak/                 직원 로그인 realm(로컬판)·로그인 화면 테마
│
├─ ⑥ 시험 데이터(launcher/5-seed.sh·6-seed-all.sh 가 부름 — LAN 데이터 들고 온 것은 아래 링크)
│  ├─ seed-local.sh  seed-stock.py                 작게: 부산진구·시험 상품 7·재고(5-seed)
│  ├─ seed-products.sh/.py  seed-centers.sh/.py    상품 504·센터 6·권역·MFC 취급
│  ├─ seed-cdc-approvals.py                        칠곡 CDC 시드용 승인 번호
│  ├─ lan-seed.sh                                  LAN seed 스크립트를 주소·토큰만 로컬로 바꿔 실행(원본 <pmart-project>/pmart-seed)
│  ├─ lan-seed-*.py (4)                            그때 바꿔 끼우는 파일: staff_auth·local_clone·e2e_worker·sim_accounts
│  └─ mail-local.sh                                Keycloak realm 에 사내 메일(SMTP) 설정
│
├─ ⑦ 직원 로그인 확인
│  ├─ keycloak-staff.sh         시험 직원 계정(launcher/4-staff.sh)
│  └─ keycloak-login-test.py    브라우저 없이 로그인 전체 확인
│
├─ ⑧ 측정
│  ├─ measure-profiles.sh       묶음마다 콜드 스타트 → 헬스·메모리
│  └─ mem-snapshot.sh           cgroup 에서 컨테이너 메모리(launcher/3-status.sh)
│
└─ ⑨ 빌드 PC 만(실행에는 안 씀)
   └─ Dockerfile.scratch·Dockerfile.distroless   Native 실행 이미지(scripts/native-build.sh)
```

- ⑥ 시험 데이터 중 **LAN 서버에 있는 데이터를 그대로 들고 온 것**(상품 504·센터 6·MFC 5곳 칸·재고·직원 235·CDC 칠곡·운송 — `launcher/6-seed-all.sh`, LAN 원본 seed 스크립트를 주소·토큰만 바꿔 실행): 단계·넣는 것·PC 6 실측 결과는 [`launcher/README.md` "전체 시험 데이터"](../launcher/README.md#전체-시험-데이터-6-seed-allsh--2026-11-30-pc-6-실측), 원본 데이터는 `<pmart-project>\pmart-seed\`(그 폴더 README — Git 밖). 작은 데이터(`launcher/5-seed.sh`)는 [`launcher/README.md` "처음 한 번"](../launcher/README.md#처음-한-번-새-pc).
- 생성 파일(`apps.yml`·`compose.*.yml`·`pmart-config/`)은 손으로 고치지 않는다. `compose.*.yml` 만 커밋한다(팀원이 받아서 바로 쓰게).
- `__pycache__/` 는 시험 데이터 파이썬이 남기는 캐시 — 지워도 된다.
- 띄우는 순서·처음 구동 순서: 저장소 맨 위 `README.md` "처음 구동 순서", 근거는 `docs/pc6-setup.md` §4-1.
