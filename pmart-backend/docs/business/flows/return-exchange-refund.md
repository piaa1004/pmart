# S6 반품·교환·회수·검수·환불 사가

버전 0.1 · 2026-10-23 · 설계안. 조정자: `claim-service`. 근거: OMS 10~11장, A.1.12~A.1.13, A.5.5; Commerce 13장; MFC IV-10; Delivery 9.5; BackOffice BO-13/14.

## 0. 확정 정책

| 항목 | 규칙 |
|---|---|
| 접수 기한 | **반품·교환(2026-12-12, claim 0.21.0)**: 받은 날 + **7일 그날 밤 12시**까지 — 사유와 관계없이(하자·오배송도). **냉장·냉동은 상품·배달 문제 사유만**(단순 변심·주소 오류·기타 422 FRESH_FAULT_ONLY — 레퍼런스 "신선식품, 냉동식품은 상품이나 배달에 문제가 있을 경우에만", 24시간 규칙 없앰). 3개월·안 날부터 30일 특례 없음. 고객센터 반품은 기한·신선 사유를 서버가 검사하지 않는다(상담원 판단) |
| 기한 계산 | Asia/Seoul 실제 수령시각 기준, 경계시각까지 가능. 7일은 받은 한국 날짜 + 7일 그날 23:59:59.999. 분할배송은 신청 품목의 실제 수령시각. 수령시각 기록이 없으면 고객 앱 반품은 주문일(order `confirmedAt` 의 한국 날짜) + 7일 그날 끝(0.22.0), 교환은 기한으로 막지 않는다 |
| 주소 | 회수·재배달 주소는 원주문 주소 고정 |
| 비용 | 단순 변심 교환 왕복 9,000원 합계. 단순 변심 반품 회수비(2026-12-12) **일부 4,500원(편도)·전체 9,000원** — 전체 = 이 접수 뒤 그 주문에 반품·교환되지 않은 전달 완료 수량이 남지 않음(`ReturnRules.returnFee`, 고객 앱·고객센터 모두). **한 주문의 반품 회수비 합은 9,000원까지**(2026-12-12, claim 0.22.0 — 교환비는 따로). 상품/배달 문제는 0원. 환불 개시점·거절품 처분 `[팀 확인 필요]` |
| 환불 금액 | 원주문 가격 스냅샷·품목별 할인 안분. 현재 가격 재계산 금지. `추가 환불 가능 한도 = 승인액 − 성공 누적 − 불명 점유` |
| PG | 부분 반품은 원결제 부분취소(토스페이먼츠). 전체 취소 후 재결제 방식 아님 |
| 재고 | 환불·회수 요청만으로 재고 복구 없음. 상온 미개봉 적격품만 검수 후 재판매. 신선·냉장·냉동 회수품 재판매 금지 |
| 재배송 | 교환 승인 건에만 허용. 원주문·교환 클레임에 연결, 새 주문·새 결제 생성 금지 |
| 중복 방지 | 반품 가능 수량 = 실제 전달량 − 완료/진행 반품 점유. 동일 주문 중복 교환 차단 |

## 1. 흐름

