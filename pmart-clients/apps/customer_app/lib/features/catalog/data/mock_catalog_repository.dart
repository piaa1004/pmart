import 'package:dio/dio.dart';
import 'package:pmart_api_product/pmart_api_product.dart' as pd;
import 'package:pmart_api_product_content/pmart_api_product_content.dart' as pc;
import 'package:pmart_api_search/pmart_api_search.dart' as sr;
import 'package:pmart_api_storefront/pmart_api_storefront.dart' as sf;
import 'package:pmart_core/pmart_core.dart';

import '../domain/catalog.dart';
import 'catalog_repository.dart';

/// 목 상품 한 건. 계약 필드만으로 픽스처 JSON 을 만든다.
final class MockProduct {
  const MockProduct({
    required this.productId,
    required this.name,
    required this.sku,
    required this.price,
    required this.categoryId,
    required this.capacity,
    this.saleState = 'ON_SALE',
    this.availability = 'AVAILABLE',
    this.rating,
    this.reviewCount,
    this.popularity = 0,
    this.newness = 0,
    this.bundleSku,
    this.bundlePrice,
    this.salePrice,
    this.discountRate,
    this.image,
  });

  final String productId;
  final String name;
  final String sku;
  final int price;
  final String categoryId;
  final String capacity;
  final String saleState;
  final String availability;
  final double? rating;
  final int? reviewCount;
  final int popularity;
  final int newness;
  final String? bundleSku;
  final int? bundlePrice;

  /// 목 기간 할인(ADR-0082 4단계 흉내 — 대표 SKU 개당 할인가·할인율, 서버 값처럼 준다).
  final int? salePrice;
  final int? discountRate;

  /// 목 사진 파일(`assets/mock/products/`, Git 제외 — 실서버 상품 사진을 받아 둔 PC 에만 있다. 없으면 앱 기본 그림).
  final String? image;

  static const discountName = '[목] 이번 주 할인';
  static const discountEndsAt = '2026-11-30T14:59:59Z';
}

