// 주문 상세 · 반품·교환 4단계 · 교환 상세(ADR-0087, claim 0.20.0)를 폰 폭(1080px = 360dp)으로 찍는다 — 레퍼런스 비교용(2026-12-11).
//   flutter test tool/shot_exchange.dart --update-goldens --dart-define=SHOT_DIR=<절대 경로>
// 목 저장소(MockReturnRequestRepository·MockClaimsRepository)로 그린다. 상품 사진은 자리표시.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
  // 앱은 폰 기본 글꼴을 쓴다(app.dart). 안드로이드 기본 한글 글꼴(Noto Sans KR)로 대신 그린다 —
  // 맑은 고딕은 글자가 넓고 커서 레퍼런스와 위치·폭을 잴 수 없었다(2026-12-12).
  final loader = FontLoader('Roboto');
  for (final p in ['C:/Windows/Fonts/NotoSansKR-VF.ttf']) {
    loader.addFont(
      Future.value(ByteData.sublistView(File(p).readAsBytesSync())),
    );
  }
  await loader.load();
}

/// 레퍼런스처럼 품목이 여럿이고 못 받은(품절) 품목이 있는 배송 완료 주문 — 비교 캡처용(목 주문을 덮어쓴다).
void _richOrder(MockOrdersRepository orders) {
  if (orders.overrides.containsKey('order-seed-2')) return;
  final base = orders.orderJson('order-seed-2')!;
  Map<String, Object?> line(
    String id,
    String productId,
    String name,
    int price, {
    int delivered = 1,
  }) => {
    'orderLineId': id,
    'productId': productId,
    'sku': 'E-$id',
    'productName': name,
    'unitPrice': price,
    'lineAmount': price,
    'originalQty': 1,
    'deliveredQty': delivered,
    if (delivered == 0) 'cancelledBeforeShipQty': 1,
  };
  final extra = [
    line('ol-31', 'P-0001', '국내산 애호박 1개', 2990),
    line('ol-32', 'P-0005', '친환경 깐알감자 500g', 3190),
    line('ol-33', 'P-0006', '밀양 청홍고추 150g', 5490, delivered: 0),
    line('ol-34', 'P-0007', '더 부드러운 식빵 380g (6개입)', 4090, delivered: 0),
  ];
  orders.overrides['order-seed-2'] = {
    ...base,
    'mfcName': 'P마트 수원광교',
    'lines': [...(base['lines']! as List), ...extra],
    'shipments': [
      {
        'shipmentId': 'sh-3',
        'deliveryId': 'dlv-s3',
        'lines': [
          {'orderLineId': 'ol-3', 'qty': 2},
          {'orderLineId': 'ol-31', 'qty': 1},
          {'orderLineId': 'ol-32', 'qty': 1},
        ],
        'state': 'DELIVERED',
      },
    ],
  };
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
    String? detailShot,
  }) async {
    if (_dir.isEmpty) fail('SHOT_DIR 필요');
    await t.runAsync(_fonts);
    WidgetsApp.debugAllowBannerOverride = false; // 오른쪽 위 DEBUG 띠도 찍지 않는다
    t.view
      // 레퍼런스 폰과 같은 크기(1080×2639px), 상태줄 88px·아래 3버튼 막대 144px(48dp).
      ..physicalSize = const Size(1080, 2639)
      ..devicePixelRatio = 3
      ..padding = const FakeViewPadding(top: 88, bottom: 144)
      ..viewPadding = const FakeViewPadding(top: 88, bottom: 144);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      testApp([
        mockBannerProvider.overrideWithValue(false), // 목 띠 없이 찍는다
        returnRequestRepositoryProvider.overrideWith((ref) {
          final orders =
              ref.watch(ordersRepositoryProvider) as MockOrdersRepository;
          _richOrder(orders);
          mock = MockReturnRequestRepository(
            orders: orders,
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
    // 주문 상세부터 품목 여럿·품절 품목이 보이게(레퍼런스 비교용).
    _richOrder(
      ProviderScope.containerOf(t.element(find.byType(CustomerApp)))
              .read(ordersRepositoryProvider)
          as MockOrdersRepository,
    );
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
    if (detailShot != null) await shot(t, detailShot);
    await t.ensureVisible(key('order-return-exchange'));
    await t.pumpAndSettle();
    await t.tap(key('order-return-exchange'));
    await t.pumpAndSettle();
  }

  Future<void> goExchange(WidgetTester t) async {
    await tapVisible(t, 'rr-go-exchange');
    await tapVisible(t, 'rr-proceed');
  }

  Future<void> fillFault(WidgetTester t) async {
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상해 있었어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    await t.tap(key('review-photo-gallery'));
    await t.pumpAndSettle();
    await t.ensureVisible(key('rr-reason-spoiled'));
    await t.pumpAndSettle();
  }

  testWidgets('0 주문 상세 · 1~4 단계 · 5 교환 상세(회수)', (t) async {
    await openEntry(t, detailShot: 'ex0_order_detail');
    await shot(t, 'ex1_step1');
    await goExchange(t);
    await shot(t, 'ex2_step2');
    await t.scrollUntilVisible(
      key('rr-unavailable-ol-34'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await t.drag(find.byType(Scrollable).last, const Offset(0, -600));
    await t.pumpAndSettle();
    await shot(t, 'ex2c_step2_bottom');
    await tapVisible(t, 'rr-line-ol-3');
    await shot(t, 'ex2b_step2_picked');
    await tapVisible(t, 'rr-next-2');
    await shot(t, 'ex3_step3');
    await fillFault(t);
    await shot(t, 'ex3b_step3_fault_filled');
    await tapVisible(t, 'rr-next-3');
    await shot(t, 'ex4_step4');
    await tapVisible(t, 'rr-note-redeliver');
    await shot(t, 'ex4b_note_sheet');
    await t.tap(key('rr-note-done'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-submit');
    await shot(t, 'ex5_claim_detail');
  });

  testWidgets('6~9 반품 1~4 단계(claim 0.21.0) · 10 냉장 변심 막힘', (t) async {
    await openEntry(t, freshSeed: true);
    await tapVisible(t, 'rr-go-return');
    await shot(t, 'ex6_step1_return');
    await tapVisible(t, 'rr-proceed');
    await shot(t, 'ex7_return_step2');
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-reason-dislike');
    await shot(t, 'ex10_return_fresh_blocked');
    await fillFault(t);
    await shot(t, 'ex8_return_step3');
    await tapVisible(t, 'rr-next-3');
    await shot(t, 'ex9_return_step4');
  });
}
