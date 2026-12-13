import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:customer_app/features/cart/data/mock_cart_repository.dart';
import 'package:customer_app/features/cart/domain/cart.dart';
import 'package:customer_app/features/cart/presentation/cart_controller.dart';
import 'package:customer_app/features/catalog/presentation/home_screen.dart';
import 'package:customer_app/features/catalog/presentation/product_detail_screen.dart'
    show addableQuantity;
import 'package:customer_app/features/checkout/data/mock_checkout_repository.dart';

import 'package:customer_app/features/checkout/presentation/delivery_select_screen.dart'
    show DeliveryOptionCard;

import 'support/app_harness.dart';

base class _CartDown extends MockCartRepository {
  _CartDown() : super(latency: Duration.zero);

  @override
  Future<Cart> open({String? mfcId}) async =>
      throw const NetworkFailure(DioExceptionType.connectionError);
}

Future<void> _openCartTab(WidgetTester t) async {
  await t.pumpAndSettle();
  // 장바구니는 하단 탭이 아니라 홈 머리줄 아이콘으로 연다(사용자 2026-11-21). 다른 탭에 있으면 홈으로 먼저.
  if (find.byKey(const ValueKey('home-top-cart')).evaluate().isEmpty) {
    await t.tap(find.text('홈').last);
    await t.pumpAndSettle();
  }
  await t.tap(find.byKey(const ValueKey('home-top-cart')));
  await t.pumpAndSettle();
}