const mockProducts = <MockProduct>[
  MockProduct(
    productId: 'P-0001',
    image: 'seoul-milk-1l.jpg',
    name: '서울우유 1L',
    sku: 'E-00000001',
    price: 2980,
    categoryId: 'C-MILK',
    capacity: '1l',
    rating: 4.8,
    reviewCount: 1203,
    popularity: 99,
    bundleSku: 'B-00000011',
    bundlePrice: 5800,
  ),
  MockProduct(
    productId: 'P-0002',
    image: 'greek-yogurt-400g.jpg',
    name: '그릭요거트 플레인 400g',
    salePrice: 3990,
    discountRate: 33,
    sku: 'E-00000002',
    price: 5980,
    categoryId: 'C-YOGURT',
    capacity: '400g',
    rating: 4.6,
    reviewCount: 312,
    popularity: 70,
    newness: 5,
  ),
  MockProduct(
    productId: 'P-0003',
    image: 'jeju-tangerine.jpg',
    name: '제주 감귤 1kg',
    sku: 'E-00000003',
    price: 7900,
    categoryId: 'C-FRUIT',
    capacity: '1kg',
    availability: 'LOW',
    rating: 4.4,
    reviewCount: 88,
    popularity: 80,
    newness: 9,
  ),
  MockProduct(
    productId: 'P-0004',
    image: 'cherry-tomato-500g.jpg',
    name: '친환경 대추방울토마토 500g',
    salePrice: 4340,
    discountRate: 33,
    sku: 'E-00000004',
    price: 6480,
    categoryId: 'C-VEG',
    capacity: '500g',
    saleState: 'TEMPORARILY_SOLD_OUT',
    availability: 'SOLD_OUT',
    rating: 4.2,
    reviewCount: 41,
    popularity: 60,
  ),
  MockProduct(
    productId: 'P-0005',
    image: 'potato-chips.jpg',
    name: '감자칩 오리지널 110g',
    sku: 'E-00000005',
    price: 1980,
    categoryId: 'C-CHIPS',
    capacity: '110g',
    rating: 4.5,
    reviewCount: 640,
    popularity: 85,
  ),
  MockProduct(
    productId: 'P-0006',
    image: 'lowfat-milk.jpg',
    name: '저지방 우유 900mL',
    salePrice: 2500,
    discountRate: 10,
    sku: 'E-00000006',
    price: 2780,
    categoryId: 'C-MILK',
    capacity: '900ml',
    popularity: 40,
    newness: 10,
  ),
  MockProduct(
    productId: 'P-0007',
    image: 'onion.jpg',
    name: '양파 1.5kg',
    sku: 'E-00000007',
    price: 3980,
    categoryId: 'C-VEG',
    capacity: '1.5kg',
    rating: 4.1,
    reviewCount: 57,
    popularity: 50,
  ),
  MockProduct(
    productId: 'P-0008',
    image: 'snack-old.jpg',
    name: '단종 예정 과자 80g',
    sku: 'E-00000008',
    price: 1500,
    categoryId: 'C-CHIPS',
    capacity: '80g',
    saleState: 'SALE_STOPPED',
    availability: 'SOLD_OUT',
  ),
  // 실서버 상품 이름·가격(2026-12-12 받음) — 목 화면이 실서버처럼 차 보이게.
  MockProduct(
    productId: 'P-0010',
    name: '매일 소화가 잘되는 우유 930ml',
    sku: 'E-00000110',
    price: 3700,
    categoryId: 'C-MILK',
    capacity: '930ml',
    popularity: 20,
    image: 'maeil-lactose-free.jpg',
  ),
  MockProduct(
    productId: 'P-0011',
    name: '빙그레 바나나맛우유 240ml 4입',
    sku: 'E-00000111',
    price: 5810,
    categoryId: 'C-MILK',
    capacity: '240ml',
    popularity: 19,
    image: 'banana-milk.jpg',
  ),
  MockProduct(
    productId: 'P-0012',
    name: '파스퇴르 우유 100% 생크림 250ml',
    sku: 'E-00000112',
    price: 4250,
    categoryId: 'C-MILK',
    capacity: '250ml',
    popularity: 18,
    image: 'cream-250.jpg',
  ),
  MockProduct(
    productId: 'P-0013',
    name: '서울우유 신선한 우유로 만든 생크림 500ml',
    sku: 'E-00000113',
    price: 7180,
    categoryId: 'C-MILK',
    capacity: '500ml',
    popularity: 17,
    image: 'seoul-cream-500.jpg',
  ),
  MockProduct(
    productId: 'P-0014',
    name: '그릭데이 플레인 요거트 1.8L',
    sku: 'E-00000114',
    price: 7980,
    categoryId: 'C-YOGURT',
    capacity: '1.8l',
    popularity: 16,
    image: 'greekday-1800.jpg',
  ),
  MockProduct(
    productId: 'P-0015',
    name: '빙그레 요플레 오리지널 딸기 85g 4입',
    sku: 'E-00000115',
    price: 3990,
    categoryId: 'C-YOGURT',
    capacity: '85g',
    popularity: 15,
    image: 'yoplait-strawberry.jpg',
  ),
  MockProduct(
    productId: 'P-0016',
    name: '빙그레 요플레 복숭아 85g 4입',
    sku: 'E-00000116',
    price: 3990,
    categoryId: 'C-YOGURT',
    capacity: '85g',
    popularity: 14,
    image: 'yoplait-peach.jpg',
  ),
  MockProduct(
    productId: 'P-0017',
    name: 'Dole 후룻바틀 황도 666g',
    sku: 'E-00000117',
    price: 7990,
    categoryId: 'C-FRUIT',
    capacity: '666g',
    popularity: 13,
    image: 'dole-peach.jpg',
  ),
  MockProduct(
    productId: 'P-0018',
    name: '웰팜 미국산 유기농 냉동 블루베리 500g',
    sku: 'E-00000118',
    price: 9900,
    categoryId: 'C-FRUIT',
    capacity: '500g',
    popularity: 12,
    image: 'blueberry.jpg',
  ),
  MockProduct(
    productId: 'P-0019',
    name: '프리미엄 Fresh 친환경 완숙토마토 1kg',
    sku: 'E-00000119',
    price: 8990,
    categoryId: 'C-VEG',
    capacity: '1kg',
    popularity: 11,
    image: 'tomato-1kg.jpg',
  ),
  MockProduct(
    productId: 'P-0020',
    name: '프리미엄 Fresh 친환경 당근 500g',
    sku: 'E-00000120',
    price: 3990,
    categoryId: 'C-VEG',
    capacity: '500g',
    popularity: 10,
    image: 'carrot.jpg',
  ),
  MockProduct(
    productId: 'P-0021',
    name: '친환경 양배추 1/2컷 500g 이상',
    sku: 'E-00000121',
    price: 2990,
    categoryId: 'C-VEG',
    capacity: '500g',
    popularity: 9,
    image: 'cabbage-half.jpg',
  ),
  MockProduct(
    productId: 'P-0022',
    name: '디엠지 친환경 양배추 800g내외 (1통)',
    sku: 'E-00000122',
    price: 5290,
    categoryId: 'C-VEG',
    capacity: '1개',
    popularity: 8,
    image: 'cabbage-whole.jpg',
  ),
  MockProduct(
    productId: 'P-0023',
    name: '무농약 표고버섯 150g',
    sku: 'E-00000123',
    price: 3490,
    categoryId: 'C-VEG',
    capacity: '150g',
    popularity: 7,
    image: 'shiitake.jpg',
  ),
  MockProduct(
    productId: 'P-0024',
    name: '팜에이트 친환경 채소믹스 500g',
    sku: 'E-00000124',
    price: 4896,
    categoryId: 'C-VEG',
    capacity: '500g',
    popularity: 6,
    image: 'veg-mix.jpg',
  ),
  MockProduct(
    productId: 'P-0025',
    name: '단백질과자점 고단백 누네띠네 55g',
    sku: 'E-00000125',
    price: 2100,
    categoryId: 'C-CHIPS',
    capacity: '55g',
    popularity: 5,
    image: 'nunettine.jpg',
  ),
  MockProduct(
    productId: 'P-0026',
    name: '진미채 오징어 튀김 80g',
    sku: 'E-00000126',
    price: 7990,
    categoryId: 'C-CHIPS',
    capacity: '80g',
    popularity: 4,
    image: 'squid-snack.jpg',
  ),
];

