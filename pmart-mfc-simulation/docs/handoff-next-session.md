# 다음 세션 인계 — PMart MFC 가상 현장 (2026-11-27 기준, 11-30 열린 일 4-0절, 12-02 한 일·열린 일 4-00절)

다른 계정의 새 세션은 **이 파일부터** 읽는다. 앞 세션의 Claude 메모리는 새 계정에 없으므로, 규칙·사용자 성향·진행 상태를 모두 여기 옮겼다. 12-02 에 메모리 전문을 9절에 다시 옮겼다(이 PC 에서 작업이 더 없을 수 있음).

그다음 읽을 것:
- `CLAUDE.md`(절대 규칙)
- `docs/backend-requests.md`(백엔드 요청 R-xx·클라이언트 C-x 상태) — 지금 열린 것은 **R-53(발주 번호)·C-7(백오피스 문구, 배포 대기)**, R-50·C-4 는 예전부터
- `docs/worklog/2026-11-27.md`(입고 흐름 하루치, 사용자 원문 포함), `2026-11-26.md`
- `docs/requests/2026-11-26-mfc-backoffice-dc-inbound.md`(백오피스·백엔드 요청서)

기준 시점:
- 최신 커밋 = 이 문서를 넣은 커밋(main, 12-02, 회수품 검수 팝업). 이 커밋까지 **푸시함**(12-02, 사용자 "커밋 푸시하고 다시 다 기록해줘. 세션 닫을거야"). 앞으로도 푸시는 사용자가 "푸시해" 할 때만.
- 시험: vitest 244(45 파일)·typecheck 통과(12-02, 회수품 검수 팝업 커밋 직전, 이 세션이 직접 돌림). build 는 `38003fd` 직전이 마지막 통과.

---

## 1. 프로젝트 한눈에

- **무엇**: PMart(퀵커머스) MFC 의 피킹·패킹·입고·적치·인계를 3D 로 돌리는 **디지털 트윈**. 사용자는 PMart 실제 시스템을 만드는 중이고, 이 저장소는 백엔드와 연동하는 가상 현장이다.
  - 스택: Vite 6 + TS + React 19 + react-three-fiber 9(Three 0.169) + Vitest.
- **두 모드**(머리줄 스위치): **MOCK**(브라우저 안 가짜 백엔드 `src/backend/mock`) / **실서버**(LAN 게이트웨이 `192.168.0.40:8080` 을 개발 서버 프록시로). 가상 작업자·입고·관리 탭은 **실서버에 쓴다**.
- **실행**: 사용자가 직접 `npm run dev` → http://localhost:5180 (이 세션들은 개발 서버를 띄우지 않음). LAN 주소 http://192.168.0.32:5180 은 지금 개발 서버가 localhost 로만 떠 있어 다른 기기에서 안 열림.
- **지점 5곳** (`src/config.ts` `MFC_SITES`)

  | 지점 | 실서버 센터 ID | 센터 관리자 계정 | 가상 작업자 앞부분 | 평면 |
  |---|---|---|---|---|
  | 부산진구 | `MFC-BJG-01` | `claude-mfc-sup` | `mfcw-` | `layoutBusanjin.ts` |
  | 목포 | `MFC-MOKPO-01` | `claude-mfc-sup-mk` | `mfcw-mk-` | `layout.ts` + `layoutMokpo.ts` |
  | 세종 | `MFC-SEJ-01` | `claude-mfc-sup-sj` | `mfcw-sj-` | `layoutSejong.ts` |
  | 춘천 | `MFC-CHC-01` | `claude-mfc-sup-cc` | `mfcw-cc-` | `layoutChuncheon.ts` |
  | 부산남구 | `MFC-BNG-01` | `claude-mfc-sup-bn` | `mfcw-bn-` | `layoutBusanNamgu.ts` |

- **계정**: 관찰 `claude-mfc-wrk`. 가상 작업자 `{앞부분}pp-01~10`(피킹·패킹), `qc-01~10`·`rcv-01~10`(입고·회수). 비밀번호는 `../pmart-backend/deploy/lan/.secrets` 를 개발 서버(`server/simAuth.ts`, `POST /sim-auth/tokens {account}`)가 읽고 브라우저엔 토큰만, **sessionStorage 에만**.
  - ⚠ 백엔드 `staff_auth.py` 는 비밀번호 파일이 없으면 비밀번호를 바꿔 버린다 — mfcw-* 에 쓰지 말 것.
- **git**: 원격 https://github.com/code-and-pick/pmart-mfc-simulation.git (비공개). 작성자 `heeji`(그대로 — 묻지 말 것). **PR 없이 main 에 바로 커밋. 푸시는 사용자가 "푸시해/올려" 할 때만.** 커밋 끝에 `Co-Authored-By`·`Claude-Session` 줄. 이 PC 에 `gh` 없음, python 있음.

## 2. 꼭 지킬 것 (CLAUDE.md + 사용자 지시)

