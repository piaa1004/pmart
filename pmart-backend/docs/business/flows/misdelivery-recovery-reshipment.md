# 확인된 오배송 — 회수와 재발송 (ADR-0052 결정 3·4·5)

2026-11-16 작성(PC 5). 근거: ADR-0052(오배송 확인 → 회수와 새 발송을 동시에), ADR-0049(결품은 그 품목만 부분 취소·환불), 사용자 결정 2026-11-15(오배송 확인은 상담원·지원센터가 기록), 2026-11-16("추천대로" — 회수 수행료·회수지·실패·반납, "원래 고객의 전화는 회수 라이더에게 보여야 해", "사진보기 기능 넣어", "새상품 재배차 서비스 넣어" → "전부 PR로").

## 0. 시작

상담원·지원센터가 백오피스에서 오배송 사건을 연다(case `POST /cases` kind MISDELIVERY) → case 가 `MisdeliveryConfirmed`(platform.case.v1, 키 caseId: caseId·deliveryId·riderId·confirmedBy·confirmedAt·evidenceRefs)를 낸다. 같은 사건을 두 서비스가 따로 받는다.

| 받는 쪽 | 하는 일 | 같은 사건 두 번 |
|---|---|---|
| delivery-dispatch | **회수**(§1) | 회수 배송 ID 를 caseId 로 정함 — 하나 |
| order-orchestration | **재발송**(§2) | 사가 `reshipment_saga` caseId 유일 — 하나 |

## 1. 회수 (delivery — DD-2)

1. dispatch: 회수 배송(type RETURN, purpose MISDELIVERY_RECOVERY, shipment `RCV-<caseId>`) + 배차 시도(원래 라이더 제외). 원래 배송이 없거나 픽업 전이면 만들지 않는다.
2. 회수지 = 원래 라이더가 전달 완료를 누른 시각의 위치 점(tracking `location-at`, 앞뒤 3분), 없으면 원래 배송지 좌표. 도착지 = MFC. 예상 배달료 = 일반 표(회수지 → MFC 거리).
3. 회수지 근처(같은 반경 단계) AI 추천 라이더 중 회수지까지 가장 빠른 1명에게 제안(묶지 않음, 배달리스트 없음).
4. 회수 라이더: 원래 완료 증빙(놓은 곳·사진 — 사진 보기 API), **원래 고객 전화번호**(주소는 아님)를 본다 → 회수지에서 사진 → `returns/pickups`(ReturnPickedUp, lines = 원래 배송이 전달한 줄) → MFC 도착 = 반납 `returns/store-deliveries`(ReturnDelivered, 수행료).
5. 실패(부재·거부): 도움요청 → 지원센터, 운영자 배차 취소(reassign=false)로 끝. 자동 재시도 없음. **라이더를 못 구하면**(2026-11-24 사용자 "하루 지나면 회수 배송 포기"): 만든 지 24시간(`pmart.dispatch.recovery-abandon-after`) 지나도 배차 대기면 dispatch 가 픽업 전 취소(reason RECOVERY_ABANDONED, `DeliveryCancelledBeforePickup` 에 purpose·caseId) — 끝없이 다시 배차하지 않는다. 라이더 귀책 정산 차감(고객 주문 금액)은 규칙 대기(PC 1 정리).
6. MFC 점원 수령·검수(신선 폐기·상온 미개봉 재고 복구): mfc-inbound 가 `ReturnDelivered` 를 받아 **반납 도착 대기**(`GET /return-arrivals`, 2026-11-19 MI-1·MI-2) → 점원이 고르면 `POST /return-receipts`(`arrivalId` — 오배송 사건·원래 배송·주문 줄을 채움, claim 없음) → 격리 반입 → `ReturnItemReceived` → mfc-quality 검수(같은 규칙) → `ReturnInspected`(purpose MISDELIVERY_RECOVERY, claimId 없음 — 자동 환불 없음). 전달 실패 반납(FAILED_DELIVERY_RETURN)도 같은 길(환불·재배송은 고객센터).

## 2. 재발송 (order-orchestration 사가)

