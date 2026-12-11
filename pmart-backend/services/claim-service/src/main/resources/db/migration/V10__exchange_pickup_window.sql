-- 교환 보탬(계약 claim 0.18.0, ADR-0087 — 2026-12-11 사용자 "회수는 새 배송건·배차로", "교환 접수 기한은 알아서", "부분 승인도",
-- "피킹 중 품절도 전체 취소"). 흐름 정본 docs/business/flows/return-exchange-refund.md §7.
--  1) 기존 상품 회수는 반품 회수와 같은 return_pickup 표·사건(ReturnPickupRequested claimType EXCHANGE). 교환은 재발송 결과와
--     회수(MFC 반납)가 모두 끝나야 닫힌다 — 회수가 끝난 시각을 claim_exchange.pickup_done_at 에 둔다.
--  2) 접수 기한: 품목 실제 수령시각 = delivery.delivery.v1 DeliveryCompleted(배송·주문 줄마다)를 claim 이 받아 둔다.
--  3) 부분 승인: 줄별 거절 사유·묶음 단위(1+1·2+1)를 교환 줄에.
--  4) 재발송 결과 단계(WORK_REQUESTED·PICKING_SHORTAGE): 단계마다 한 번(사가·단계 멱등).

ALTER TABLE claim_exchange ADD COLUMN pickup_done_at timestamptz;   -- 회수가 MFC 에 들어옴(ReturnDelivered) 또는 상담원 회수 종료
ALTER TABLE claim_exchange ADD COLUMN pickup_done_by varchar(64);   -- DELIVERY(사건) 또는 상담원 ID

ALTER TABLE claim_exchange_line ADD COLUMN bundle_size        integer     NOT NULL DEFAULT 1; -- 접수 때 묶음 단위(부분 승인 수량 검사)
ALTER TABLE claim_exchange_line ADD COLUMN reject_reason      varchar(200);                   -- 상담원 줄별 거절 사유
ALTER TABLE claim_exchange_line ADD COLUMN received_at        timestamptz;                    -- 접수 때 본 실제 수령시각(모르면 NULL)
ALTER TABLE claim_exchange_line ADD COLUMN window_deadline_at timestamptz;                    -- 적용한 접수 기한(모르면 NULL)
ALTER TABLE claim_exchange_line ADD COLUMN window_rule        varchar(16);                    -- GENERAL_7D / FRESH_24H / DEFECT_3M

-- 재발송 결과(단계마다 한 번). claim_exchange.saga_id·result_outcome 은 지금까지 쌓인 결과(누적 취소 반영)를 그대로 둔다
CREATE TABLE claim_exchange_result (
    claim_id     varchar(64) NOT NULL,
    stage        varchar(20) NOT NULL,   -- WORK_REQUESTED / PICKING_SHORTAGE
    saga_id      varchar(64) NOT NULL,
    outcome      varchar(24) NOT NULL,   -- 그 단계가 알린 결과
    shipment_ref varchar(64),
    applied_at   timestamptz NOT NULL,
    CONSTRAINT pk_claim_exchange_result PRIMARY KEY (claim_id, stage),
    CONSTRAINT fk_claim_exchange_result_claim FOREIGN KEY (claim_id) REFERENCES claim (claim_id)
);
INSERT INTO claim_exchange_result (claim_id, stage, saga_id, outcome, shipment_ref, applied_at)
SELECT claim_id, 'WORK_REQUESTED', saga_id, result_outcome, shipment_ref, updated_at
FROM claim_exchange WHERE saga_id IS NOT NULL AND result_outcome IS NOT NULL;

-- 0.17.0 때 이미 끝난 교환은 회수 없이 닫혔다 — 회수 끝으로 본다(다시 열지 않음)
UPDATE claim_exchange x SET pickup_done_at = x.updated_at, pickup_done_by = 'MIGRATION'
WHERE EXISTS (SELECT 1 FROM claim c WHERE c.claim_id = x.claim_id AND c.state IN ('CLOSED', 'CANCELLED', 'REJECTED'));

-- 품목 실제 수령시각(DeliveryCompleted — 배송·주문 줄마다 한 번). 기한은 그 줄의 가장 늦은 전달 시각으로 잰다
CREATE TABLE claim_line_receipt (
    delivery_id   varchar(80) NOT NULL,
    order_line_id varchar(80) NOT NULL,
    order_id      varchar(64) NOT NULL,
    qty           integer     NOT NULL,
    delivered_at  timestamptz NOT NULL,
    recorded_at   timestamptz NOT NULL,
    CONSTRAINT pk_claim_line_receipt PRIMARY KEY (delivery_id, order_line_id)
);
CREATE INDEX ix_claim_line_receipt_order ON claim_line_receipt (order_id);

-- 회수 실패(RECOVERY_FAILED)도 진행 중인 교환이다(같은 주문에 하나)
DROP INDEX ux_claim_active_exchange;
CREATE UNIQUE INDEX ux_claim_active_exchange ON claim (order_id)
    WHERE type = 'EXCHANGE' AND state IN ('FEE_PENDING', 'UNDER_REVIEW', 'IN_PROGRESS', 'RECOVERY_FAILED');
