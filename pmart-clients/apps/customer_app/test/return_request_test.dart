import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_ui/pmart_ui.dart' show initPmartFormatting;

import 'package:customer_app/features/claims/data/mock_claims_repository.dart';
import 'package:customer_app/features/claims/data/return_request_repository.dart';
import 'package:customer_app/features/claims/domain/claims.dart';
import 'package:customer_app/features/claims/domain/return_request.dart';
import 'package:customer_app/features/claims/presentation/claims_controller.dart';
import 'package:customer_app/features/claims/presentation/claims_screens.dart';
import 'package:customer_app/features/claims/presentation/return_request_controller.dart';
import 'package:customer_app/features/claims/presentation/return_request_screens.dart';
import 'package:customer_app/features/orders/data/mock_orders_repository.dart';
import 'package:customer_app/features/orders/presentation/orders_providers.dart';
import 'package:customer_app/features/reviews/domain/reviews.dart';
import 'package:customer_app/features/reviews/presentation/reviews_controller.dart';
import 'package:customer_app/features/support/presentation/inquiry_screens.dart';

import 'support/app_harness.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// 처음 한 번은 결과를 모르게(타임아웃) 하고, 그 뒤로는 목에 넘긴다. 받은 키를 적는다.
final class _FlakyRepo implements ReturnRequestRepository {
  _FlakyRepo(this.inner);

  final MockReturnRequestRepository inner;
  final keys = <String>[];
  var failFirst = true;

  @override
  Future<ReturnEligibility> eligibility(String orderId) =>
      inner.eligibility(orderId);

  @override
  Future<ClaimView> submit(
    ReturnRequestDraft draft, {
    required IdempotencyKey key,
  }) async {
    keys.add(key.value);
    if (failFirst) {
      failFirst = false;
      throw const UnknownResultFailure(httpStatus: 504);
    }
    return inner.submit(draft, key: key);
  }
}