```
(1) 접수   Commerce/CS ─ POST claims(RETURN|EXCHANGE) {orderLineId, qty, reason, evidence, receivedAt}
           claim-service: 자격(기한·사유 특례)·대상 수량·중복·진행 점유 검증 → ClaimOpened
           · delivery-execution의 DeliveryCompleted(품목별 수령 시각)와 order 스냅샷 참조
(2) 심사   CS/운영자(BO-14) 또는 자동 규칙 → ClaimDecided(품목별 APPROVED/REJECTED, 회수 필요 여부)
           · 3건 중 2건 승인 → 2건만 후속. 회수 없는 처리는 승인 사유·증빙 필수(기본 원칙의 예외)
(3) 회수   claim ─ ReturnPickupRequested ─► delivery-dispatch: 회수 배송(type RETURN, 별도 배송번호, 원주문 연결) → 배차
           delivery-execution: 고객 수거 ReturnPickedUp → 점포 반납 ReturnDelivered
           · 2026-11-17 배송 쪽 구현(사용자 결정): 사건 받으면 바로 배차(근처 라이더, 원래 기사도 가능), 회수 라이더 수행료 = 일반 표(고객 집 → MFC),
             회수지 = 원래 배송지. 고객 부재·거부면 라이더 실패 등록(사진 + 연락 2회) → 지원센터 확정 → ReturnPickupFailed(상품은 고객에게).
             실패마다 claim 에 알리고 다시 보낼지는 claim(2번 실패 → 상담원 재연락, 회수비 한 번). 고객 사정 실패도 라이더는 수락 당시 금액.
             같은 클레임에 진행 중인 회수 배송이 있으면 새 요청은 무시(경고)
(4) 수령   mfc-inbound: ReturnDelivered → 반납 도착 대기(GET /return-arrivals, 2026-11-19 MI-2) → 점원이 골라 반입(POST /return-receipts arrivalId — claimId·회수 ID·주문 줄을 채움)
           → ReturnItemReceived(줄 orderLineId) → mfc-inventory H+q, Q+q (검수 대기; 판매 가능 재고 아님)
           · 회수 승인량 2 / 실수령 1 → 미수령 1 남김. 검수·PG 결과 선완료 금지
(5) 검수   mfc-quality: ReturnInspected(품목별 RESALE / DISPOSE) → mfc-inventory: RESALE → Q−q, E+q ; DISPOSE → 폐기 승인 후 H−q
(6) 환불   claim-service: 환불 개시점(회수 확인/센터 수령/검수 완료 중 등록된 정책; 미설정이면 심사 대기 상신, 자동 환불 없음)
           → RefundIntentCreated(원안분 금액) → payment.PartialCancel(원거래, 금액, 멱등키)
           ← RefundResult SUCCESS/FAILED/UNKNOWN → order OrderLineQuantityChanged(반품 수량), 고객 안내
(7) 교환   ClaimDecided(EXCHANGE) → ExchangeReshipmentApproved → order: 교환 이행 단위 생성(원주문 연결) → S2 재진입(새 피킹·패킹·배송; 새 출고 수량만 1회 차감)
           · 교환품 품절 → 고객 협의(환불 전환/대기). 자동 대체 금지
(8) 종결   ClaimClosed: 회수·검수·환불/재배송·고객 안내 의무 모두 확인. 철회는 진행된 Delivery 수행·실물·PG 취소를 대사해 처리(사건 삭제 금지)
```

## 2. 환불 금액 예시 (OMS 10.2)

A 20,000 + B 10,000, 쿠폰 3,000(비례 안분, 원 미만 버림, 잔여 원은 최대 금액 품목), 배달팁 0(30,000 이상), 봉투 100
→ 원결제 27,100. B 1건 반품 → B 원안분 환불 9,000, 잔액 18,100. 누적 성공/진행/불명을 제외한 잔액만 새 취소 가능.

## 3. 상태 축

| 축 | 상태 |
|---|---|
| 클레임 | OPENED → UNDER_REVIEW → DECIDED(일부 승인 가능) → IN_PROGRESS → CLOSED / WITHDRAWN |
| 회수 | REQUESTED → DISPATCHED → PICKED_UP → DELIVERED_TO_STORE → RECEIVED → INSPECTED |
| 환불 | 접수 → 심사/승인 → 실행 대기 → PG 결과 확인 → 완료 / 실패 / 확인 중 |
| 교환 재배송 | APPROVED → FULFILLMENT_CREATED → (S2 상태) |

## 4. 분기

| 상황 | 처리 |
|---|---|
| 기한 경계(7일째 23:59 Asia/Seoul) | 접수 가능 |
| 신선식품, 사유=단순 변심 | 반품·교환 모두 받지 않는다(422 FRESH_FAULT_ONLY — 2026-12-12). 하자면 7일 기한으로 받는다 |
| 인지 시각 불명 | 증빙 보완 심사 |
| 환불 성공·쿠폰 복원 실패(3차) | 환불 유지, 복원만 별도 재처리 |
| PG 응답 유실 | 같은 환불 요청 ID 조회. 새 금액 취소 중복 실행 금지 |
| 완료 후 파손 신고(Delivery 9.3) | 기존 DeliveryCompleted 유지, 귀책 조사(case)와 고객 대응(환불/교환) 분리. 라이더 공제는 환불과 동일 처리 아님 |
| 고객 측 사유(부재·주소 오류) 회수 | 회수 후 취소·환불. 재주문은 새 주문(재배송 아님) |
| PMart 측 사유(파손·오배송) | 회수 + 교환 재배송 또는 회수 + 취소 환불 |

