import 'dart:convert';

import 'package:customer_app/features/catalog/data/mock_catalog_repository.dart';
import 'package:customer_app/features/catalog/data/mock_display_banners.dart';
import 'package:customer_app/features/catalog/domain/catalog.dart';
import 'package:customer_app/features/start/data/splash_promo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('그림이 없으면 null — 예시 배너 그대로', () async {
    expect(await MockDisplayBanners.load(_Bundle(null)), isNull);
    final home = await MockCatalogRepository(latency: Duration.zero).home();
    expect(
      [for (final b in home.banners) b.bannerId],
      ['BN-1', 'BN-3', 'BN-2'],
    );
  });

  test('그림이 있으면 편성 순서대로 홈·카테고리·팝업·로딩 화면에 건다', () async {
    final m = (await MockDisplayBanners.load(_Bundle(_png)))!;
    final repo = m.catalog();
    final home = await repo.home();
    expect(
      [
        for (final b in home.banners)
          if (!b.middle) b.bannerId,
      ],
      [
        'B-WINTER-VEG',
        'B-WEEKEND-MEAT',
        'B-QUICK-MEAL',
        'B-TOP-DAIRY',
        'B-TOP-MORNING',
        'B-TOP-TOMATO',
      ],
    );
    expect(
      [
        for (final b in home.banners)
          if (b.middle) b.bannerId,
      ],
      ['B-MIDDLE-RICE'],
    );
    final category = await repo.banners(placement: 'CATEGORY');
    final popup = await repo.banners(placement: 'POPUP');
    expect(category, hasLength(3));
    expect(popup, hasLength(2));
    expect((await m.splashStore().read())?.bannerId, 'B-SPLASH');

    // 누르면 갈 곳이 목 데이터에 모두 있다.
    final categoryIds = {
      for (final n in MockCatalogRepository.categoryTreeJson['nodes']! as List)
        (n as Map)['categoryId'],
    };
    for (final b in [...home.banners, ...category, ...popup]) {
      expect(b.imageUrl, startsWith('asset:assets/mock/banners/'));
      switch (b.link) {
        case BannerLink.category:
          expect(categoryIds, contains(b.linkRef));
        case BannerLink.section:
          expect([
            for (final s in home.sections) s.sectionId,
          ], contains(b.linkRef));
        case BannerLink.product:
          expect([
            for (final p in mockProducts) p.productId,
          ], contains(b.linkRef));
        case BannerLink.none:
          fail('${b.bannerId} 갈 곳 없음');
      }
    }

    // 뒤에서 맞출 때 로딩 화면 그림이 지워지지 않는다.
    final store = m.splashStore();
    await refreshSplashPromo(m.splashSource(), store);
    expect(store.promo?.bannerId, 'B-SPLASH');
  });
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _Bundle extends CachingAssetBundle {
  _Bundle(this.bytes);
  final Uint8List? bytes;

  @override
  Future<ByteData> load(String key) async =>
      bytes == null ? throw StateError('없음') : ByteData.sublistView(bytes!);
}