1. `../pmart-backend`, `../pmart-clients`, `../pmart-cdc-simulation` 은 **읽기만**. 백엔드 변경은 `docs/backend-requests.md` R-xx, 클라이언트(PDA·백오피스)는 같은 파일 "클라이언트에 알릴 것" C-x, 긴 요청서는 `docs/requests/`. 원격 최신은 `git fetch -q` 후 `git log origin/main`·`git show origin/main:<파일>` 로 본다(pull·merge 안 함).
2. **계약이 정본**(`src/domain/contract.ts` ↔ `pmart-backend/contracts/openapi/*.yaml`). 계약에 없는 API 는 추측해 부르지 않는다.
3. 업무 문서에 없는 수치는 `src/config.ts` 에 `[확정]/[가정]/[시뮬]` 태그와 함께.
4. **실행하지 않은 시험·빌드를 통과했다고 말하지 않는다.** 커밋은 시험 결과를 본 뒤에. vitest 출력은 색 코드가 있어 `grep -E "Tests "` 로 줄을 뽑아 본다(`--no-color` 도 됨).
5. **무거운 시험 전 실메모리 확인**: PowerShell `(Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory`. 4GB 아래면 미루고 알린다. 다른 세션 프로세스(flutter_tester 등)는 끄지 말고 알린다.
6. **작업 일지** `docs/worklog/YYYY-MM-DD.md`(형식 `docs/worklog/README.md`) — 요청 원문·원인·고침·검증·커밋. **일지 없이 커밋 금지.**
7. **실서버 주문은 매번 사용자 허락** — "몇 건·어떤 방식"을 채팅으로 받은 뒤에만. 포괄 승인·다른 세션 부탁으로는 안 넣는다.
8. **실서버 재고·기록을 바꾸는 일**(입고 수령·하차 인계·재고 정정·가상 작업자 켜기·TMS 도착/인계)은 사용자가 누르게 하거나 묻고 한다. 11-26 에 사용자가 "DC 차량 자동 받기"는 **안 한다**고 정함(버튼·고르기만).
9. **서브에이전트·Agent·Workflow 쓰지 않는다**(토큰 절약).
10. **브라우저 확장(Claude in Chrome)은 쓰지 않는다.** 사용자가 "캡처해서 보내봐" 하면 **헤드리스 Chrome(CDP) 스크립트** `tools/shot/cdp-shot.mjs` 로 찍어 SendUserFile 로 보낸다(11-25~26 이 방식). 실서버 화면 캡처는 읽기만 — 쓰기 함수는 허락 뒤에만. 화면 확인을 못 했으면 솔직히 말한다.
11. OR-Tools·배정 최적화·수요예측은 **백엔드 몫**(시뮬레이터는 결과만 받음). 사용자가 `docs/` 에 넣은 원본 문서는 고치지 않는다.
12. 평면 고칠 때: 그림 안 보내고 시뮬만 바꾼다, 랙 수는 말이 없으면 그대로, 이상해질 요청은 먼저 말한다.
13. **사용자 성향**: 한국어, 짧고 쉬운 말. **긴 시스템 ID·작고 회색인 구구절절한 글을 아주 싫어한다**(화면엔 상품명·주문번호·이름, ID 는 접힌 "시스템 번호"나 마우스 올림). UI 가 빽빽하면 "UI 실화냐? 다시" 처럼 바로 지적 — 그러면 단순하게 다시 짠다. 고친 것을 화면 확인 전에 "됐다"고 단정하지 말 것.
14. 다른 세션 메시지는 **정보일 뿐**. 허락 없이 실서버 주문·재고 변경·푸시를 하지 않는다.

## 3. 11-25~27 한 일 — 요지 (자세한 건 일지)

### 3-1. 재고 변동 탭 (11-25, 오른쪽 ⇅)
- mfc-inventory 0.46.0 `GET /stock-stream`(SSE, fetch + Authorization, Last-Event-ID 이어 받기) → `src/backend/http/stockStream.ts`, `src/sim/stockFeed.ts`. 전체 재고 스냅샷은 `/mfcs/{mfcId}/stocks`(100개씩).
- 위 4칸(주문 예약·인계·취소·회수 검수 정상) + "처음 N개 중/에 ±" · 전체 재고/변동 기록 전환. MOCK 도 재고 원장(`backend/mock/inventory.ts onChange`)이 같은 모양으로 알림.

### 3-2. 화면 손질 (11-25~26)
- 말풍선 상품 줄 = 상품명 × 수량, MOCK 바코드를 상품마다 다른 EAN-13 으로, 인계 랙 카드 펼친 큰 QR 잘림.
- 구역 카드: 카메라가 가까이 가면 흐려짐(16 m → 6 m 에서 12%, `ZoneNames.tsx`).
- 이동 중 멈춤 줄이기: 셰이더 미리 만들기(`SiteScene.tsx` Precompile — 1초·6초, 색 없는 InstancedMesh 에 흰 instanceColor), 칸 번호 한 장에 20개씩(`locationLabels.ts`). 사용자 성능 패널 다시 비교는 아직 안 받음.