## 5. 운영자(BO-13/14) 경계
- 환불 의도는 claim/order가 산정, PG 실행은 payment. BackOffice 독자 PG 명령 금지.
- 회수·검수·환불 완료를 각각 표시. "검수 합격=재판매 가능=환불 완료"로 합치지 않는다.
- 비용 결정(회수비·교환비)은 사건에 근거·승인자와 함께 기록. 지급·수납은 회계 연계 `[결정 필요]`.

## 6. 구현 (2026-11-17, CL-1 — 라이더 인계 뒤 회수 반품)

근거: D-7(인계 뒤 고객 취소 = 고객센터 경유 회수, 회수비 고객 부담·회사 잘못이면 면제 — 금액은 2026-12-12 부터 일부 4,500원·전체 9,000원·주문당 합 9,000원까지, 회수비는 환불과 따로, 상품 환불은 검수 뒤), ADR-0060 결정 2, 2026-11-17 결정(① 1차 감액 없음 ② 면제 사유 다섯 ③ 회수 실패 2번 뒤 상담원 재연락·회수비 한 번), 같은 날 추가 결정 1~9(회수비 기한 24시간, 취소 때 회수비 규칙, 회수 전체 3번, 우리 잘못 안 셈, 반품 기한 7일, 받은 만큼만 끝내기, 반품 가능 기간은 상담원 판단, 검수 줄 orderLineId, order 반품 수량 — claim 0.3.0·order 0.11.2). 조정자 claim-service(회수비 결제는 오배송 다시 배송비 — ADR-0065, `misdelivery-recovery-reshipment.md` §2.2 — 와 같은 payment 경로). 요청서 `service-requests/claim-service.md` CL-1.

범위: **고객센터 접수 반품(type RETURN)**. 고객 앱 반품은 §6.1(2026-12-12), 교환은 §7.

### 6.1 고객 앱 반품 (2026-12-12, claim 0.21.0·V11)

- 접수: 고객 토큰 `POST /claims` type RETURN channel CUSTOMER_APP → `ReturnService.createByCustomer`. 본인 주문(아니면 404), faultCode·identityCheck·caseRef 를 보내면 400. 사유 CHANGE_OF_MIND·ADDRESS_ERROR(회수비) 또는 DEFECT·WRONG_ITEM·NOT_AS_ADVERTISED·DAMAGED_IN_DELIVERY(면제 — reasonDetail·사진 1~3장 필수, 교환과 같은 `ExchangeRules.checkEvidence`). OTHER·MISSING_ITEM 400.
- 면제 사유는 서버가 사유로 정한다(`ReturnRules.customerFaultCode` — DEFECT·NOT_AS_ADVERTISED → DEFECTIVE, WRONG_ITEM → MISDELIVERY, DAMAGED_IN_DELIVERY → DAMAGED_IN_DELIVERY).
- 기한·온도대: 교환과 같은 `ExchangeService.checkWindow`(받은 날 + 7일, 냉장·냉동 고객 사유 422 FRESH_FAULT_ONLY). 수령시각 기록이 없으면 주문일 + 7일 그날 끝으로 본다(0.22.0 — `ExchangeRules.returnBasis`, 주문 시각도 없으면 막지 않음). 교환·고객센터 반품은 이 기준을 쓰지 않는다.
- `lines` 가 없거나 비면 400 VALIDATION_FAILED(0.22.0 — 주문 조회·멱등 기록 전, 고객센터 접수와 같음).
- 그 뒤는 고객센터 반품과 같다(회수비 결제 → 회수 → 반입·검수 → 환불, 반품 기한 7일 자동 취소). 사진은 `claim_evidence_photo` 에 붙고, 회수 요청사항(pickupNote 50자)은 `claim_return`(V11) → `ReturnPickupRequested.pickupNote`.
- 자격 조회 `GET /claims/exchange-eligibility` 를 같이 쓴다: `returnAllowed`·`returnNotAllowedReason`(진행 중 교환은 반품을 막지 않음)·`returnFeePartial`·`returnFeeFull`(0.22.0 — 아래 한도를 적용한 이 주문의 지금 값, 0 가능), 줄 `changeOfMindAllowed`(냉장·냉동 false).
  - 줄 값(lines·unavailable 나누기, 기한 칸)은 교환과 반품이 같이 쓰므로 실제 수령시각만 본다. 주문일 기준 반품 기한은 주문 단위 `returnAllowed`·`returnNotAllowedReason`(WINDOW_EXPIRED)에만 반영한다 — 교환 자격은 바뀌지 않는다.
    수령시각이 있는 품목과 없는 품목이 섞인 주문에서는 줄에 나온 품목이라도 반품 접수가 422 CLAIM_WINDOW_EXPIRED(details 에 품목)로 거절될 수 있다.

