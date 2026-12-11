// 교환 신청·교환 상세(ADR-0087, claim 0.17.0~0.19.0)를 폰 폭(1080px = 360dp)으로 찍는다 — 빌드 전 사용자 확인용(2026-12-11).
//   flutter test tool/shot_exchange.dart --update-goldens --dart-define=SHOT_DIR=<절대 경로>
// 목 저장소(MockReturnRequestRepository·MockClaimsRepository)로 그린다. 상품 사진은 자리표시.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_ui/pmart_ui.dart' show initPmartFormatting;

import 'package:customer_app/app.dart';
import 'package:customer_app/features/claims/data/mock_claims_repository.dart';
import 'package:customer_app/features/claims/data/return_request_repository.dart';
import 'package:customer_app/features/claims/presentation/claims_controller.dart';
import 'package:customer_app/features/claims/presentation/return_request_controller.dart';
import 'package:customer_app/features/orders/data/mock_orders_repository.dart';
import 'package:customer_app/features/orders/presentation/orders_providers.dart';
import 'package:customer_app/features/reviews/domain/reviews.dart';
import 'package:customer_app/features/reviews/presentation/reviews_controller.dart';

import '../test/support/app_harness.dart';

const _dir = String.fromEnvironment('SHOT_DIR');

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

Future<void> _fonts() async {
  final loader = FontLoader('Roboto');
  for (final p in [
    'C:/Windows/Fonts/malgun.ttf',
    'C:/Windows/Fonts/malgunbd.ttf',
  ]) {
    loader.addFont(
      Future.value(ByteData.sublistView(File(p).readAsBytesSync())),
    );
  }
  await loader.load();
}

void main() {
  setUpAll(initPmartFormatting);
  Finder key(String k) => find.byKey(ValueKey(k));
  late MockReturnRequestRepository mock;

  Future<void> shot(WidgetTester t, String name) => expectLater(
    find.byType(CustomerApp),
    matchesGoldenFile(Uri.file('$_dir/$name.png')),
  );

  Future<void> tapVisible(WidgetTester t, String k) async {
    await t.ensureVisible(key(k));
    await t.pumpAndSettle();
    await t.tap(key(k));
    await t.pumpAndSettle();
  }

  Future<void> openEntry(
    WidgetTester t, {
    bool freshSeed = false,
    Map<String, Duration> receivedAgo = const {},
  }) async {
    if (_dir.isEmpty) fail('SHOT_DIR 필요');
    await t.runAsync(_fonts);
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3
      ..padding = const FakeViewPadding(top: 99, bottom: 48)
      ..viewPadding = const FakeViewPadding(top: 99, bottom: 48);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      testApp([
        returnRequestRepositoryProvider.overrideWith((ref) {
          mock = MockReturnRequestRepository(
            orders: ref.watch(ordersRepositoryProvider) as MockOrdersRepository,
            claims: ref.watch(claimsRepositoryProvider) as MockClaimsRepository,
            latency: Duration.zero,
          );
          if (freshSeed) mock.freshProducts.add('P-0002');
          mock.receivedAgoByLine.addAll(receivedAgo);
          return mock;
        }),
        reviewPhotoPickerProvider.overrideWithValue(
          (_, max) async => [ReviewPhotoFile(name: 'p.png', bytes: _png)],
        ),
      ]),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('마이페이지').last);
    await t.pumpAndSettle();
    await t.tap(key('my-login'));
    await t.pumpAndSettle();
    await t.tap(key('login-kakao'));
    await t.pumpAndSettle();
    await t.tap(key('my-orders'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      key('order-order-seed-2'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await t.pumpAndSettle();
    await t.tapAt(
      t.getTopLeft(key('order-order-seed-2')) + const Offset(24, 24),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(key('order-return-exchange'));
    await t.pumpAndSettle();
    await t.tap(key('order-return-exchange'));
    await t.pumpAndSettle();
  }

  Future<void> fillFault(WidgetTester t) async {
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상해 있었어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
  }

  testWidgets('1 진입 · 2 교환 신청서(기한) · 3 상품 문제 입력 · 4 상세(회수)', (t) async {
    await openEntry(t);
    await shot(t, 'ex1_entry');
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await shot(t, 'ex2_form_deadlines');
    await fillFault(t);
    await t.ensureVisible(key('rr-submit'));
    await t.pumpAndSettle();
    await shot(t, 'ex3_form_fault_filled');
    await tapVisible(t, 'rr-submit');
    await shot(t, 'ex4_detail_pickup');
  });

  testWidgets('5 변심 기한 지난 품목', (t) async {
    await openEntry(t, receivedAgo: {'ol-3': const Duration(days: 8)});
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await shot(t, 'ex5_change_of_mind_expired');
  });

  testWidgets('6 부분 승인 상세', (t) async {
    await openEntry(t, freshSeed: true);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await fillFault(t);
    await tapVisible(t, 'rr-submit');
    await shot(t, 'ex6a_detail_under_review');
    final id = mock.claims.claims.keys.last;
    mock.claims.decideExchange(id, approved: {'ol-3': 1});
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    await shot(t, 'ex6b_detail_partial_approved');
  });
}