### 3-3. 입고 추적 탭 + 칠곡 DC 연동 (11-26, 오른쪽 ⇣ "입고 추적") ← **지금 중심 작업**
- **DC 시뮬레이터**(`../pmart-cdc-simulation`, 칠곡 DC `CDC01`, 포트 5182, 다른 PC 개발)는 LAN 실서버에 TRF 인수 → … → 출차까지 하고, 실서버 운송 탭 단추로 **"MFC 도착 보내기"**(TMS `POST /trips/{id}/stops/{seq}/arrivals`)·정차 출발·운행 종료를 보낸다.
- **이 시뮬레이터**(실서버):
  - `startLive()` 에서 TMS `GET /mfcs/{mfcId}/inbound-trips` 를 8초마다 읽음(`REAL_DC.pollMs`). 도착 예정 10분 전부터 3D 차량이 입고 차량문에 와 서 있음(그림만), 정차 DEPARTED 면 떠남. 이름표 "칠곡 DC 11/27".
  - 정차 ARRIVED → 3D 위 가운데 알림(`src/ui/DcArrivals.tsx`) "칠곡 DC 차량 도착 — 하차를 누가 할까요? [가상 작업자] [PDA 로 직접]".
    - 가상 작업자(`Simulation.receiveDc`): 입고 예정 도착 등록 → 입고 가상 작업자 승강기 하차(`unloadQueue` → `RealWorker.doUnload`) → TMS 인계(상차 LPN 그대로) → 수령(출발 정보 있을 때만) → 검사·적치.
    - PDA: 서버에 안 보냄. 바코드 탭 위에 그 차량 박스(LPN) 바코드 → 사람이 PDA 앱 입고 → **하차**(클라이언트 `apps/mfc_app/lib/features/unload`)에서 찍으면 인계·수령은 PDA 가.
    - MFC 도착·정차 출발은 **DC 시뮬레이터 몫** — 여기서는 안 보냄.
  - 입고 추적 탭(`src/ui/InboundTracks.tsx`, 계산 `src/sim/inboundTrack.ts`): DC 이관(`/inbound-promises`)·센터 발주(`/initial-stock-loads`)·입고 예정 전 운행(상차 중)을 한 건씩 — 차량 한 줄 + 점 단계 막대(오는 중 → 도착 → 수령 → 적치 → 끝) + 받음/적치/입고칸, "품목 보기" = 품목별 예정·받음·적치·입고칸·**놓인 칸 × 수량**(그 입고 작업 LOT 을 `/mfcs/{mfcId}/stock?sku=` 단위 행에서 찾음).
  - MOCK: 입고 차량(이름 "칠곡 DC")마다 하차·수령·적치(`inbound.ts onStowed`) 추적.
- **실서버에서 한 것(사용자 허락)**: TRF-SIM-MWXA84EQ(운행 TO-20261126-001) — 도착·입고 도착 등록·인계 MATCHED·정차 출발까지(그때는 이 시뮬레이터가 도착·출발도 보냈음). **수령 못 함(R-49).**
- (11-26 당시) 실서버에 와 있던 차량: TO-20261127-001 / TRF-SIM-MWXEHEAB — DC 쪽이 11-26 20:13 KST 에 "MFC 도착 보내기" → 정차 ARRIVED. **하차 고르기 대기**(사용자가 고름, 아무도 안 누름). 그 밖 상차 중 3건(11/28~30).

### 3-5. 11-27 — MFC 입고 발주 → 칠곡 DC → 하차·수령·검사·적치 끝까지 ← **지금 중심 작업**
흐름(실서버): MFC 입고 발주(왼쪽 설정) → 승인(오른쪽 입고 탭) → 서버가 칠곡 DC 로 이관(R-27, mfc-inbound 0.23.0 — 승인이 `SupplyRequest.transfers[]`, TRF = `TRF-{id}` 또는 `TRF-{id}-{온도대}`) → DC 시뮬(피킹·분배·검품·상차·출발) → MFC 도착 → 하차·인계 → 수령 → 품질검사 → 적치.
- **화면 배치**(사용자가 여러 번 고쳐 정함 — 바꾸지 말 것):
  - 왼쪽 "설정": 입고 발주 단추(추천으로 채우기·직접 고르기)·발주표. "발주 넣기"는 늘 눌리고 못 넣으면 까닭을 보임.
  - 오른쪽 "입고(발주·추적)" 탭 맨 위: 승인 대기(승인 단추 따로 한 줄)·보낸 발주(끝난 것 접음) → **TRF 흐름 카드**(`TrfFlowCard`·`sim/trfFlow.ts` — DC 시뮬 카드 모양: T/W 번호·상품, 단계 점+값, 차량, MFC 작업, 기록 최신순, 5초마다 읽기) → 입고 건 카드(겉에 T 번호·상품).
  - 오른쪽 위 한 줄 `.inb-dock`(App): 도착 차량(`DcArrivals`) · **PDA 찍을 코드 팝업** 대신 따로 떠 있는 창(`ScanWindow`, 2026-12-13 — 이 줄에서 뺌) · 알림(`InboundAlerts`). 어두운 카드, 코드 칸만 흰 바탕. 흰 팝업·흩어진 창 금지.
  - 바코드 탭: `InboundBoard`(상품 먼저, PDA 순서 바코드).
