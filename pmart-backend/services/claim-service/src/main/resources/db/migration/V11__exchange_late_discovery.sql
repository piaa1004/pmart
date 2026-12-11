-- 교환 "안 날부터 30일"(계약 claim 0.19.0 — 2026-12-11 사용자 "안 날부터 30일 이거 지금 직원 접수에는 기한을 넘기는 장치도 만들어").
-- 직원(CS_AGENT·OPERATOR_ADMIN) EXCHANGE 접수에 lateDiscovery 가 있으면 회사 잘못 사유의 3개월이 지난 품목도 안 날 + 30일(한국 날짜 그날 끝)
-- 안이면 받는다 — 그 품목 claim_exchange_line.window_rule = DEFECT_AWARE_30D(varchar(16) 에 맞음). 흐름 정본 return-exchange-refund.md §7.1.
ALTER TABLE claim_exchange ADD COLUMN discovered_at    date;          -- 하자 등을 안 날(한국 날짜, 직원이 적은 값)
ALTER TABLE claim_exchange ADD COLUMN late_note        varchar(500);  -- 늦게 안 근거(상담 기록 요약 — 직원 응답에만, 로그 금지)
ALTER TABLE claim_exchange ADD COLUMN late_recorded_by varchar(64);   -- 적은 직원 ID