#### 주문당 회수비 한도 (2026-12-12, claim 0.22.0 — 고객 앱·고객센터 반품 모두)

- 회수비 = min(일부 4,500·전체 9,000, 9,000 − 이 주문의 다른 반품이 이미 물린 회수비 합). 접수의 주문 잠금 아래에서 정한다(`ClaimStore.returnFeesCharged`, `ReturnRules.cappedFee`).
- 세는 것: 결제된 회수비(반품이 취소됐어도 돌려주지 않았으면 포함), 결제 대기 회수비. 세지 않는 것: 미결제로 끝난(기한·상담원 취소) 반품, 회수비를 돌려주기로 한 반품, 늦은 승인을 되돌리는 것, 면제 반품, 교환비.
- 예: 일부 4,500 → 나머지 모두 4,500(합 9,000). 일부 4,500 → 일부 4,500 → 나머지 0원.
- 0원이면 결제 단계가 없다: `return_fee` 행·결제 시도·ReturnFeePaymentRequested 없이 면제 반품처럼 바로 IN_PROGRESS + ReturnPickupRequested. 면제 사유(faultCode)는 비워 두고, 사건의 `feeWaived` 는 회사 잘못 면제만 뜻하므로 false. 취소할 때 돌려줄 회수비도 없다.
- 앞 반품이 결제 대기일 때 정해진 금액은 그 반품이 뒤에 미결제로 끝나도 다시 계산하지 않는다.

