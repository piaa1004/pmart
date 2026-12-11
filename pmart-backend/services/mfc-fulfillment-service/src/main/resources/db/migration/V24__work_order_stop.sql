-- 작업 지시 단위 중지(계약 0.37.0, 2026-12-11 — 요청 F-14, 교환 재발송 CANCEL_ALL 피킹 중 품절).
-- POST /internal/work-orders/{fulfillmentId}/stop-requests 로 받은 중지는 그 작업 지시(지금은 kind RESHIPMENT)만 멈춘다.
-- NULL = 주문 단위 중지(POST /internal/stop-requests — 원래(ORIGINAL) 작업 지시). 작업 전 중지 수량(stoppedByLine)·
-- 인계 허가 막기(orderStopped)는 이 칸으로 나눠 센다(재발송 중지가 원래 주문을, 주문 중지가 재발송을 막지 않게).
ALTER TABLE order_work_stop ADD COLUMN fulfillment_id varchar(64);
CREATE INDEX ix_order_work_stop_fulfillment ON order_work_stop (fulfillment_id)
    WHERE fulfillment_id IS NOT NULL;
