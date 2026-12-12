# 인수인계서 — 2026-12-12 세션 (고객 앱 반품 서버 반영 · 시뮬레이터 입고 순서 · 목 모드 사진)

다음 세션은 **이 문서 → `docs/worklog/2026-12-12.md`** 순서로 읽는다. 그 앞 큰 정리는 `2026-12-05-monorepo.md`(한 저장소 구조).

- 작업 폴더 `C:\development\pmart-project` = GitHub `piaa1004/pmart`(private) main. 커밋 안 한 것은 `pmart-clients/contracts.lock`(커밋하지 않는다)과 Git 밖 폴더(`pmart-native/colab/`·`native db/`·`pmart-study/`·`pmart-video/` — 건드리지 않는다)뿐.
- **VM: 실행 VM `pmart-run` = TERMINATED(꺼짐), 빌드 VM 없음.** 다시 쓸 때 `ops/run-vm.sh start`(임시 IP 가 바뀌고 DuckDNS 가 따라간다).
- 노트북 메모리가 빠듯하다(남은 3~6GB). Docker Desktop 을 켜 두면 빌드 VM 업로드 같은 긴 작업이 메모리 부족으로 끊긴다 → 사용자가 Docker Desktop 을 끄면 된다.

---

## 0. 한눈에

| 항목 | 상태 |
|---|---|
| claim 0.21.0(고객 앱 반품·V11) 서버 반영 | 완료 — 백엔드 21개 Native 다시 빌드·push·실행 VM 반영 |
| claim 증빙 사진 저장소 | 완료 — 첫 반영에서 503 → 설정 추가·claim 만 다시 빌드 → 정상 |
| 반품·교환 스모크 `return_exchange_e2e.py` | **13/13 통과**(만들지 않는 기본 모드) |
| 시뮬레이터 입고 수령 순서 = PDA 순서 | 완료 — MFC 시뮬레이터(시험 247개 통과)·DC 안내 문구, 이미지 반영 |
| APK(고객·MFC PDA·라이더) | 완료 — `pmart-native/out/apk-20261212/`(Git 밖) |
| 고객 앱 목 모드 실서버 사진·상품 | 완료 — 사진은 이 노트북에만(Git 제외) |
| 화면 녹화(PDA·고객 앱·백오피스, DC→MFC 이관) | **미룸**(§6) — 사용자가 로그인·화면 켜 둘 수 있을 때 |
| 백오피스 claim 화면·MFC 시뮬레이터 팝업 Chrome 확인 | 안 함(메모리·시간) — 다음에 VM 켤 때 |

---

## 1. 서버(VM)에 지금 있는 이미지

`pmart-native/runtime/images.env` 가 정본. 이번에 바뀐 것:

- 백엔드 고정 판 `runtime/versions.env` `BACKEND_SHA=8b1c610…`, config `fd0ea36…`.
- 백엔드 21개 태그 `8b1c610-cfd0ea36-*` — config-server·api-gateway·product·review·order·order-orchestration·payment·**claim**·mfc-fulfillment·rider·delivery-dispatch(JVM)·delivery-execution·cdc-quality·transport-planning·transport-execution·case·search·chunking·integration·customer-assistant·mail-provisioner.
- **claim-service = `8b1c610-cfd0ea36-n1cdd5af`**(사진 저장소 켜진 판. 처음 판 `…-n2233ac8` 은 사진 503).
- web `3adf529-b8b1c610-w60fc604`, sim-mfc·sim-cdc `9af3c0b`, sim-rider `4ee16b4`.
- 반영할 때 실행 VM 에서 돌린 것: `launcher/2-up.sh setup,backoffice,mfc,mail,cdc,ai,ollama,shop,checkout,delivery` → `7-web.sh up` → `7-sim.sh up mfc|cdc|rider`. 3-status 모두 UP.
- VM 원래 runtime 백업: VM `~/pmart/backup-runtime-20261212.tgz`(노트북 판으로 덮기 전 32개 파일).

## 2. 배운 것(다음에 같은 일 할 때)

1. **Native(AOT) 는 설정 조건이 빌드 때 굳는다.** claim 의 `EvidencePhotoStorageConfig` 는 `@ConditionalOnExpression("!'${pmart.storage.s3.bucket:}'.isBlank()")` — 빌드할 때 home 설정에 버킷이 없으면 이미지 안에서 사진 저장소가 영원히 꺼져 사진 API 가 503 DEPENDENCY_UNAVAILABLE. 실행 때 설정을 넣어도 안 된다.
   - 고침: `runtime/config-home/claim-service-home.yml`(로컬 SeaweedFS, 버킷 `pmart-claim`, create-bucket) + `runtime/infra.yml` SeaweedFS `-bucket=` 목록에 pmart-claim. 이미지 태그에 config-home 해시가 들어가서 claim 만 다시 빌드됐다.
   - 새 서비스가 S3·조건부 빈을 쓰면 **빌드 전에** config-home 에 설정이 있는지 본다(case-service-home.yml 이 같은 모양).