```
상담원(CS_AGENT·OPERATOR_ADMIN) ─ POST /claims {type RETURN, lines, reason, faultCode?, identityCheck, channel CS}
  claim: order GET /internal/orders/{id} — 행마다 요청 ≤ 전달 완료(deliveredQty) − 이 주문의 진행·완료 반품(취소 제외), 같은 주문은 advisory lock 으로 줄 세움
    · 반품 전체 기한 returnDeadlineAt = 접수 + pmart.claim.return-deadline(7일 — 없으면 422 CONFIG_REQUIRED)
    · faultCode 있음(MISDELIVERY·DEFECTIVE·DAMAGED_IN_DELIVERY·SEVERE_DELAY·WRONG_SUBSTITUTE) → 회수비 면제 → IN_PROGRESS + ReturnPickupRequested(attempt 1)
    · 없음(고객 사유) → 회수비 일부 4,500·전체 9,000, 주문당 합 9,000 까지(§6.1) — 0원이면 면제처럼 바로 회수 요청, 아니면 FEE_PENDING, 회수비 행(기한 = 접수 + pmart.claim.return-fee-payment-wait 24시간 — 없으면 422 CONFIG_REQUIRED)
        → 커밋 뒤 payment POST /internal/payments(주문 참조 RTF-<claimId>, 정한 회수비, customerRef = 주문 accountId, 만료 = 기한, 키 <claimId>:FEE:<n>)
        → ReturnFeePaymentRequested(첫 시도만) → 고객 앱 결제(토스 위젯 orderId = paymentAttemptId → POST /payment-confirmations)
        → PaymentApproved(order.payment.v1) 또는 재조회 APPROVED → 회수비 PAID + IN_PROGRESS + ReturnPickupRequested(attempt 1)
        → 기한까지 승인 없음(진행 중 PENDING·UNKNOWN·MISMATCH 는 기다림) → UNPAID + CANCELLED + ClaimClosed(RETURN_FEE_UNPAID)
        → 기한·취소 뒤 늦은 승인 → 보상 취소(compensation-cancellations, reason RETURN_FEE_TOO_LATE)
  회수(delivery — DD-3, PC 5): ReturnPickupRequested(pickupRequestId <claimId>-P<n>, purpose CLAIM_RETURN, pickupAddressRef order:<orderId>, mfcId)
    → DeliveryCreated(type RETURN, purpose CLAIM_RETURN, claimId, pickupRequestId) → ReturnPickedUp → ReturnDelivered(MFC 반납)
    · ReturnPickupFailed(또는 claimId 있는 DeliveryFailed, 수거 전) — 실패 종류: CUSTOMER(customerReason·부재·연락 두절·주소 오류·거부) / OURS(RIDER_INCIDENT) / OTHER(파손·기타)
        OURS → 횟수에 넣지 않고 바로 새 회수 요청
        그 밖 → 횟수에 드는 실패 1번째면 자동으로 새 회수 요청, 2번째(상담원 재요청 뒤 3번째)면 RECOVERY_FAILED + ReturnRecoveryFailed(countedAttempts·retryAllowed)
        반품 기한이 지난 뒤의 실패 → 다시 요청하지 않고 자동 취소(RETURN_EXPIRED — 받은 것이 있으면 RECOVERY_FAILED 로 상담원)
    · RECOVERY_FAILED → 상담원 POST /claims/{id}/recovery-actions:
        RETRY_PICKUP(새 회수 요청, 회수비 다시 받지 않음 — 횟수에 드는 실패 3번이면 409 PICKUP_ATTEMPTS_EXHAUSTED, 기한 뒤 409 RETURN_DEADLINE_PASSED)
        CANCEL(수거·반입된 회수품 없을 때만 — 낸 회수비: CUSTOMER 실패가 있으면 그대로, OTHER 가 있으면 상담원 feeRefund(기본 그대로), OURS 뿐이면 돌려줌
               → 회수비 결제 시도의 전액 취소 환불 의도 reason RETURN_FEE, payment 사유 RETURN)
        CLOSE_AS_RECEIVED(받은 만큼만 끝내기 — IN_PROGRESS 에서도, 진행 중 회수 요청 없을 때: 행마다 정산 수량 approvedQty = 받은 수량, 남은 수량 환불 없음)
  기한 점검(return-deadline-sweep-interval, 5분): 기한 지남 + 수거·반입·검수 없음 + 진행 중 회수 요청 없음 → CANCELLED + ClaimClosed(RETURN_EXPIRED), 회수비는 CANCEL 과 같은 규칙(상담원 판단 몫은 돌려주지 않음)
  MFC: mfc-inbound 반납 도착 대기 → POST /return-receipts(arrivalId, 2026-11-19) → ReturnItemReceived(격리) → claim 수령 수량(receivedQty)
       → mfc-quality 검수 → ReturnInspected(줄 orderLineId — 같은 SKU 두 주문 행은 수량대로 나눔, MQ-1)
       mfc-quality POST /return-inspections → ReturnInspected(줄별 RESALE·DISPOSE, orderLineId 있으면 그 행 — 없으면 SKU, MQ-1) → claim 검수 수량마다 환불 의도(정산 수량까지)
         금액 = 원단가 × 수량 − 할인 안분(원수량 기준 누계 비례, 원 미만 버림 — 원수량을 다 돌려주면 정확히 discountShare), 봉투값·배달팁 없음
         RESALE·DISPOSE 모두 환불(1차 감액 없음 — 고객 잘못 파손·개봉도 회수비로 갈음)
         → RefundIntentCreated(basis.lines) → payment 부분 취소(scope PARTIAL, reason RETURN, 키 REFUND-<의도>) → RefundResult
  종결: 모든 행이 정산 수량(요청 수량, 받은 만큼만 끝냈으면 받은 수량)만큼 검수되고 환불 의도가 모두 COMPLETED
        → CLOSED + ClaimClosed(RETURN_REFUNDED / RETURN_SHORT_CLOSED, returnedLines[{orderLineId, qty, resaleQty, disposeQty}])
        → order(O-7): 행 returnedQty +qty(클레임 하나에 한 번, 한도 전달 − 이미 반품) + OrderLineQuantityChanged(reason RETURN)
```

| 축 | 상태 |
|---|---|
| 클레임(RETURN) | FEE_PENDING → IN_PROGRESS → CLOSED / RECOVERY_FAILED(→ IN_PROGRESS 재요청·받은 만큼만 끝내기 또는 CANCELLED) / CANCELLED(미결제·상담원 취소·기한 만료) |
| 회수비 | WAITING → PAID / UNPAID(→ 늦은 승인 LATE_CANCEL_PENDING → LATE_CANCELLED·LATE_CANCEL_FAILED). PAID 인 반품이 취소되면 refundDecision REFUND(환불 의도 RETURN_FEE)·KEEP |
| 회수(클레임 pickup_state) | REQUESTED → PICKED_UP → DELIVERED_TO_STORE → RECEIVED → INSPECTED, 두 번 실패면 FAILED |
| 회수 요청(시도마다) | REQUESTED → PICKED_UP → DELIVERED / FAILED(failure_kind CUSTOMER·OURS·OTHER — OURS 는 횟수에서 뺌) |
| 환불(검수마다 하나) | PENDING_EXECUTION → PG_PENDING → COMPLETED / FAILED / UNKNOWN(기존 환불 sweep) |

