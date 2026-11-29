# BR-114 상품 목록·상세의 품절 판정이 장바구니와 다름 (2026-11-29)

- 보낸 앱: customer-app (PC 1)
- 받는 백엔드 영역: platform(product-content — search·storefront 는 그 값을 따라감). 재고 원천 mfc-inventory 는 mfc 영역.
- 우선순위: 높음 — 고객 화면에서 바로 보임

## 무슨 일
장바구니에서는 "품절이라 지금 살 수 없어요"인 상품이 상품 목록·상품 상세에서는 판매 중으로 보인다. 고객은 품절인 줄 모르고 담기를 누른다(사용자는 "장바구니에는 반영되지 않는다"고 봤다 — 2026-11-29 정정: 이는 앱의 구매 시트 문제(절대 수량 덮어쓰기·못 보낸 때도 "담았어요")로 보이며 앱에서 고쳤다. 서버는 담기를 받는다).

## 확인한 것
**실기기(A53, LAN, 2026-11-29 17:01 KST)**
- 장바구니의 `무농약 햇양파 1kg`(E-00000501, PRD-20dfc645-58c1-4ee8-a50b-371669e6272a): "품절".

**LAN 게이트웨이 GET(같은 시각대)**
- `GET /product-contents/{productId}?mfcId=` → 옵션 `availability = {carried: true, state: AVAILABLE}` — 취급하는 MFC-BJG-01·BNG-01·CHC-01·MOKPO-01·SEJ-01 모두.
- `GET /search/products?q=햇양파&mfcId=`(BJG·MOKPO) → `availability: AVAILABLE`.
- 실기기 장바구니가 어느 `mfcId` 인지는 확인하지 않았다. 다만 이 상품을 취급하는 위 센터 모두 AVAILABLE 이다.

**백엔드 코드(읽기, main `9ee7efbe6` 시점의 작업 폴더)**
| 서비스 | mfc-inventory `/internal/availability` 에서 쓰는 값 |
|---|---|
| cart-service `infrastructure/CatalogClient` | `shippableAvailable`(소비기한 적격 LOT 의 E − R, 2026-11-18 IV-1) |
| product-content-service `infrastructure/InventoryClient` | `available` |
| search·storefront `ContentAvailabilityClient` | product-content 결과를 씀 |

→ 장부 가용(`available`)은 있지만 출하 가능 수량(`shippableAvailable`)이 0 인 상품(예: 남은 소비기한이 모자란 LOT 만 있음)에서 두 답이 갈리는 것으로 본다. 이 상품의 두 수량을 직접 조회하지는 않았다.

## 요청
- **SO-1** product-content 의 옵션 `availability`(state·lowStockQty)를 장바구니와 같은 `shippableAvailable` 기준(오늘 기준)으로 판정한다. search·storefront 목록도 같은 값이 되는지 확인.
- **SO-2** `shippableAvailable` 이 null(판정 불가·최소 잔여일 미설정)이면 `UNKNOWN`(장바구니와 같게, `available` 로 바꾸지 않음).
- **SO-3** 계약 설명(product-content `availability`: "가용 0 이하 SOLD_OUT")에 어느 수량인지 명시.
- **SO-4** 확인 부탁: `shippableAvailable = 0` 인 SKU 를 담기(`POST /carts/{cartId}/items`)·수량 변경 하면 422 `INSUFFICIENT_AVAILABLE_QUANTITY` 로 거절되는지(앱은 이 거절을 그대로 보인다).

## 앱 쪽
계약 모양이 그대로면 앱 변경 없이 목록 "품절"·상세 "다 팔렸어요"가 나온다.
