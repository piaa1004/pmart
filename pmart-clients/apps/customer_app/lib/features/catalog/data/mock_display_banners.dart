import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import '../../start/data/splash_promo.dart';
import 'mock_catalog_repository.dart';

/// 목 앱에 거는 실서버 편성(layoutVersion 18) 배너 — 그림은 `assets/mock/banners/`(Git 제외, 그 폴더 README.md).
/// 자리·순서·대체 문구는 편성 그대로, 가는 곳은 목 카테고리·상품·영역으로 바꿨다(목에 없으면 가까운 카테고리).
/// 기간이 끝난 배너(B-TOP-SALE·B-MID-ICE)는 실서버처럼 뺐다.
class MockDisplayBanners {
  const MockDisplayBanners(this.splash);

  final SplashPromo splash;

  static const _dir = 'assets/mock/banners';

  /// 그림이 앱에 들어 있을 때만 값을 준다. 없으면 null — 예전 예시 배너 3개 그대로.
  static Future<MockDisplayBanners?> load([AssetBundle? bundle]) async {
    try {
      final data = await (bundle ?? rootBundle).load('$_dir/splash.jpg');
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final (top, bottom) = await splashEdgeColors(bytes);
      return MockDisplayBanners(
        SplashPromo(
          bannerId: 'B-SPLASH',
          bytes: bytes,
          imageUrl: 'asset:$_dir/splash.jpg',
          top: top,
          bottom: bottom,
        ),
      );
    } on Object {
      return null;
    }
  }

  MockCatalogRepository catalog() => MockCatalogRepository()
    ..homeBannersJson = home
    ..placementBannersJson.addAll({'CATEGORY': category, 'POPUP': popup});

  /// 켤 때마다 같은 로딩 화면(실서버 앱은 지난 실행에 받아 둔 그림을 쓴다).
  MockSplashBannerSource splashSource() => MockSplashBannerSource(
    banner: SplashBannerRef(
      bannerId: splash.bannerId,
      imageUrl: splash.imageUrl!,
    ),
    bytes: splash.bytes,
  );

  MemorySplashPromoStore splashStore() => MemorySplashPromoStore(splash);

  static Map<String, Object?> _banner(
    String id,
    String placement,
    int sortOrder,
    String file,
    String altText, {
    String linkType = 'CATEGORY',
    required String linkRef,
  }) => {
    'bannerId': id,
    'placement': placement,
    'imageUrl': 'asset:$_dir/$file.jpg',
    'altText': altText,
    'linkType': linkType,
    'linkRef': linkRef,
    'sortOrder': sortOrder,
  };

  static final home = [
    _banner(
      'B-WINTER-VEG',
      'HOME_TOP',
      0,
      'winter-veg',
      '겨울 제철 채소 — 당근·양파·표고버섯 지금이 제일 맛있어요',
      linkRef: 'C-VEG',
    ),
    _banner(
      'B-WEEKEND-MEAT',
      'HOME_TOP',
      1,
      'weekend-meat',
      '주말엔 고기 파티 — 삼겹살·목살·소불고기, 넉넉하게 준비했어요',
      linkRef: 'C-MEAT',
    ),
    _banner(
      'B-QUICK-MEAL',
      'HOME_TOP',
      2,
      'quick-meal',
      '10분 완성 간편 한 끼 — 바쁜 날에도 따뜻하게, 데우기만 하면 끝',
      linkRef: 'C-RICE',
    ),
    _banner(
      'B-TOP-DAIRY',
      'HOME_TOP',
      9,
      'top-dairy',
      '아침엔 우유·요거트 — 우유·유제품',
      linkRef: 'C-DAIRY',
    ),
    _banner(
      'B-TOP-MORNING',
      'HOME_TOP',
      10,
      'top-morning',
      '든든한 아침 한 상',
      linkType: 'SECTION',
      linkRef: 'S-WEEKLY',
    ),
    _banner(
      'B-TOP-TOMATO',
      'HOME_TOP',
      11,
      'top-tomato',
      '친환경 완숙토마토 1kg',
      linkType: 'PRODUCT',
      linkRef: 'P-0004',
    ),
    _banner(
      'B-MIDDLE-RICE',
      'HOME_MIDDLE',
      12,
      'middle-rice',
      '바쁜 날엔 즉석밥 하나로',
      linkRef: 'C-RICE',
    ),
  ];

  static final category = [
    _banner(
      'B-CAT-VEG',
      'CATEGORY',
      4,
      'winter-veg',
      '친환경 채소 모아보기 — 당근·양파·표고버섯',
      linkRef: 'C-VEG',
    ),
    _banner(
      'B-CAT-MEAT',
      'CATEGORY',
      5,
      'weekend-meat',
      '정육·계란 — 구이용 고기 한곳에',
      linkRef: 'C-MEAT',
    ),
    _banner(
      'B-CAT-ICE',
      'CATEGORY',
      13,
      'cat-ice',
      '골라 먹는 아이스크림',
      linkRef: 'C-ICE',
    ),
  ];

  static final popup = [
    _banner(
      'B-POPUP-SOUP',
      'POPUP',
      7,
      'popup-soup',
      '데우기만 하면 곱창전골 한 냄비 — 호밍스 초간편 국물요리',
      linkRef: 'C-SOUP',
    ),
    _banner(
      'B-POPUP-RAMEN',
      'POPUP',
      8,
      'popup-ramen',
      '겨울엔 뜨끈한 라면 한 그릇 — 봉지라면 모아 보기',
      linkRef: 'C-NOODLE',
    ),
  ];
}