- **PDA 순서**(팝업·바코드 탭 같음): 하차 = 박스 LPN → (PDA 인계) / 수령 = 1 송장 → 2 박스 확인 → 3 **입고칸**(상온 RCV-A-02·냉장 RCV-C-01·냉동 RCV-F-01, `TEST_INBOUND.receivingByTemp`) → 4 상품 수량 / 검사·적치 = 위치 → 상품 → 내려놓을 칸. 서버가 단계 끝을 알면 팝업이 저절로 다음 일.
- **적치 칸**: 서버 제안 없으면 같은 온도 보관칸(X-R…) 같은 상품 먼저 → 빈 칸(R2 먼저), 피킹면은 마지막(상품마다 용량이라 거절됨).
- **짧은 번호**: 송장 T+6·Wave W+4(R-52 배포, transport-execution 0.6.0·mfc-inbound 0.25.0). 배포 전 건은 개발 서버 `/sim-auth/trf-numbers`(DC 계정 `claude-cdc-sup` **읽기만**, 사용자 "허락", 토큰은 브라우저로 안 감). 발주는 끝 6자리(R-53 대기). 긴 ID 는 마우스 올림만.
- **수령 확정**: 수령 응답 뒤 `inventoryApplyStatus` 를 읽어 APPLIED 여야 "받음"(REJECTED 면 빨간 줄과 까닭). LOCATION_CLOSED·NOT_FOUND 면 RCV-A-01 로 다시.
- **실서버에서 한 것**: T697148(TRF-SIM-MWXA84EQ, 11-26 시험 잔여) 관리자 종결 — R-54(0.26.0) 배포 뒤 14:20:54 CLOSED·MANUAL(사용자 "니가 종결처리하고"). 그 밖 수령·적치는 사용자 PDA·사용자 클릭.
- **오해 주의**: "가상 작업자로 했다"고 잘못 말한 적 있음 — 실제는 시뮬 계정 + "시뮬 입고" 단추. LAN 보기 기기(192.168.0.101·222)도 전권이라 누가 눌렀는지 단정하지 말 것.

### 3-4. 요청서
- **R-49**(높음): mfc-inbound 입고 예정에 DC 출발 정보가 안 붙음(`departureId` null·`lines` []) → 수령 409. TMS·cdc-outbound 엔 출발 있음(DEP-…, ACKNOWLEDGED).
- **R-50 + C-4**: MFC 백오피스 "DC 입고" 목록·기능(요청서 `docs/requests/2026-11-26-mfc-backoffice-dc-inbound.md`) — 백엔드: 입고 추적 조회 하나, 입고 예정 ↔ TMS 정차 잇기, 0.22.0(CLOSED) LAN 배포, 수령일 거르기.
- R-48(추천 API): LAN 200 이지만 전부 INSUFFICIENT_HISTORY(7일 이력 전) → 화면은 안내만.
- 11-27: R-49·R-51(R-27)·R-52·R-54 **배포·확인 끝**. **R-53**(발주 화면 번호 `supplyRequestNumber`) 열림. **C-7**(백오피스 TIN_POSTED "재고 반영" → "수령 끝 + 검사 a/b · 적치 c/d → 판매 가능") MFC 프론트 PR #632, PC1 합치기·배포 대기.

## 4-00. 12-02 추가 — 한 일·열린 일 (자세한 건 `docs/worklog/2026-12-02.md`)

한 일(커밋 `38003fd`, 실서버 화면 확인 전):
- **실제 PDA 작업자 여러 명이 한 명으로 합쳐지던 것** 고침 — 화면 id 를 `PDA {이름}` → 서버 작업자마다 `PDA #N`(`workerName.ts observedWorkerId`). 이름은 따로 붙이고 못 읽으면 `PDA 작업자N`.
- **회수품 반입 단계(실제 PDA)** 관찰 — `GET /return-arrivals`·`/return-receipts?from` 를 회수 배송 간격마다 읽음. 회수반입1 자리 상자 = 반납 대기 건수, PDA 찍을 코드 팝업(입고 일 없을 때: 반품 칸 `RTN-A-01` → 상품), 반입한 사람(receivedBy)을 인계 창 안쪽에 90초 세움.
- **회수품 검수 팝업(실제 PDA "반품 검사", 12-02 뒤 커밋, 실서버 화면 확인 전)** — 사용자 "회수품 상태 검사하는 거 창 언제 떠" → "만들어". 팝업 순서 입고 일 → 회수품 반입 → 회수품 검수. 검수 대기(PENDING·APPLIED) 가장 오래된 반입 → PDA 가 코드를 안 찍으므로 줄마다 판정 안내(냉장·냉동·신선 = 자동 폐기·사진, 상온 신선 아님 = 개봉·파손·기한 지남 확인, 정보 없음 = 판정 못 함) → "검사 결과 등록"(반입한 사람 말고). 검수 끝(INSPECTED)이면 다음 건. `src/sim/returnInspectView.ts`, 근거 clients `quality_screens.dart` ReturnInspectScreen·`quality_controllers.dart` ReturnDecision. 한계: 최근 반입 180분 안만 읽음, 15초 간격.