- **회수비를 언제 받나(이 구현의 선택)**: 접수 때 결제를 요청하고 **결제된 뒤에만 회수를 요청**한다(D-7 "회수비 고객 부담" — 결제 없이 라이더가 먼저 가면 못 받을 수 있다). 결제 기한은 설정값(24시간 — 사용자 확정 2026-11-17 추가 결정 1), 지나면 반품 취소. 회사 잘못이면 결제 단계 없이 바로 회수.
- **취소 때 낸 회수비(추가 결정 2, 이 구현의 해석)**: 그 반품의 회수 실패 **전부**를 본다 — 고객 사유가 한 번이라도 있으면 돌려주지 않고, 아니고 파손·기타가 있으면 상담원 판단(자동 취소는 판단이 없으니 돌려주지 않음), 우리 잘못뿐이거나 실패 없이 기한이 지났으면 돌려준다. 정해진 규칙과 반대인 상담원 값은 422(FEE_REFUND_NOT_ALLOWED).
- **기한(추가 결정 5, 이 구현의 해석)**: 기한이 지나도 **진행 중인 회수는 끊지 않는다**(취소 사건을 delivery 가 받지 않아 라이더가 이미 가는 중일 수 있다 — 그 회수가 수거되면 이어 가고, 실패하면 그때 자동 취소). 무엇이든 수거·반입된 반품은 자동 취소하지 않고 상담원 "받은 만큼만 끝내기"에 둔다.
- **받은 만큼만 끝내기(추가 결정 6)**: 남은 수량은 환불하지 않고, 이 주문의 반품 가능 수량에서도 계속 뺀다(같은 상품으로 반품을 다시 접수해 이중 환불되지 않게 — 다시 받아야 하면 상담원이 새 판단). 끝낸 뒤 늦게 들어온 반입·검수는 정산 수량을 넘는 몫이라 환불하지 않는다(경고 로그 — 운영자).
- 같은 반입(returnReceiptId)·검수(inspectionId)는 한 번만 센다(`return_fact` — inbox 와 별개 업무 키). 요청 수량을 넘는 반입·검수는 버리고 경고. 검수가 반입보다 먼저 와도 검수 수량으로 환불한다(검수 자체가 수령의 증거).
- 회수 실패로 본 뒤 늦게 수거·반입·검수 사건이 오면 IN_PROGRESS 로 되돌려 이어 간다. 이미 받은 뒤의 배송 실패(반납 전 사고)는 회수 실패로 세지 않는다(기록만 — 사람).
- 취소·종결·회수비 대기 반품에 검수가 들어오면 자동 환불하지 않는다(오류 로그 — 운영자).
- 회수비 결제와 상품 환불은 다른 결제 거래다(회수비 = 새 결제 시도 RTF-<claimId>, 환불 = 원주문 결제의 부분 취소). 상계하지 않는다.
- 이 단계의 한계(고객센터 반품): 접수 기한·신선 사유·증빙 검사 없음(상담원 판단 — 추가 결정 7, 배송 완료 시각을 받게 되면 자동 검사), 고객 알림은 사건만 낸다(notification 연결 전 — 회수비 돌려주기는 환불 알림 흐름을 탄다), 반품 취소·기한 만료를 delivery 에 알리지 않는다(진행 중 회수가 없을 때만 취소하므로 1차는 필요 없음). 2026-11-17 추가 결정 구현으로 주문 원장 반품 수량(O-7)·받은 만큼만 끝내기·취소 때 회수비 돌려주기는 됐다.

## 7. 구현 (2026-12-11, ADR-0087 — 고객 앱 교환, claim 계약 0.17.0·V9)

claim-service 쪽만. 재발송(회수 + 새 배송)은 order-orchestration 재발송 사가(`ExchangeReshipmentApproved` 구독)가 하고, 결과를 `POST /internal/claims/{id}/exchange-results` 로 알린다.