| 단계 | 하는 일 | 거절이면 |
|---|---|---|
| RESOLVE_ORDER | 사건에 orderId 가 없으면 dispatch `GET /internal/deliveries/{id}/assignment`(orderId). 주문 원장 `GET /internal/orders/{id}` → 보낼 줄 = 원수량 − 출고 전 취소 − 이미 재발송(출고는 주문당 하나 — D6-2). 출고 ID `<orderId>-RS-<caseId 로 정한 8자>` | 취소된 주문·보낼 것 없음·배송 없음 → 상신 |
| RECORD_RESHIPMENT | order 수량 원장 `RESHIPMENT`(행마다 미이행 +q·재발송 +q) — **같은 수량을 재발송과 환불로 겹치지 않게**(ADR-0052 결정 5) | 상신 |
| RESERVE_INVENTORY | mfc-inventory 예약(전부 아니면 전무). 422 INSUFFICIENT_STOCK 이면 details(SKU 가용·줄 적격 수량)까지 줄여 다음 시도(키 `sagaId:RESERVE_INVENTORY:<n>`, 최대 5번). 줄인 만큼 = 못 보내는 줄 | 해석 안 됨·다른 거절 → 상신 |
| CONFIRM_RESERVATION | 예약 확정(결제 없음 — 고객 비용 0원) | 상신 |
| REQUEST_WORK | mfc-fulfillment ConfirmOrder `kind: RESHIPMENT`·`reshipmentRef: caseId` — 같은 주문의 두 번째 작업 지시(원래 작업 중지 수량은 빼지 않음) | REJECTED → 상신 |
| APPLY_SHORTAGE | 못 보내는 줄 order `SHORTAGE`(미이행 −q·출고 전 취소 +q) | 상신 |
| REQUEST_REFUND | claim `shortage-refunds`(그 줄만 부분 환불, ADR-0049) → COMPLETED | 상신 |

- 예약된 줄이 없으면 CONFIRM_RESERVATION·REQUEST_WORK 를 건너뛴다. 못 보내는 줄이 없으면 REQUEST_WORK 뒤 끝.
- 결과 모름(미전달·시간 초과)은 실패로 단정하지 않고 같은 키로 sweep 이 다시.
- 시작 기준: `pmart.orchestration.reshipment.start-cases-confirmed-after` 이후 확인된 사건만(새 구독 그룹이 토픽 처음부터 읽으므로 — 없으면 시작하지 않는다).

### 2.1 재발송 출고가 흘러가는 길
- MFC: 재발송 작업 지시의 PICK(READY)·PACK — 점원이 평소처럼 피킹·포장·배차 요청. 그 출고의 사건(WorkAccepted·PackingFinished·ShipmentReady·DispatchRequested·LineShortageReported)에 `purpose: MISDELIVERY_RESHIPMENT`·`caseId`.
- 피킹 중 결품(LineShortageReported purpose MISDELIVERY_RESHIPMENT): 결품 사가가 **주문 전체 취소 판정(CHECK_ORDER) 없이** 그 품목만 부분 취소·환불. 교환 재발송(`caseId` `EX-…`)은 §2.5.1(교환 재발송 사가가 품절 처리대로).
- 배송: dispatch 가 DispatchRequested 로 배송을 만든다(출고당 하나) — 재발송이면 type RESHIPMENT·caseId, 약속 = 오배송 확인 + 50분. 주소·배송 방식은 주문 그대로(O-4).
- 주문 원장: 재발송 상품의 인계·전달은 O-1 그대로(보낼 수량 = 원수량 − 출고 전 취소 + 재발송). 주문 상태는 뒤로 가지 않는다(이미 COMPLETED 면 그대로).

## 2.2 고객 잘못 다시 배송 9,000원 결제 대기 (order-orchestration `redelivery_payment` — ADR-0065 결정 3, 2026-11-16)
잘못 둔 곳 ↔ 실제 집이 200m 이상이면 dispatch 가 다시 배송을 만들되 배차하지 않고 `RedeliveryPaymentRequired`(9,000원)를 낸다. orchestration 이 그 사건으로 결제 대기 사가를 시작한다(사건 ID 유일).
| 단계 | 하는 일 | 실패 |
|---|---|---|
| PREPARE_PAYMENT | order 원장의 accountId → payment 결제 시도(주문 참조 `RDL-<caseId>` — 원래 주문 결제와 별개, customerRef = accountId, 만료 = 기한, 키 `<sagaId>:PAY:<n>`) | 모름·거절은 sweep 이 다시(기한이 지나면 회수로) |
| AWAIT_PAYMENT | 결제 시도 조회. APPROVED → 결제됨. PENDING·UNKNOWN·MISMATCH 는 기한이 지나도 결과를 기다림. 고객 거절이나 기한(사건 시각 + **30분**) → 회수로 | — |
| RELEASE_DELIVERY | dispatch `POST /internal/deliveries/{id}/redelivery-releases` — 배차 시작, 약속 = 풀린 때 + 50분 | 업무 거절 상신(처리 대기 REDELIVERY_PAYMENT), 모름은 sweep |
| CONVERT_TO_RECOVERY | dispatch `…/redelivery-cancellations`(reason TIMED_OUT·DECLINED — 다시 배송 닫고 MFC 회수 배송) → 재발송 사가 **CUSTOMER_REFUND**(상품값 − 9,000원 환불) | 업무 거절 상신, 모름은 sweep |
| CANCEL_LATE_PAYMENT | 회수로 바꾼 뒤 승인이 오면(PaymentApproved) 보상 취소(reason REDELIVERY_PAYMENT_TOO_LATE) | 업무 거절 상신 |