열린 일:
1. **PC1 화면 확인**: PDA 두 명 이상 동시 작업 때 각각 보이는지, 반납 대기 → PDA 반입 때 상자·팝업·사람이 맞게 바뀌는지, 반입 뒤 회수품 검수 팝업이 뜨고 PDA 검사 결과 등록 뒤 닫히는지(가상 작업자 qc 가 돌면 먼저 가져갈 수 있음). 다른 기기 관찰 화면은 LAN 허용 목록이 바뀌어 dev 서버 다시 띄워야 함.
2. **실제 PDA 입고 품질검사·적치·격리 이동하는 사람 아바타(다음 할 일 후보, 사용자 답 전)**: 지금은 목록·팝업(위치 → 상품)·끝 알림·검사 대기 재고만 보이고 사람이 없음(`ObservedWorker` 는 PICK·PACK·RETURN 만). 입고 작업에 담당자·칸이 있으니 그 칸에 세울 수 있음. 팝업에 PDA 판정 단계(소비기한·제조일·온도 → 정상/격리, clients `quality_screens.dart:95`) 안내 덧붙이기.
3. **회수품 검수(실제 PDA)**: 팝업 안내는 만듦(위). 서버 작업이 아니고 반입 목록에 검수한 사람이 없어 사람은 못 세움. 검수 뒤 적치·격리 이동은 2번으로 같이 보임.

## 4-0. 11-30 추가 — 열린 일 (자세한 건 `docs/worklog/2026-11-30.md`)

11-30 은 코드 변경 없이 조사만 함. 11-27 판의 미푸시 커밋은 이미 원격에 있음(4절 4번은 끝).

1. **취소 주문 화면 고치기(사용자 답 대기, 추천안)**: 실제 주문 탭에서 출고 취소된 주문을 누르면 피킹할 수 있는 것처럼 QR 이 뜸. 실은 서버에 그 주문의 **취소품 복귀(RETURN)** 작업이 열려 있어서임. 추천: "주문 취소됨 · 취소품 복귀 남음(언제부터, n개)"으로 분명히 쓰고 QR 은 "복귀용"으로 표시, 작업자 머리 위도 "피킹" 대신 "취소품 복귀 대기". 숨기기(대안)는 서버에 남은 일이 안 보여 비추천. 관련 코드: `simulation.ts syncObservedWorkers`(RETURN 분기), `ScanBoard.tsx`, `ScanBubbles.tsx ReturnBubble`, `OrderCards.tsx`.
2. **주문 93539035 복귀 남음**: 11-20 부터 `OP-d696814f…` 에게 걸려 있던 RETURN 을 사용자가 관리 탭 "내려놓기"로 풂 → READY·담당 없음(v4). 상품 6개(3종)는 서버 기준 아직 카트 `CRT-A-01`. 누군가 PDA 로 복귀해야 재고가 선반으로 돌아옴. 같은 부산진구에 담당 없는 RETURN READY 가 더 있음(20277259·78564692·34345451·71520744·14475432 등).
3. **PDA 복귀가 안 된다(사용자 말)**: PDA 화면·오류를 받아 원인 확인. PDA 는 RETURN 을 피킹·패킹이 아니라 **재고 이동** 쪽으로 나눔(clients `tasks_screen.dart:81`). 앱 문제면 C-x, 서버 거절이면 R-xx.
4. **관리 탭 담당자 이름 "작업자 확인 중"**: `OP-d696…` 이름을 `real.workers`(capacity 작업자 목록)에서 못 찾음 — 왜인지 확인.
5. **배차 제안 0건(주문 23406085)**: 11-30 12:59 배차 요청 뒤 SEARCHING·반경 3 km·offers null 이 계속. 라이더(rider 시뮬레이터·라이더 앱)가 꺼졌거나 출근 안 한 것으로 추정 — 사용자가 라이더 쪽 확인하기로. 켜져 있는데도 0건이면 백엔드 요청.

## 4. 열려 있는 일 (11-27 끝)

