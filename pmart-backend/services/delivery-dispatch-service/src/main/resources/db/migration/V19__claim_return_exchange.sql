-- 교환 기존 상품 회수 배송(2026-12-11, ADR-0087 보탬 — 사용자 "회수한 기존 상품을 MFC 로 돌려보내는 건 새 배송건으로 잡아야지. 회수배송을
-- 위한 배차를 잡아야지"): 교환도 claim ReturnPickupRequested(claimType EXCHANGE)로 회수 배송(type RETURN·purpose CLAIM_RETURN —
-- 반품과 같은 배차·반납·검수 길)을 따로 만든다. 재발송 배송 라이더는 새 상품만 건넨다(회수하지 않는다).
--   claim_type  : 회수 요청의 클레임 종류(RETURN·EXCHANGE — 사건에 없으면 RETURN 으로 본다, 이 열 전 행은 비어 있음 = RETURN)
--   pickup_note : 고객이 쓴 회수 요청사항(50자, 교환 — 라이더 표시만, 로그에 남기지 않는다)
ALTER TABLE delivery ADD COLUMN claim_type  varchar(16);
ALTER TABLE delivery ADD COLUMN pickup_note varchar(50);