- 고객 앱: `GET /redelivery-payments`(본인 것) → 결제위젯(orderId = paymentAttemptId, 9,000원, "오배송 다시 배송비") → payment `POST /payment-confirmations`. 실패하면 `POST /redelivery-payments/{id}/payment-attempts`(새 시도), 결제 대신 회수 후 환불은 `…/declines`. handoff `docs/handoff/clients/customer-app/2026-11-16-request-redelivery-payment.md`.
- 결제 기한 안에 결제창에 들어갔다면 결제 서비스가 기한(`resourceExpiresAt`) 뒤 승인을 막는다(EXPIRED). 그래도 기한 직전 승인 결과가 늦게 오면 CANCEL_LATE_PAYMENT.

## 2.3 전달 실패(사고·파손) 재발송 (2026-11-18, ADR-0069)
사용자 "사고나면 재배송해야지. 음식이 어떤 상태일줄 알고", "파손도 재배송".
- 시작: execution `DeliveryFailed`(delivery.delivery.v1 — 지원센터가 실패 확정) reason **RIDER_INCIDENT·DAMAGED**, deliveryType FORWARD 또는 RESHIPMENT·purpose MISDELIVERY_RESHIPMENT → orchestration `ReshipmentSagaService.onDeliveryEvent`. 근거 ID(`case_id` 칸) = `DF-<deliveryId>` — 실패마다 하나. 시작 기준 시각은 오배송과 같은 `start-cases-confirmed-after`(failedAt 으로 비교).
- 단계는 §2 와 같다(mode RESHIP). 다른 점: RESOLVE_ORDER 의 보낼 수량 = 원수량 − 출고 전 취소 − **전달됨**(오배송은 − 이미 재발송). 출고 ID·작업 지시 `reshipmentRef` = `DF-…`. MFC·배송 쪽 purpose 는 MISDELIVERY_RESHIPMENT 그대로(계약을 바꾸지 않음), 약속 = 재발송 배송 생성 + 50분(사건 첫 시각이 없으므로).
- **주문 원장(2026-11-24 고침)**: 전달 실패 재발송(근거 `DF-…`)은 order 에서 미이행만 +q 하고 **재발송 수량은 늘리지 않는다** — 실패한 출고 대신 보내는 것이라 보낼 수량(원수량 − 출고 전 취소 + 재발송)이 그대로다. 한도 = 원수량 − 출고 전 취소 − 전달됨. 전에는 +q 해서 재발송이 전달돼도 PARTIALLY_DELIVERED 에 멈추고, 그 재발송이 오배송으로 확인되면 오배송 재발송이 "다시 보낼 수량 없음"(NOTHING_TO_RESEND)으로 상신됐다(LAN 주문 28767701). 이미 그렇게 쌓인 주문은 고치지 않았다(데이터 정리는 따로).
- 실패한 상품은 따로 반납(같은 라이더·다른 라이더 — dispatch FAILED_DELIVERY_RETURN). 사고 수행료 = 수락 금액 × 간 거리 비율(execution, dispatch `incident-distance`), 파손은 지원센터 조정.

## 2.3.1 환불 금액(2026-11-24, ADR-0086 결정 8)
- 라이더·우리 잘못 REFUND = 전 품목 상품값 + **배달팁·봉투값**(주문당 한 번) — claim `shortage-refunds` `refundOrderFees: true`. 고객 잘못 CUSTOMER_REFUND(− 9,000원)·재발송 재고 부족 부분 환불은 요금 없음 그대로.

