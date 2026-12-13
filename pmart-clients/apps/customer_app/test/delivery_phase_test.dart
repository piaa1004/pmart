import 'dart:async';

import 'package:dio/dio.dart' show DioExceptionType;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart' show initPmartFormatting;

import 'package:customer_app/features/orders/data/mock_orders_repository.dart';
import 'package:customer_app/features/orders/domain/orders.dart';
import 'package:customer_app/features/orders/presentation/orders_providers.dart';
import 'package:customer_app/features/orders/presentation/orders_screens.dart'
    show TrackingScreen;
import 'package:customer_app/features/support/domain/inquiry.dart';
import 'package:customer_app/features/support/presentation/inquiry_screens.dart';
import 'package:customer_app/l10n/gen/app_localizations_ko.dart';
import 'package:customer_app/shared/order_status.dart';

import 'support/app_harness.dart';

/// 사용자 2026-11-21: 배송 단계 문구(레퍼런스 8·10) — 큰 제목 + 한 줄 설명을 배송현황·주문상세·홈 현황판이 같이,
/// 배달이 끝난 주문은 배송현황 대신 안내(10-4), 문의하기에서 라이더의 전달 완료 사진(9-2 3-3).
void main() {
  setUpAll(initPmartFormatting);
  Finder key(String k) => find.byKey(ValueKey(k));
  GoRouter routerOf(WidgetTester t) =>
      GoRouter.of(t.element(find.byType(Scaffold).first));
  final l10n = AppLocalizationsKo();

  group('단계 문구', () {
    DeliveryPhaseText of(
      OrderStatus s, {
      String? mode,
      DeliveryStage? stage,
      String? reserved,
    }) => deliveryPhaseText(
      l10n,
      status: s,
      deliveryMode: mode,
      stage: stage,
      reservedTitle: reserved,
    );

    test('주문 확인 · 예약 · 준비 · 라이더 출발 · 배달 중 · 곧 도착 · 완료 · 취소', () {
      expect(of(OrderStatus.confirmed), (
        title: '주문을 확인했어요',
        subtitle: '곧 주문하신 상품의 준비가 시작돼요.',
      ));
      expect(
        of(
          OrderStatus.confirmed,
          mode: 'SCHEDULED',
          reserved: '11월 22일 (토)\n오전 8:00~9:00 예약',
        ),
        (
          title: '11월 22일 (토)\n오전 8:00~9:00 예약',
          subtitle: '예약시간 변경은 상품준비가 시작되기 전까지 가능해요.',
        ),
      );
      expect(of(OrderStatus.preparing).title, '상품을 준비하고 있어요');
      expect(
        of(OrderStatus.preparing, mode: 'SCHEDULED').title,
        '예약하신 주문을 준비하고 있어요',
      );
      expect(
        of(OrderStatus.preparing, stage: DeliveryStage.toStore).title,
        '라이더님이 배달을 시작했어요',
      );
      expect(of(OrderStatus.inDelivery), (
        title: '배달 중이에요',
        subtitle: '주문하신 주소로 가고 있어요.',
      ));
      expect(of(OrderStatus.inDelivery, stage: DeliveryStage.atCustomer), (
        title: '라이더님이 곧 도착해요!',
        subtitle: '배달을 받을 수 있게 준비해 주세요.',
      ));
      expect(of(OrderStatus.completed).title, '배달이 완료됐어요');
      expect(of(OrderStatus.cancelled), (title: '주문이 취소됐어요', subtitle: null));
    });

    test('일부 전달: 남은 배송이 움직이면 그 단계, 아니면 "일부 상품이 먼저 도착했어요"', () {
      expect(
        of(
          OrderStatus.partiallyDelivered,
          stage: DeliveryStage.toCustomer,
        ).title,
        '배달 중이에요',
      );
      expect(of(OrderStatus.partiallyDelivered).title, '일부 상품이 먼저 도착했어요');
    });

    test('라이더 단계 "끝남"만으로는 배달 완료라고 하지 않는다(서버 확정만)', () {
      expect(
        of(OrderStatus.inDelivery, stage: DeliveryStage.done).title,
        '배달 중이에요',
      );
    });
  });

  Future<void> login(WidgetTester t, MockOrdersRepository orders) async {
    t.view
      ..physicalSize = const Size(800, 2400)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(testApp(const [], orders: orders));
    await t.pumpAndSettle();
    await t.tap(find.text('마이페이지').last);
    await t.pumpAndSettle();
    await t.tap(key('my-login'));
    await t.pumpAndSettle();
    await t.tap(key('login-kakao'));
    await t.pumpAndSettle();
  }

  Future<void> go(WidgetTester t, String location) async {
    unawaited(routerOf(t).push(location));
    await t.pumpAndSettle();
  }

  testWidgets('주문상세 제목이 단계 문구 — 취소된 예약 주문은 예약 시간이 아니라 "주문이 취소됐어요"', (t) async {
    await login(t, MockOrdersRepository(latency: Duration.zero));
    await go(t, '/orders/order-seed-3');
    expect(t.widget<Text>(key('order-headline')).data, '주문이 취소됐어요');
    routerOf(t).pop();
    await t.pumpAndSettle();
    await go(t, '/orders/order-seed-4');
    expect(t.widget<Text>(key('order-headline')).data, endsWith('예약'));
  });

  testWidgets(
    '오배송 다시 보내기 중(주문 COMPLETED + 재발송 출고 lines 비어 있음): "나눠 배달" 문구 없이 [배달 현황] → 재발송 배송(사용자 2026-12-02)',
    (t) async {
      final orders = MockOrdersRepository(latency: Duration.zero);
      final base = orders.orderJson('order-seed-2')!;
      orders.overrides['order-seed-2'] = {
        ...base,
        'shipments': [
          ...(base['shipments']! as List<Object?>),
          {
            'shipmentId': 'sh-3-r1',
            // 목 도착 예상이 TO_CUSTOMER 인 배송 — [받았어요]가 보인다
            'deliveryId': 'dlv-s2',
            'lines': <Object?>[],
            'state': 'IN_DELIVERY',
          },
        ],
      };
      await login(t, orders);
      await go(t, '/orders/order-seed-2');
      expect(find.textContaining('나눠 배달해요'), findsNothing);
      // 맨 위 문구는 "배달이 완료됐어요"가 아니라 다시 보내는 중, 배송 칸 위 제목(사용자 2026-12-02)
      expect(t.widget<Text>(key('order-headline')).data, '재배송 중이에요');
      expect(
        t
            .widget<Text>(
              find.descendant(
                of: key('shipments-title'),
                matching: find.byType(Text),
              ),
            )
            .data,
        '교환·재배송',
      );
      // 다른 배송 칸과 같은 모양 + 한 줄 설명(사용자 2026-12-02 "다른 컴포넌트랑 비슷하게")
      expect(t.widget<Text>(key('reship-state')).data, '배송 중');
      expect(
        t.widget<Text>(key('reship-note')).data,
        '다른 곳에 배달된 상품을 다시 보내 드려요',
      );
      // [받았어요]는 칸 아래 전체 너비 테두리 버튼(사용자 2026-12-02)
      expect(
        find.descendant(
          of: find.byType(OutlinedButton),
          matching: find.text('받았어요'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('receipt-dlv-s2')), findsOneWidget);
      await t.ensureVisible(key('order-track'));
      await t.tap(key('order-track'));
      await t.pumpAndSettle();
      expect(key('track-closed'), findsNothing);
      expect(
        t.widget<TrackingScreen>(find.byType(TrackingScreen)).deliveryId,
        'dlv-s2',
      );
    },
  );

  testWidgets(
    '재배송이 끝나도 교환·재배송 칸은 이력으로 남는다 — [배송 조회]·[받았어요] 없이(사용자 2026-12-02)',
    (t) async {
      final orders = MockOrdersRepository(latency: Duration.zero);
      final base = orders.orderJson('order-seed-2')!;
      orders.overrides['order-seed-2'] = {
        ...base,
        'shipments': [
          ...(base['shipments']! as List<Object?>),
          {
            'shipmentId': 'sh-3-r1',
            'deliveryId': 'dlv-reship-done',
            'lines': <Object?>[],
            'state': 'DELIVERED',
          },
        ],
      };
      await login(t, orders);
      await go(t, '/orders/order-seed-2');
      expect(t.widget<Text>(key('order-headline')).data, '배달이 완료되었어요');
      expect(key('shipment-sh-3-r1'), findsOneWidget);
      expect(key('shipment-sh-3'), findsNothing, reason: '첫 배송 칸은 끝나면 그대로 숨긴다');
      expect(
        t.widget<Text>(key('reship-note')).data,
        '다른 곳에 배달된 상품을 다시 보내 드렸어요',
      );
      expect(key('track-dlv-reship-done'), findsNothing);
      expect(key('receipt-dlv-reship-done'), findsNothing);
      expect(key('order-track'), findsNothing);
    },
  );

  test('재발송 출고는 나눠 배달로 세지 않고, 끝난 배송만 남으면 배달 현황 버튼이 없다', () {
    ShipmentView ship(String id, ShipmentState s, {bool lines = true}) =>
        ShipmentView(
          shipmentId: id,
          deliveryId: 'd-$id',
          state: s,
          lines: lines ? const [(orderLineId: 'ol', qty: 1)] : const [],
        );
    OrderDetail order(List<ShipmentView> s) => OrderDetail(
      orderId: 'o',
      version: 1,
      status: OrderStatus.completed,
      lines: const [],
      shipments: s,
      sources: const [],
    );
    final reshipping = order([
      ship('1', ShipmentState.delivered),
      ship('r', ShipmentState.inDelivery, lines: false),
    ]);
    expect(reshipping.isSplit, isFalse);
    expect(orderDetailActions(reshipping), contains(OrderDetailAction.track));
    final done = order([
      ship('1', ShipmentState.delivered),
      ship('r', ShipmentState.delivered, lines: false),
    ]);
    expect(orderDetailActions(done), isNot(contains(OrderDetailAction.track)));
    final split = order([
      ship('1', ShipmentState.delivered),
      ship('2', ShipmentState.delivered),
    ]);
    expect(split.isSplit, isTrue);
    expect(split.splitCount, 2);
  });

  testWidgets('이미 배달이 끝난 주문의 배송현황 → "주문내역에서 확인해주세요", [확인]은 주문 상세로', (t) async {
    await login(t, MockOrdersRepository(latency: Duration.zero));
    await go(t, '/orders/order-seed-2/tracking');
    expect(key('track-closed'), findsOneWidget);
    expect(find.textContaining('주문내역에서 확인해주세요'), findsOneWidget);
    await t.tap(key('track-closed-ok'));
    await t.pumpAndSettle();
    expect(key('track-closed'), findsNothing);
    expect(key('order-headline'), findsOneWidget);
  });

  group('문의하기 → 전달 완료 사진', () {
    Future<void> openHelp(WidgetTester t, MockOrdersRepository orders) async {
      await login(t, orders);
      await go(t, '/orders/order-seed-2/help');
      await t.tap(key('order-help-misdelivered'));
      await t.pumpAndSettle();
    }

    testWidgets('다른 곳으로 배달 → 배송지·라이더 사진·놓은 곳, [문의 남기기]는 그 신고로', (t) async {
      final orders = MockOrdersRepository(latency: Duration.zero);
      // 배송지 사본이 없는 주문(배포 전) — 현재 주소로 대신하지 않는다.
      orders.overrides['order-seed-2'] = {...orders.orderJson('order-seed-2')!}
        ..remove('shippingAddress');
      await openHelp(t, orders);
      expect(key('delivery-proof'), findsOneWidget);
      expect(find.text('입력한 주소로\n배달이 오지 않았나요?'), findsOneWidget);
      expect(
        find.descendant(
          of: key('proof-address'),
          matching: find.text('배송지 정보 없음'),
        ),
        findsOneWidget,
      );
      expect(key('proof-photo-ph-dlv-s3-1'), findsOneWidget);
      expect(find.text('놓은 곳: 문 앞에 두었어요'), findsOneWidget);

      // 사진을 누르면 크게
      await t.tap(key('proof-photo-ph-dlv-s3-1'));
      await t.pumpAndSettle();
      expect(key('proof-photo-large'), findsOneWidget);
      await t.tap(find.byType(CloseButton).last);
      await t.pumpAndSettle();

      await t.tap(key('proof-inquiry'));
      await t.pumpAndSettle();
      final form = t.widget<InquiryFormScreen>(find.byType(InquiryFormScreen));
      expect(form.args.deliveryIssue, DeliveryIssue.misdelivered);
      expect(form.args.orderId, 'order-seed-2');
    });

    testWidgets('사진 정보를 못 읽으면 "없음"이 아니라 실패 + 다시 시도', (t) async {
      final orders = MockOrdersRepository(latency: Duration.zero)
        ..proofFailures['dlv-s3'] = const NetworkFailure(
          DioExceptionType.connectionError,
        );
      await openHelp(t, orders);
      expect(find.text('사진 정보를 불러오지 못했어요'), findsOneWidget);
      expect(find.text('라이더가 남긴 사진이 없어요'), findsNothing);
      orders.proofFailures.clear();
      await t.tap(find.text('다시 시도'));
      await t.pumpAndSettle();
      expect(key('proof-photo-ph-dlv-s3-1'), findsOneWidget);
    });

    testWidgets('사진이 없으면 그렇다고', (t) async {
      final orders = MockOrdersRepository(latency: Duration.zero)
        ..proofPhotoCount = 0;
      await openHelp(t, orders);
      expect(find.text('라이더가 남긴 사진이 없어요'), findsOneWidget);
    });
  });
}
