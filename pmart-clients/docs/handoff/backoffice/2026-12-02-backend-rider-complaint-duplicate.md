# 요청 — 라이더 컴플레인 중복 기록 막기 (BR-120)

- 보낸 앱: backoffice (PC 1 프론트)
- 받는 백엔드 영역: platform (case-service `POST /rider-complaints`)
- 사용자 결정(2026-12-02): "사람이 판단해서 하는 걸로 하는데, 같은 주문·배송 건으로 라이더를 여러 번 컴플레인 기록할 수 있는 구조" → 서버에서 막고 화면에서 안내(1번).

## 지금
- `POST /rider-complaints` 는 같은 Idempotency-Key 재전송만 같은 기록으로 본다. 같은 배송·같은 종류를 새로 누르면 또 한 건.
- rider-service 제한 검토(`ComplaintReviewRules`)는 서로 다른 배송으로 세므로 제재 쪽 영향은 없지만, 백오피스 컴플레인 목록·종류별 건수(`counts`)에는 여러 건으로 쌓인다.

## 바라는 것
1. 같은 `deliveryId` + 같은 `complaintType` 컴플레인이 이미 있으면 **409**(code 예: `RIDER_COMPLAINT_DUPLICATE`, details `field: complaintId`, `reason: <있는 기록 ID>`). 같은 Idempotency-Key 재전송은 지금처럼 같은 결과(200/201).
2. 종류가 다르면 받는다(한 배송에 오배송·파손이 같이 있을 수 있음).
3. (질문) 기록을 지우거나 무효로 하는 기능이 생기면 그 기록은 세지 않는지 — 지금은 지우기 없음으로 안다.

## 백오피스가 하는 것(계약 조회만, 서버 반영 전에도)
- 기록 화면에서 배송·종류를 고르면 `GET /rider-complaints?deliveryId=&complaintType=` 로 이미 있는 기록을 찾아 "이 배송으로 이미 기록한 컴플레인이 있어요(종류·시각)" + 그 기록 링크, [기록] 막음.
- 409 가 오면 같은 안내로 바꿔 보이고 그 기록으로 잇는다.