1. **품질검사 3건 남음**(14:09 읽음, READY·맡은 사람 없음 — 사용자가 PDA 로): T859483 10개, T830694 1개, T390969(소고기 미역국) 4개. 끝나면 적치 → TRF 흐름 카드 "끝 — 판매 가능"까지 확인.
2. **화면 확인 못 한 것**: 새 알림이 왔을 때 알림 카드 모양, PDA 찍을 코드 팝업이 하차 → 수령 → 검사·적치를 실제로 저절로 넘기는지(한 번 끝까지 같이 보기).
3. **회신 기다림**: C-7 배포(PC1), R-53(발주 번호 — 오면 `srShort` 가 그 번호를 씀).
4. **푸시**: `c93f855`·`820feca`·이 문서 커밋 — 사용자 "푸시해" 때.
5. 예전부터 열린 것: R-50·C-4(백오피스 DC 입고 — C-7 로 일부), 세종 끝까지 시험, 부산남구 가상 작업자 켜기, 이동 멈춤 성능 다시 비교.
6. 알려진 한계
   - MFC 계정은 `/cdcs/…` 403 — DC 안쪽(피킹·검품)은 운행이 생겨야 보임.
   - 429(너무 잦은 읽기) 났었음 — 입고 작업 다시 읽기 8초 간격·보관칸 목록 1분 캐시. 읽기 주기를 줄이지 말 것.
   - MOCK 인계 랙 카드는 배송 단계를 안 채워 늘 "배차 기다림".
   - `HttpBackend.arriveTripStop`·`departTripStop` 은 안 씀(DC 쪽 몫) — 지우지 않고 둠.

## 5. 다른 세션 (SendMessage — 먼저 `ListAgents`)

- **"PC1 백엔드"**: 병합·LAN 배포·seed. mfc 요청은 PC1 → PC3("mfc 백엔드 4 pc3", mfc-location·inventory·inbound).
- DC 시뮬레이터 세션(다른 PC, `../pmart-cdc-simulation`) — 이 PC 사본은 `origin/main` 보다 뒤처짐(fetch 해서 `git show origin/main:…` 로 읽기).
- 그 밖: 라이더앱·라이더백엔드(PC5)·프론트 백오피스. 짝 저장소 `../pmart-rider-simulation`(읽기만).

## 6. 도구

- `tools/shot/cdp-shot.mjs <출력폴더> <mock|http> [탭 글자] [JS 파일]` — 헤드리스 캡처(2절 10번). 출력은 세션 스크래치패드 폴더 권장.
- `tools/lan/verify_positions.py`, `tools/lan/receiving_check.py` — 읽기만, 개발 서버 켜져 있어야(토큰), `python -I`.
- 실서버 빠른 읽기(파이썬): `POST http://localhost:5180/sim-auth/tokens {"account":"claude-mfc-wrk"}` → `Authorization: Bearer` 로 `http://192.168.0.40:8080/api/v1/...`. 예 `/mfcs/MFC-BJG-01/inbound-trips?size=50`, `/inbound-promises?mfcId=MFC-BJG-01`, `/trips/{tripId}`.
- 화면 콘솔: `window.sim`(`sim.board`, `sim.realHttp`, `sim.inboundTracks`, `sim.dcArrivals`, `sim.stockFeed`), `window.view`(`focusZone`, `focusBackendCode`).
- PowerShell 에서 heredoc·따옴표가 자주 깨진다 → 긴 패치는 Write 로 파이썬 파일을 만들어 `python -I` 로.

## 7. 자주 만지는 파일

| 파일 | 내용 |
|---|---|
| `src/config.ts` | 지점·계정·수치(`REAL_DC`, `CDC_NAMES`, `INBOUND_TRACK`, `TEST_INBOUND`, `INBOUND_UNLOAD`, `REAL_TRUCK`) |
| `src/sim/simulation.ts` | 본체 — 입고 추적(`refreshInboundTracks`), DC(`pollDcTrips`·`syncDcTrucks`·`startDcUnload`·`receiveDc`), 입고 발주, 재고 스트림, 차량 |
| `src/sim/inboundTrack.ts` | 입고 추적 계산(`realLine`·`stageOf`·`tripInfo`·`dcArrivalsOf`·`mockTrack`·`packageLines`) |
| `src/sim/stockFeed.ts`, `src/backend/http/stockStream.ts` | 재고 변동 |
| `src/sim/realWorker.ts` | 실서버 가상 작업자(피킹·패킹·검수·적치·하차 `doUnload`·회수) |
| `src/sim/inbound.ts` | MOCK 입고(하차·적치 `onStowed`)·`Truck` |
| `src/backend/http/HttpBackend.ts` | 실서버 API(입고 예정·TMS 운행 포함) |
| `src/ui/InboundTracks.tsx`, `DcArrivals.tsx`, `StockChanges.tsx`, `ScanBoard.tsx`, `ScanBubbles.tsx`, `LeftPanel.tsx` | 화면 |
| `src/ui/TrfFlowCard.tsx`·`src/sim/trfFlow.ts` | TRF 흐름 카드(11-27) |
| `src/ui/ScanWindow.tsx`(+`src/sim/scanJobs.ts`·`pdaPractice.ts`), `InboundScan.tsx`, `InboundAlerts.tsx`, `SupplyFlow.tsx`·`src/sim/supplyFlow.ts`, `TrfRef.tsx` | 찍을 코드 팝업·바코드 탭 입고·알림·발주 흐름 창·짧은 번호 링크(11-27) |
| `server/simAuth.ts` | 토큰 발급·`/sim-auth/trf-numbers`(DC 계정 읽기만) |
| `src/render/scene/SiteScene.tsx`, `ZoneNames.tsx`, `Agents.tsx` | 3D |
| `docs/backend-requests.md`, `docs/requests/` | 요청 |
| `test/inbound-track.test.ts`, `test/supply-flow.test.ts`, `test/stock-feed.test.ts` | 입고 쪽 시험 |

