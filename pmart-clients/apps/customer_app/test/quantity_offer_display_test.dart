import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_api_cart/pmart_api_cart.dart' as ca;

import 'package:customer_app/features/cart/data/cart_repository.dart';
import 'package:customer_app/features/catalog/data/quantity_offer_repository.dart';
import 'package:customer_app/features/catalog/domain/catalog.dart';
import 'package:customer_app/features/catalog/presentation/widgets/quantity_offer_tag.dart';

/// 수량 행사 1+1·2+1 표시(ADR-0090 — cart 0.6.0 `quantityOffer`·`freeQuantity`, promotion quantity-offer-items).
void main() {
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