| 단계 | 누가 | 무엇 |
|---|---|---|
| 자격 조회 | 고객 앱 | `GET /claims/exchange-eligibility?orderId=` — 품목별 신청 가능 = 전달 완료 − 진행·완료 반품·교환(1+1 은 묶음 배수로 내림), 온도대(product `GET /internal/skus`)·상담원 승인 필요 여부. product 가 안 되면 503 |
| 사진 | 고객 앱·상담원 | `POST /claims/evidence-photos`(JPEG·PNG·WEBP, 10MB, 파일 앞부분으로 형식 판정) → 접수 때 `evidenceRefs` 로 붙임. 24시간 안 붙으면 지움. 저장소 S3 호환 `pmart.storage.s3.*`(LAN 버킷 `pmart-claim`) |
| 접수 | 고객 앱(CUSTOMER_APP)·고객센터(CS_AGENT·OPERATOR_ADMIN + 본인 확인) | `POST /claims` type EXCHANGE. 같은 SKU·같은 수량만, MISSING_ITEM 400, 진행 중 교환 있으면 422 DUPLICATE_CLAIM. 단순 변심·주소 오류 = 교환비 9,000원, 그 밖 = 상세 이유 + 사진 1~3장 |
| 교환비 | 고객 | 반품 회수비와 같은 결제 길(`return_fee` 표·기한 `return-fee-payment-wait`), 주문 참조 `EXF-<claimId>`·주문명 "교환비". 기한 지나면 CANCELLED(ClaimClosed EXCHANGE_FEE_UNPAID) |
| 판정 | claim | 모두 상온 → IN_PROGRESS + `ExchangeReshipmentApproved`(newShipmentRef `EX-<claimId>`). 냉장·냉동·온도대 모름이 하나라도 → UNDER_REVIEW |
| 상담원 결정 | CS_AGENT·OPERATOR_ADMIN | `POST /claims/{id}/decisions` — 모든 줄 승인 또는 모든 줄 거절(섞으면 400 — 0.18.0 부터 부분 승인, 7.1). 승인 → 재발송 사건(approvalRef), 거절 → REJECTED + 낸 교환비 돌려줌(EXCHANGE_REJECTED) |
| 결과 | orchestration | (0.18.0 부터 회수까지 끝나야 닫힘 — 7.1) SHIPPED → CLOSED(EXCHANGE_SHIPPED), PARTIALLY_CANCELLED → CLOSED(EXCHANGE_PARTIALLY_CANCELLED — 취소 품목 상품값은 사가가 shortage-refunds 로), CANCELLED → CANCELLED(EXCHANGE_OUT_OF_STOCK) + 낸 교환비 돌려줌. 같은 sagaId 재전송은 같은 결과 |

- **이 구현의 선택**: 신청 가능 수량은 반품과 같이 **전달 완료 수량(deliveredQty)** 기준(결정 8 "전달 완료"). 계약 응답 칸 이름은 `handedOverQty` 지만 값은 전달 완료 수량이다. 반품·교환은 같은 수량을 나눠 쓴다(반품 가능 수량에서도 교환을 뺀다). 재고 없음으로 취소된 교환은 수량을 계속 차지한다(다시 교환하려면 상담원).
- 온도대는 접수 때 정해 `claim_exchange.approval_required`·`claim_exchange_line.storage_type` 에 남긴다(뒤에 상품 정보가 바뀌어도 그대로). 정본에 없는 SKU 는 모름 → 상담원 승인.
- 교환비 돌려주기는 환불 의도 RETURN_FEE(반품 회수비 돌려주기와 같은 실행·sweep). 교환 클레임은 그 환불이 끝나도 상태를 바꾸지 않는다(이미 끝난 클레임).
- 이 단계의 한계(0.17.0): 접수 기한 검사 없음, 부분 승인 없음 — 0.18.0 에서 채움(아래). `GET /claims/{id}/decisions/{requestId}` 는 여전히 501.

### 7.1 보탬 (2026-12-11, claim 계약 0.18.0·V10)

