-- 교환 재발송(2026-12-11 — ADR-0087 결정 2·5·6). claim ExchangeReshipmentApproved(order.claim.v1)로 재발송 사가(mode RESHIP)를 연다.
-- case_id = 'EX-<claimId>'(교환마다 하나). 보낼 줄은 사건의 lines(배송 조회 없음) — 그래서 delivery_id 가 없을 수 있다.
-- source: 사가를 연 근거 — MISDELIVERY(오배송 확인) / DELIVERY_FAILURE(사고·파손 전달 실패, case_id 'DF-…') / EXCHANGE(교환).
-- out_of_stock_preference: 주문 때 고른 품절 처리(CANCEL_OOS_ONLY 부분 취소 / CANCEL_ALL 이번 교환 전체 취소, 결정 5) — 교환만.
-- pickup_note·redelivery_note: 고객 회수·재배달 요청사항(각 50자, 결정 6). 재발송 작업 지시·배송 계약에 메모 칸이 없어 사가에만 둔다.
-- exchange_outcome: claim exchange-results 에 알린 결과(SHIPPED / PARTIALLY_CANCELLED / CANCELLED).
ALTER TABLE reshipment_saga ADD COLUMN source VARCHAR(16) NOT NULL DEFAULT 'MISDELIVERY';
UPDATE reshipment_saga SET source = 'DELIVERY_FAILURE' WHERE case_id LIKE 'DF-%';
ALTER TABLE reshipment_saga ADD CONSTRAINT ck_reshipment_saga_source
    CHECK (source IN ('MISDELIVERY', 'DELIVERY_FAILURE', 'EXCHANGE'));
ALTER TABLE reshipment_saga ALTER COLUMN delivery_id DROP NOT NULL;
ALTER TABLE reshipment_saga ADD COLUMN exchange_claim_id VARCHAR(64);
ALTER TABLE reshipment_saga ADD COLUMN out_of_stock_preference VARCHAR(16);
ALTER TABLE reshipment_saga ADD COLUMN pickup_note VARCHAR(50);
ALTER TABLE reshipment_saga ADD COLUMN redelivery_note VARCHAR(50);
ALTER TABLE reshipment_saga ADD COLUMN exchange_outcome VARCHAR(24);
ALTER TABLE reshipment_saga ADD CONSTRAINT ck_reshipment_saga_exchange_outcome
    CHECK (exchange_outcome IS NULL OR exchange_outcome IN ('SHIPPED', 'PARTIALLY_CANCELLED', 'CANCELLED'));
CREATE INDEX ix_reshipment_saga_exchange_claim ON reshipment_saga (exchange_claim_id)
    WHERE exchange_claim_id IS NOT NULL;
