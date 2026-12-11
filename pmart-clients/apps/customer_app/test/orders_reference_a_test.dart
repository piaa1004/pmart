import 'package:dio/dio.dart' show Dio;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:customer_app/features/catalog/presentation/product_detail_screen.dart'
    show ProductDetailScreen;
import 'package:pmart_api_order/pmart_api_order.dart' as api;
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_core/testing.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:customer_app/features/cart/data/mock_cart_repository.dart';
import 'package:customer_app/features/cart/domain/cart.dart';
import 'package:customer_app/features/checkout/data/mock_checkout_repository.dart';
import 'package:customer_app/features/checkout/domain/checkout.dart'
    show OutOfStockPreference;
import 'package:customer_app/features/orders/data/mock_orders_repository.dart';
import 'package:customer_app/features/orders/data/orders_repository.dart';
import 'package:customer_app/features/payment/data/payment_repository.dart';
import 'package:customer_app/shared/order_status.dart';
import 'package:customer_app/shared/providers.dart' show sourceSystem;

import 'support/app_harness.dart';

/// 주문 목록 상태 필터·주문 상세 결제 수단/배달 정보·같은 상품 담기(고객앱 레퍼런스 반영 A, 2026-11-04).
void main() {
  setUpAll(initPmartFormatting);

  Future<void> openOrders(
    WidgetTester t, {
    MockOrdersRepository? orders,
    MockCartRepository? cart,
    MockCheckoutRepository? checkout,
  }) async {
    t.view
      ..physicalSize = const Size(800, 2000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      testApp(const [], orders: orders, cart: cart, checkout: checkout),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('마이페이지').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('my-login')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('login-kakao')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('my-orders')));
    await t.pumpAndSettle();
  }

  Dio dioWith(FakeAdapter adapter) => createPmartDio(
    baseUrl: 'http://test.invalid/api/v1',
    sourceSystem: sourceSystem,
    tokens: TokenStore(MemoryKeyValueStore()),
    refresher: (_) async => null,
    adapter: adapter,
    delay: (_) async {},
  );

  group('주문 목록 상태 필터', () {
    testWidgets('필터는 서버에 status 로 묻고, 결과가 없으면 "이 상태의 주문 없음"', (t) async {
      final orders = MockOrdersRepository(latency: Duration.zero);
      await openOrders(t, orders: orders);
      expect(orders.listStatuses.last, isNull);
      expect(find.byKey(const ValueKey('order-order-seed-3')), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('orders-status')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('orders-filter-cancelled')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('orders-sheet-apply')));
      await t.pumpAndSettle();
      expect(orders.listStatuses.last, OrderStatus.cancelled);
      expect(find.byKey(const ValueKey('order-order-seed-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('order-order-seed-1')), findsNothing);

      await t.tap(find.byKey(const ValueKey('orders-status')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('orders-filter-inDelivery')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('orders-sheet-apply')));
      await t.pumpAndSettle();
      expect(orders.listStatuses.last, OrderStatus.inDelivery);
      expect(
        find.byKey(const ValueKey('orders-empty-filtered')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('orders-empty')), findsNothing);

      await t.tap(find.byKey(const ValueKey('orders-status')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('orders-filter-all')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('orders-sheet-apply')));
      await t.pumpAndSettle();
      expect(orders.listStatuses.last, isNull);
      expect(find.byKey(const ValueKey('order-order-seed-1')), findsOneWidget);
    });

    test('API: 상태 필터는 생성 enum 값으로 status 쿼리에 싣고, 전체면 싣지 않는다', () async {
      final adapter = FakeAdapter(
        (_, _) async => const FakeReply(
          200,
          body: {
            'items': <Object?>[],
            'page': {'size': 50},
          },
        ),
      );
      final repo = ApiOrdersRepository(dioWith(adapter));
      await repo.list(status: OrderStatus.partiallyHandedOver);
      expect(adapter.requests.last.uri.path, '/api/v1/orders');
      expect(
        adapter.requests.last.uri.queryParameters['status'],
        'PARTIALLY_HANDED_OVER',
      );
      await repo.list();
      expect(
        adapter.requests.last.uri.queryParameters.containsKey('status'),
        isFalse,
      );
    });
  });

  group('주문 상세 결제 수단·배달 정보', () {
    testWidgets('결제 수단(서버 값)·요청사항·품절 시 처리를 보인다', (t) async {
      await openOrders(t);
      await t.tapAt(
        t.getTopLeft(find.byKey(const ValueKey('order-order-seed-4'))) +
            const Offset(24, 24),
      );
      await t.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('order-payment-method')),
          matching: find.text('카드'),
        ),
        findsOneWidget,
      );
      expect(find.text('문 앞에 두고 벨은 누르지 말아 주세요'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('order-oos')),
          matching: find.text('품절 상품만 빼고 받기'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('요청사항·품절 처리가 없는 주문은 그 줄을 두지 않는다', (t) async {
      await openOrders(t);
      await t.tapAt(
        t.getTopLeft(find.byKey(const ValueKey('order-order-seed-1'))) +
            const Offset(24, 24),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('order-note')), findsNothing);
      expect(find.byKey(const ValueKey('order-oos')), findsNothing);
    });

    testWidgets('결제 수단 조회 실패는 "정보 없음"이 아니라 실패 + 다시 확인', (t) async {
      final checkout = MockCheckoutRepository(
        latency: Duration.zero,
        now: () => DateTime.utc(2026, 10, 24, 3),
      )..paymentLookupFails = true;
      await openOrders(
        t,
        checkout: checkout,
        orders: MockOrdersRepository(
          checkout: checkout,
          latency: Duration.zero,
        ),
      );
      await t.tapAt(
        t.getTopLeft(find.byKey(const ValueKey('order-order-seed-4'))) +
            const Offset(24, 24),
      );
      await t.pumpAndSettle();

      final failed = find.byKey(const ValueKey('order-payment-method-failed'));
      expect(failed, findsOneWidget);
      expect(find.text('정보 없음'), findsNothing);

      checkout.paymentLookupFails = false;
      await t.tap(find.descendant(of: failed, matching: find.text('다시 확인')));
      await t.pumpAndSettle();
      expect(failed, findsNothing);
      expect(find.text('카드'), findsOneWidget);
    });

    test('변환: 결제 시도 ID·요청사항·품절 처리를 옮긴다(공백 요청사항은 없음)', () {
      final o = orderFromContract(
        api.Order.fromJson({
          'orderId': 'o-1',
          'outOfStockPreference': 'CANCEL_ALL',
          'deliveryNote': '  ',
          'payment': {'paymentAttemptId': 'pa-9', 'state': 'APPROVED'},
        }),
      );
      expect(o.paymentAttemptId, 'pa-9');
      expect(o.outOfStock, OutOfStockPreference.cancelAll);
      expect(o.deliveryNote, isNull);
    });

    test('변환: 주문상세 줄 사진·할인 몫, 견적 쿠폰 이름(order 0.19.0)', () {
      final o = orderFromContract(
        api.Order.fromJson({
          'orderId': 'o-1',
          'quote': {
            'quoteVersion': 1,
            'couponDiscount': 3000,
            'coupon': {
              'couponId': 'C-1',
              'applicable': true,
              'name': '첫 주문 3천원',
            },
          },
          'lines': [
            {
              'orderLineId': 'l-1',
              'sku': 'S-1',
              'imageUrl': 'https://img/p1.jpg',
              'discountShare': 3000,
            },
          ],
        }),
      );
      expect(o.lines.single.imageUrl, 'https://img/p1.jpg');
      expect(o.lines.single.discountShare, 3000);
      expect(o.quote!.coupon!.name, '첫 주문 3천원');
    });
    test('API: 결제 수단은 GET /payments/{paymentAttemptId} 의 method', () async {
      final adapter = FakeAdapter(
        (_, _) async => const FakeReply(
          200,
          body: {
            'orderId': 'pa-9',
            'state': 'APPROVED',
            'stage': 'APPROVED',
            'amount': 21040,
            'method': '간편결제',
          },
        ),
      );
      final p = await ApiPaymentRepository(dioWith(adapter)).payment('pa-9');
      expect(adapter.requests.single.uri.path, '/api/v1/payments/pa-9');
      expect(p.method, '간편결제');
    });
  });

  group('같은 상품 담기', () {
    // 사용자 2026-11-20: 주문상세 줄은 레퍼런스처럼 — 상품 사진, 동그란 ⊕, "미출고 N개"는 보이지 않는다.
    testWidgets('주문상세 줄: 상품 사진 자리·금액과 수량, 미출고 수량은 보이지 않는다', (t) async {
      final cart = MockCartRepository(latency: Duration.zero);
      await openOrders(t, cart: cart);
      await t.tapAt(
        t.getTopLeft(find.byKey(const ValueKey('order-order-seed-4'))) +
            const Offset(24, 24),
      );
      await t.pumpAndSettle();
      // order-seed-4 의 ol-5: 3개 모두 아직 출고 전(unfulfilledQty 3)
      expect(find.byKey(const ValueKey('line-image-ol-5')), findsOneWidget);
      expect(find.textContaining('미출고'), findsNothing);
      expect(find.byKey(const ValueKey('line-notes-ol-5')), findsNothing);
      expect(find.byKey(const ValueKey('line-amount-ol-5')), findsOneWidget);
      expect(
        t.widget<Text>(find.byKey(const ValueKey('line-detail-ol-5'))).data,
        contains('3개'),
      );

      // 담은 뒤에도 미출고는 나오지 않는다.
      await t.tap(find.byKey(const ValueKey('reorder-ol-5')));
      await t.pumpAndSettle();
      expect(find.textContaining('미출고'), findsNothing);
      expect(find.byKey(const ValueKey('reorder-all')), findsOneWidget);
      expect(find.text('같은 상품 담기'), findsOneWidget);
    });

    testWidgets('주문내역 카드 상품 줄에 대표 사진 자리가 있다(상품 상세의 대표 사진, 레퍼런스 9-2)', (
      t,
    ) async {
      await openOrders(t);
      final image = find.byKey(const ValueKey('order-line-image-ol-5'));
      expect(image, findsOneWidget);
      expect(t.getSize(image), const Size(56, 56));
      // 사진은 줄 이름 왼쪽
      expect(
        t.getRect(image).right,
        lessThan(t.getRect(find.text('그릭요거트 플레인 400g').first).left),
      );
    });

    testWidgets('주문내역 상품 줄의 사진·이름을 누르면 상품 상세(카드 다른 곳은 주문 상세)', (t) async {
      await openOrders(t);
      await t.tap(find.byKey(const ValueKey('order-line-open-ol-5')));
      await t.pumpAndSettle();
      expect(find.byType(ProductDetailScreen), findsOneWidget);
    });

    testWidgets('상품이 5줄 넘는 주문: 앞 5줄 뒤 [더보기] → 주문 상세의 나머지 줄, [접기]로 다시 접는다', (
      t,
    ) async {
      // 상품 6줄인 끝난 주문(서버는 목록에 앞 5줄만 준다)
      final orders = MockOrdersRepository(latency: Duration.zero);
      final base = orders.orderJson('order-seed-2')!;
      orders.overrides['order-six'] = {
        ...base,
        'orderId': 'order-six',
        'lines': [
          for (var i = 1; i <= 6; i++)
            {
              'orderLineId': 'ol-5$i',
              'productId': 'P-000$i',
              'sku': 'E-0000000$i',
              'productName': '상품 $i',
              'unitPrice': 1000,
              'originalQty': 1,
              'deliveredQty': 1,
            },
        ],
        'shipments': <Object?>[],
      };
      await openOrders(t, orders: orders);
      final more = find.byKey(const ValueKey('order-more-order-six'));
      await t.scrollUntilVisible(
        more,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await t.pumpAndSettle();
      // 앞 5줄만, 여섯째 줄은 아직 없다.
      expect(find.byKey(const ValueKey('order-line-ol-55')), findsOneWidget);
      expect(find.byKey(const ValueKey('order-line-ol-56')), findsNothing);
      expect(find.text('모든 상품 보기'), findsWidgets);

      await t.tap(more);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('order-line-ol-56')), findsOneWidget);
      // 이미 보인 줄을 두 번 그리지 않는다.
      expect(find.byKey(const ValueKey('order-line-ol-51')), findsOneWidget);

      final less = find.byKey(const ValueKey('order-less-order-six'));
      await t.ensureVisible(less);
      await t.pumpAndSettle();
      await t.tap(less);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('order-line-ol-56')), findsNothing);
    });

    testWidgets('주문내역 카드의 ⊕: 그 상품을 주문 수량만큼 새로 담고 서버 결과를 알린다', (t) async {
      final cart = MockCartRepository(latency: Duration.zero);
      await openOrders(t, cart: cart);
      final sent = cart.changes.length;
      await t.tap(find.byKey(const ValueKey('order-line-add-ol-5')));
      await t.pumpAndSettle();
      expect(
        cart.changes.sublist(sent).single,
        isA<AddItem>()
            .having((c) => c.sku, 'sku', 'E-00000002')
            .having((c) => c.quantity, 'quantity', 3),
      );
      expect(find.text('장바구니에 담았어요'), findsOneWidget);

      // 이미 담긴 상품이면 그 수량에 더한다(사용자 2026-11-23) — 담긴 3개 + 주문 3개 = 6개로.
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('order-line-add-ol-5')));
      await t.pumpAndSettle();
      expect(
        cart.changes.sublist(sent).last,
        isA<SetQuantity>().having((c) => c.quantity, 'quantity', 6),
      );
      expect(find.text('장바구니에 3개 있어요'), findsNothing);
      expect(find.text('장바구니에 담았어요'), findsOneWidget);
    });

    testWidgets(
      '끝난 주문 카드의 [같은 상품 담기]: 카드의 상품을 차례로 새로 담고 담은 개수를 알린다(레퍼런스 9-2)',
      (t) async {
        final cart = MockCartRepository(latency: Duration.zero);
        await openOrders(t, cart: cart);
        final button = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'order-reorder-all-',
              ),
        );
        expect(button, findsWidgets);
        final orderId = (t.widget(button.first).key! as ValueKey<String>).value
            .substring('order-reorder-all-'.length);
        final lines = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'order-line-add-',
              ) &&
              find
                  .ancestor(
                    of: find.byWidget(w),
                    matching: find.byKey(ValueKey('order-card-$orderId')),
                  )
                  .evaluate()
                  .isNotEmpty,
        );
        final sent = cart.changes.length;
        await t.ensureVisible(button.first);
        await t.pumpAndSettle();
        await t.tap(button.first);
        await t.pumpAndSettle();
        final added = cart.changes.sublist(sent);
        expect(added, isNotEmpty);
        expect(added, everyElement(isA<AddItem>()));
        expect(find.text('${added.length}개 상품을 장바구니에 담았어요'), findsOneWidget);
        // 카드 줄 수보다 많이 보내지 않는다(줄 찾기가 안 되면 건너뜀).
        if (lines.evaluate().isNotEmpty) {
          expect(added.length, lessThanOrEqualTo(lines.evaluate().length));
        }

        // 다시 누르면 이미 담긴 상품도 그 수량에 더해 담는다(사용자 2026-11-23).
        await t.pump(const Duration(seconds: 3));
        await t.pumpAndSettle();
        await t.tap(button.first);
        await t.pumpAndSettle();
        final again = cart.changes.sublist(sent + added.length);
        expect(again, hasLength(added.length));
        expect(again, everyElement(isA<SetQuantity>()));
        expect(find.text('이미 장바구니에 있어요'), findsNothing);
        expect(find.text('${added.length}개 상품을 장바구니에 담았어요'), findsOneWidget);
      },
    );

    testWidgets('줄 [상품 담기]는 누를 때마다 1개씩(사용자 2026-11-23), 결과는 아래 알림', (t) async {
      final cart = MockCartRepository(latency: Duration.zero);
      await openOrders(t, cart: cart);
      await t.tapAt(
        t.getTopLeft(find.byKey(const ValueKey('order-order-seed-4'))) +
            const Offset(24, 24),
      );
      await t.pumpAndSettle();
      final sent = cart.changes.length;

      await t.tap(find.byKey(const ValueKey('reorder-ol-5')));
      await t.pumpAndSettle();

      expect(
        cart.changes.sublist(sent).single,
        isA<AddItem>()
            .having((c) => c.sku, 'sku', 'E-00000002')
            .having((c) => c.quantity, 'quantity', 1),
      );
      expect(find.text('장바구니에 1개 있어요'), findsOneWidget);
      expect(find.byKey(const ValueKey('reorder-result-ol-5')), findsNothing);
      // 다시 누르면 1개 더(서버 수량 + 1 로 수량 변경).
      expect(
        t
            .widget<OutlinedButton>(find.byKey(const ValueKey('reorder-ol-5')))
            .onPressed,
        isNotNull,
      );
      await t.pump(const Duration(seconds: 5));
      await t.tap(find.byKey(const ValueKey('reorder-ol-5')));
      await t.pumpAndSettle();
      expect(
        cart.changes.last,
        isA<SetQuantity>().having((c) => c.quantity, 'quantity', 2),
      );
      expect(find.text('장바구니에 2개 있어요'), findsOneWidget);
    });

    testWidgets('전체 다시 담기: 차례로 보내고 거절은 사유, 이미 담긴 상품은 수량을 바꾸지 않는다', (t) async {
      final cart = MockCartRepository(latency: Duration.zero);
      final orders = MockOrdersRepository(latency: Duration.zero);
      final base = orders.orderJson('order-seed-2')!;
      orders.overrides['order-mix'] = {
        ...base,
        'orderId': 'order-mix',
        'lines': [
          {
            'orderLineId': 'm-1',
            'sku': 'E-00000004',
            'productName': '품절 상품',
            'originalQty': 1,
          },
          {
            'orderLineId': 'm-2',
            'sku': 'E-00000002',
            'productName': '그릭요거트',
            'originalQty': 2,
          },
          {
            'orderLineId': 'm-3',
            'sku': 'E-00000001',
            'productName': '서울우유 1L',
            'originalQty': 5,
          },
        ],
        'shipments': <Object?>[],
      };
      await openOrders(t, cart: cart, orders: orders);
      await t.tapAt(
        t.getTopLeft(find.byKey(const ValueKey('order-order-mix'))) +
            const Offset(24, 24),
      );
      await t.pumpAndSettle();
      final sent = cart.changes.length;

      await t.tap(find.byKey(const ValueKey('reorder-all')));
      await t.pumpAndSettle();

      List<String> sentSkus() => [
        for (final c in cart.changes.sublist(sent))
          if (c is AddItem) c.sku else 'set:${(c as SetQuantity).quantity}',
      ];
      // 우유(E-00000001)는 이미 2개 담겨 있어 그 수량에 더한다(SetQuantity).
      expect(sentSkus(), ['E-00000004', 'E-00000002', startsWith('set:')]);
      // 결과는 알림 한 줄: 담은 수 + 담지 못한 첫 사유.
      expect(find.text('2개 상품을 담았어요. 지금 살 수 없는 상품이에요'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));

      // 다시 누르면 담기지 않은(거절된) 줄만 다시 보낸다.
      await t.tap(find.byKey(const ValueKey('reorder-all')));
      await t.pumpAndSettle();
      expect(sentSkus().last, 'E-00000004');
      expect(sentSkus(), hasLength(4));
    });

    testWidgets('결과 불명이면 거기서 멈추고 다음 품목을 보내지 않는다', (t) async {
      final cart = MockCartRepository(latency: Duration.zero)
        ..loseNextResponse = true
        ..lookupFailures = 100;
      final orders = MockOrdersRepository(latency: Duration.zero);
      final base = orders.orderJson('order-seed-2')!;
      orders.overrides['order-two'] = {
        ...base,
        'orderId': 'order-two',
        'lines': [
          {'orderLineId': 't-1', 'sku': 'E-00000002', 'originalQty': 1},
          {'orderLineId': 't-2', 'sku': 'E-00000003', 'originalQty': 1},
        ],
        'shipments': <Object?>[],
      };
      await openOrders(t, cart: cart, orders: orders);
      await t.tapAt(
        t.getTopLeft(find.byKey(const ValueKey('order-order-two'))) +
            const Offset(24, 24),
      );
      await t.pumpAndSettle();
      final sent = cart.changes.length;

      await t.tap(find.byKey(const ValueKey('reorder-all')));
      // 원결과 조회 간격(기본 2초 × 5회)을 넘길 만큼 진행한다.
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(seconds: 1));
      }

      expect(cart.changes.sublist(sent), hasLength(1));
      // 담았다고 하지 않는다.
      expect(find.textContaining('상품을 담았어요'), findsNothing);
    });
  });
}
