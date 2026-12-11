-- 고객 앱 반품(계약 0.21.0, 2026-12-12 사용자 "상품 반품도 앱에서 가능하게"). 흐름 정본 docs/business/flows/return-exchange-refund.md §6.
-- 반품 클레임 부가 정보 — 고객이 적은 회수 라이더 요청사항(교환은 claim_exchange.pickup_note). 회수비 금액은 return_fee.amount.
CREATE TABLE claim_return (
    claim_id    varchar(64) NOT NULL,
    pickup_note varchar(50),
    created_at  timestamptz NOT NULL,
    CONSTRAINT pk_claim_return PRIMARY KEY (claim_id),
    CONSTRAINT fk_claim_return_claim FOREIGN KEY (claim_id) REFERENCES claim (claim_id)
);