## 2.4 고객 오배송 문의로 시작 (2026-11-24, ADR-0086 — 설계, 구현 전)
- 고객 `POST /inquiries` NOT_RECEIVED + 전달 완료 배송 → case 가 오배송 사건 자동 → 문의 채팅에서 고객이 RESHIP/REFUND 선택(5시간 안 고르면 자동 REFUND) → `MisdeliveryConfirmed`(fault RIDER, source CUSTOMER_INQUIRY) → 이 문서 §2(재발송 사가)·DD-2(회수) 그대로.
- 회수 배송 24시간 미배정이면 포기(dispatch `RECOVERY_ABANDONED`). 회수가 상품을 돌려놓지 못하고 끝나면(자동 포기·직원 취소 등 누가 접었든) execution 라이더 차감 예정(결제액 − 배달팁, 오배송 배송당 한 번) → 이의 5일 → 확정·다음 정산 이월. 요청 case R-16·execution DE-9.

## 2.5 교환 재발송 (2026-12-11, ADR-0087 결정 2·5·6 — orchestration 몫)
교환 접수·승인·교환비·결과 반영은 claim(정본 `return-exchange-refund.md`). 여기는 orchestration 재발송 사가 부분만.
- 시작: claim `ExchangeReshipmentApproved`(order.claim.v1 — 바인딩 `claimEvents-in-0`, S3 와 같은 구독 함수) → `ReshipmentSagaService.onClaimEvent`. 같은 `reshipment_saga`(V13) — mode RESHIP, **source EXCHANGE**, `case_id` = `EX-<claimId>`(교환마다 하나, 사건 newShipmentRef 와 같은 값), `exchange_claim_id`, `delivery_id` 없음. 시작 기준 시각은 보지 않는다(이 사건은 이번에 처음 생김 — 소비 그룹은 이미 S3 로 돌고 있다).
- RESOLVE_ORDER: 배송 조회 없이 **사건의 줄 그대로**(같은 SKU·같은 수량). 주문 원장에서 센터·상품명(SKU 가 비면 SKU)을 채운다. 원장에 없는 줄은 상신(ORDER_LINE_NOT_FOUND), 취소된 주문도 상신.
- 품절 처리(결정 5) = order 내부 원장 `InternalOrder.outOfStockPreference`(order 0.29.0, 2026-12-11 — 주문 표 NOT NULL 값 그대로). 없거나 모르는 값이면 CANCEL_OOS_ONLY. 사가 행 `out_of_stock_preference` 에 남긴다.
- 뒤는 §2 와 같다: RECORD_RESHIPMENT(order RESHIPMENT, sourceRef `EX-…` — order 는 오배송 재발송처럼 재발송 +q) → RESERVE_INVENTORY → CONFIRM_RESERVATION → REQUEST_WORK(kind RESHIPMENT, `reshipmentRef` = `EX-…`, 출고 `<orderId>-RS-<8자>`) → APPLY_SHORTAGE → REQUEST_REFUND(claim shortage-refunds, 배달팁·봉투값 없음).
  - **CANCEL_OOS_ONLY**: 예약 422 INSUFFICIENT_STOCK 이면 오배송과 같이 가용까지 줄여 다시 — 재고 없는 품목만 SHORTAGE·환불, 나머지는 재발송.
  - **CANCEL_ALL**: 예약이 재고 부족으로 거절되면(하나라도 모자람) 줄이지 않고 **이번 교환 줄 전부**를 못 보내는 줄로 — 예약 확정·작업 지시 없이 전 품목 SHORTAGE·환불. 거절된 예약은 잡힌 것이 없어 풀 것이 없다(`ReshipmentRules.cutForShortage`).
- **REPORT_EXCHANGE_RESULT**(교환만, 마지막): claim `POST /internal/claims/{claimId}/exchange-results`, 키 `<sagaId>:REPORT_EXCHANGE_RESULT`, 본문 sagaId·outcome·shipmentRef(보낸 것이 있을 때 — 출고 ID)·cancelledLines(못 보낸 줄 orderLineId·sku·qty). outcome = 보낸 줄 없음 CANCELLED / 못 보낸 줄 없음 SHIPPED / 섞임 PARTIALLY_CANCELLED(`ReshipmentRules.exchangeOutcome`). 알린 값은 `exchange_outcome`. 업무 거절(409 등) 상신, 결과 모름은 같은 키로 sweep.
- 라이더 요청사항(결정 6) `pickupNote`·`redeliveryNote`(각 50자)는 사가 행에만 둔다 — mfc-fulfillment 작업 지시(ConfirmOrderRequest)·배송 계약에 메모 칸이 없다. 재발송 배송 메모로 라이더 앱에 가는 길은 delivery-dispatch 쪽(ADR-0087 서비스별 몫 PC 5)이 정해야 한다(아직 없음).
- 처리 대기(stuck-sagas): sagaType RESHIPMENT 그대로, 사유 앞에 `교환 클레임 <claimId>`.
- 작업 지시 뒤 피킹 중 품절은 §2.5.1.