/// 반품·교환 신청(레퍼런스 12, BR-95 목).
void main() {
  setUpAll(initPmartFormatting);
  Finder key(String k) => find.byKey(ValueKey(k));

  late MockReturnRequestRepository mock;
  _FlakyRepo? flaky;

  Future<void> openEntry(
    WidgetTester t, {
    bool unavailable = false,
    bool flakySubmit = false,
    bool freshSeed = false,
    Map<String, Duration> receivedAgo = const {},
  }) async {
    t.view
      ..physicalSize = const Size(800, 2600)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      testApp([
        returnRequestRepositoryProvider.overrideWith((ref) {
          if (unavailable) return const UnavailableReturnRequestRepository();
          mock = MockReturnRequestRepository(
            orders: ref.watch(ordersRepositoryProvider) as MockOrdersRepository,
            claims: ref.watch(claimsRepositoryProvider) as MockClaimsRepository,
            latency: Duration.zero,
          );
          if (freshSeed) mock.freshProducts.add('P-0002');
          mock.receivedAgoByLine.addAll(receivedAgo);
          if (flakySubmit) return flaky = _FlakyRepo(mock);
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
    await t.tapAt(
      t.getTopLeft(key('order-order-seed-2')) + const Offset(24, 24),
    );
    await t.pumpAndSettle();
    await t.tap(key('order-return-exchange'));
    await t.pumpAndSettle();
  }

  bool submitEnabled(WidgetTester t) =>
      t
          .widget<FilledButton>(
            find.descendant(
              of: key('rr-submit'),
              matching: find.byType(FilledButton),
            ),
          )
          .onPressed !=
      null;

  String? stateText(WidgetTester t) => t.widget<Text>(key('claim-state')).data;

  Future<void> tapVisible(WidgetTester t, String k) async {
    await t.ensureVisible(key(k));
    await t.pumpAndSettle();
    await t.tap(key(k));
    await t.pumpAndSettle();
  }

  testWidgets('어떤 처리 → 교환 → 품목·변심 사유 → 접수하면 처리 내역으로(배달팁은 서버 값)', (t) async {
    await openEntry(t);
    expect(find.text('어떤 처리를 원하세요?'), findsOneWidget);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    expect(find.text('교환 신청'), findsOneWidget);
    expect(submitEnabled(t), isFalse);

    await tapVisible(t, 'rr-line-ol-3');
    // 받은 2개 모두 고른 채로 시작한다 — 수량 조절은 2개 이상일 때만.
    expect(key('rr-qty-ol-3'), findsOneWidget);
    expect(submitEnabled(t), isFalse); // 이유를 아직 고르지 않았다
    await tapVisible(t, 'rr-reason-dislike');
    expect(find.text('배달팁 9,000원'), findsOneWidget);
    expect(submitEnabled(t), isTrue);

    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(mock.submitted, hasLength(1));
    final d = mock.submitted.single;
    expect(d.type, ReturnRequestType.exchange);
    expect(d.lines.single, (orderLineId: 'ol-3', qty: 2));
    expect(d.reason, ReturnReason.dislike);
    expect(d.redeliveryNote, isNotNull);
    // 변심 교환 = 교환 배달팁 결제 대기(ADR-0087 결정 4) — 반품 회수비 문구가 아니다.
    expect(stateText(t), '교환 배달팁 결제를 기다리고 있어요');
    expect(find.text('교환 배달팁 결제가 필요해요'), findsOneWidget);
    expect(find.text('반품 회수비 결제가 필요해요'), findsNothing);
  });

  testWidgets('냉장·냉동 품목도 변심 교환 가능(교환비) — "상담원 확인" 표시, 접수 뒤 심사 중(ADR-0087)', (
    t,
  ) async {
    await openEntry(t, freshSeed: true);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    expect(find.text('상담원 확인'), findsOneWidget);
    expect(find.text('신선보장'), findsOneWidget);
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-reason-dislike');
    expect(find.text('배달팁 9,000원'), findsOneWidget);
    expect(submitEnabled(t), isTrue);
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(mock.submitted, hasLength(1));
  });

  testWidgets('반품은 늘 흐리게 — 고객센터로(BR-95 회신 2026-11-25: 앱 접수는 교환만)', (t) async {
    await openEntry(t);
    expect(key('rr-not-allowed-return'), findsOneWidget);
    expect(find.textContaining('반품(환불)은 고객센터에서'), findsOneWidget);
    expect(key('rr-not-allowed-exchange'), findsNothing);
    await t.tap(key('rr-go-return'));
    await t.pumpAndSettle();
    expect(find.byType(ReturnRequestFormScreen), findsNothing);
    await t.tap(key('rr-inquiry-return'));
    await t.pumpAndSettle();
    expect(find.byType(InquiryFormScreen), findsOneWidget);
  });

  testWidgets('교환 이유에 "일부 안 왔어요"·"배달완료인데 안 왔어요"는 없다(오배송·누락 문의로)', (t) async {
    await openEntry(t);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-group-delivery');
    expect(key('rr-reason-damaged'), findsOneWidget);
    expect(key('rr-reason-partlyMissing'), findsNothing);
    expect(key('rr-reason-notArrived'), findsNothing);
  });

  testWidgets('상품문제 사유는 상세 이유·사진이 있어야 보낼 수 있다(무료)', (t) async {
    await openEntry(t);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    expect(find.text('필수'), findsOneWidget);
    expect(find.text('무료'), findsOneWidget);
    expect(submitEnabled(t), isFalse);

    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '뚜껑을 여니 상해 있었어요');
    await t.pumpAndSettle();
    expect(submitEnabled(t), isFalse); // 사진이 아직 없다
    await tapVisible(t, 'rr-photo-add');
    expect(key('rr-photo-0'), findsOneWidget);
    expect(submitEnabled(t), isTrue);

    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(mock.submitted.single.photos, hasLength(1));
    expect(mock.submitted.single.type, ReturnRequestType.exchange);
    // 상온·회사 잘못 = 바로 진행(교환비 없음).
    expect(stateText(t), '교환 상품을 준비하고 있어요');
    expect(find.text('교환 상품'), findsOneWidget);
  });

  testWidgets('냉장·냉동 + 상품문제 교환은 상담원 확인 중으로 보인다(ADR-0087 결정 3)', (t) async {
    await openEntry(t, freshSeed: true);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-group-delivery');
    await tapVisible(t, 'rr-reason-damaged');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상자가 찌그러져 왔어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(stateText(t), '상담원이 확인하고 있어요');
    expect(
      find.text('냉장·냉동 상품이 있어 상담원이 사진과 이유를 확인한 뒤 교환을 진행해요'),
      findsOneWidget,
    );
  });

  testWidgets('입력하다 뒤로 가면 "신청을 취소할까요?" — 아니요면 남고, 신청 취소면 나간다', (t) async {
    await openEntry(t);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-line-ol-3');

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('교환 신청을 취소할까요?'), findsOneWidget);
    await t.tap(key('rr-leave-no'));
    await t.pumpAndSettle();
    expect(find.byType(ReturnRequestFormScreen), findsOneWidget);

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(key('rr-leave-yes'));
    await t.pumpAndSettle();
    expect(find.byType(ReturnRequestFormScreen), findsNothing);
    expect(find.byType(ReturnExchangeEntryScreen), findsOneWidget);
  });

  testWidgets('결과를 모르면 입력을 잠그고 [다시 확인]은 같은 키로 — 클레임은 하나', (t) async {
    await openEntry(t, flakySubmit: true);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-reason-wrongOrder');
    await tapVisible(t, 'rr-submit');

    expect(find.byType(ClaimScreen), findsNothing);
    expect(key('rr-message'), findsOneWidget);
    expect(find.text('다시 확인'), findsOneWidget);
    expect(
      t
          .widget<AbsorbPointer>(
            find
                .ancestor(
                  of: key('rr-form'),
                  matching: find.byType(AbsorbPointer),
                )
                .first,
          )
          .absorbing,
      isTrue,
    );

    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(flaky!.keys, hasLength(2));
    expect(flaky!.keys.toSet(), hasLength(1));
    expect(mock.submitted, hasLength(1));
  });

  testWidgets('신청 창구가 없으면(목 저장소 못 고름): 두 칸 모두 흐리게 + 고객센터 문의로', (t) async {
    await openEntry(t, unavailable: true);
    expect(key('rr-not-allowed-return'), findsOneWidget);
    expect(key('rr-not-allowed-exchange'), findsOneWidget);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    expect(find.byType(ReturnRequestFormScreen), findsNothing);
    await t.tap(key('rr-inquiry-return'));
    await t.pumpAndSettle();
    expect(find.byType(InquiryFormScreen), findsOneWidget);
  });

  testWidgets('품목마다 서버 교환 기한을 보인다(claim 0.18.0 — 변심·상품·배달 문제)', (t) async {
    await openEntry(t);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    expect(key('rr-deadlines-ol-3'), findsOneWidget);
    expect(key('rr-com-deadline-ol-3'), findsOneWidget);
    expect(key('rr-fault-deadline-ol-3'), findsOneWidget);
    expect(find.textContaining('단순 변심 교환 '), findsOneWidget);
    expect(find.textContaining('상품·배달 문제 교환 '), findsOneWidget);
    expect(key('rr-com-expired-ol-3'), findsNothing);
  });

  testWidgets('변심 기한이 지난 품목은 변심 사유로 고를 수 없다 — 문제 사유로는 고른다', (t) async {
    await openEntry(t, receivedAgo: {'ol-3': const Duration(days: 8)});
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    expect(key('rr-com-expired-ol-3'), findsOneWidget);
    expect(find.text('단순 변심 교환 기간이 지났어요'), findsOneWidget);

    await tapVisible(t, 'rr-reason-dislike');
    await tapVisible(t, 'rr-line-ol-3');
    expect(submitEnabled(t), isFalse); // 고르지 못했다
    expect(mock.submitted, isEmpty);

    // 상품 문제 사유(3개월 기한 안)로는 고를 수 있다.
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await tapVisible(t, 'rr-line-ol-3');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상해 있었어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    expect(submitEnabled(t), isTrue);

    // 고른 뒤 변심 사유로 바꾸면 막고 까닭을 보인다.
    await tapVisible(t, 'rr-group-changeOfMind');
    await tapVisible(t, 'rr-reason-wrongOrder');
    expect(submitEnabled(t), isFalse);
    expect(key('rr-problem'), findsOneWidget);
    expect(t.widget<Text>(key('rr-problem')).data, '단순 변심 교환 기간이 지났어요');
  });

  testWidgets('모든 품목 기한이 지나면 교환 칸을 흐리게 — 까닭(WINDOW_EXPIRED) 문구', (t) async {
    await openEntry(t, receivedAgo: {'ol-3': const Duration(days: 120)});
    expect(key('rr-not-allowed-exchange'), findsOneWidget);
    expect(find.text('모든 상품의 교환 신청 기간이 지났어요. 고객센터로 문의해 주세요.'), findsOneWidget);
  });

  testWidgets('진행 중인 교환이 있으면 진입 화면이 그 까닭을 보인다(EXCHANGE_IN_PROGRESS)', (
    t,
  ) async {
    await openEntry(t);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상해 있었어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);

    final e = (await t.runAsync(() => mock.eligibility('order-seed-2')))!;
    expect(e.exchangeAllowed, isFalse);
    expect(e.notAllowedReason, ExchangeNotAllowedReason.exchangeInProgress);
  });

  testWidgets('교환 상세: 회수 배송 진행을 보이고, 보낸 뒤에도 회수가 센터에 오기 전엔 끝나지 않는다(0.18.0)', (
    t,
  ) async {
    await openEntry(t);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상해 있었어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);

    String? pickupText() => t.widget<Text>(key('claim-pickup-state')).data;
    Future<void> reread() async {
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
    }

    expect(stateText(t), '교환 상품을 준비하고 있어요');
    expect(key('claim-pickup'), findsOneWidget);
    expect(pickupText(), '회수 요청됨');
    expect(key('claim-pickup-steps'), findsOneWidget);

    final claims = mock.claims;
    final id = claims.claims.keys.last;
    claims.setExchangeResult(id, outcome: 'SHIPPED');
    await reread();
    expect(stateText(t), '교환 상품을 보냈어요');

    claims.setPickupState(id, 'PICKED_UP');
    await reread();
    expect(pickupText(), '회수 중');
    expect(stateText(t), '교환 상품을 보냈어요');

    claims.setPickupState(id, 'DELIVERED_TO_STORE');
    await reread();
    expect(pickupText(), '센터 도착');
    expect(stateText(t), '교환이 끝났어요');
  });

  testWidgets('교환 상세: 부분 승인(0.18.0) — 줄의 승인 수량·요청 수량, 승인되면 회수 요청', (t) async {
    await openEntry(t, freshSeed: true);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상해 있었어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    await tapVisible(t, 'rr-submit');
    expect(stateText(t), '상담원이 확인하고 있어요');
    expect(key('claim-pickup'), findsNothing);

    final claims = mock.claims;
    final id = claims.claims.keys.last;
    claims.decideExchange(id, approved: {'ol-3': 1});
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(stateText(t), '교환 상품을 준비하고 있어요');
    expect(
      find.descendant(
        of: key('claim-line-approved-ol-3'),
        matching: find.text('승인 1개'),
      ),
      findsOneWidget,
    );
    expect(find.text('요청 2개'), findsOneWidget);
    expect(t.widget<Text>(key('claim-pickup-state')).data, '회수 요청됨');
  });

  testWidgets('교환 상세: 거절된 줄은 "교환 안 됨" + 서버 거절 사유', (t) async {
    await openEntry(t, freshSeed: true);
    await t.tap(key('rr-go-exchange'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상해 있었어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    await tapVisible(t, 'rr-submit');
    expect(stateText(t), '상담원이 확인하고 있어요');

    final claims = mock.claims;
    final id = claims.claims.keys.last;
    claims.decideExchange(id, rejected: {'ol-3': '사진으로 문제를 확인하지 못했어요'});
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(stateText(t), '교환을 진행할 수 없어요. 고객센터로 문의해 주세요');
    expect(key('claim-line-rejected-ol-3'), findsOneWidget);
    expect(find.text('교환 안 됨'), findsOneWidget);
    expect(find.text('사진으로 문제를 확인하지 못했어요'), findsOneWidget);
    expect(key('claim-pickup'), findsNothing);
  });

  test('변심 사유로 변심 불가(신선) 품목을 고르면 막는다', () {
    const fresh = ReturnableLine(
      orderLineId: 'l1',
      title: '감귤',
      orderedQty: 1,
      requestableQty: 1,
      changeOfMindAllowed: false,
      freshGuarantee: true,
    );
    expect(
      returnDraftProblems(
        picked: [fresh],
        reason: ReturnReason.dislike,
        detail: '',
        photos: 0,
      ),
      [ReturnDraftProblem.changeOfMindRestricted],
    );
    expect(
      returnDraftProblems(
        picked: [fresh],
        reason: ReturnReason.spoiled,
        detail: '상했어요',
        photos: 1,
      ),
      isEmpty,
    );
  });
}
