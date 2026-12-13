-- 회수품 검수 다시 하기·결과 모름 재시도(2026-12-13).
-- 1) 재고가 거절(REJECTED)한 검수만 있는 반입은 새 검수를 받는다 — 한 반입에 끝나지 않았거나 반영된 검수(SUBMITTED·UNKNOWN_RESULT·APPLIED)는 여전히 하나.
ALTER TABLE return_inspection DROP CONSTRAINT uq_return_inspection_receipt;
CREATE UNIQUE INDEX uq_return_inspection_receipt_live
    ON return_inspection (return_receipt_id) WHERE apply_status <> 'REJECTED';

-- 2) 결과 모름 재시도 주기 작업이 오래 기다린 것부터 돌게 마지막으로 바뀐 시각(판정·폐기 실행 재시도와 같은 방식).
--    옛 판(이 열을 모르는 INSERT)과 함께 돌아도 되게 기본값을 둔다.
ALTER TABLE return_inspection ADD COLUMN updated_at timestamptz;
UPDATE return_inspection SET updated_at = inspected_at;
ALTER TABLE return_inspection ALTER COLUMN updated_at SET DEFAULT now();
ALTER TABLE return_inspection ALTER COLUMN updated_at SET NOT NULL;
CREATE INDEX ix_return_inspection_open
    ON return_inspection (updated_at) WHERE apply_status IN ('SUBMITTED', 'UNKNOWN_RESULT');