### 2.5.1 교환 재발송 피킹 중 품절 (2026-12-11 — 사용자 "피킹 중 품절 시 전체 취소 고르면 전체 취소되게 해", claim 0.18.0 `stage`)
- 받기: 교환 재발송 작업(purpose MISDELIVERY_RESHIPMENT, `caseId` = `EX-<claimId>`)의 `LineShortageReported` 는 일반 결품 사가가 아니라 **그 교환 재발송 사가**가 받는다(`reshipment_pick_shortage` V14, 사건 ID 유일). 사가가 끝나 있으면(COMPLETED) 다시 열고, 진행 중이면 지금 단계(작업 지시 결과 알림 등) 뒤에 가져간다. 사가가 없거나 상신(ESCALATED) 중이면 예전처럼 일반 결품 사가가 그 품목만 처리한다(claim 에는 알리지 않음 — 수동).
- 묶음 단계(키 `<sagaId>:<단계>:<묶음 번호>`): PICK_SHORTAGE_TAKE → PICK_RESOLVE_WORK(fulfillment shortage-resolutions, 줄마다 — 막힌 PICK 은 다시 진행, 남은 집품 0 이면 PICK 끝·포장 준비) → PICK_RELEASE(inventory shortfall-releases, 항목마다) → PICK_APPLY_SHORTAGE(order SHORTAGE, sourceRef `EX-…:PICK_SHORTAGE:<n>`) → PICK_REFUND(claim shortage-refunds). 업무 거절은 상신, 결과 모름은 같은 키로 sweep.
- **CANCEL_ALL**: 재발송 PICK 에 아직 집은 양이 없으면(fulfillment 작업 지시 조회 PICK completedQty 합 0) **남은 줄 전부**를 한 묶음으로 — 품절 수량은 결품 해제(OUT_OF_STOCK_CANCELLED, 부분 종료 잔량이면 PARTIAL_CLOSE_CANCELLED), 나머지는 집지 않은 예약 해제(PARTIAL_CLOSE_CANCELLED — inventory 0.41.0, BLOCKED 먼저·모자라면 집지 않은 예약). 모두 작업에서 빠져 아무것도 포장·배송되지 않는다.
  - **이미 집은 양이 있으면(2026-12-11 F-14) 재발송 작업 지시 전체 중지**: 남은 줄 전부를 한 묶음으로 잡고 PICK_SHORTAGE_TAKE → **PICK_STOP_WORK**(mfc-fulfillment `POST /internal/work-orders/{fulfillmentId}/stop-requests` 0.37.0, scope FULL, 중지 요청 ID·키 `<sagaId>:PICK_STOP_WORK:<묶음>`) → PICK_APPLY_SHORTAGE → PICK_REFUND → PICK_REPORT(CANCELLED). fulfillment 가 주문 단위 집품 뒤 중지(IV-08)와 같게 남은 작업 행 취소·작업 종료·밀봉 포장 INVALIDATED·출고 CANCELLED·집은 상품 RETURN 작업(점원이 선반으로)·inventory cancel-returns(그 재발송 예약 — 집품·포장분 취소 복귀 대기, 집지 않은 예약·이행부족(BLOCKED)까지 전부 해제)를 하므로 PICK_RESOLVE_WORK·PICK_RELEASE 는 건너뛴다. 판정이 RESOLVED·모든 출고/포장 STOPPED 일 때만 다음으로.
    - 판정 대기(PENDING — 진행 중 실적·인계 확인 중·재고 결과 모름)·결과 모름은 같은 중지 요청을 같은 키로 다시(sweep — fulfillment 가 같은 판정을 돌려주며 진행도 이어 감). fulfillment 쪽 실패(재고 거절·기록 불일치 `lastError`)도 기다린다 — 운영자가 fulfillment 처리 대기(`GET /stop-requests?failed=true`, 그 작업 지시로 보임)에서 다시 시도하면 이어서 환불까지 간다(경고 로그).
    - **이미 라이더에게 인계된 재발송 포장이 있으면**(판정 HANDED_OVER — fulfillment 는 작업을 그대로 둠) **상신**(단계 PICK_STOP_WORK, 코드 HANDED_OVER, "재발송 포장이 이미 라이더에게 인계돼 교환 전체 취소(작업 지시 중지)를 할 수 없습니다 — 인계분 회수·환불은 수동 처리"). 취소·환불·claim 보고는 하지 않는다. 그 밖 업무 거절(404·409·422)도 상신.
    - 배송: 재발송 배송의 포장을 dispatch 가 알면(포장 뒤) WorkStopResult(모든 포장 STOPPED)로 픽업 전 취소된다. **포장 전(배차 요청만 있는 때)은 dispatch 가 판정하지 않는다**(포장을 모름 — 주문 취소 사건으로 판단하는 기존 규칙) — WorkStopResult 의 `fulfillmentId`·`purpose`·`caseId`·`shipmentIds` 로 그 출고 배송을 닫는 것은 delivery-dispatch 몫(요청 DD-7, `docs/architecture/service-requests/delivery-dispatch-service.md`). 또 dispatch `stopped_order` 는 주문 키라 이 중지(포장 있음)가 같은 주문의 이후 배차 요청을 BLOCKED 로 만든다 — 같은 요청에 적음.
