# 목 모드 상품 사진

목 모드(`--dart-define` 서버 없음) 상품 카드·상세에 쓰는 사진 자리. 사진 파일(`*.jpg`)은 Git 에 넣지 않는다 —
실서버 상품 사진이 다른 곳에서 가져온 것이라 저장소에 두지 않기로 했다(2026-12-12).

- 있으면: `MockProduct.image` 이름의 파일을 앱 파일로 읽는다(`asset:assets/mock/products/<파일>`).
- 없으면: 사진 칸이 앱 기본 그림으로 나온다(화면은 깨지지 않는다).
- 받는 법: 실행 VM 이 켜져 있을 때 `GET /api/v1/search/products?q=…` 로 상품을 찾고, `imageUrl` 사진을 240px JPEG 로 줄여 여기에 둔다
  (파일 이름은 `mock_catalog_repository.dart` 의 `image:` 값).