2. `ops/build-vm.sh upload` 는 저장소(.git 포함)를 tar 로 묶는다 — **묶는 동안 git 커밋·파일 수정을 하면** "file changed as we read it" 로 실패한다. 커밋을 먼저 하고 올린다. 10분이 넘으므로 백그라운드로.
3. 새 빌드 VM 이 예전과 같은 IP 를 받으면 known_hosts 옛 키 때문에 upload 가 "Host key verification failed" 를 내고도 **exit 0**. 출력 끝을 보고 `ssh-keygen -R <IP>` 뒤 다시.
4. 노트북 `runtime/pmart-config` 는 고정 판과 내용 같고 줄 끝만 CRLF — VM 에는 빌드 VM 이 만든 LF 사본(fetch 한 것)을 올렸다.
5. 실행 VM 에는 백엔드 저장소가 없어서 `runtime/lan-seed.sh <스크립트>` 의 확인 스크립트는 캐시 폴더 `~/pmart/pmart-native/out/lan-seed/w/deploy/lan/checks/` 에서 읽는다. **새 스크립트는 거기에 직접 넣어야** 하고, 캐시를 다시 만들면 지워진다(다시 넣는다). 시험 고객 계정은 runtime/.env `PMART_DEV_CUSTOMER_ACCOUNTS`(출력하지 않는다).
6. 시뮬레이터 포트 1518x 는 실제로 VM Tailscale 주소(100.x)에 bind 된다(launcher/_common.sh `PMART_SIM_BIND`). `3-status.sh` 표에 "127.0.0.1:1518x" 로 찍히는 건 옛 표시 글자일 뿐(고치지 않음).
7. 검색 API 를 Git Bash `curl -G --data-urlencode "q=우유"` 로 부르면 한글이 CP949 로 가서 hybrid-query-service 가 500(`Character decoding failed`). 서버 문제 아님 — Python `urllib` 처럼 UTF-8 로 부르면 된다. 상품 검색(`/search/products` 등)은 search-service 가 아니라 **hybrid-query-service** 로 간다(게이트웨이 ADR-0106).

8. 웹 시험(MSW 3)에서 요청이 목을 비껴 `fetch failed`(ECONNREFUSED)로 끝나면, 앞 시험이 끊은 연결이 닫히기 전에 다음 요청이 실린 타이밍 문제다 — mfc-backoffice 는 setup.ts afterEach 의 cleanup() 뒤 20ms 기다림으로 고쳤다(다른 웹 앱에서 같은 증상이 나오면 같은 방법 — afterEach 를 따로 두면 역순으로 돌아 먼저 기다리게 된다).

## 3. 스모크 `pmart-backend/deploy/lan/checks/return_exchange_e2e.py`

- 표준 라이브러리만. VM 에서 `runtime/lan-seed.sh return_exchange_e2e.py`. `--create` 를 주면 실제 반품(하자 1·변심 1)을 만든다 — **이번엔 돌리지 않음**.
- 확인 13개: 시험 고객 토큰, 주문 목록(COMPLETED·PARTIALLY_DELIVERED), 자격 조회, 0.21.0 칸, 4,500/9,000, 줄마다 changeOfMindAllowed, 냉장·냉동 변심 불가, faultCode 400, 사진 없는 하자 422 EVIDENCE_REQUIRED, 냉장 변심 422 FRESH_FAULT_ONLY, 사진 올리기 201.
- 이번에 통과 줄에 실패 안내가 같이 찍히던 표시 버그를 고쳤다(`need()`). 이 스크립트 수정은 백엔드 고정 판(8b1c610) 뒤 커밋이지만 이미지에 들어가는 파일이 아니라 다시 빌드할 필요 없다.

## 4. APK (노트북 `pmart-native/out/apk-20261212/`, Git 밖)

| 파일 | 크기 | 비고 |
|---|---|---|
| `pmart-customer-debug.apk` | 290MB | 사용자 갤럭시 S23(USB)에 설치함 |
| `pmart-mfc-debug.apk` | 242MB | 설치 안 함 |
| `pmart-rider-debug.apk` | 347MB | 설치 안 함 |

