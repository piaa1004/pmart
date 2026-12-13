# 목 모드 배너 그림

목 모드(`PMART_ENV=mock`) 홈·카테고리·팝업·로딩 화면 배너 그림 자리. 그림 파일(`*.jpg`)은 Git 에 넣지 않는다(옆 `products/` 와 같다).

- 있으면: 앱을 켤 때 `lib/features/catalog/data/mock_display_banners.dart` 가 실서버 편성(layoutVersion 18)과 같은 배너를 건다.
- 없으면: 예전처럼 글자만 있는 예시 배너 3개가 나온다(화면은 깨지지 않는다).
- 만드는 법: `pmart-seed/display/banner-images/` 원본(`layout-v18.json` 의 imageId)을 폭 1200px 이하 JPEG 로 줄여
  `<bannerId 에서 "B-" 를 뺀 소문자>.jpg` 로 둔다. 같은 그림을 쓰는 카테고리 배너(CAT-VEG·CAT-MEAT)는 홈 배너 파일을 함께 쓴다.
- 기간이 끝난 배너(TOP-SALE·MID-ICE, 2026-12-07 까지)는 실서버처럼 넣지 않는다.
