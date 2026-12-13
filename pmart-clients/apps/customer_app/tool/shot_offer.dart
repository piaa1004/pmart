// 1+1·2+1 상품이 보이는 화면(장바구니 · 상품 상세 · 구매 시트 · 주문내역 · 주문 상세 · 반품 품목)을
// 폰 폭(1080px = 360dp)으로 찍는다 — 레퍼런스 비교용(2026-12-13).
//   flutter test tool/shot_offer.dart --update-goldens --dart-define=SHOT_DIR=<절대 경로>
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_ui/pmart_ui.dart' show initPmartFormatting;

import 'package:customer_app/app.dart';
import 'package:customer_app/features/cart/data/mock_cart_repository.dart';

import '../test/support/app_harness.dart';

const _dir = String.fromEnvironment('SHOT_DIR');

Future<void> _fonts() async {
  final loader = FontLoader('Roboto')
    ..addFont(
      Future.value(
        ByteData.sublistView(
          File('C:/Windows/Fonts/NotoSansKR-VF.ttf').readAsBytesSync(),
        ),
      ),
    );
  await loader.load();
}

void main() {
  setUpAll(initPmartFormatting);
  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('offer', (t) async {
    if (_dir.isEmpty) fail('SHOT_DIR 필요');
    await t.runAsync(_fonts);
    WidgetsApp.debugAllowBannerOverride = false;
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3
      ..padding = const FakeViewPadding(top: 88, bottom: 144)
      ..viewPadding = const FakeViewPadding(top: 88, bottom: 144);
    addTearDown(t.view.reset);
    Future<void> shot(String name) async {
      // 앱 파일 사진(asset)이 그려질 때까지 기다린다.
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)),
      );
      await t.pumpAndSettle();
      await expectLater(
        find.byType(CustomerApp),
        matchesGoldenFile(Uri.file('$_dir/$name.png')),
      );
    }

    final cart =
        MockCartRepository(
            latency: Duration.zero,
            minOrderAmount: 0,
            seeded: false,
          )
          ..seedLine('E-00000005', 2)
          ..seedLine('E-00000003', 1)
          ..seedLine('E-00000002', 1);
    await t.pumpWidget(
      testApp([mockBannerProvider.overrideWithValue(false)], cart: cart),
    );
    await t.pumpAndSettle();
    final router = GoRouter.of(t.element(find.byType(Scaffold).first));
    Future<void> open(String path) async {
      unawaited(router.push(path));
      await t.pumpAndSettle();
    }

    await open('/cart');
    await shot('cart');
    router.pop();
    await t.pumpAndSettle();
    await open('/products/P-0005');
    await shot('detail');
    await t.tap(key('product-buy').last);
    await t.pumpAndSettle();
    await t.tap(key('add-inc-E-00000005'));
    await t.pumpAndSettle();
    await shot('buy-sheet');
    router.pop();
    await t.pumpAndSettle();
    await t.tap(find.byType(BackButton).last);
    await t.pumpAndSettle();
    await t.tap(find.text('마이페이지').last);
    await t.pumpAndSettle();
    await t.tap(key('my-login'));
    await t.pumpAndSettle();
    await t.tap(key('login-kakao'));
    await t.pumpAndSettle();
    unawaited(router.push('/orders'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      key('order-line-ol-21'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await t.pumpAndSettle();
    await shot('orders');
    await open('/orders/order-seed-5');
    await t.scrollUntilVisible(
      key('line-amount-ol-21'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await t.pumpAndSettle();
    await shot('order-detail');
  });
}