| 단계 | 누가 | 무엇 |
|---|---|---|
| 회수 | claim → delivery-dispatch | IN_PROGRESS 가 되는 순간(바로·교환비 결제 뒤·상담원 승인 뒤) 재발송 사건과 함께 `ReturnPickupRequested`(claimType EXCHANGE, pickupNote, pickupRequestId `<claimId>-P<n>`, mfcId = 원주문 센터, 승인 수량, purpose CLAIM_RETURN). 회수비 없음 |
| 회수 진행 | delivery | 반품과 같은 사건·규칙: 수거·반납·실패, 1번째 실패 자동 재요청, 2번째 RECOVERY_FAILED + `ReturnRecoveryFailed`, 라이더·우리 잘못은 횟수 밖 |
| 회수 끝 | claim | `ReturnDelivered` 로 승인 수량을 모두 받음(수거 사건이 빠졌으면 반납 줄로 셈, `ReturnItemReceived` 가 모두 받았어도 같음) 또는 상담원 `recovery-actions` CLOSE_AS_RECEIVED(받은 것이 없어도 — 회수 종료) → `claim_exchange.pickup_done_at` |
| 종결 | claim | 재발송 결과(SHIPPED·PARTIALLY_CANCELLED·CANCELLED)와 회수 끝이 **둘 다** 있어야 — 늦게 온 쪽이 닫는다. CLOSED(EXCHANGE_SHIPPED·EXCHANGE_PARTIALLY_CANCELLED) / CANCELLED(EXCHANGE_OUT_OF_STOCK). 회수 실패(RECOVERY_FAILED) 중에는 닫지 않는다 |
| 접수 기한 | claim | 품목 실제 수령시각 = claim 이 받아 둔 `DeliveryCompleted`(배송·주문 줄마다, `claim_line_receipt`) 중 그 줄의 가장 늦은 전달. (0.20.0·0.21.0) 받은 한국 날짜 + 7일 그날 끝(windowRule GENERAL_7D — 사유·온도대와 관계없이). 냉장·냉동은 상품·배달 문제 사유만(그 밖 422 FRESH_FAULT_ONLY — 0.21.0, FRESH_24H 없앰). 경계시각까지 가능. 지나면 422 CLAIM_WINDOW_EXPIRED(details 에 품목), 자격 조회 줄에 receivedAt·두 기한, 7일이 지난 줄은 unavailable WINDOW_EXPIRED |
| 안 날부터 30일 | — | 0.19.0 으로 만들었다가 배포 전에 뺐다(2026-12-11 — 0.20.0). V11 마이그레이션도 지움(어디에도 적용 전) |
| 부분 승인 | CS_AGENT·OPERATOR_ADMIN | 줄마다 APPROVED(approvedQty, 묶음 배수) 또는 REJECTED(rejectReason). 승인 줄이 하나라도 있으면 진행 — 재발송·회수 모두 승인 수량만, 거절 수량은 점유하지 않음. 전부 거절이면 REJECTED |
| 결과 단계 | orchestration | `stage` WORK_REQUESTED(기본)·PICKING_SHORTAGE, (사가·단계)마다 한 번. 취소 품목은 쌓이고, 승인 수량을 모두 취소하면 CANCELLED 로 본다. CANCELLED 면 낸 교환비를 한 번 돌려줌. 회수가 먼저 끝나 이미 CLOSED 인 교환의 피킹 중 품절은 기록·교환비 돌려주기만(CLOSED 그대로, ClaimClosed 다시 안 냄) |

- **수령시각을 모르면**(이 판 전에 전달된 주문·사건 유실 — 교환 기준, 고객 앱 반품은 0.22.0 부터 주문일 + 7일 §6.1): 지어내지 않는다 — 기한 칸 null, 기한으로 막지 않는다(order 원장 deliveredQty 로 전달은 확인됨). 상담원·백오피스는 빈 receivedAt 으로 안다. order 계약의 `/internal/order-lines/{id}/delivery-facts` 는 order 에 아직 구현이 없어 쓰지 않았다.
- 온도대 모름은 신선으로 보지 않는다(변심 받음 — 계약은 CHILLED·FROZEN 만 상품·배달 문제 한정, 모름은 교환이면 어차피 상담원 승인).
- **반품 기한과의 관계**: 교환은 `returnDeadlineAt` 이 없고 반품 기한 자동 취소(`expireOverdue` — RETURN 만)를 받지 않는다. 재발송이 이미 나갔을 수 있어 교환을 자동으로 취소하지 않는다. 회수가 계속 안 되면 상담원이 다시 회수(RETRY_PICKUP — 전체 3번) 또는 회수 종료(CLOSE_AS_RECEIVED). 교환에 CANCEL 조치는 없다(422).
- 회수품 반입·검수(`ReturnItemReceived`·`ReturnInspected`)는 교환이면 수량만 기록한다(환불 없음 — 재고 없어 취소된 품목의 상품 금액은 사가가 shortage-refunds 로).
- 진행 중 교환(같은 주문 하나)에 RECOVERY_FAILED 도 든다(V10 유일 색인 다시 만듦). V10 이전에 이미 끝난 교환은 회수 끝으로 채웠다.