/// 장바구니(홈 위 화면)를 닫는다 — 하단 탭을 누르려면 먼저 닫아야 한다.
Future<void> _closeCart(WidgetTester t) async {
  await t.tap(find.byType(BackButton));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(initPmartFormatting);

  late MockCartRepository cart;
  // 최소주문 막힘은 cart_min_order_test 에서 본다 — 여기는 장바구니 쪽 최소 금액을 끈다.
  setUp(
    () => cart = MockCartRepository(latency: Duration.zero, minOrderAmount: 0),
  );

  testWidgets('장바구니는 서버 합계를 그대로 보인다', (t) async {
    await t.pumpWidget(testApp(const [], cart: cart));
    await _openCartTab(t);

    expect(find.byKey(const ValueKey('cart-line-ci-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('cart-line-ci-2')), findsOneWidget);
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-total'))).data,
      '9,920원',
    );
    // 품목 줄은 "개당 단가"가 아니라 담은 수량만큼의 금액(단가 2,980 × 2개).
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-amount-ci-1'))).data,
      '5,960원',
    );
    expect(find.textContaining('개당'), findsNothing);
  });

  testWidgets('수량을 바꿔 배달팁을 다시 묻는 동안 수령방법 카드는 그대로(진행 줄만), 끝나면 새 값', (t) async {
    final checkout = MockCheckoutRepository(
      latency: const Duration(milliseconds: 400),
      now: () => DateTime.utc(2026, 10, 24, 3),
    );
    // 수량 버튼과 수령방법이 한 화면에 보이게 크게
    t.view
      ..physicalSize = const Size(800, 3000)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(testApp(const [], cart: cart, checkout: checkout));
    await t.pumpAndSettle();
    // 수령방법은 회원만
    await t.tap(find.text('마이페이지').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('my-login')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('login-kakao')));
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    await _openCartTab(t);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    final cards = find.byType(DeliveryOptionCard);
    final before = cards.evaluate().length;
    expect(before, greaterThan(0));
    await t.tap(find.byKey(const ValueKey('cart-inc-ci-1')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    // 다시 묻는 중 — 카드는 남고 진행 줄만
    expect(
      find.byKey(const ValueKey('cart-receive-reloading')),
      findsOneWidget,
    );
    expect(cards.evaluate().length, before);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('cart-receive-reloading')), findsNothing);
    expect(cards.evaluate().length, before);
  });
  testWidgets('조회 실패는 빈 장바구니가 아니라 오류로 보인다', (t) async {
    await t.pumpWidget(testApp(const [], cart: _CartDown()));
    await _openCartTab(t);

    expect(find.byKey(const ValueKey('cart-empty')), findsNothing);
    expect(find.text('화면을 불러오지 못했어요'), findsOneWidget);
  });

  testWidgets(
    '수량 +는 1회 최대(상품 정보 purchaseLimitUnits)에 닿으면 막힌다 — 올렸다가 서버 거절로 되돌아가지 않게(사용자 2026-12-02)',
    (t) async {
      await t.pumpWidget(testApp(const [], cart: cart));
      await _openCartTab(t);
      // ci-1 = E-00000001(P-0001, 낱개) 2개, 상품 한도 낱개 10 → 8번 더 누르면 10, 그다음은 막힘
      for (var i = 0; i < 8; i++) {
        await t.tap(find.byKey(const ValueKey('cart-inc-ci-1')));
        await t.pump();
      }
      expect(
        t.widget<Text>(find.byKey(const ValueKey('cart-qty-ci-1'))).data,
        contains('10'),
      );
      expect(
        t
            .widget<IconButton>(find.byKey(const ValueKey('cart-inc-ci-1')))
            .onPressed,
        isNull,
      );
      await t.pumpAndSettle();
      expect(cart.changes.whereType<SetQuantity>().last.quantity, 10);
      expect(find.textContaining('까지 담을 수 있어요'), findsNothing); // 거절 안내 없음
    },
  );

  testWidgets('수량 +는 서버 반영 뒤에만 숫자가 바뀐다', (t) async {
    await t.pumpWidget(testApp(const [], cart: cart));
    await _openCartTab(t);

    await t.tap(find.byKey(const ValueKey('cart-inc-ci-1')));
    await t.pumpAndSettle();

    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-qty-ci-1'))).data,
      '3',
    );
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-amount-ci-1'))).data,
      '8,940원',
    );
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-total'))).data,
      '12,900원',
    );
  });

  testWidgets('연속으로 누른 수량 ± 는 모아서 최종 수량 한 번만 보낸다', (t) async {
    await t.pumpWidget(
      testApp(
        const [],
        cart: cart,
        stepperDelay: const Duration(milliseconds: 300),
      ),
    );
    await _openCartTab(t);
    final sent = cart.changes.length;

    // 2개 → + + + - = 4개. 기다리는 동안은 목표 수량을 바로 보이되 서버에는 아직 안 보냈다.
    for (final key in [
      'cart-inc-ci-1',
      'cart-inc-ci-1',
      'cart-inc-ci-1',
      'cart-dec-ci-1',
    ]) {
      await t.tap(find.byKey(ValueKey(key)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-qty-ci-1'))).data,
      '4',
    );
    expect(cart.changes.length, sent);

    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    expect(cart.changes.length, sent + 1);
    expect(
      cart.changes.last,
      isA<SetQuantity>().having((c) => c.quantity, 'quantity', 4),
    );
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-qty-ci-1'))).data,
      '4',
    );
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-amount-ci-1'))).data,
      '11,920원',
    );
  });

  testWidgets('변경 응답에 장바구니가 오면(BR-43) 그걸로 끝낸다 — 합계까지 바로, 다시 읽지 않는다', (t) async {
    cart.getLatency = const Duration(milliseconds: 500);
    await t.pumpWidget(testApp(const [], cart: cart));
    await _openCartTab(t);
    final gets = cart.gets;

    await t.tap(find.byKey(const ValueKey('cart-inc-ci-1')));
    await t.pump(const Duration(milliseconds: 50));

    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-qty-ci-1'))).data,
      '3',
    );
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-total'))).data,
      '12,900원',
    );
    await t.pumpAndSettle();
    expect(cart.gets, gets);
  });

  testWidgets('변경 응답에 장바구니가 없는 옛 서버면 응답 버전으로 바로 반영하고, 합계는 뒤에서 다시 읽어 채운다', (
    t,
  ) async {
    cart
      ..omitCartInResult = true
      ..getLatency = const Duration(milliseconds: 500);
    await t.pumpWidget(testApp(const [], cart: cart));
    await _openCartTab(t);
    final gets = cart.gets;

    await t.tap(find.byKey(const ValueKey('cart-inc-ci-1')));
    await t.pump(const Duration(milliseconds: 50));

    // 변경 응답(APPLIED)만으로 수량·줄 금액이 바뀌고 다른 변경도 바로 할 수 있다. 합계는 아직 "확인 중".
    final qty = t.widget<Text>(find.byKey(const ValueKey('cart-qty-ci-1')));
    expect(qty.data, '3');
    expect(qty.style?.color, isNull);
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-amount-ci-1'))).data,
      '8,940원',
    );
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-total'))).data,
      '합계 확인 중',
    );
    expect(
      t
          .widget<IconButton>(find.byKey(const ValueKey('cart-inc-ci-2')))
          .onPressed,
      isNotNull,
    );

    await t.pump(const Duration(milliseconds: 600));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-total'))).data,
      '12,900원',
    );
    expect(cart.gets, gets + 1);
  });

  testWidgets('가용 불명은 이유를 나눠 보인다 — 재고 원천 장애 / 배송지 미정', (t) async {
    cart.inventoryDown = true;
    await t.pumpWidget(testApp(const [], cart: cart));
    await _openCartTab(t);
    expect(find.text('재고 정보를 받지 못했어요. 결제할 때 다시 확인해요'), findsNWidgets(2));
    expect(find.text('판매 상태를 확인하는 중이에요'), findsNothing);
    // 재고를 몰라도 판매 중이면 수량은 바꿀 수 있다(결제 때 다시 잡는다).
    expect(
      t
          .widget<IconButton>(find.byKey(const ValueKey('cart-inc-ci-1')))
          .onPressed,
      isNotNull,
    );

    final noMfc = MockCartRepository(latency: Duration.zero)..noMfc = true;
    // 새 앱으로(앞 앱의 장바구니 화면이 남지 않게)
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(testApp(const [], cart: noMfc));
    await _openCartTab(t);
    expect(find.text('배송지를 정하면 재고를 확인해요'), findsNWidgets(2));
  });

  testWidgets('선택된 채 품절된 품목은 열자마자 선택에서 빠지고(삭제 아님) 안내가 뜬다', (t) async {
    cart.seedLine('E-00000004', 1); // 일시품절 상품(P-0004)이 선택된 채 담겨 있다
    // 세 줄이 한 화면에 다 그려지게 세로를 늘린다(목록 머리·안내 줄이 자리를 차지한다).
    t.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(testApp(const [], cart: cart));
    await _openCartTab(t);

    final box = find.byKey(const ValueKey('cart-select-ci-3'));
    await t.ensureVisible(box);
    // 서버에 선택 해제를 보내 확정된 결과로 그린다. 품목은 남아 있고 다시 고를 수 없다.
    expect(t.widget<Checkbox>(box).value, isFalse);
    expect(t.widget<Checkbox>(box).onChanged, isNull);
    // 품절 줄의 칸은 회색으로 칠하고, 판매 중인 줄은 기본 모양.
    expect(t.widget<Checkbox>(box).fillColor, isNotNull);
    expect(
      t
          .widget<Checkbox>(find.byKey(const ValueKey('cart-select-ci-1')))
          .fillColor,
      isNull,
    );
    expect(find.byKey(const ValueKey('cart-line-ci-3')), findsOneWidget);
    expect(find.text('살 수 없는 상품 1개를 선택에서 뺐어요'), findsOneWidget);
    expect(find.text('장바구니에는 그대로 담겨 있어요'), findsOneWidget);
    // 판매 중인 다른 품목의 선택은 건드리지 않는다.
    expect(
      t.widget<Checkbox>(find.byKey(const ValueKey('cart-select-ci-1'))).value,
      isTrue,
    );
    // ✕ 로 닫는다.
    await t.tap(find.byKey(const ValueKey('cart-notice-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('cart-notice')), findsNothing);
  });

  testWidgets('✕ 는 삭제를 확인한다', (t) async {
    await t.pumpWidget(testApp(const [], cart: cart));
    await _openCartTab(t);

    // 둘째 줄의 버튼은 낮은 시험 화면(600)에서 합계 영역에 가릴 수 있어 먼저 보이게 한다.
    await t.ensureVisible(find.byKey(const ValueKey('cart-remove-ci-2')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('cart-remove-ci-2')));
    await t.pumpAndSettle();
    expect(find.text('상품을 뺄까요?'), findsOneWidget);

    await t.tap(find.text('취소'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('cart-line-ci-2')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('cart-remove-ci-2')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('cart-remove-confirm')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('cart-line-ci-2')), findsNothing);
  });

  testWidgets('결과 불명이면 확인 중 띠가 뜨고 변경 버튼이 막힌다', (t) async {
    cart
      ..loseNextResponse = true
      ..lookupFailures = 100;
    await t.pumpWidget(
      testApp(cart: cart, [
        cartResolvePolicyProvider.overrideWithValue((
          interval: Duration.zero,
          attempts: 2,
        )),
      ]),
    );
    await _openCartTab(t);

    await t.tap(find.byKey(const ValueKey('cart-inc-ci-1')));
    // 확인 중에는 진행 표시가 계속 돌아서 pumpAndSettle 을 쓰지 않는다.
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 10));
    }

    expect(find.byKey(const ValueKey('cart-change-unknown')), findsOneWidget);
    final inc = t.widget<IconButton>(
      find.byKey(const ValueKey('cart-inc-ci-2')),
    );
    expect(inc.onPressed, isNull);

    cart.lookupFailures = 0;
    await t.tap(find.byKey(const ValueKey('cart-check-again')));
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey('cart-change-unknown')), findsNothing);
    expect(
      t.widget<Text>(find.byKey(const ValueKey('cart-qty-ci-1'))).data,
      '3',
    );
  });

  testWidgets('상세에서 담으면 장바구니에 반영된다', (t) async {
    await t.pumpWidget(testApp(const [], cart: cart));
    await t.pumpAndSettle();
    await tapTile(t, 'P-0002');
    // 상세 아래 [구매하기] → 옵션·수량 시트(사용자 레퍼런스 2026-11-25).
    await t.tap(find.byKey(const ValueKey('product-buy')));
    await t.pumpAndSettle();

    // 레퍼런스 7-3 시트: 옵션 줄 수량 칸(0 부터) → [N개 담기]. 담으면 시트를 닫고 알린다.
    expect(find.text('상품을 선택해 주세요'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('add-inc-E-00000002')));
    await t.pump();
    expect(find.text('1개 담기'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('add-to-cart')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('buy-sheet')), findsNothing);
    expect(find.text('장바구니에 담았어요'), findsOneWidget);
  });

  testWidgets('이미 담긴 상품을 상세에서 담으면 담긴 수량에 더한다', (t) async {
    await t.pumpWidget(testApp(const [], cart: cart));
    await t.pumpAndSettle();
    await tapTile(t, 'P-0001'); // E-00000001 은 2개 담겨 있다
    await t.tap(find.byKey(const ValueKey('product-buy')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('add-inc-E-00000001')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('add-to-cart')));
    await t.pumpAndSettle();

    final change = cart.changes.single as SetQuantity;
    expect(change.cartItemId, 'ci-1');
    expect(change.quantity, 3); // 1개로 바꾸지 않고 2 + 1
  });

  testWidgets('장바구니가 품절로 확정한 상품은 카드·상세도 품절, 담기를 열지 않는다(BR-114)', (t) async {
    await t.pumpWidget(
      testApp([
        cartSoldOutSkusProvider.overrideWithValue({'E-00000002'}),
      ], cart: cart),
    );
    await t.pumpAndSettle();
    await tapTile(t, 'P-0002');

    expect(
      find.byKey(const ValueKey('product-sold-out-cover')),
      findsOneWidget,
    );
    final buy = find.byKey(const ValueKey('product-buy'));
    expect(t.widget<FilledButton>(buy).onPressed, isNull);
    await t.tap(buy);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('buy-sheet')), findsNothing);
    expect(find.text('장바구니에 담았어요'), findsNothing);
    expect(cart.changes, isEmpty);
  });

  testWidgets('구매 시트: "최대 10개 구매 가능(1회당)"(BR-101) — 합이 상한이면 + 가 막힌다', (
    t,
  ) async {
    await t.pumpWidget(testApp(const [], cart: cart));
    await t.pumpAndSettle();
    await tapTile(t, 'P-0001');
    await t.tap(find.byKey(const ValueKey('product-buy')));
    await t.pumpAndSettle();

    expect(find.text('최대 10개 구매 가능(1회당)'), findsWidgets);
    // 묶음 옵션은 이 옵션으로 담을 수 있는 수로(사용자 2026-12-02 — "최대 10개"인데 묶음은 5개에서 막혔다)
    expect(find.text('최대 5개 구매 가능(1회당 · 낱개 10개 기준)'), findsOneWidget);
    expect(find.byKey(const ValueKey('buy-sheet-limit-reached')), findsNothing);
    // 장바구니에 이미 낱개 2(E-00000001 2개) — 장바구니 합으로 본다(사용자 2026-12-02 곤드레나물밥: 담긴 1 + 고른 2 가
    // 한도를 넘어 서버가 통째로 거절했다). 2개 묶음 4개(낱개 8) + 장바구니 2 = 10 → 더는 못 더한다.
    for (var i = 0; i < 4; i++) {
      await t.tap(find.byKey(const ValueKey('add-inc-B-00000011')));
      await t.pump();
    }
    for (var i = 0; i < 3; i++) {
      await t.tap(find.byKey(const ValueKey('add-inc-E-00000001')));
      await t.pump();
    }
    expect(find.text('4개 담기'), findsOneWidget);
    expect(
      t.widget<InkWell>(find.byKey(const ValueKey('add-inc-E-00000001'))).onTap,
      isNull,
    );
    final inc = t.widget<InkWell>(
      find.byKey(const ValueKey('add-inc-B-00000011')),
    );
    expect(inc.onTap, isNull);
    // 막힌 까닭을 말한다(재고 없음과 헷갈리지 않게)
    expect(
      find.byKey(const ValueKey('buy-sheet-limit-reached')),
      findsOneWidget,
    );
    expect(find.text('한 번에 담을 수 있는 최대 수량이에요'), findsOneWidget);
  });

  test('담을 수량: 장바구니 + 고른 수량이 1회 최대를 넘으면 넘지 않는 만큼만(곤드레나물밥 4개입·한도 10)', () {
    // 장바구니 1팩(낱개 4) + 2팩 더 → 12 > 10 → 1팩만 더해 2팩(사용자 2026-12-02 "2개로 반영되게")
    expect(
      addableQuantity(wanted: 2, limitUnits: 10, cartUnits: 4, unitsPerSku: 4),
      1,
    );
    expect(
      addableQuantity(wanted: 1, limitUnits: 10, cartUnits: 4, unitsPerSku: 4),
      1,
    );
    expect(
      addableQuantity(wanted: 1, limitUnits: 10, cartUnits: 8, unitsPerSku: 4),
      0,
      reason: '이미 2팩이면 더 못 담는다',
    );
    expect(
      addableQuantity(wanted: 5, limitUnits: null, cartUnits: 99),
      5,
      reason: '한도 미설정이면 앱이 막지 않는다(서버가 판정)',
    );
  });

  group('1+1·2+1 줄(레퍼런스): 한 세트를 1개로 센다', () {
    String text(WidgetTester t, String key) {
      final w = t.widget<Text>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(Text),
          matchRoot: true,
        ),
      );
      return w.data ?? w.textSpan!.toPlainText();
    }

    testWidgets(
      '[2+1] 이름 · 합계, 빨간 33%, "2+1", 세트 값과 취소선 정가, 수량 1 — + 는 유상 2개씩',
      (t) async {
        await t.pumpWidget(testApp(const [], cart: cart));
        await _openCartTab(t);
        // 시드 ci-2 = 감자칩 2+1 유상 2개(한 세트), 단가 1,980.
        expect(text(t, 'cart-name-ci-2'), '[2+1] 감자칩 오리지널 110g');
        expect(text(t, 'cart-amount-ci-2'), '3,960원');
        expect(text(t, 'cart-rate-ci-2'), '33%');
        expect(text(t, 'cart-option-ci-2'), '2+1');
        expect(text(t, 'cart-price-ci-2'), '33% 3,960원 5,940원');
        expect(text(t, 'cart-qty-ci-2'), '1');
        expect(find.textContaining('무료 1개'), findsNothing);

        final inc = find.byKey(const ValueKey('cart-inc-ci-2'));
        await t.ensureVisible(inc);
        await t.pumpAndSettle();
        await t.tap(inc);
        await t.pumpAndSettle();
        expect(cart.changes.whereType<SetQuantity>().last.quantity, 4);
        expect(text(t, 'cart-qty-ci-2'), '2');
        // 합계만 늘고, 아래 줄은 한 세트 값 그대로.
        expect(text(t, 'cart-amount-ci-2'), '7,920원');
        expect(text(t, 'cart-price-ci-2'), '33% 3,960원 5,940원');
      },
    );

    testWidgets('남은 3개면 1+1 은 한 세트뿐 — 품절 임박, + 막힘', (t) async {
      final few = MockCartRepository(
        latency: Duration.zero,
        minOrderAmount: 0,
        seeded: false,
      )..seedLine('E-00000003', 1);
      await t.pumpWidget(testApp(const [], cart: few));
      await _openCartTab(t);
      expect(text(t, 'cart-name-ci-1'), startsWith('[1+1] '));
      expect(text(t, 'cart-rate-ci-1'), '50%');
      expect(text(t, 'cart-hurry-ci-1'), '품절 임박! 얼른 구매해주세요.');
      expect(
        t
            .widget<IconButton>(find.byKey(const ValueKey('cart-inc-ci-1')))
            .onPressed,
        isNull,
      );
    });

    testWidgets('세트가 안 맞는 예전 수량(2+1 을 1개)은 낱개로 보이고 + 로 한 세트가 된다', (t) async {
      final old = MockCartRepository(
        latency: Duration.zero,
        minOrderAmount: 0,
        seeded: false,
      )..seedLine('E-00000005', 1);
      await t.pumpWidget(testApp(const [], cart: old));
      await _openCartTab(t);
      expect(text(t, 'cart-name-ci-1'), '감자칩 오리지널 110g');
      expect(text(t, 'cart-amount-ci-1'), '1,980원');
      expect(text(t, 'cart-offer-ci-1'), '2+1 · 2개 사면 1개 더');
      await t.tap(find.byKey(const ValueKey('cart-inc-ci-1')));
      await t.pumpAndSettle();
      expect(old.changes.whereType<SetQuantity>().last.quantity, 2);
      expect(text(t, 'cart-name-ci-1'), '[2+1] 감자칩 오리지널 110g');
      expect(text(t, 'cart-qty-ci-1'), '1');
    });
  });

  group('장바구니 구성 보강(레퍼런스 반영 A)', () {
    testWidgets('수량 1이면 - 가 흐리고(막힘) ✕ 로 지운다, 2 이상이면 - 가 눌린다', (t) async {
      await t.pumpWidget(testApp(const [], cart: cart));
      await _openCartTab(t);

      VoidCallback? dec(String id) =>
          t.widget<IconButton>(find.byKey(ValueKey('cart-dec-$id'))).onPressed;
      expect(dec('ci-2'), isNull);
      expect(dec('ci-1'), isNotNull);

      await t.ensureVisible(find.byKey(const ValueKey('cart-remove-ci-2')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('cart-remove-ci-2')));
      await t.pumpAndSettle();
      expect(find.text('상품을 뺄까요?'), findsOneWidget);
    });

    testWidgets('주문 버튼 안에 고를 수 있는 선택 품목 수와 서버 합계', (t) async {
      await t.pumpWidget(testApp(const [], cart: cart));
      await _openCartTab(t);

      expect(
        t.widget<Text>(find.byKey(const ValueKey('cart-order-label'))).data,
        '주문하기',
      );
      expect(
        t.widget<Text>(find.byKey(const ValueKey('cart-total'))).data,
        '9,920원',
      );
      expect(find.byKey(const ValueKey('cart-order-count')), findsOneWidget);
      // 머리에는 "전체 선택"만(보관 기한은 적지 않는다 — 레퍼런스).
      expect(find.textContaining('보관돼요'), findsNothing);
    });

    testWidgets('선택 삭제는 선택 품목을 하나씩 서버에 지운다', (t) async {
      await t.pumpWidget(testApp(const [], cart: cart));
      await _openCartTab(t);
      final sent = cart.changes.length;

      await t.tap(find.byKey(const ValueKey('cart-remove-selected')));
      await t.pumpAndSettle();
      expect(find.text('선택한 상품 2개를 뺄까요?'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('cart-remove-selected-confirm')));
      await t.pumpAndSettle();

      final sentNow = cart.changes.sublist(sent);
      expect(sentNow, hasLength(2));
      expect(sentNow, everyElement(isA<RemoveItem>()));
      // 주문한 적 없는 고객(여기서는 비회원)은 첫 주문 빈 장바구니(사용자 레퍼런스 2026-11-26):
      // 쿠폰 줄 + "이런 상품은 어때요?" + 큰 카드 넘기기, 아래 주문 막대 없음.
      expect(find.byKey(const ValueKey('cart-empty-first')), findsOneWidget);
      expect(find.textContaining('이런 상품은 어때요?'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('cart-first-card-'),
        ),
        findsWidgets,
      );
      expect(find.byKey(const ValueKey('cart-order')), findsNothing);
    });

    testWidgets('선택 삭제 중 반영되지 않은 결과(버전 충돌)가 나오면 멈추고 안내한다', (t) async {
      await t.pumpWidget(testApp(const [], cart: cart));
      await _openCartTab(t);
      final sent = cart.changes.length;
      cart.bumpVersionElsewhere();

      await t.tap(find.byKey(const ValueKey('cart-remove-selected')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('cart-remove-selected-confirm')));
      await t.pumpAndSettle();

      // 첫 품목이 충돌로 거절되면 나머지는 보내지 않는다. 두 줄 다 남아 있다.
      expect(cart.changes.sublist(sent), hasLength(1));
      expect(find.byKey(const ValueKey('cart-line-ci-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('cart-line-ci-2')), findsOneWidget);
      expect(
        find.text('다른 곳에서 장바구니가 바뀌어 최신 내용으로 다시 불러왔어요. 다시 확인해 주세요.'),
        findsOneWidget,
      );
    });

    testWidgets('선택 품목이 없으면 선택 삭제·주문을 누를 수 없다', (t) async {
      await t.pumpWidget(testApp(const [], cart: cart));
      await _openCartTab(t);
      for (final id in ['ci-1', 'ci-2']) {
        // 둘째 줄은 낮은 시험 화면에서 합계 영역에 가릴 수 있어 먼저 보이게 한다.
        await t.ensureVisible(find.byKey(ValueKey('cart-select-$id')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(ValueKey('cart-select-$id')));
        await t.pumpAndSettle();
      }
      expect(
        t
            .widget<TextButton>(
              find.byKey(const ValueKey('cart-remove-selected')),
            )
            .onPressed,
        isNull,
      );
      expect(
        t.widget<Text>(find.byKey(const ValueKey('cart-order-label'))).data,
        '주문하기',
      );
    });

    testWidgets('"더 담으러 가기"는 홈으로 간다', (t) async {
      t.view
        ..physicalSize = const Size(800, 1400)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(testApp(const [], cart: cart));
      await _openCartTab(t);

      await t.ensureVisible(find.byKey(const ValueKey('cart-add-more')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('cart-add-more')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('cart-add-more')), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('아래 창에 결제금액·배달팁/봉투값 안내 문구가 없다(사용자 2026-11-21)', (t) async {
      await t.pumpWidget(testApp(const [], cart: cart));
      await _openCartTab(t);
      expect(find.byKey(const ValueKey('cart-fee-info')), findsNothing);
      expect(find.text('결제 금액은 주문서에서 확인해요'), findsNothing);
    });

    testWidgets('회원 결제금액: 봉투값은 정책값 100원, 자세히는 가운데 창(정적 문구)', (t) async {
      await t.pumpWidget(testApp(const [], cart: cart));
      await _openCartTab(t);
      await _closeCart(t);
      await t.tap(find.text('마이페이지').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('my-login')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('login-kakao')));
      await t.pumpAndSettle();
      await _openCartTab(t);
      final bag = find.byKey(const ValueKey('cart-amount-bag'));
      await t.scrollUntilVisible(
        bag,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      expect(t.widget<Text>(bag).data, '100원');
      await t.tap(find.byKey(const ValueKey('cart-fee-detail')).first);
      await t.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('cart-fee-sheet'));
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.textContaining('주문마다 한 번만')),
        findsOneWidget,
      );
    });
    testWidgets('첫 구매 무료배달은 회원·서버 사유 FIRST_PURCHASE 일 때만 "예정"으로 보인다', (
      t,
    ) async {
      final checkout = MockCheckoutRepository(
        latency: Duration.zero,
        now: () => DateTime.utc(2026, 10, 24, 3),
      );
      await t.pumpWidget(testApp(const [], cart: cart, checkout: checkout));
      await _openCartTab(t);
      // 비회원은 묻지 않는다.
      expect(find.byKey(const ValueKey('cart-first-purchase')), findsNothing);

      await _closeCart(t);
      await t.tap(find.text('마이페이지').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('my-login')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('login-kakao')));
      await t.pumpAndSettle();
      await _openCartTab(t);
      // 첫 구매 대상이 아니면 줄이 없다.
      expect(find.byKey(const ValueKey('cart-first-purchase')), findsNothing);

      checkout.firstPurchase = true;
      // 서버 값이 바뀌었다고 가정하고 장바구니를 다시 받는다(합계가 바뀌면 다시 묻는다).
      await t.tap(find.byKey(const ValueKey('cart-inc-ci-1')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('cart-first-purchase')), findsOneWidget);
      expect(find.text('첫 구매 무료배달 예정(결제할 때 확정돼요)'), findsOneWidget);
    });
  });
}
