# 인수인계서 — 2026-12-13 (폰에서 목 모드로 본 앱 고침 · PDA 로 찍을 코드 창)

다음 작업은 **이 문서 → `2026-12-12-return-fixes.md`(서버에 반영할 것과 순서) → `2026-12-12-return-deploy.md`(서버 상태) → `docs/worklog/2026-12-13.md`** 순서로 읽는다.

## 0. 한눈에

| 항목 | 코드 | 서버(VM)·폰 |
|---|---|---|
| 고객 앱(반품 화면·1+1/2+1 세트 표시·처리 내역) | 완료 | 폰에 **목 모드**로 설치. 실서버 APK 는 다시 만들어야 함 |
| 라이더 앱(배달완료 카드·회수 화면·라벨 숫자) | 완료 | 폰에 **목 모드**로 설치. 실서버 APK 는 다시 만들어야 함 |
| PDA 앱(단계 이름·색·피킹 화면 정리·아래 창·다 찍으면 스캔 잠금) | 완료 | 폰에 **목 모드**로 설치("픽PDA 목업"). 실서버 PDA 앱은 옛 판 |
| MFC·DC 시뮬레이터(찍을 코드 창) | 완료 | **이미지 다시 만들어야 함** |
| 온도대별 반품 칸(mfc-inbound 0.28.0·inventory 0.56.0·capacity, PDA, 시뮬레이터) | 완료 | **반영 안 함 · 칸 등록 안 함** |
| AI 상담 문서 3개(세트 기준 안내)·MFC 운영 문서 1개 | 완료 | **색인 안 함** |

백엔드는 반품 칸(mfc-inbound·mfc-inventory·mfc-capacity)만 바꿨고 백오피스 코드는 바꾸지 않았다. VM 도 켜지 않았다. 12-12 저녁 분(claim 0.22.0·dispatch 0.21.0)도 아직 서버에 없다.

## 1. 폰에 깔린 앱 — 주의

- 고객·라이더 앱은 목 모드가 **실서버 앱과 같은 패키지**라 덮어썼다. 지금 폰의 두 앱은 예시 자료만 보인다. 서버를 다시 쓸 때 실서버 APK 를 깔아야 한다(`pmart-native/ops/app.sh`).
- PDA 목업은 패키지가 달라(`com.pmart.mfc_app.mock`) 실서버 PDA 앱과 따로 있다.
- 목 APK: `flutter build apk --debug --target-platform android-arm64 --dart-define=PMART_ENV=mock --android-project-arg=kotlin.incremental=false`. 다시 깔면 예시 작업이 처음으로 돌아간다.
- 고객 앱 목 모드의 토스 결제창은 빌드할 때 `PMART_MOCK_TOSS_CLIENT_KEY` 를 넘겨야 뜬다(토스 문서의 공개 시험 키, 저장소에는 없음).

## 2. 알아 둘 설계

- **1+1·2+1**: 화면의 1개 = 한 세트. 서버 계약(유상 수량)은 그대로고 앱이 보낼 때 바꾼다(`QuantityOffer`). 주문 응답에는 행사 조건이 없어 유상·무료 수량의 비로 되짚는다 — 세트가 안 맞게 담긴 옛 주문은 다르게 읽힐 수 있다.
- **단계 줄(`StepHeader`)**: 입고·하차·품질·이동·복귀·DC 화면이 함께 쓴다. 글자가 13 아래로 줄어야 하면 이름이 동그라미 아래로 내려간다.
- **PDA 스캔 잠금(`ScanInput.done`)**: 필수 값이다 — 찍을 것이 끝나는 조건을 넘기고, 다음 단추는 `StepNextButton(ready:)` 로 같은 조건을 준다. 잠기면 하드웨어 스캐너 입력도 안 받으므로, 틀리게 찍은 것을 고칠 길(－ 단추, [선반 다시 찍기])은 화면에 남겨 둔다.
- 격리 이동(`QUARANTINE_MOVE`)은 적치 화면을 같이 쓴다 — `PutawayScreen(quarantine: true)`, `/stock/quarantine/:id`.
- **반품 칸은 온도대마다**(`RTN-A/C/F-01`): 한 반납에 온도대가 섞이면 상품 줄마다 칸을 보낸다(`lines[].toLocationCode`). 같은 상품은 한 칸. 온도대 판정은 mfc-inventory 가 하고, 그 온도대 칸이 없는 센터는 막지 않는다.
- **PDA 문구는 한 줄**: `test/one_line_text_test.dart` 가 막는다. 넘으면 글자를 줄이지 말고 문장을 줄인다. LOT·수량 같은 값은 빼지 않는다.
- **PDA 고르기 창(`shared/pda_sheet.dart`)**: 사유·상품 고르기는 `showPdaChoice`, 내용이 있는 창은 `showPdaSheet`.
- **시뮬레이터 코드 창(`ui/ScanWindow.tsx`)**: MFC 와 DC 가 따로 가진 같은 모양의 파일이다. 한쪽을 고치면 다른 쪽도 맞춘다.
  - 내용: `sim/scanJobs.ts`(실서버), `sim/pdaPractice.ts`(MOCK 화면의 연습 코드).
  - 연습 코드는 PDA 앱 목 저장소의 예시 값과 같다. **목 자료를 바꾸면 이 파일도 바꾼다.**
  - 두 시뮬레이터가 이미 쓰는 짧은 스타일 이름(`.sw` 등)과 겹치지 않게 `.scw` 를 쓴다.
  - DC 는 새로고침하면 실행(`runLanOne`)이 끊긴다. 보던 코드만 남기고, "이어 하기"가 서버의 지금 단계부터 다시 돌린다.