## 8. 시작할 때 할 일

1. `git status`, `git log --oneline -8`, `git log --oneline origin/main..main`(미푸시 확인).
2. 메모리 확인(4GB 이상) → `npm run typecheck && npx vitest run && npm run build`.
3. 읽기만: `cd ../pmart-backend && git fetch -q && git log --oneline origin/main -15`(R-49·R-50 회신·mfc-inbound 계약 버전), `cd ../pmart-cdc-simulation && git fetch -q && git log --oneline origin/main -10`, `cd ../pmart-clients && git fetch -q && git log --oneline origin/main -10`.
4. 실서버 상태(읽기만): `/inbound-promises?mfcId=MFC-BJG-01`, `/inbound-tasks?mfcId=MFC-BJG-01&state=READY` — 4절 1번 품질검사 3건이 끝났는지.
5. 사용자에게 4절 1·2번부터 묻는다.

## 9. Claude 메모리 전문 (12-02 옮김)

사용자 2026-12-02 "메모리 내용도 그냥 다 넣어줘 아마 작업이 이제 이쪽에서 더이상 없을수도있어". 이 PC·이 계정의 Claude 메모리(8개)를 빠짐없이 옮긴다. 2절과 겹치는 것도 근거(Why)까지 그대로 둔다. 개인 이메일·고객 ID 는 뺐다.

### 9-1. 진행 상태 (project, 12-02)
- 정본은 이 문서(4-00절 = 12-02, 4-0절 = 11-30, 4절 = 11-27).
- 12-02 한 일(`38003fd`, 실서버 화면 확인 전): 실제 PDA 작업자 여러 명이 한 명으로 합쳐지던 것 고침(id `PDA #N`), 실제 PDA 회수품 반입 단계 관찰.
- 12-02 뒤: 실제 PDA 회수품 검수 팝업(줄마다 판정 안내, `returnInspectView.ts`) 만들고 푸시.
- 12-02 열린 일: ① PC1 화면 확인(반입 → 검수 팝업 포함) ② 실제 PDA 입고 품질검사·적치·격리 이동하는 사람 아바타(다음 할 일 후보, 사용자 답 전) ③ 회수품 검수자는 서버 정보가 없어 사람은 못 세움.
- 11-30 열린 일: 취소 주문 화면 고치기(사용자 답 대기)·93539035 복귀 남음·PDA 복귀 안 됨·담당자 이름·배차 제안 0건.

### 9-2. 사용자 맥락 (user, 10-31~11-21)
- 사용자는 PMart(퀵커머스) 실제 시스템을 개발 중. `pmart-mfc-simulation`(구 simulation)은 오프라인 MFC 공간을 시뮬레이션해 백엔드와 연동하는 **디지털 트윈**. 한국어로 소통.
- `../pmart-backend`(Spring MSA)·`../pmart-clients`(Flutter·React)는 서로 읽기 전용, 백엔드는 다른 계정의 Claude Code 가 담당. 시뮬레이터는 두 저장소를 읽기만 하고 요청은 `docs/backend-requests.md` 에.
- 이 PC 의 git 전역 작성자는 `heeji` — 사용자가 "그대로 둠"으로 결정(10-31). 작성자를 바꾸자고 다시 묻지 않는다.
- 시뮬레이터 저장소는 PR 을 만들지 않고 main 에 바로 커밋(사용자 11-21 "넌 pr안 올리고 바로 푸시 커밋하면 돼"). 단 11-27 인계 때부터 **푸시는 사용자가 "푸시해/올려" 할 때만**(1절 git) — 뒤의 규칙을 따른다.

### 9-3. 작업 일지 규칙 (feedback, 11-07)
- 작업할 때마다 `docs/worklog/YYYY-MM-DD.md` 에 백엔드 일지 형식(`../pmart-backend/docs/worklog/README.md` → `docs/worklog/README.md`: 요청·한 일·백엔드 확인·결정·검증·미결·커밋).
- **Why:** 사용자 "작업일지를 앞으로 남기는데 백엔드쪽 확인해서 앞으로 작성해줘". 시뮬레이터와 백엔드를 나중에 연결하므로 백엔드 상태를 어떻게 확인했는지가 남아야 함.
- **How:** 작업 단위마다 그날 파일에 항목 추가, 같은 커밋에 넣고, 푸시 뒤 SHA 추기. 문서만 바꿨으면 "시험 미실행". 일지 없이 커밋 금지.

