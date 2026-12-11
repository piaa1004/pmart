-- 재발송 작업 지시 중지 기록(DD-7 보탬, 2026-12-11). 재발송 작업 지시 중지(WorkStopResult, 키 = 주문)가 그 재발송 출고의 배송 생성·배차 요청
-- (키 = 출고)보다 먼저 올 수 있다 — 멈춘 재발송 사건을 남겨 두고 나중에 온 배송·배차 요청은 배차하지 않는다(BLOCKED). 원주문·다른 재발송은 막지 않는다.
CREATE TABLE stopped_reshipment (
    case_id         varchar(64)  NOT NULL,
    order_id        varchar(64)  NOT NULL,
    stop_request_id varchar(128) NOT NULL,
    stopped_at      timestamptz  NOT NULL,
    CONSTRAINT pk_stopped_reshipment PRIMARY KEY (case_id)
);
