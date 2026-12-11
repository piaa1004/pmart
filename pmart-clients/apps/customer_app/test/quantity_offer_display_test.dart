import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_api_cart/pmart_api_cart.dart' as ca;
import 'package:pmart_api_product_content/pmart_api_product_content.dart' as pc;

import 'package:customer_app/features/cart/data/cart_repository.dart';
import 'package:customer_app/features/catalog/data/catalog_repository.dart';
import 'package:customer_app/features/catalog/data/mock_catalog_repository.dart';
import 'package:customer_app/features/catalog/data/quantity_offer_repository.dart';
import 'package:customer_app/features/catalog/presentation/catalog_providers.dart';
import 'package:customer_app/features/catalog/presentation/home_screen.dart'
    show QuantityOfferSection;
import 'package:customer_app/l10n/gen/app_localizations.dart';
import 'package:customer_app/features/catalog/domain/catalog.dart';
import 'package:customer_app/features/catalog/presentation/widgets/quantity_offer_tag.dart';

/// 수량 행사 1+1·2+1 표시(ADR-0090 — cart 0.6.0 `quantityOffer`·`freeQuantity`, promotion quantity-offer-items).
void main() {
  group('+1 하나더', quantityOfferSectionTests);

  Map<String, Object?> item(Map<String, Object?> display) => {
    'cartItemId': 'CI-1',
    'sku': 'E-1',
    'productId': 'P-1',
    'quantity': 2,
    'selected': true,
    'display': {'name': '감귤', 'unitPrice': 7900, ...display},
  };

  Map<String, Object?> cart(Map<String, Object?> display) => {
    'cartId': 'C-1',
    'cartVersion': 1,
    'ownerType': 'MEMBER',
    'items': [item(display)],
  };

  test('장바구니: 행사·무료 수량을 옮기고, 없으면 행사 없음·무료 0', () {
    final withOffer = cartFromContract(
      ca.Cart.fromJson(
        cart({
          'quantityOffer': {
            'name': '감귤 1+1',
            'buyQuantity': 1,
            'freeQuantity': 1,
          },
          'freeQuantity': 2,
        }),
      ),
    ).lines.single;
    expect(withOffer.quantityOffer?.label, '1+1');
    expect(withOffer.freeQuantity, 2);

    final plain = cartFromContract(ca.Cart.fromJson(cart({}))).lines.single;
    expect(plain.quantityOffer, isNull);
    expect(plain.freeQuantity, 0);
  });

  test('수량을 바꾸면 서버가 다시 줄 때까지 무료 수량을 보이지 않는다(앱이 계산하지 않음)', () {
    final line = cartFromContract(
      ca.Cart.fromJson(
        cart({
          'quantityOffer': {'name': '1+1', 'buyQuantity': 1, 'freeQuantity': 1},
          'freeQuantity': 2,
        }),
      ),
    ).lines.single;
    expect(line.copyWith(selected: false).freeQuantity, 2);
    expect(line.copyWith(quantity: 3).freeQuantity, 0);
  });

  test('행사 목록: SKU·상품 ID 로 찾고, 상품은 한 번만', () {
    const one = QuantityOffer(buyQuantity: 1, freeQuantity: 1);
    const two = QuantityOffer(buyQuantity: 2, freeQuantity: 1);
    final idx = indexOf([
      (sku: 'E-1', productId: 'P-1', offer: one),
      (sku: 'B-1', productId: 'P-1', offer: two),
      (sku: 'E-9', productId: null, offer: two),
    ]);
    expect(idx.of(sku: 'B-1')?.label, '2+1');
    expect(idx.of(sku: 'X', productId: 'P-1')?.label, '1+1');
    expect(idx.of(sku: 'E-9')?.label, '2+1');
    expect(idx.items.productIds, ['P-1']);
    expect(idx.of(sku: 'X', productId: 'P-2'), isNull);
  });

  testWidgets('꼬리표는 "1+1"', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: QuantityOfferTag(
            QuantityOffer(buyQuantity: 1, freeQuantity: 1),
          ),
        ),
      ),
    );
    expect(find.text('1+1'), findsOneWidget);
  });
}

/// "+1 하나더" 모아 보기(promotion quantity-offer-items → product-content 카드 일괄 조회).
void quantityOfferSectionTests() {
  test('상품 카드 → 목록 카드: 첫 판매 옵션이 대표, 이름이 없으면 뺀다', () {
    final t = tileFromCard(
      pc.ProductCard.fromJson({
        'productId': 'P-3',
        'name': '감귤',
        'mainImage': {'url': 'https://img/x.jpg'},
        'options': [
          {'sku': 'E-STOP', 'saleState': 'SALE_STOPPED'},
          {
            'sku': 'E-3',
            'saleState': 'ON_SALE',
            'price': {'basePrice': 7900, 'priceVersion': 1},
            'availability': {'carried': true, 'state': 'SOLD_OUT'},
          },
        ],
      }),
    )!;
    expect(t.representativeSku, 'E-3');
    expect(t.basePrice, 7900);
    expect(t.soldOut, isTrue);
    expect(t.imageUrl, 'https://img/x.jpg');
    expect(tileFromCard(pc.ProductCard.fromJson({'productId': 'P-4'})), isNull);
  });

  test('목: 준 순서대로, 없는 상품은 빠진다', () async {
    final tiles = await MockCatalogRepository(latency: Duration.zero)
        .tilesByIds(['P-0005', 'NOPE', 'P-0003']);
    expect(tiles.map((t) => t.productId), ['P-0005', 'P-0003']);
  });

  Widget host(Override o) => ProviderScope(
    overrides: [o],
    child: const MaterialApp(
      locale: Locale('ko'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: QuantityOfferSection()),
    ),
  );

  testWidgets('행사가 없으면 영역을 그리지 않는다', (tester) async {
    await tester.pumpWidget(
      host(quantityOfferTilesProvider.overrideWithValue(const AsyncData([]))),
    );
    expect(find.byKey(const ValueKey('quantity-offer-section')), findsNothing);
    expect(find.text('+1 하나더'), findsNothing);
  });

  testWidgets('못 읽으면 빈 영역이 아니라 다시 시도', (tester) async {
    await tester.pumpWidget(
      host(
        quantityOfferTilesProvider.overrideWithValue(
          AsyncError(Exception('x'), StackTrace.empty),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('quantity-offer-section-error')),
      findsOneWidget,
    );
  });
}