- **CANCEL_OOS_ONLY**: 받은 품절 수량만(그 줄의 남은 양까지 — 겹친 보고는 넘지 않음).
- **claim 보고(PICK_REPORT)**: `POST /internal/claims/{claimId}/exchange-results` stage **PICKING_SHORTAGE**, 키 `<sagaId>:REPORT_EXCHANGE_RESULT:PICKING_SHORTAGE` — claim 은 sagaId·stage 당 하나만 받으므로 **사가당 한 번, 취소한 줄 전부(누계 `pick_cancelled`)를 싣는다**. 언제: 처리할 품절이 없고, (예약해 보낸 줄이 모두 취소됐으면 바로 → outcome CANCELLED) / (아니면 그 재발송 출고의 `PackingFinished` 를 본 뒤 → PARTIALLY_CANCELLED, shipmentRef). 포장은 PICK 이 끝나야 시작되고, PICK 은 사가가 모든 품절을 shortage-resolutions 로 푼 뒤에야 끝나므로 PackingFinished 뒤에는 이 출고의 새 품절이 없다(PackingFinished 는 출고 키, 품절은 주문 키라 토픽 순서가 아니라 이 인과로 판단).
  - 첫 번째 결과 알림(작업 지시 직후)은 `stage: WORK_REQUESTED` 를 분명히 싣는다.
  - 알린 뒤에 들어온 품절(있으면 안 되지만)은 작업·예약·주문·환불만 하고 claim 에 다시 알리지 않는다(경고 로그).

## 3. 남은 것
- **고침(2026-11-18)**: 모자란 품목이 없으면 REQUEST_WORK 뒤 완료해야 하는데, 다음 단계를 고르는 보조 함수가 "없음"을 같은 단계로 바꿔 **작업 지시를 같은 트랜잭션에서 끝없이 다시 불렀다**(시험은 늘 모자란 품목이 있어 못 봤다). 사고 재발송 시험에서 찾음.
- 고객 안내: 사고·파손 재발송 알림 없음(notification N-4 요청) — 지금은 상담원.
- ~~고객 알림 N-3~~ → "결제 필요" 알림함 구현(2026-11-16). 기한 임박 알림은 없음.
- 재발송 지연(재고 확보·배정 실패) 기한과 고객 안내(ADR-0052 남은 것) — 지금은 상신(수동).
- ~~교환 CANCEL_ALL 피킹 중 품절인데 이미 집은 양이 있을 때 재발송 작업 중지~~ → 2026-12-11 F-14(fulfillment 작업 지시 단위 중지 0.37.0, §2.5.1). 남은 것: 고객이 재발송을 원치 않을 때의 중지(오배송 재발송 취소 흐름 없음), 중지된 재발송 배송을 dispatch 가 출고 단위로 닫기(포장 전).
- ~~처리 대기 목록에 재발송 사가 없음~~ → 2026-11-16 더함(사용자 "운영자 처리 대기 목록에 재발송 건 추가해"): 상신된 재발송 사가는 `stuck-sagas` 에 sagaType RESHIPMENT 로 나오고 처리 완료 표시(MARK_RESOLVED)를 할 수 있다. 주문을 찾기 전에 멈춘 것은 주문 ID 가 비고 사유 앞에 오배송 사건·배송 ID.
- 재발송 배송 약속 = 오배송 확인 + 50분(PC 5 가 정한 값 — 문서 규칙 아님. 원래 주문 약속은 이미 지나 그대로 두면 곧바로 지연 안내가 나간다).