- debug, 서버 = 도메인 게이트웨이 `https://<내 도메인>:8443/api/v1`(runtime/.env PMART_PUBLIC_HOST)(기기 Tailscale 켜야 열림). 만든 명령 `ops/app.sh <app> build`.
- 이 APK 들은 목 사진 작업 **전** 고객 앱이다(실서버 모드라 상관없음).

## 5. 고객 앱 목 모드 (실서버처럼 보이게)

- 사용자 요구: 목 모드도 상품 사진·상품이 차 있고 글씨가 이상하지 않게.
- 사진: 실서버 검색에서 받은 25장(240px JPEG, 236KB) → `pmart-clients/apps/customer_app/assets/mock/products/*.jpg`. **Git 제외**(사진이 다른 회사 앱 캡처라 사용자가 "git 밖에 두기" 선택). 폴더의 `README.md`·`.gitignore` 만 추적 — 받는 법이 README 에 있다. 사진이 없는 PC 에서도 빌드·화면은 그대로(사진 칸 = 앱 기본 그림).
- 코드(커밋 d68544f):
  - `lib/shared/providers.dart` `mockAssetImagePrefix = 'asset:'` — `resolveImageUrl` 이 그대로 둔다.
  - `lib/shared/network_image.dart` — `asset:` 이면 `AssetImage`.
  - `mock_catalog_repository.dart` — `MockProduct.image`, `mockImageUrl()`, 목록 `imageUrl`·상세 `mainImage`. 기존 P-0001~0008 은 이름·가격 그대로(시험이 씀) 사진만, 실서버 상품 17개 P-0010~0026(SKU `E-000001xx`) 추가.
  - `mock_cart_repository.dart` — 장바구니 display 에 imageUrl. 주문 줄은 원래 코드가 상품 상세 대표 사진으로 채운다.
  - 카테고리 대표 사진은 그대로 빈 값(앱 카테고리 그림).
  - 글씨체: 목·실서버 둘 다 시스템 글꼴(같음). Pretendard 는 pubspec 에 등록만, 안 씀 — 바꾸지 않음.
- 시험: 전체 `flutter test --concurrency=1` 999 통과·11 실패. 그중 **10개는 변경 전 코드에서도 실패하는 기존 실패**(banner_auto 1·payment_screens 1·product_tile_overflow 6·terms_view 1·ux_polish 1) — 같은 날 뒤에 고침(시험을 지금 화면에 맞춤, 작업 일지 참고). 새로 깨진 catalog_screens 1개는 고쳐 통과.
- 목 모드 APK 는 지금 없다(녹화용으로 만들었다가 지움). 필요하면 `ops/app.sh customer build` 를 목 모드 dart-define 으로(예전 세션 기록 참고).

## 6. 미룬 일 — 화면 녹화

- 범위
  1. 바뀐 PDA 앱(MFC) 화면 다시 찍기 — 특히 입고 수령(도착 → 박스 → 낱개 → 확인·입고칸).
  2. 고객 앱 — 반품·교환 화면(claim 0.21.0).
  3. 백오피스 — claim(반품) 화면.
  4. **새로**: DC → MFC 재고 이관 — DC 시뮬레이터·MFC 시뮬레이터, DC 백오피스·MFC 백오피스, PDA. (고객 주문 → MFC 피킹·패킹 → 배달 → 백오피스 연동 영상은 이미 있음)
- 방법
  - 에뮬레이터는 노트북 메모리가 모자라 안 쓴다. 사용자 폰을 USB 로 연결 → `adb shell screenrecord`(녹화 시작·끝은 작업자가 명령으로).
  - PDA 스캔: ScanInput 의 숨은 TextField(키보드 웨지, `keyboardType: none`, `onSubmitted`)에 `adb shell input text <코드>` + `adb shell input keyevent 66`(Enter). 시험 스캔 단추는 목 모드에만 있다.
  - 브라우저(백오피스·시뮬레이터): Playwright 또는 사용자가 로그인해 둔 Chrome(브라우저 확장으로 조작해도 됨).
  - **로그인은 사용자가 직접**(작업자가 비밀번호를 치지 않는다). 녹화 동안 사용자가 화면 꺼짐을 막아 줘야 한다.
  - 실행 VM 을 켜야 한다(`run-vm.sh start` → 3-status 확인) — 끝나면 반드시 끈다.

## 7. 커밋(이번 세션)

`9af3c0b` 시뮬레이터 입고 순서 · `8b1c610`/`63e3bfb` 스모크 스크립트·고정 판 · `3b0317f` 서버 반영 태그·claim 사진 설정 · `d68544f` 목 모드 사진·claim 새 태그 · 이 인수인계서 커밋. (앞 `3adf529`·`a916a54` 는 claim 0.21.0 고객 앱 반품)
