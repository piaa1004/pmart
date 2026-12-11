-- 교환 재발송 피킹 중 품절(2026-12-11 — ADR-0087 보탬, 사용자 "피킹 중 품절 시 전체 취소 고르면 전체 취소되게 해", claim 0.18.0 stage PICKING_SHORTAGE).
-- 교환 재발송 작업(reshipmentRef 'EX-…')의 LineShortageReported 는 일반 결품 사가가 아니라 그 교환 재발송 사가가 받는다.
-- reshipment_pick_shortage: 받은 품절 사건(사건 ID 유일 — 재전달에 한 번). 사가가 묶음(batch)으로 가져가며 batch_no 를 채운다.
CREATE TABLE reshipment_pick_shortage (
    event_id        VARCHAR(64)  PRIMARY KEY,
    saga_id         VARCHAR(64)  NOT NULL,
    fulfillment_id  VARCHAR(64),
    order_line_id   VARCHAR(80)  NOT NULL,
    sku             VARCHAR(32),
    short_qty       INT          NOT NULL,
    reason          VARCHAR(16),
    batch_no        INT,                          -- 가져간 묶음 번호(NULL = 아직 처리 전)
    received_at     TIMESTAMPTZ  NOT NULL,
    CONSTRAINT ck_reshipment_pick_shortage_qty CHECK (short_qty > 0)
);
CREATE INDEX ix_reshipment_pick_shortage_pending ON reshipment_pick_shortage (saga_id, received_at)
    WHERE batch_no IS NULL;

-- 사가 쪽: 지금 처리 중인 묶음(취소할 줄 [{orderLineId, sku, qty, releaseReason}]), 묶음 번호, 피킹 중 취소한 줄 누계(Line),
-- 포장 완료(PackingFinished) 본 시각(그 뒤로는 품절이 없다 — 부분 취소 보고 시점), claim 에 알린 PICKING_SHORTAGE 결과.
ALTER TABLE reshipment_saga ADD COLUMN pick_batch JSONB NOT NULL DEFAULT '[]'::jsonb;
ALTER TABLE reshipment_saga ADD COLUMN pick_batch_no INT NOT NULL DEFAULT 0;
ALTER TABLE reshipment_saga ADD COLUMN pick_cancelled JSONB NOT NULL DEFAULT '[]'::jsonb;
ALTER TABLE reshipment_saga ADD COLUMN pick_finished_at TIMESTAMPTZ;
ALTER TABLE reshipment_saga ADD COLUMN pick_outcome VARCHAR(24);
ALTER TABLE reshipment_saga ADD CONSTRAINT ck_reshipment_saga_pick_outcome
    CHECK (pick_outcome IS NULL OR pick_outcome IN ('PARTIALLY_CANCELLED', 'CANCELLED'));