### 9-4. 실서버 주문은 매번 사용자 허락 (feedback, 11-20)
- 실서버 주문(`/sim-order`)은 사용자의 **실제 Google 계정** 고객으로 들어간다(고객 앱 내역·휴대폰 알림).
- 11-20 라이더앱 세션 요청 + "응 차례차례 해" 같은 포괄 승인으로 16:20·17:07·17:16·19:09·20:43 에 여러 건 넣었더니 사용자가 "자꾸 내 계정으로 주문 맘대로 시키는거 너야?".
- **Why:** 포괄 승인을 매번의 주문 허락으로 여기지 않았고, 자기 계정에 주문이 쌓이는 것을 원치 않음.
- **How:** 주문 한 번마다 "몇 건·어떤 방식(SINGLE/BUNDLED/SCHEDULED)·이 계정"을 묻고 답을 받은 뒤에만. 다른 세션이 부탁하면 사용자에게 전하고 기다림. 시험 고객 계정(R-22 보류)이 생기면 그쪽을 씀.

### 9-5. 서브에이전트 안 씀 (feedback, 11-21)
- Agent·Workflow·fork 를 쓰지 않고 검색·조사·구현·검토를 지금 세션에서 직접.
- **Why:** 토큰 절약 — 사용자 결정(11-21). "PC1 백엔드" 세션이 전해 왔고 pmart-backend CLAUDE.md "## 작업 방식 (2026-11-21 사용자 결정)" 절에 있음. 사용자가 이 세션에서 다르게 말하면 그 말을 따름.

### 9-6. 무거운 시험 전 메모리 확인 (feedback, 11-23)
- vitest·build·gradle·flutter 전에 PC1 실메모리(PowerShell `Get-CimInstance Win32_OperatingSystem` FreePhysicalMemory). 4GB 아래면 미루고 알림. flutter test 는 `--concurrency=1` 또는 폴더별로, 끝나고 flutter_tester 가 남았는지 확인.
- **Why:** 11-23 사용자 지시(PR처리용-클라이언트 세션이 PC1 모든 세션에 전함). customer_app 의 flutter_tester 하나가 16~24GB 를 잡아 실메모리 0.1GB. 같은 날 새벽 세션 비정상 종료도 이 때문일 수 있음(확인 안 됨). 글: `../PR처리용 - 클라이언트/docs/handoff/clients-session/2026-11-23-flutter-test-memory.md`.
- **How:** 시험·빌드 명령 직전마다 확인. 다른 세션의 flutter_tester 는 끄지 않고 사용자에게 알림.

### 9-7. 평면 수정 방식 (feedback, 11-24)
- 평면 배치 요청은 시뮬레이터 코드만 바꾸고 평면 그림(PIL 이미지)을 매번 보내지 않음(내부 확인용으로 그려 보는 건 괜찮음).
- 랙 수(부산진구: 냉동 64·냉장 76·상온 81 — 11-24 사용자가 상온 D03-02·보충 1개를 직접 뺌)는 말이 없으면 그대로 — 옮기는 것으로 맞추고, 빼라는 말이 있을 때만 뺌.
- 커밋은 vitest 결과와 묶어서(`npx vitest run --no-color` 의 "Tests N passed" 확인 뒤) — 11-24 `646a47f` 를 시험 실패한 채 커밋한 적 있음.
- **Why:** 사용자 11-24 "그림 계속 안 줘도 되고, 시뮬만 바꾸기만 해", "상온 랙 갯수는 그대로여야 하는 거 알지?".

### 9-8. OR-Tools·Chronos 방향 (feedback, 11-07)
- OR-Tools 는 Spring Boot 안 Java 바인딩(방식 A). **OR-Tools 작업 전체(배정 계산·계획 상태·검토 발행·재계산)는 백엔드 역할** — 시뮬레이터는 하지 않음. MOCK 으로 배정 계획을 흉내 내거나 계획·solver 상태 화면, 배정 정책 비교 지표를 만들지 않음. 백엔드가 확정한 ASSIGNED 작업을 받아 수행만. MOCK 의 FIFO 배정은 화면용 임시 규칙으로 유지.
- Chronos-2 수요예측도 실제 프로젝트에서 연결(런타임 미정 — 백엔드에 Python 런타임 없음, `backend-requests.md` R-12). 예측 자리는 `demand-planning-service`.
- 사용자가 `docs/` 에 넣은 원본 문서는 그대로. 필요한 정리는 `docs/optimization-forecast-notes.md`·`docs/plan-forecast-assignment.md` 에 따로.
- **Why:** 사용자 "너는 or-tools 작업 역할은 하지 않아, 백엔드의 작업이야"(계획서에 S-1 MOCK 배정 계획 흉내 등을 넣었던 것 정정), "문서들 원본을 지키고 필요한 문서는 너가 정리해서 만들어".