## 3. 시험 결과

| 대상 | 결과 |
|---|---|
| 고객 앱 | 전체 1025 통과 |
| 라이더 앱 | 전체 285 통과 |
| PDA 앱 | 전체 292 통과 |
| `packages/pmart_ui` | 11 통과 |
| MFC 시뮬레이터 | 타입 검사·261 통과(빌드는 반품 칸 작업 전) |
| 백엔드 inbound·inventory·capacity·quality | 단위 시험 통과. 통합 시험은 컴파일만 |
| DC 시뮬레이터 | 타입 검사·69 통과·빌드 |

확인하지 못한 것: 실서버에서 코드 창이 서버 실적을 따라 넘어가는지, DC "이어 하기"로 실제 작업이 이어지는지, 실서버에서 새 앱 화면. 통합 시험(Testcontainers)은 12-12 분부터 안 돌린 그대로다.

## 4. 서버에 반영할 때

1. `2026-12-12-return-fixes.md` §3 순서 그대로(통합 시험 → 고정 판 → 빌드 VM 가격 안내와 승인 → claim·dispatch 먼저).
   - 반품 칸: 통합 시험에 mfc-inbound `ReturnArrivalIT`·mfc-inventory `StockReservationFlowIT` 를 더한다. 서버가 뜨면 **먼저** `runtime/lan-seed.sh return_cells.py`(할 일 보기) → `--apply`(칸 등록), 그다음 mfc-inbound·mfc-inventory·mfc-capacity, 마지막에 PDA 앱. 새 PDA 는 냉장 상품에 냉장 반품 칸을 찍어야 반입된다.
2. 시뮬레이터 이미지 `scripts/sim-build.sh` → `launcher/7-sim.sh`. 화면에서 볼 것: 피킹·패킹·입고·회수품 코드가 한 창에 나오는지, 랙 코드가 봉투를 올릴 때까지 남는지, DC 새로고침 뒤 이어 하기.
3. 상담 문서 업로드 뒤 `launcher/8-rag-docs.sh`(12-11 문서부터 색인 기록 없음).
4. 고객·라이더·PDA 실서버 APK 를 다시 만들어 설치.

## 5. 남은 일

- PDA "오늘 업무 내역"에 작업 번호와 기록 번호가 함께 나온다. 기록 번호는 작업자에게 필요 없어 빼자고 제안했고, 아직 정하지 않았다.
- 화면 녹화·백오피스 claim 화면 확인은 `2026-12-12-return-deploy.md` §6 그대로 남았다.

## 6. 연동 검수 뒤 고친 것(같은 날 오후)

반품·주문·DC 입고·백오피스 경로를 코드로 검수해 막히는 곳을 고쳤다(자세히 `docs/worklog/2026-12-13.md` "연동 검수").
- 서버 반영 대상에 더해진 것: **claim 0.22.1**(회수 배송 취소 = 회수 실패), **mfc-quality 0.11.1·V9**(검수 재시도·주기 작업), **mfc-inbound**(결과 모름 재전송 `OpenReceiptResender`·수령 격리분 격리 이동). 앞의 반품 칸(inbound·inventory·capacity)·claim 0.22.0·dispatch 0.21.0 과 함께 올린다.
- 앱: PDA·라이더 앱 고침, MFC·DC 백오피스 고침(web 이미지), 시뮬레이터 둘 고침(sim 이미지).
- 통합 시험(Testcontainers)은 노트북 메모리로 못 돌려 **빌드 VM 에서 이미지 빌드 전에** 돌린다: claim·delivery-dispatch·mfc-inbound·mfc-inventory·mfc-quality·mfc-capacity `integrationTest`.
- 실서버에서 꼭 볼 것: 일부 집고 결품 보고(실행 둘), 포장 전 라이더 도착 뒤 QR, 냉장·냉동 섞인 반품 칸 셋, 오배송 회수 검수(클레임 없음), 공급 요청 승인(백오피스), TRF 둘인 정차는 하차부터, 응답 끊긴 수령이 1분 뒤 저절로 반영. **MFC 작업자 계정은 2개 이상** — 반입한 사람에게는 검수가 안 뜬다.
- 남은 약점: 일부 결품 보고 순간 통신이 끊기면 결품이 먼저 가 집품이 거절될 수 있다(공용 `FieldQueue` 를 고쳐야 함). DC 전량 부족 뒤 재할당이 늦으면 DC 시뮬레이터가 일찍 멈출 수 있다.
