import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' show Dio;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_core/testing.dart';
import 'package:pmart_ui/pmart_ui.dart';

import 'package:customer_app/features/orders/data/mock_orders_repository.dart';
import 'package:customer_app/features/orders/presentation/order_help_screen.dart';
import 'package:customer_app/features/support/data/inquiries_repository.dart';
import 'package:customer_app/features/support/data/mock_inquiries_repository.dart';
import 'package:customer_app/features/support/domain/inquiry.dart';
import 'package:customer_app/features/support/presentation/inquiry_controller.dart';
import 'package:customer_app/shared/order_status.dart';
import 'package:customer_app/shared/providers.dart' show sourceSystem;

import 'support/app_harness.dart';

/// 오배송 고르기(case 0.39.0 R-16·0.41.0, ADR-0086 — 사용자 2026-12-02 "1번"): 못 받았어요·다른 곳에 왔어요는
/// 배달이 끝난 주문만, 접수되면 문의 상세의 고르기 카드(다시 보내기/취소·환불·기한). 목 모드.
void main() {
  setUpAll(initPmartFormatting);

  ValueKey<String> k(String v) => ValueKey(v);

  Future<void> login(WidgetTester t, MockInquiriesRepository repo) async {
    t.view
      ..physicalSize = const Size(800, 2400)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      testApp([
        inquiriesRepositoryProvider.overrideWithValue(repo),
      ], orders: MockOrdersRepository(latency: Duration.zero)),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('마이페이지').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(k('my-login')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(k('login-kakao')));
    await t.pumpAndSettle();
  }

  Future<void> push(WidgetTester t, String path) async {
    unawaited(GoRouter.of(t.element(find.byType(Scaffold).first)).push(path));
    await t.pumpAndSettle();
  }

  Future<String> seedMisdelivery(MockInquiriesRepository repo) async {
    final d = await repo.create(
      const InquiryDraft(
        category: InquiryCategory.delivery,
        body: '상품을 받지 못했어요',
        orderId: 'order-seed-2',
        deliveryIssue: DeliveryIssue.notReceived,
      ),
      key: IdempotencyKey.generate(),
    );
    return d.summary.inquiryId;
  }

  test('주문 상태 → 신고 종류: 다른 곳에 왔어요·못 받았어요는 배달이 끝난 주문만', () {
    for (final s in [
      OrderStatus.confirmed,
      OrderStatus.preparing,
      OrderStatus.partiallyHandedOver,
      OrderStatus.inDelivery,
    ]) {
      expect(deliveryIssuesFor(s), [DeliveryIssue.delayed], reason: '$s');
    }
    expect(deliveryIssuesFor(OrderStatus.partiallyDelivered), [
      DeliveryIssue.delayed,
      DeliveryIssue.notReceived,
      DeliveryIssue.misdelivered,
    ]);
    expect(deliveryIssuesFor(OrderStatus.completed), [
      DeliveryIssue.notReceived,
      DeliveryIssue.misdelivered,
    ]);
  });

  testWidgets('배달 완료 주문 "다른 곳에 왔어요" → 접수되면 바로 문의 상세의 고르기 카드', (t) async {
    final repo = MockInquiriesRepository(latency: Duration.zero, seed: false);
    await login(t, repo);
    await push(t, '/orders/order-seed-2/help');
    await t.tap(find.byKey(k('order-help-misdelivered')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(k('proof-inquiry')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(k('inq-body')), '옆집에 놓였어요');
    await t.pumpAndSettle();
    await t.tap(find.byKey(k('inq-submit')));
    await t.pumpAndSettle();

    expect(repo.lastDeliveryIssue, DeliveryIssue.misdelivered);
    expect(find.byKey(k('inquiry-misdelivery')), findsOneWidget);
    expect(find.text('어떻게 해 드릴까요?'), findsOneWidget);
    expect(find.byKey(k('mis-reship')), findsOneWidget);
    expect(find.byKey(k('mis-refund')), findsOneWidget);
    expect(
      t.widget<Text>(find.byKey(k('mis-deadline'))).data,
      allOf(contains('까지 고르지 않으면 자동으로 환불돼요'), contains('남은 시간 4시간')),
    );
  });

  testWidgets(
    '같은 주문에 못 받았어요 문의가 열려 있으면 다른 곳에 왔어요도 409 — 안내하고 그 문의로(case 0.43.0)',
    (t) async {
      final repo = MockInquiriesRepository(latency: Duration.zero, seed: false);
      final open = await seedMisdelivery(repo);
      await login(t, repo);
      await push(t, '/orders/order-seed-2/help');
      await t.tap(find.byKey(k('order-help-misdelivered')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(k('proof-inquiry')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(k('inq-body')), '다시 남겨요');
      await t.pumpAndSettle();
      await t.tap(find.byKey(k('inq-submit')));
      await t.pumpAndSettle();

      expect(repo.created, 1, reason: '새 문의는 생기지 않는다');
      expect(find.text('이미 접수한 문의가 있어요. 그 문의에서 이어서 확인해 주세요'), findsOneWidget);
      expect(find.byKey(k('inquiry-misdelivery')), findsOneWidget);
      expect(find.text('상품을 받지 못했어요'), findsWidgets); // 열린 문의 본문
      expect(open, isNotEmpty);
    },
  );

  testWidgets('다시 보내기: 확인 창 → 한 번만 보내고, 서버가 정한 결과만 보인다', (t) async {
    final repo = MockInquiriesRepository(latency: Duration.zero, seed: false);
    final id = await seedMisdelivery(repo);
    await login(t, repo);
    await push(t, '/support/inquiries/$id');

    await t.tap(find.byKey(k('mis-reship')));
    await t.pumpAndSettle();
    expect(find.text('다시 보내 드릴까요?'), findsOneWidget);
    expect(repo.misdeliveryChoices, isEmpty, reason: '확인 전에는 보내지 않는다');
    await t.tap(find.byKey(k('mis-confirm')));
    await t.pumpAndSettle();

    expect(repo.misdeliveryChoices, hasLength(1));
    expect(repo.misdeliveryChoices.single.$2, MisdeliveryResolution.reship);
    expect(t.widget<Text>(find.byKey(k('mis-result'))).data, '다시 보내기를 골랐어요');
    expect(find.byKey(k('mis-reship')), findsNothing);
  });

  testWidgets('이미 골라졌으면(409) 안내 뒤 서버 결과로 다시 그린다', (t) async {
    final repo = MockInquiriesRepository(latency: Duration.zero, seed: false);
    final id = await seedMisdelivery(repo);
    await login(t, repo);
    await push(t, '/support/inquiries/$id');
    repo.autoRefund(id); // 화면을 연 뒤 서버에서 자동 환불됨
    await t.tap(find.byKey(k('mis-refund')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(k('mis-confirm')));
    await t.pumpAndSettle();
    expect(find.text('이미 처리 방법이 정해졌어요. 결과를 다시 불러왔어요'), findsOneWidget);
    expect(
      t.widget<Text>(find.byKey(k('mis-result'))).data,
      '기한이 지나 자동으로 환불했어요',
    );
  });

  testWidgets('기한이 지났는데 아직 결과가 없으면 버튼을 막고 "자동 환불을 처리하고 있어요"', (t) async {
    final repo = MockInquiriesRepository(
      latency: Duration.zero,
      seed: false,
      now: () => DateTime.now().subtract(const Duration(hours: 6)),
    );
    final id = await seedMisdelivery(repo);
    await login(t, repo);
    await push(t, '/support/inquiries/$id');
    expect(
      t.widget<Text>(find.byKey(k('mis-deadline'))).data,
      '기한이 지났어요. 자동 환불을 처리하고 있어요',
    );
    expect(
      t.widget<FilledButton>(find.byKey(k('mis-reship'))).onPressed,
      isNull,
    );
  });

  test('API: 상세 misdelivery 를 읽고, 고르기는 RESHIP·같은 키 헤더로 보낸다', () async {
    final inquiry = {
      'inquiryId': 'inq-1',
      'category': 'DELIVERY',
      'status': 'RECEIVED',
      'version': 1,
      'caseId': 'case-1',
      'body': '못 받았어요',
      'createdAt': '2026-12-02T03:00:00Z',
      'replies': <Object?>[],
      'misdelivery': {
        'caseId': 'case-m',
        'deliveryId': 'dlv-1',
        'state': 'AWAITING_CHOICE',
        'options': ['RESHIP', 'REFUND'],
        'deadlineAt': '2026-12-02T08:00:00Z',
      },
    };
    final adapter = FakeAdapter((o, _) async {
      if (o.method == 'GET') return FakeReply(200, body: inquiry);
      return FakeReply(
        200,
        body: {
          ...inquiry,
          'misdelivery': {
            ...inquiry['misdelivery']! as Map<String, Object?>,
            'state': 'CHOSEN',
            'resolution': 'RESHIP',
            'chosenByType': 'CUSTOMER',
            'chosenAt': '2026-12-02T03:10:00Z',
            'autoResolved': false,
          },
        },
      );
    });
    final Dio dio = createPmartDio(
      baseUrl: 'http://test.invalid/api/v1',
      sourceSystem: sourceSystem,
      tokens: TokenStore(MemoryKeyValueStore()),
      refresher: (_) async => null,
      adapter: adapter,
      delay: (_) async {},
    );
    final repo = ApiInquiriesRepository(dio);
    final got = await repo.get('inq-1');
    expect(got.misdelivery?.awaitingChoice, isTrue);
    expect(got.misdelivery?.deadlineAt, DateTime.utc(2026, 12, 2, 8));
    expect(got.summary.misdeliveryAwaitingUntil, DateTime.utc(2026, 12, 2, 8));

    final key = IdempotencyKey.generate();
    final chosen = await repo.chooseMisdelivery(
      'inq-1',
      MisdeliveryResolution.reship,
      key: key,
    );
    final post = adapter.requests.last;
    expect(post.path, endsWith('/inquiries/inq-1/misdelivery-choices'));
    expect(post.headers['Idempotency-Key'], key.value);
    expect(jsonDecode(post.data as String), {'resolution': 'RESHIP'});
    expect(chosen.misdelivery?.awaitingChoice, isFalse);
    expect(chosen.misdelivery?.resolution, MisdeliveryResolution.reship);
    expect(chosen.misdelivery?.chosenBy, MisdeliveryChooser.customer);
    expect(chosen.summary.misdeliveryAwaitingUntil, isNull);
  });
}
