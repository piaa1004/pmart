-- 교환(type EXCHANGE) — ADR-0087 고객 앱 교환 접수(2026-11-25 사용자 결정, 계약 0.17.0 2026-12-11).
-- 고객 앱·고객센터 접수 → (고객 사유면 교환비 9,000원 결제 — return_fee 를 같이 쓴다, 주문 참조 EXF-<claimId>)
-- → 모두 상온이면 바로 진행, 냉장·냉동·온도대 모름이면 상담원 승인(UNDER_REVIEW) → ExchangeReshipmentApproved(order-orchestration 재발송 사가)
-- → 재발송 결과(exchange-results). 흐름 정본 docs/business/flows/return-exchange-refund.md §7.
-- 상태(EXCHANGE): FEE_PENDING → UNDER_REVIEW(승인 대기) → IN_PROGRESS(재발송 중) → CLOSED / REJECTED / CANCELLED.

-- 교환 클레임 부가 정보(클레임당 하나). 승인 필요 여부는 접수 때 정한다(그때의 SKU 온도대)
CREATE TABLE claim_exchange (
    claim_id          varchar(64) NOT NULL,
    approval_required boolean     NOT NULL,
    pickup_note       varchar(50),            -- 회수할 때 라이더 요청사항(결정 6)
    redelivery_note   varchar(50),            -- 재배달할 때 라이더 요청사항
    reshipment_state  varchar(24),            -- APPROVED / FULFILLMENT_CREATED / OUT_OF_STOCK (승인 전 NULL)
    shipment_ref      varchar(64),            -- 재발송 출고 번호(승인 때 EX-<claimId>, 결과의 shipmentRef 가 있으면 그 값)
    saga_id           varchar(64),            -- 결과를 알린 재발송 사가(같은 sagaId 재전송은 재생)
    result_outcome    varchar(24),            -- SHIPPED / PARTIALLY_CANCELLED / CANCELLED
    decided_by        varchar(64),            -- 승인·거절한 상담원(바로 진행이면 SYSTEM)
    created_at        timestamptz NOT NULL,
    updated_at        timestamptz NOT NULL,
    CONSTRAINT pk_claim_exchange PRIMARY KEY (claim_id),
    CONSTRAINT fk_claim_exchange_claim FOREIGN KEY (claim_id) REFERENCES claim (claim_id)
);

-- 교환 품목 부가 정보: 접수 때 SKU 온도대(product 정본, 모르면 NULL), 재고가 없어 교환을 취소한 수량(결정 5)
CREATE TABLE claim_exchange_line (
    claim_line_id  varchar(80) NOT NULL,
    claim_id       varchar(64) NOT NULL,
    storage_type   varchar(8),
    cancelled_qty  integer     NOT NULL DEFAULT 0,
    CONSTRAINT pk_claim_exchange_line PRIMARY KEY (claim_line_id),
    CONSTRAINT fk_claim_exchange_line_line FOREIGN KEY (claim_line_id) REFERENCES claim_line (claim_line_id)
);
CREATE INDEX ix_claim_exchange_line_claim ON claim_exchange_line (claim_id);

-- 주문 하나에 진행 중인 교환은 하나(DUPLICATE_CLAIM — 접수는 주문 advisory lock 으로 먼저 거른다)
CREATE UNIQUE INDEX ux_claim_active_exchange ON claim (order_id)
    WHERE type = 'EXCHANGE' AND state IN ('FEE_PENDING', 'UNDER_REVIEW', 'IN_PROGRESS');

-- 교환 증빙 사진(case 문의 사진과 같은 규칙 — JPEG·PNG·WEBP, 장당 10MB, 24시간 안에 안 붙으면 지움). 본문은 S3 호환 저장소
CREATE TABLE claim_evidence_photo (
    photo_id     varchar(64)  NOT NULL,
    owner_id     varchar(64)  NOT NULL,   -- 올린 사람(고객 계정 또는 직원) — 그 사람만 붙인다
    object_key   varchar(200) NOT NULL,
    content_type varchar(16)  NOT NULL,
    size_bytes   bigint       NOT NULL,
    sha256       varchar(64)  NOT NULL,
    uploaded_at  timestamptz  NOT NULL,
    claim_id     varchar(64),
    sort_order   integer,
    CONSTRAINT pk_claim_evidence_photo PRIMARY KEY (photo_id),
    CONSTRAINT fk_claim_evidence_photo_claim FOREIGN KEY (claim_id) REFERENCES claim (claim_id)
);
CREATE INDEX ix_claim_evidence_photo_claim ON claim_evidence_photo (claim_id, sort_order) WHERE claim_id IS NOT NULL;
CREATE INDEX ix_claim_evidence_photo_orphan ON claim_evidence_photo (uploaded_at) WHERE claim_id IS NULL;
