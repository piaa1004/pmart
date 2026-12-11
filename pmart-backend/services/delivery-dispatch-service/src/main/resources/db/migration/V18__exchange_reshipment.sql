-- 교환 재발송 배송 표시(2026-12-11, ADR-0087 결정 2·6): claim ExchangeReshipmentApproved(order.claim.v1) 한 건 = 한 줄.
-- 재발송 배송(type RESHIPMENT, purpose MISDELIVERY_RESHIPMENT)의 case_id 가 'EX-<claimId>' 이면 교환이다 — 조회 때 case_ref 로 찾는다.
-- 사건과 배송 생성(MFC DispatchRequested·ShipmentReady)의 순서는 정해져 있지 않아 배송 행에 옮겨 적지 않고 따로 둔다(어느 쪽이 먼저 와도 같다).
--   case_ref        : 'EX-<claimId>'(사건 newShipmentRef — 재발송 배송 case_id 와 같은 값)
--   lines           : 회수할 줄(사건 lines 그대로 — orderLineId·sku·qty)
--   pickup_note     : 고객이 쓴 회수 요청사항(50자)
--   redelivery_note : 고객이 쓴 재배달 요청사항(50자)
CREATE TABLE exchange_reshipment (
    case_ref        varchar(80)  PRIMARY KEY,
    claim_id        varchar(64)  NOT NULL,
    order_id        varchar(64)  NOT NULL,
    lines           jsonb        NOT NULL,
    pickup_note     varchar(50),
    redelivery_note varchar(50),
    received_at     timestamptz  NOT NULL
);