/// 목 구현. 픽스처 JSON 을 생성 모델로 읽고 실서버 구현과 같은 변환을 거친다.
base class MockCatalogRepository implements CatalogRepository {
  MockCatalogRepository({
    this.latency = const Duration(milliseconds: 300),
    // 앱(목 모드)에서는 모든 영역을 정상으로 보인다(사용자 2026-11-20 "이번 주 장보기도 고쳐").
    // 부분 실패는 시험에서 이 값을 넘겨 확인한다.
    this.unavailableSectionIds = const {},
    this.pageSize = 6,
  });

  final Duration latency;

  /// 자리별 배너(storefront 0.9.0 — POPUP 등). 기본은 없음(목 앱에 팝업이 뜨지 않게). 시험·캡처가 넣는다.
  final placementBannersJson = <String, List<Map<String, Object?>>>{};

  /// 홈 배너를 통째로 바꾼다(목 앱의 실서버 편성 배너 — mock_display_banners.dart). null 이면 예시 배너 3개.
  List<Map<String, Object?>>? homeBannersJson;

  /// 타이머 테마(storefront 0.9.0 showTimer): 영역 ID → 끝 시각. 기본은 없음. 시험·캡처가 넣는다.
  final timedSections = <String, DateTime>{};

  /// 타이머 테마 중 띠형(storefront 0.12.0 timerStyle BAND, BR-84)으로 보일 영역 ID. 없으면 라벨형.
  final bandTimerSections = <String>{};

  /// MD 탭(storefront 0.9.0 customTabs): 탭 키(X-…) → 이름·기간·타이머·넣은 영역. 기본은 없음. 시험·캡처가 넣는다.
  /// [goneTabs] 에 넣은 탭은 홈에는 남아 있어도 내용 조회가 404 TAB_NOT_FOUND(기간이 지난 탭 흉내).
  final customTabs =
      <
        String,
        ({
          String title,
          DateTime? endsAt,
          bool showTimer,
          List<(String, String, String)> sections,
        })
      >{};
  final goneTabs = <String>{};

  /// storefront 0.10.0: 맨 위 배너 넘김 간격(초, null = 앱 기본값)과 테마 사이 배너 묶음(영역 순번 → 배너 JSON). 기본은 없음.
  int? bannerIntervalSeconds;
  final inlineBannerGroups = <int, List<Map<String, Object?>>>{};
  int customTabCalls = 0;

  /// 홈에서 UNAVAILABLE 로 내려줄 영역(부분 실패 시험용). 재조회하면 성공한다.
  final Set<String> unavailableSectionIds;
  final int pageSize;

  /// 라이더앱 목과 같은 부산진구지점(목 전용).
  static const mfcId = 'MFC-BSJ-01';

  Future<void> _wait() => Future<void>.delayed(latency);

  /// 상세의 영양·알레르기 목 값(계약 모양). 없는 상품은 둘 다 모름.
  static const _nutritionAllergenJson = <String, Map<String, Object?>>{
    'P-0001': {
      'nutrition': {
        'basisUnit': 'ML',
        'energyKcal': 62,
        'sodiumMg': 50,
        'sugarsG': null,
        'proteinG': 3.1,
        'fatG': null,
      },
      'allergens': {
        'contains': ['우유'],
        'mayContain': ['대두', '밀'],
        'text': '우유 함유. 이 제품은 대두, 밀을 사용한 제품과 같은 제조시설에서 제조하고 있습니다.',
      },
    },
    'P-0002': {
      'nutrition': {
        'basisUnit': 'G',
        'energyKcal': 95,
        'sodiumMg': 45,
        'sugarsG': 4,
        'proteinG': 9.2,
        'fatG': 3.8,
      },
    },
    'P-0005': {
      'allergens': {
        'contains': <String>[],
        'mayContain': ['땅콩', '메밀'],
      },
    },
  };

  /// 목 "N개 남음" 수(BR-100 R7 — 서버 임계 10 이하).
  static const lowStockQty = 3;

  /// 목 사진 경로(`asset:` = providers.dart mockAssetImagePrefix — resolveImageUrl 이 그대로 두고 pmartNetworkImage 가 앱 파일로 읽는다).
  static String mockImageUrl(MockProduct p) =>
      'asset:assets/mock/products/${p.image}';

  static Map<String, Object?> displayItemJson(MockProduct p) => {
    'productId': p.productId,
    'name': p.name,
    'representativeSku': p.sku,
    'basePrice': p.price,
    'priceVersion': 1,
    'saleState': p.saleState,
    'carried': true,
    // 목록 카드 품절(search 0.10.0·storefront 0.13.0): 모든 옵션 품절이면 SOLD_OUT.
    'availability': p.availability == 'SOLD_OUT' ? 'SOLD_OUT' : 'AVAILABLE',
    // "N개 남음"(storefront 0.18.0·search 0.14.0 BR-100 R7) — LOW 상품만.
    if (p.availability == 'LOW') 'lowStockQty': lowStockQty,
    'rating': ?p.rating,
    'reviewCount': ?p.reviewCount,
    'badge': p.newness > 0 ? 'NEW' : 'NONE',
    if (p.image != null) 'imageUrl': mockImageUrl(p),
    ...?_unitPriceJson(p),
    if (p.salePrice != null) ...{
      'salePrice': p.salePrice,
      'discountRatePercent': p.discountRate,
      'discountName': MockProduct.discountName,
      'discountEndsAt': MockProduct.discountEndsAt,
    },
  };

  /// 서버처럼 내용량(용량 문자열)이 있으면 100g/100mL당 가격을 준다(storefront 0.3.0).
  static Map<String, Object?>? _unitPriceJson(MockProduct p) {
    final m = RegExp(r'^([\d.]+)\s*(kg|g|l|ml)$')
        .firstMatch(p.capacity.toLowerCase());
    if (m == null) return null;
    final n = double.parse(m.group(1)!);
    final (amount, unit) = switch (m.group(2)) {
      'kg' => ((n * 1000).round(), 'G'),
      'g' => (n.round(), 'G'),
      'l' => ((n * 1000).round(), 'ML'),
      _ => (n.round(), 'ML'),
    };
    if (amount <= 0) return null;
    return {
      'netContent': {'amount': amount, 'unit': unit},
      'unitPrice': {
        'basis': 100,
        'unit': unit,
        'price': (p.price * 100 / amount).round(),
      },
    };
  }

  static const _sections = [
    ('S-RANK', 'RANKING', '지금 많이 사는 상품'),
    ('S-NEW', 'NEW', '새로 들어왔어요'),
    ('S-WEEKLY', 'WEEKLY_PICK', '이번 주 장보기'),
  ];

  List<MockProduct> _sectionProducts(String sectionId) => switch (sectionId) {
    'S-RANK' || 'S-RANK-TOP' => [
      ...mockProducts,
    ]..sort((a, b) => b.popularity.compareTo(a.popularity)),
    'S-NEW' || 'S-NEW-ALL' => mockProducts.where((p) => p.newness > 0).toList(),
    _ => mockProducts.where((p) => p.categoryId != 'C-CHIPS').toList(),
  };

  static const _exampleBannersJson = <Map<String, Object?>>[
    {
      'bannerId': 'BN-1',
      'placement': 'HOME_TOP',
      'altText': '신선식품 30분 배달',
      'linkType': 'NONE',
      'sortOrder': 1,
    },
    // storefront 0.7.0: 누르면 영역·상품·카테고리로(백엔드 요청 2026-11-20 home-banners-themes)
    {
      'bannerId': 'BN-2',
      'placement': 'HOME_TOP',
      'altText': '새로 들어왔어요',
      'linkType': 'SECTION',
      'linkRef': 'S-NEW',
      'sortOrder': 2,
    },
    {
      'bannerId': 'BN-3',
      'placement': 'HOME_MIDDLE',
      'altText': '과일·채소 모아 보기',
      'linkType': 'CATEGORY',
      'linkRef': 'C-FV',
      'sortOrder': 1,
    },
  ];

  Map<String, Object?> homeJson() => {
    'layoutVersion': 7,
    'tab': 'HOME',
    'tabs': ['HOME', 'RANKING', 'NEW'],
    'banners': homeBannersJson ?? _exampleBannersJson,
    'customTabs': [
      for (final e in customTabs.entries)
        {
          'tabKey': e.key,
          'title': e.value.title,
          'endsAt': e.value.endsAt?.toUtc().toIso8601String(),
          'showTimer': e.value.showTimer,
        },
    ],
    'bannerIntervalSeconds': bannerIntervalSeconds,
    'sections': [
      for (final (i, (id, kind, title)) in _sections.indexed) ...[
        if (inlineBannerGroups[i] case final group?)
          {
            'sectionId': 'G-$i',
            'kind': 'BANNER',
            'title': '',
            'state': 'OK',
            'banners': group,
            'intervalSeconds': null,
            'items': const <Object?>[],
          },
        unavailableSectionIds.contains(id)
            ? {
                'sectionId': id,
                'kind': kind,
                'title': title,
                'state': 'UNAVAILABLE',
              }
            : {
                'sectionId': id,
                'kind': kind,
                'title': title,
                'state': 'OK',
                if (timedSections[id] case final end?) ...{
                  'endsAt': end.toUtc().toIso8601String(),
                  'showTimer': true,
                  'timerStyle': bandTimerSections.contains(id)
                      ? 'BAND'
                      : 'LABEL',
                },
                'items': [
                  for (final (i, p) in _sectionProducts(id).indexed)
                    {
                      ...displayItemJson(p),
                      // 자동 랭킹 테마(storefront 0.9.0 RANKING_AUTO): 순위·badge RANK, 한 번에 상위 N(다음 묶음 없음)
                      if (kind == 'RANKING') ...{
                        'badge': 'RANK',
                        'rank': i + 1,
                      },
                    },
                ],
                'nextCursor': null,
                if (kind != 'RANKING') 'viewAllRef': id,
              },
      ],
    ],
  };

  /// 랭킹·신상품 탭 구성(계약 `GET /storefront/home?tab=`). 순위·NEW 배지는 서버 값으로 준다.
  Map<String, Object?> tabJson(HomeTab tab) {
    final (wire, id, kind, title) = switch (tab) {
      HomeTab.ranking => ('RANKING', 'S-RANK-TOP', 'RANKING', '지금 TOP'),
      _ => ('NEW', 'S-NEW-ALL', 'NEW', '이번 주 신상품'),
    };
    final products = _sectionProducts(
      tab == HomeTab.ranking ? 'S-RANK' : 'S-NEW',
    );
    return {
      'layoutVersion': 7,
      'tab': wire,
      'tabs': ['HOME', 'RANKING', 'NEW'],
      'banners': const <Object?>[],
      'sections': [
        {
          'sectionId': id,
          'kind': kind,
          'title': title,
          'state': 'OK',
          'items': [
            for (final (i, p) in products.indexed)
              {
                ...displayItemJson(p),
                if (tab == HomeTab.ranking) ...{'badge': 'RANK', 'rank': i + 1},
              },
          ],
          'nextCursor': null,
        },
      ],
    };
  }

  @override
  Future<HomeView> home({String? mfcId, HomeTab? tab}) async {
    await _wait();
    return homeFromContract(
      sf.HomeLayout.fromJson(
        tab == null || tab == HomeTab.home ? homeJson() : tabJson(tab),
      ),
    );
  }

  /// 목: 같은 카테고리의 다른 상품(가격 낮은 순)으로 흉내 낸다 — 화면 모양 확인용.
  @override
  Future<List<ProductTile>> tilesByIds(
    List<String> productIds, {
    String? mfcId,
  }) async {
    final all = <ProductTile>[];
    String? cursor;
    do {
      final page = await search(
        const ProductQuery(),
        mfcId: mfcId,
        cursor: cursor,
      );
      all.addAll(page.items);
      cursor = page.nextCursor;
    } while (cursor != null);
    final byId = {for (final t in all) t.productId: t};
    return [for (final id in productIds) ?byId[id]];
  }

  @override
  Future<List<ProductTile>> boughtTogether(
    String productId, {
    String? mfcId,
  }) async {
    final me = mockProducts.where((p) => p.productId == productId).firstOrNull;
    if (me == null) return const [];
    final page = await search(
      ProductQuery(categoryId: me.categoryId, sort: SortKey.priceAsc),
      mfcId: mfcId,
    );
    return [
      for (final t in page.items)
        if (t.productId != productId) t,
    ];
  }

  /// 목 관리 카드(BR-102 흉내) — 그림 없이 2장.
  @override
  Future<CareCards> careCards() async {
    await _wait();
    return const CareCards(
      title: '우리동네 PMart, 이렇게 관리해요',
      items: [
        CareCard(
          cardId: 'CARE-1',
          title: '사전 품질 검수',
          body: '입고 전 상품을 검수해, 품질 기준을\n통과한 상품만 판매해요.',
        ),
        CareCard(
          cardId: 'CARE-2',
          title: '온도 맞춤 보관',
          body: '상품별 최적의 온도로\n보관해요.',
        ),
      ],
    );
  }

  @override
  Future<List<HomeBanner>> banners({required String placement}) async {
    await _wait();
    return [
      for (final b in [
        for (final j
            in placementBannersJson[placement] ??
                const <Map<String, Object?>>[])
          sf.Banner.fromJson(j),
      ]..sort((a, b) => (a.sortOrder ?? 0).compareTo(b.sortOrder ?? 0)))
        homeBannerFromContract(b),
    ];
  }

  @override
  Future<HomeView> customTab(String tabKey, {String? mfcId}) async {
    await _wait();
    customTabCalls++;
    final tab = customTabs[tabKey];
    if (tab == null || goneTabs.contains(tabKey)) {
      throw const ProblemFailure(Problem(status: 404, code: 'TAB_NOT_FOUND'));
    }
    return customTabFromContract(
      sf.CustomTabLayout.fromJson({
        'layoutVersion': 7,
        'tab': {
          'tabKey': tabKey,
          'title': tab.title,
          'endsAt': tab.endsAt?.toUtc().toIso8601String(),
          'showTimer': tab.showTimer,
        },
        'sections': [
          for (final (id, kind, title) in tab.sections)
            {
              'sectionId': id,
              'kind': kind,
              'title': title,
              'state': 'OK',
              'items': [
                for (final p in _sectionProducts(id)) displayItemJson(p),
              ],
              'nextCursor': null,
            },
        ],
      }),
    );
  }

  @override
  Future<HomeSection> section(
    HomeSection section, {
    required int layoutVersion,
    String? mfcId,
    String? cursor,
  }) async {
    await _wait();
    if (layoutVersion != 7) {
      throw const ProblemFailure(
        Problem(status: 409, code: 'LAYOUT_VERSION_CHANGED'),
      );
    }
    // 서버 흉내: [pageSize] 씩 끊어 주고 남았으면 다음 커서를 준다.
    final all = _sectionProducts(section.sectionId);
    final start = int.tryParse(cursor ?? '') ?? 0;
    final end = (start + pageSize).clamp(0, all.length);
    return sectionItemsFromContract(
      section,
      sf.ListSectionItems200Response.fromJson({
        'sectionId': section.sectionId,
        'items': [
          for (final p in all.sublist(start.clamp(0, all.length), end))
            displayItemJson(p),
        ],
        'page': {
          'nextCursor': end < all.length ? '$end' : null,
          'size': pageSize,
        },
      }),
    );
  }

  /// 레퍼런스 카테고리 화면(2026-11-20 사용자 제공 그림)과 같은 상위 카테고리·묶음. 상품은 과일·우유·과자에만 있다.
  static const categoryTreeJson = <String, Object?>{
    'version': 4,
    'nodes': [
      {
        'categoryId': 'C-RICE',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '밥·도시락',
        'sortOrder': 1,
        'exposed': true,
      },
      {
        'categoryId': 'C-NOODLE',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '라면·면',
        'sortOrder': 2,
        'exposed': true,
      },
      {
        'categoryId': 'C-SOUP',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '국·탕·찌개',
        'sortOrder': 3,
        'exposed': true,
      },
      {
        'categoryId': 'C-SIDE',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '요리·반찬',
        'sortOrder': 4,
        'exposed': true,
      },
      {
        'categoryId': 'C-BUNSIK',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '분식·야식',
        'sortOrder': 5,
        'exposed': true,
      },
      {
        'categoryId': 'C-FV',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '과일·채소·샐러드',
        'sortOrder': 6,
        'exposed': true,
      },
      {
        'categoryId': 'C-FRUIT',
        'parentId': 'C-FV',
        'level': 'SUB',
        'name': '과일',
        'sortOrder': 1,
        'exposed': true,
      },
      {
        'categoryId': 'C-VEG',
        'parentId': 'C-FV',
        'level': 'SUB',
        'name': '채소',
        'sortOrder': 2,
        'exposed': true,
      },
      {
        'categoryId': 'C-GRAIN',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '쌀·잡곡·견과',
        'sortOrder': 7,
        'exposed': true,
      },
      {
        'categoryId': 'C-MEAT',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '정육·수산·계란',
        'sortOrder': 8,
        'exposed': true,
      },
      {
        'categoryId': 'C-DRINK',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '음료·커피·생수',
        'sortOrder': 9,
        'exposed': true,
      },
      {
        'categoryId': 'C-SNACK',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '과자·초콜릿·시리얼',
        'sortOrder': 10,
        'exposed': true,
      },
      {
        'categoryId': 'C',
        'parentId': 'C-SNACK',
        'level': 'SUB',
        'name': '-',
        'sortOrder': 1,
        'exposed': true,
      },
      {
        'categoryId': '스',
        'parentId': 'C-SNACK',
        'level': 'SUB',
        'name': '낵',
        'sortOrder': 2,
        'exposed': true,
      },
      {
        'categoryId': 'C-BREAD',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '빵·떡·잼',
        'sortOrder': 11,
        'exposed': true,
      },
      {
        'categoryId': 'C-ICE',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '아이스크림',
        'sortOrder': 12,
        'exposed': true,
      },
      {
        'categoryId': 'C-DAIRY',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '우유·유제품',
        'sortOrder': 13,
        'exposed': true,
      },
      {
        'categoryId': 'C-MILK',
        'parentId': 'C-DAIRY',
        'level': 'SUB',
        'name': '우유',
        'sortOrder': 1,
        'exposed': true,
      },
      {
        'categoryId': 'C-YOGURT',
        'parentId': 'C-DAIRY',
        'level': 'SUB',
        'name': '요거트',
        'sortOrder': 2,
        'exposed': true,
      },
      {
        'categoryId': 'C-SAUCE',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '양념·장류·오일',
        'sortOrder': 14,
        'exposed': true,
      },
      {
        'categoryId': 'C-HAM',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '햄·어묵·통조림',
        'sortOrder': 15,
        'exposed': true,
      },
      {
        'categoryId': 'C-DIET',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '건강·식단관리',
        'sortOrder': 16,
        'exposed': true,
      },
      {
        'categoryId': 'C-ORGANIC',
        'level': 'TOP',
        'section': '맛있는것',
        'name': '유기농·친환경',
        'sortOrder': 17,
        'exposed': true,
      },
      {
        'categoryId': 'C-HAIR',
        'level': 'TOP',
        'section': '편리한것',
        'name': '헤어·바디·쉐이빙',
        'sortOrder': 18,
        'exposed': true,
      },
      {
        'categoryId': 'C-DETERGENT',
        'level': 'TOP',
        'section': '편리한것',
        'name': '세제·방향·탈취',
        'sortOrder': 19,
        'exposed': true,
      },
      {
        'categoryId': 'C-TISSUE',
        'level': 'TOP',
        'section': '편리한것',
        'name': '화장지·생리대',
        'sortOrder': 20,
        'exposed': true,
      },
      {
        'categoryId': 'C-BEAUTY',
        'level': 'TOP',
        'section': '편리한것',
        'name': '뷰티·클렌징·선케어',
        'sortOrder': 21,
        'exposed': true,
      },
      {
        'categoryId': 'C-CLEAN',
        'level': 'TOP',
        'section': '편리한것',
        'name': '청소·욕실',
        'sortOrder': 22,
        'exposed': true,
      },
      {
        'categoryId': 'C-LIVING',
        'level': 'TOP',
        'section': '편리한것',
        'name': '생활잡화·패션',
        'sortOrder': 23,
        'exposed': true,
      },
      {
        'categoryId': 'C-KITCHEN',
        'level': 'TOP',
        'section': '편리한것',
        'name': '주방·일회용품',
        'sortOrder': 24,
        'exposed': true,
      },
      {
        'categoryId': 'C-STATIONERY',
        'level': 'TOP',
        'section': '편리한것',
        'name': '문구·사무용품',
        'sortOrder': 25,
        'exposed': true,
      },
      {
        'categoryId': 'C-DIGITAL',
        'level': 'TOP',
        'section': '편리한것',
        'name': '가전·게임·전기용품',
        'sortOrder': 26,
        'exposed': true,
      },
      {
        'categoryId': 'C-PET',
        'level': 'TOP',
        'section': '편리한것',
        'name': '반려동물',
        'sortOrder': 27,
        'exposed': true,
      },
      {
        'categoryId': 'C-BABY',
        'level': 'TOP',
        'section': '편리한것',
        'name': '유아·아동',
        'sortOrder': 28,
        'exposed': true,
      },
      {
        'categoryId': 'C-MEDICAL',
        'level': 'TOP',
        'section': '편리한것',
        'name': '건강·의료용품',
        'sortOrder': 29,
        'exposed': true,
      },
      {
        'categoryId': 'C-INTERIOR',
        'level': 'TOP',
        'section': '편리한것',
        'name': '홈인테리어',
        'sortOrder': 30,
        'exposed': true,
      },
      {
        'categoryId': 'C-HIDDEN',
        'level': 'TOP',
        'name': '숨김',
        'sortOrder': 99,
        'exposed': false,
      },
    ],
  };

  @override
  Future<List<CategoryNode>> categories() async {
    await _wait();
    return categoriesFromContract(
      pd.GetCategoryTree200Response.fromJson(categoryTreeJson),
    );
  }

  /// 목 상품에는 사진이 없어 대표 사진도 없다(서버도 상품 사진이 없는 카테고리는 빼고 준다) — 앱 그림으로.
  @override
  Future<Map<String, String>> categoryImages({String? mfcId}) async {
    await _wait();
    return const {};
  }

  static const _parents = {
    'C-FRUIT': 'C-FV',
    'C-VEG': 'C-FV',
    'C-MILK': 'C-DAIRY',
    'C-YOGURT': 'C-DAIRY',
    'C-CHIPS': 'C-SNACK',
  };

  /// 목 오타 사전(교정어).
  static const _typos = {'우우': '우유', '감굴': '감귤', '양퍄': '양파'};

  /// 목 제안어(결과가 적을 때). 정상 상품명에는 제안하지 않는다(BR-88) — 앞 글자가 빠진 말만.
  static const _hints = {'지방 우유': '저지방 우유'};

  Iterable<MockProduct> _match(ProductQuery q) => mockProducts.where((p) {
    if (q.onSale && p.salePrice == null) return false;
    // 할인율 이상(목에만 — BR-112).
    if (q.minDiscountRate case final m? when (p.discountRate ?? 0) < m) {
      return false;
    }
    final keyword = q.keyword?.trim();
    if (keyword != null && keyword.isNotEmpty && !p.name.contains(keyword)) {
      return false;
    }
    final c = q.categoryId;
    if (c != null && p.categoryId != c && _parents[p.categoryId] != c) {
      return false;
    }
    for (final f in q.filters) {
      if (f != 'capacity.${p.capacity}') return false;
    }
    return true;
  });

  @override
  Future<ProductPage> search(
    ProductQuery query, {
    String? mfcId,
    String? cursor,
    CancelToken? cancelToken,
  }) async {
    await _wait();
    if (cancelToken?.isCancelled ?? false) throw const CancelledFailure();
    var all = _match(query).toList();
    // 서버 오타 교정 흉내(search 0.4.0): 0건이고 교정어가 있으면 그 검색어로 찾은 결과를 준다.
    String? corrected;
    String? suggested;
    final typo = _typos[query.keyword?.trim()];
    if (all.isEmpty && !query.noCorrection && typo != null) {
      corrected = typo;
      all = _match(
        ProductQuery(
          keyword: typo,
          categoryId: query.categoryId,
          filters: query.filters,
        ),
      ).toList();
    }
    // 결과가 적고(3건 이하) 제안어가 더 많이 찾으면 제안만(결과는 원래 검색어 것) — search 0.4.0.
    final hint = _hints[query.keyword?.trim()];
    if (corrected == null &&
        !query.noCorrection &&
        hint != null &&
        all.length <= 3) {
      suggested = hint;
    }
    switch (query.sort) {
      case SortKey.relevance:
        break;
      case SortKey.popular:
        all.sort((a, b) => b.popularity.compareTo(a.popularity));
      case SortKey.newest:
        all.sort((a, b) => b.newness.compareTo(a.newness));
      case SortKey.priceAsc:
        all.sort((a, b) => a.price.compareTo(b.price));
      case SortKey.priceDesc:
        all.sort((a, b) => b.price.compareTo(a.price));
      case SortKey.rating:
        all.sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0));
      case SortKey.reviewCount:
        all.sort((a, b) => (b.reviewCount ?? 0).compareTo(a.reviewCount ?? 0));
      case SortKey.discountRate:
        // 서버처럼 할인 목록에서만 받는다(아니면 400 VALIDATION_FAILED).
        if (!query.onSale) {
          throw const ProblemFailure(
            Problem(status: 400, code: 'VALIDATION_FAILED'),
          );
        }
        double rate(MockProduct p) => 1 - (p.salePrice ?? p.price) / p.price;
        all.sort((a, b) {
          final r = rate(b).compareTo(rate(a));
          return r != 0
              ? r
              : (a.salePrice ?? a.price).compareTo(b.salePrice ?? b.price);
        });
    }
    final start = int.tryParse(cursor ?? '') ?? 0;
    final end = (start + pageSize).clamp(0, all.length);
    return searchFromContract(
      sr.SearchResult.fromJson({
        'query': ?query.keyword,
        'items': [
          for (final p in all.sublist(start, end))
            {
              // 검색 결과 계약에는 배지·단위 가격이 없다.
              ...displayItemJson(p)
                ..remove('badge')
                ..remove('unitPrice')
                ..remove('netContent'),
              'categoryPath': [?_parents[p.categoryId], p.categoryId],
            },
        ],
        'total': all.length,
        'page': {
          'nextCursor': end < all.length ? '$end' : null,
          'size': pageSize,
        },
        'appliedSort': _sortWire(query.sort),
        'correctedQuery': ?corrected,
        'suggestedQuery': ?suggested,
        // BR-87 흉내: 첫 쪽 0건(교정해도 0건)이면 두 글자 조각이 맞는 상품, 없으면 인기순 — 최대 20.
        if (cursor == null && all.isEmpty && (query.keyword ?? '').isNotEmpty)
          'similarItems': [
            for (final p in _similar(query.keyword!.trim()))
              {
                ...displayItemJson(p)
                  ..remove('badge')
                  ..remove('unitPrice')
                  ..remove('netContent'),
                'categoryPath': [?_parents[p.categoryId], p.categoryId],
              },
          ],
        'appliedFilters': query.filters.toList(),
      }),
    );
  }

  List<MockProduct> _similar(String keyword) {
    final pieces = {
      for (var i = 0; i + 2 <= keyword.length; i++) keyword.substring(i, i + 2),
    }..removeWhere((p) => p.trim().length < 2);
    final near = mockProducts
        .where((p) => pieces.any(p.name.contains))
        .take(20)
        .toList();
    if (near.isNotEmpty) return near;
    return ([
      ...mockProducts,
    ]..sort((a, b) => b.popularity.compareTo(a.popularity))).take(20).toList();
  }

  static String _sortWire(SortKey s) => switch (s) {
    SortKey.relevance => 'RELEVANCE',
    SortKey.popular => 'POPULAR',
    SortKey.newest => 'NEWEST',
    SortKey.priceAsc => 'PRICE_ASC',
    SortKey.priceDesc => 'PRICE_DESC',
    SortKey.rating => 'RATING',
    SortKey.reviewCount => 'REVIEW_COUNT',
    SortKey.discountRate => 'DISCOUNT_RATE',
  };

  @override
  Future<List<FilterAttribute>> filters(
    ProductQuery query, {
    String? mfcId,
  }) async {
    await _wait();
    final base = _match(
      ProductQuery(
        keyword: query.keyword,
        categoryId: query.categoryId,
        onSale: query.onSale,
      ),
    );
    final counts = <String, int>{};
    for (final p in base) {
      counts[p.capacity] = (counts[p.capacity] ?? 0) + 1;
    }
    final capacities = {for (final p in mockProducts) p.capacity}.toList()
      ..sort();
    return filtersFromContract(
      sr.GetSearchFilters200Response.fromJson({
        'attributes': [
          {
            'key': 'capacity',
            'label': '용량',
            'multiSelect': false,
            'values': [
              for (final c in capacities)
                {'value': c, 'label': c, 'count': counts[c] ?? 0},
            ],
          },
        ],
      }),
    );
  }

  @override
  Future<List<String>> suggestions(String keyword) async {
    await _wait();
    return [
      for (final p in mockProducts)
        if (p.name.contains(keyword)) p.name,
    ].take(5).toList();
  }

  /// 목 인기 검색어 — 목 상품이 걸리는 검색어만(누르면 결과가 나온다).
  static const mockPopularKeywords = ['우유', '요거트', '감귤', '토마토', '감자칩', '양파'];

  @override
  Future<List<String>> popularKeywords() async {
    await _wait();
    return mockPopularKeywords;
  }

  static Map<String, Object?> productJson(MockProduct p) => {
    'productId': p.productId,
    'name': p.name,
    if (p.image != null)
      'mainImage': {
        'imageId': 'IMG-${p.productId}',
        'url': mockImageUrl(p),
        'role': 'MAIN',
        'sortOrder': 0,
      },
    // 1회 최대 낱개(product-content 0.11.0 BR-101) — 장바구니 목 상한과 같은 10.
    'purchaseLimitUnits': 10,
    // 영양·알레르기(product-content 0.6.0) — 둘 다 있음 / 하나만 / 둘 다 없음을 보이려고 몇 상품만.
    ...?_nutritionAllergenJson[p.productId],
    'contentVersion': 2,
    'productVersion': 4,
    'rating': p.rating == null
        ? null
        : {
            'productId': p.productId,
            'averageRating': p.rating,
            'reviewCount': p.reviewCount,
          },
    'options': [
      {
        'sku': p.sku,
        // 옵션이 없는 단일 SKU 상품은 label 이 없다(백엔드 안내 2026-10-31).
        if (p.bundleSku != null) 'label': '1개',
        'unitType': 'E',
        'unitsPerSku': 1,
        'capacityLabel': p.capacity,
        'saleState': p.saleState,
        'price': {'basePrice': p.price, 'priceVersion': 1},
        'availability': {
          'carried': true,
          'state': p.availability,
          if (p.availability == 'LOW') 'lowStockQty': lowStockQty,
        },
        ...?_unitPriceJson(p),
      },
      if (p.bundleSku != null)
        {
          'sku': p.bundleSku,
          'label': '2개 묶음',
          'unitType': 'B',
          'unitsPerSku': 2,
          'capacityLabel': p.capacity,
          'saleState': p.saleState,
          'price': {'basePrice': p.bundlePrice, 'priceVersion': 1},
          'availability': {'carried': true, 'state': 'AVAILABLE'},
        },
    ],
    'description': '${p.name} 상품 설명입니다.',
    'storageGuide': '냉장 보관하세요.',
    'returnGuide':
        '받은 날부터 7일 안에 반품을 신청할 수 있어요. 냉장·냉동 상품은 상품이나 배달에 문제가 있을 때만 돼요.',
    'notices': const ['사진은 실제와 다를 수 있어요.'],
    'categoryPath': [?_parents[p.categoryId], p.categoryId],
  };

  @override
  Future<ProductDetail> product(String productId, {String? mfcId}) async {
    await _wait();
    final p = mockProducts.where((p) => p.productId == productId).firstOrNull;
    if (p == null || p.saleState == 'SALE_STOPPED') {
      throw const ProblemFailure(Problem(status: 404, code: 'NOT_FOUND'));
    }
    final json = productJson(p);
    // 실서버처럼: 센터를 모르면(mfcId 없음) 옵션에 재고를 붙이지 않는다.
    if (mfcId == null) {
      for (final o in (json['options']! as List).cast<Map<String, Object?>>()) {
        o.remove('availability');
      }
    }
    return productFromContract(
      pc.ProductContent.fromJson(json),
      // 기간 할인은 pricing `/prices` 가 준다(0.3.0) — 대표 SKU 만 할인.
      prices: OptionPrices(
        prices: const {},
        notSet: const {},
        discounts: {
          if (p.salePrice case final s?)
            p.sku: SaleDiscount(
              salePrice: s,
              ratePercent: p.discountRate,
              name: MockProduct.discountName,
              endsAt: DateTime.parse(MockProduct.discountEndsAt),
            ),
        },
      ),
    );
  }

  /// 목 평점 집계 — 상세의 평점과 같은 값(시험이 바꿔 끼운다).
  @override
  Future<RatingSummary?> ratingSummary(String productId) async {
    await _wait();
    return (await product(productId)).rating;
  }
}
