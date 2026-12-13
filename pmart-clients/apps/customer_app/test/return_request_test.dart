import 'dart:async';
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
import 'package:pmart_ui/pmart_ui.dart' show formatKrw;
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

/// 시험이 풀어 줄 때까지 접수 응답을 붙들어 둔다. 받은 키·본문을 적는다.
final class _GateRepo implements ReturnRequestRepository {
  _GateRepo(this.inner);

  final ReturnRequestRepository inner;
  final keys = <String>[];
  final drafts = <ReturnRequestDraft>[];
  Completer<void> gate = Completer<void>();

  @override
  Future<ReturnEligibility> eligibility(String orderId) =>
      inner.eligibility(orderId);

  @override
  Future<ClaimView> submit(
    ReturnRequestDraft draft, {
    required IdempotencyKey key,
  }) async {
    keys.add(key.value);
    drafts.add(draft);
    await gate.future;
    return inner.submit(draft, key: key);
  }
}

/// 보낼 때마다 차례로 다음 결과를 낸다(null 이면 성공).
final class _ScriptRepo implements ReturnRequestRepository {
  _ScriptRepo(this.results);

  final List<Object?> results;
  final keys = <String>[];
  final drafts = <ReturnRequestDraft>[];

  @override
  Future<ReturnEligibility> eligibility(String orderId) =>
      throw UnimplementedError();

  @override
  Future<ClaimView> submit(
    ReturnRequestDraft draft, {
    required IdempotencyKey key,
  }) async {
    keys.add(key.value);
    drafts.add(draft);
    if (results.removeAt(0) case final Object error) throw error;
    return const ClaimView(
      claimId: 'c-1',
      version: 1,
      orderId: 'o-1',
      type: ClaimType.returnItems,
      state: ClaimState.inProgress,
      lines: [],
      refunds: [],
    );
  }
}

/// 반품·교환 신청(레퍼런스 12, BR-95 목).
void main() {
  setUpAll(initPmartFormatting);
  Finder key(String k) => find.byKey(ValueKey(k));

  late MockReturnRequestRepository mock;
  _FlakyRepo? flaky;
  late _GateRepo gate;

  /// 사진을 어디서 골랐나(카메라·사진첩). [photoDenied] 면 권한 거절.
  final photoSources = <ReviewPhotoSource>[];
  var photoDenied = false;
  setUp(() {
    photoSources.clear();
    photoDenied = false;
  });

  Future<void> openEntry(
    WidgetTester t, {
    bool unavailable = false,
    bool flakySubmit = false,
    bool freshSeed = false,
    bool gated = false,
    Map<String, Duration> receivedAgo = const {},

    /// 이 주문(order-seed-2)에 앞서 끝낸 1개 반품이 받은 배달팁.
    int? earlierReturnFee,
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
          if (earlierReturnFee != null) {
            mock.claims.fileCustomerReturn(
              orderId: 'order-seed-2',
              exchange: false,
              lines: const [(orderLineId: 'ol-3', qty: 1)],
              reason: 'CHANGE_OF_MIND',
              fee: earlierReturnFee,
            );
          }
          if (gated) return gate = _GateRepo(mock);
          if (flakySubmit) return flaky = _FlakyRepo(mock);
          return mock;
        }),
        reviewPhotoPickerProvider.overrideWithValue((source, max) async {
          photoSources.add(source);
          if (photoDenied) throw StateError('denied');
          return [ReviewPhotoFile(name: 'p.png', bytes: _png)];
        }),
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

  bool enabled(WidgetTester t, String k) =>
      t
          .widget<FilledButton>(
            find.descendant(
              of: key(k),
              matching: find.byType(FilledButton),
              matchRoot: true,
            ),
          )
          .onPressed !=
      null;

  bool submitEnabled(WidgetTester t) => enabled(t, 'rr-submit');

  String? stateText(WidgetTester t) => t.widget<Text>(key('claim-state')).data;

  Future<void> tapVisible(WidgetTester t, String k) async {
    await t.ensureVisible(key(k));
    await t.pumpAndSettle();
    await t.tap(key(k));
    await t.pumpAndSettle();
  }

  /// ① 상품 교환을 고르고 [교환 진행하기] → ② 상품 선택.
  Future<void> goExchange(WidgetTester t) async {
    await tapVisible(t, 'rr-go-exchange');
    await tapVisible(t, 'rr-proceed');
  }

  /// ② ol-3 고르고 → ③ 상품 문제(상함) + 상세 이유 + 사진 → ④.
  Future<void> fillFault(WidgetTester t, {String detail = '상해 있었어요'}) async {
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), detail);
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    await t.tap(key('review-photo-gallery'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-next-3');
  }

  testWidgets('① 교환 → ② 상품 → ③ 변심 사유 → ④ 확인·접수하면 처리 내역으로(배달팁은 서버 값)', (
    t,
  ) async {
    await openEntry(t);
    expect(find.text('반품·교환 (1/4)'), findsOneWidget);
    expect(find.text('어떤 처리를 원하세요?'), findsOneWidget);
    // 교환 칸 오른쪽 금액 = 서버 교환비(changeOfMindFee).
    expect(t.widget<Text>(key('rr-entry-right-exchange')).data, '9,000원');
    await goExchange(t);
    expect(find.text('반품·교환 (2/4)'), findsOneWidget);
    expect(enabled(t, 'rr-next-2'), isFalse);

    await tapVisible(t, 'rr-line-ol-3');
    // 받은 2개 모두 고른 채로 시작한다 — 수량 조절은 2개 이상일 때만.
    expect(key('rr-qty-ol-3'), findsOneWidget);
    expect(enabled(t, 'rr-next-2'), isTrue);
    await tapVisible(t, 'rr-next-2');
    expect(find.text('반품·교환 (3/4)'), findsOneWidget);
    expect(enabled(t, 'rr-next-3'), isFalse); // 이유를 아직 고르지 않았다
    await tapVisible(t, 'rr-reason-dislike');
    expect(enabled(t, 'rr-next-3'), isTrue);
    await tapVisible(t, 'rr-next-3');
    expect(find.text('반품·교환 (4/4)'), findsOneWidget);
    expect(t.widget<Text>(key('rr-fee')).data, '9,000원');
    expect(submitEnabled(t), isTrue);

    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(mock.submitted, hasLength(1));
    final d = mock.submitted.single;
    expect(d.type, ReturnRequestType.exchange);
    expect(d.lines.single, (orderLineId: 'ol-3', qty: 2));
    expect(d.reason, ReturnReason.dislike);
    expect(d.redeliveryNote, isNotNull);
    // 변심 교환 = 교환 배달팁 결제 대기(ADR-0087 결정 4) — 반품 배달팁 문구가 아니다.
    expect(stateText(t), '교환 배달팁 결제를 기다리고 있어요');
    expect(find.text('교환 배달팁 결제가 필요해요'), findsOneWidget);
    expect(find.text('반품 배달팁 결제가 필요해요'), findsNothing);
  });

  testWidgets('냉장·냉동 품목은 변심으로 교환할 수 없다(claim 0.21.0) — 상품 문제로는 "상담원 확인" 뒤 진행', (
    t,
  ) async {
    await openEntry(t, freshSeed: true);
    await goExchange(t);
    expect(find.text('상담원 확인'), findsOneWidget);
    expect(find.text('신선보장'), findsOneWidget);
    expect(find.text('교환 제한'), findsOneWidget);
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-reason-dislike');
    expect(enabled(t, 'rr-next-3'), isFalse);
    expect(
      t.widget<Text>(key('rr-problem')).data,
      '단순 변심·실수로는 교환할 수 없는 상품을 골랐어요.',
    );
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상해 있었어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    await t.tap(key('review-photo-gallery'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-next-3');
    expect(t.widget<Text>(key('rr-fee')).data, '무료');
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(mock.submitted.single.reason, ReturnReason.spoiled);
  });

  testWidgets(
    '상품 반품(claim 0.21.0): 일부 4,500원·전체 9,000원(서버 값), 같은 4단계로 RETURN 접수',
    (t) async {
      await openEntry(t);
      expect(t.widget<Text>(key('rr-entry-right-return')).data, '일부 4,500원');
      expect(find.text('전체 9,000원'), findsOneWidget);
      expect(
        find.text('단순 변심이나 주문 실수로 인한 반품·교환은 편도 4,500원의 배달팁 결제가 필요해요'),
        findsOneWidget,
      );
      expect(
        find.text('신선식품, 냉동식품은 상품이나 배달에 문제가 있을 경우에만 반품·교환할 수 있어요'),
        findsOneWidget,
      );
      await tapVisible(t, 'rr-go-return');
      expect(key('rr-not-allowed-return'), findsNothing);
      expect(find.text('반품 진행하기'), findsOneWidget);
      await tapVisible(t, 'rr-proceed');
      expect(find.byType(ReturnRequestFormScreen), findsOneWidget);
      expect(find.text('반품할 상품 선택'), findsOneWidget);
      expect(find.text('어떤 상품을 반품할까요?'), findsOneWidget);

      // 받은 2개 모두 → 남는 것이 없으니 전체 9,000원
      await tapVisible(t, 'rr-line-ol-3');
      await tapVisible(t, 'rr-next-2');
      expect(find.text('왜 반품하시나요?'), findsOneWidget);
      await tapVisible(t, 'rr-reason-dislike');
      await tapVisible(t, 'rr-next-3');
      expect(find.text('반품 방법 선택'), findsOneWidget);
      expect(key('rr-note-redeliver'), findsNothing);
      expect(find.text('반품 배달팁'), findsOneWidget);
      expect(t.widget<Text>(key('rr-fee')).data, '9,000원');

      // 1개만 → 일부 4,500원
      final back = find.byType(BackButton);
      await t.tap(back.first);
      await t.pumpAndSettle();
      await t.tap(back.first);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('수량 줄이기').first);
      await t.pumpAndSettle();
      await tapVisible(t, 'rr-next-2');
      await tapVisible(t, 'rr-next-3');
      expect(t.widget<Text>(key('rr-fee')).data, '4,500원');

      await tapVisible(t, 'rr-submit');
      expect(find.byType(ClaimScreen), findsOneWidget);
      final d = mock.submitted.single;
      expect(d.type, ReturnRequestType.returnItems);
      expect(d.lines.single, (orderLineId: 'ol-3', qty: 1));
      expect(d.redeliveryNote, isNull);
      expect(find.text('반품 배달팁 결제가 필요해요'), findsOneWidget);
    },
  );

  testWidgets('냉장·냉동 반품도 변심은 막는다(claim 0.21.0 — 상품·배달 문제만)', (t) async {
    await openEntry(t, freshSeed: true);
    await tapVisible(t, 'rr-go-return');
    await tapVisible(t, 'rr-proceed');
    expect(find.text('상담원 확인'), findsNothing); // 반품은 바로 회수
    expect(find.text('반품 제한'), findsOneWidget);
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-reason-wrongOrder');
    expect(enabled(t, 'rr-next-3'), isFalse);
    expect(
      t.widget<Text>(key('rr-problem')).data,
      '단순 변심·실수로는 반품할 수 없는 상품을 골랐어요.',
    );
  });

  testWidgets('교환 이유에 "일부 안 왔어요"·"배달완료인데 안 왔어요"는 없다(오배송·누락 문의로)', (t) async {
    await openEntry(t);
    await goExchange(t);
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-group-delivery');
    expect(key('rr-reason-damaged'), findsOneWidget);
    expect(key('rr-reason-partlyMissing'), findsNothing);
    expect(key('rr-reason-notArrived'), findsNothing);
  });

  testWidgets('상품문제 사유는 상세 이유·사진이 있어야 다음으로 간다(무료)', (t) async {
    await openEntry(t);
    await goExchange(t);
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    expect(find.text('필수'), findsOneWidget);
    expect(enabled(t, 'rr-next-3'), isFalse);

    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '뚜껑을 여니 상해 있었어요');
    await t.pumpAndSettle();
    expect(enabled(t, 'rr-next-3'), isFalse); // 사진이 아직 없다
    await tapVisible(t, 'rr-photo-add');
    await t.tap(key('review-photo-gallery'));
    await t.pumpAndSettle();
    expect(key('rr-photo-0'), findsOneWidget);
    expect(enabled(t, 'rr-next-3'), isTrue);
    await tapVisible(t, 'rr-next-3');
    expect(t.widget<Text>(key('rr-fee')).data, '무료');
    expect(submitEnabled(t), isTrue);

    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(mock.submitted.single.photos, hasLength(1));
    expect(mock.submitted.single.type, ReturnRequestType.exchange);
    // 상온·회사 잘못 = 바로 진행(교환비 없음).
    expect(stateText(t), '교환 상품을 준비하고 있어요');
    expect(find.text('교환 상품 1개'), findsOneWidget);
  });

  testWidgets('냉장·냉동 + 상품문제 교환은 상담원 확인 중으로 보인다(ADR-0087 결정 3)', (t) async {
    await openEntry(t, freshSeed: true);
    await goExchange(t);
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-group-delivery');
    await tapVisible(t, 'rr-reason-damaged');
    await t.ensureVisible(key('rr-detail'));
    await t.enterText(key('rr-detail'), '상자가 찌그러져 왔어요');
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-photo-add');
    await t.tap(key('review-photo-gallery'));
    await t.pumpAndSettle();
    await tapVisible(t, 'rr-next-3');
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(stateText(t), '상담원이 확인하고 있어요');
    expect(
      find.text('냉장·냉동 상품이 있어 상담원이 사진과 이유를 확인한 뒤 교환을 진행해요'),
      findsOneWidget,
    );
  });

  testWidgets('뒤로 가기는 앞 단계로(입력 그대로), 상품 단계에서 입력이 있으면 "신청을 취소할까요?"', (t) async {
    await openEntry(t);
    await goExchange(t);
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-reason-dislike');

    // ③ → ② : 묻지 않고 앞 단계로, 고른 품목은 그대로.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('반품·교환 (2/4)'), findsOneWidget);
    expect(find.text('교환 신청을 취소할까요?'), findsNothing);
    expect(enabled(t, 'rr-next-2'), isTrue);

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
    await goExchange(t);
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-reason-wrongOrder');
    await tapVisible(t, 'rr-next-3');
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

  testWidgets('보내는 중에는 뒤로 가기·홈·입력·다시 누르기를 막고, 끝나면 푼다 — 다시 확인은 처음 내용 그대로', (
    t,
  ) async {
    await openEntry(t, gated: true);
    await goExchange(t);
    await fillFault(t);
    await t.ensureVisible(key('rr-submit'));
    await t.pumpAndSettle();
    await t.tap(key('rr-submit'));
    // 진행 표시가 도는 동안은 pumpAndSettle 이 끝나지 않는다.
    await t.pump();
    expect(gate.drafts, hasLength(1));
    expect(submitEnabled(t), isFalse);

    Future<void> stillHere() async {
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('반품·교환 (4/4)'), findsOneWidget);
      expect(find.text('교환 신청을 취소할까요?'), findsNothing);
      expect(gate.drafts, hasLength(1));
    }

    await t.binding.handlePopRoute();
    await stillHere();
    await t.tap(find.byType(BackButton).first);
    await stillHere();
    await t.tap(key('rr-home'));
    await stillHere();
    await t.tap(key('rr-submit'), warnIfMissed: false);
    await stillHere();
    await t.tap(key('rr-note-pickup'), warnIfMissed: false);
    await stillHere();
    expect(key('rr-note-done'), findsNothing);

    // 응답을 잃었다 — 풀리지만 입력은 잠긴 채 [다시 확인]만.
    gate.gate.completeError(const UnknownResultFailure(httpStatus: 504));
    await t.pumpAndSettle();
    expect(find.text('다시 확인'), findsOneWidget);
    expect(submitEnabled(t), isTrue);

    gate.gate = Completer<void>()..complete();
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(gate.keys, hasLength(2));
    expect(gate.keys.toSet(), hasLength(1));
    expect(gate.drafts.last, same(gate.drafts.first));
    expect(mock.submitted, hasLength(1));
  });

  testWidgets('거절되면 잠금이 풀려 앞 단계로 돌아가 고쳐 낼 수 있다', (t) async {
    await openEntry(t, gated: true);
    await goExchange(t);
    await fillFault(t);
    await t.ensureVisible(key('rr-submit'));
    await t.pumpAndSettle();
    await t.tap(key('rr-submit'));
    await t.pump();
    gate.gate.completeError(
      const ProblemFailure(
        Problem(status: 422, code: ClaimProblemCode.photoInvalid),
      ),
    );
    await t.pumpAndSettle();
    expect(key('rr-message'), findsOneWidget);
    expect(submitEnabled(t), isTrue);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('반품·교환 (3/4)'), findsOneWidget);

    gate.gate = Completer<void>()..complete();
    await tapVisible(t, 'rr-next-3');
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(gate.keys.toSet(), hasLength(2)); // 거절 뒤는 새 신청 = 새 키
  });

  test('ReturnRequester: 결과를 모르면 바뀐 내용을 넘겨도 처음 내용·같은 키, 끝나면 새 키', () async {
    ReturnRequestDraft draft(int qty) => ReturnRequestDraft(
      orderId: 'o-1',
      type: ReturnRequestType.returnItems,
      lines: [(orderLineId: 'l-1', qty: qty)],
      reason: ReturnReason.dislike,
    );
    final repo = _ScriptRepo([
      const UnknownResultFailure(httpStatus: 504),
      StateError('예상하지 못한 오류'),
      null,
      const ProblemFailure(
        Problem(status: 422, code: ClaimProblemCode.quantityExceedsAvailable),
      ),
      null,
    ]);
    final requester = ReturnRequester(repo);
    final first = draft(1);
    expect(await requester.submit(first), isA<CommandUnknown<ClaimView>>());
    expect(requester.pending, isTrue);
    expect(await requester.submit(draft(2)), isA<CommandUnknown<ClaimView>>());
    expect(await requester.submit(draft(3)), isA<CommandDone<ClaimView>>());
    expect(requester.pending, isFalse);
    expect(repo.drafts, everyElement(same(first)));
    expect(repo.keys.toSet(), hasLength(1));

    expect(await requester.submit(draft(4)), isA<CommandRejected<ClaimView>>());
    expect(requester.pending, isFalse);
    await requester.submit(draft(5));
    expect(repo.drafts.last.lines.single.qty, 5);
    expect(repo.keys.toSet(), hasLength(3));
  });

  testWidgets('상품 문제로 적은 상세 이유·사진은 변심 사유로 바꿔도 선택 칸에 남아 그대로 보낸다', (t) async {
    await openEntry(t);
    await goExchange(t);
    await fillFault(t);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(key('rr-photo-0'), findsOneWidget);
    await tapVisible(t, 'rr-group-changeOfMind');
    await tapVisible(t, 'rr-reason-dislike');
    expect(key('rr-detail'), findsOneWidget);
    expect(t.widget<Text>(key('rr-detail-badge')).data, '선택');
    await tapVisible(t, 'rr-next-3');
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    final d = mock.submitted.single;
    expect(d.reason, ReturnReason.dislike);
    expect(d.photos, hasLength(1));
    expect(d.detail, isNotNull);
  });

  testWidgets('앞선 일부 반품 뒤: 남은 것을 모두 반품해도 서버가 준 값(4,500원)만', (t) async {
    await openEntry(t, earlierReturnFee: 4500);
    expect(t.widget<Text>(key('rr-entry-right-return')).data, '일부 4,500원');
    expect(find.text('전체 4,500원'), findsOneWidget);
    expect(find.text('전체 9,000원'), findsNothing);
    await tapVisible(t, 'rr-go-return');
    await tapVisible(t, 'rr-proceed');
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-reason-dislike');
    await tapVisible(t, 'rr-next-3');
    expect(t.widget<Text>(key('rr-fee')).data, '4,500원');
    await tapVisible(t, 'rr-submit');
    expect(find.text('반품 배달팁 결제가 필요해요'), findsOneWidget);
    expect(find.text('4,500원 결제하기'), findsOneWidget);
  });

  testWidgets('반품 배달팁 한도를 채운 주문: 0원이 아니라 무료로 보이고 결제를 예고하지 않는다', (t) async {
    await openEntry(t, earlierReturnFee: 9000);
    expect(t.widget<Text>(key('rr-entry-right-return')).data, '무료');
    expect(find.textContaining(RegExp(r'(^|\s)0원')), findsNothing);
    expect(
      find.text('이 주문은 반품 배달팁을 더 내지 않아요. 단순 변심이나 주문 실수로 인한 교환은 배달팁 결제가 필요해요'),
      findsOneWidget,
    );
    await tapVisible(t, 'rr-go-return');
    await tapVisible(t, 'rr-proceed');
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-reason-dislike');
    await tapVisible(t, 'rr-next-3');
    expect(t.widget<Text>(key('rr-fee')).data, '무료');
    expect(find.text('이번 반품은 결제할 배달팁이 없어요.'), findsOneWidget);
    expect(find.text('결제할 금액이 없어요.'), findsOneWidget);
    expect(find.text('배달팁은 신청한 뒤 처리 내역에서 결제해요.'), findsNothing);
    await tapVisible(t, 'rr-submit');
    expect(find.byType(ClaimScreen), findsOneWidget);
    expect(find.text('반품 배달팁 결제가 필요해요'), findsNothing);
    final claim = mock.claims.claims.values.last;
    expect(claim['state'], 'IN_PROGRESS');
    expect(claim['feePayment'], isNull);
  });

  test('반품 배달팁 고르기: 1+1 을 일부만 받아 묶음이 안 되는 나머지가 있으면 전체가 아니라 일부', () {
    ReturnEligibility of({required int delivered, required int requestable}) =>
        ReturnEligibility(
          orderId: 'o-1',
          returnAllowed: true,
          exchangeAllowed: true,
          returnFeePartial: 4500,
          returnFeeFull: 9000,
          lines: [
            ReturnableLine(
              orderLineId: 'l-1',
              title: '1+1 요거트',
              orderedQty: delivered,
              requestableQty: requestable,
              bundleSize: 2,
            ),
          ],
          unavailable: const [],
        );
    // 3개를 받아 2개(한 묶음)만 신청할 수 있다 — 1개가 남으니 일부.
    final odd = of(delivered: 3, requestable: 2);
    expect(odd.fullReturn({'l-1': 2}), isFalse);
    expect(odd.returnFeeFor({'l-1': 2}), 4500);
    final even = of(delivered: 4, requestable: 4);
    expect(even.returnFeeFor({'l-1': 4}), 9000);
    expect(even.returnFeeFor({'l-1': 2}), 4500);
    // 앞서 한 묶음을 반품한 줄도 남은 묶음을 모두 고르면 전체.
    expect(of(delivered: 4, requestable: 2).returnFeeFor({'l-1': 2}), 9000);
  });

  test(
    '목 반품(서버처럼): 줄은 접수 때 승인, 배달팁은 한 주문 합계 9,000원까지, 취소된 반품은 빼고 센다',
    () async {
      final m = MockReturnRequestRepository(
        orders: MockOrdersRepository(latency: Duration.zero),
        claims: MockClaimsRepository(latency: Duration.zero),
        latency: Duration.zero,
      );
      const one = ReturnRequestDraft(
        orderId: 'order-seed-2',
        type: ReturnRequestType.returnItems,
        lines: [(orderLineId: 'ol-3', qty: 1)],
        reason: ReturnReason.dislike,
      );
      final before = await m.eligibility('order-seed-2');
      expect((before.returnFeePartial, before.returnFeeFull), (4500, 9000));

      final first = await m.submit(one, key: IdempotencyKey('k-1'));
      expect(first.state, ClaimState.feePending);
      expect(first.feePayment?.amount, 4500);
      expect(first.lines.single.decision, LineDecision.approved);
      expect(first.lines.single.approvedQty, 1);
      final after = await m.eligibility('order-seed-2');
      expect((after.returnFeePartial, after.returnFeeFull), (4500, 4500));

      final last = await m.submit(one, key: IdempotencyKey('k-2'));
      expect(last.feePayment?.amount, 4500);
      final none = await m.eligibility('order-seed-2');
      expect(none.returnFeeNone, isTrue);

      m.claims.setReturnState(last.claimId, 'CANCELLED');
      final again = await m.eligibility('order-seed-2');
      expect((again.returnFeePartial, again.returnFeeFull), (4500, 4500));
    },
  );

  testWidgets('신청 창구가 없으면(목 저장소 못 고름): 교환 칸에 까닭 + 고객센터 문의로', (t) async {
    await openEntry(t, unavailable: true);
    expect(key('rr-not-allowed-exchange'), findsOneWidget);
    expect(key('rr-proceed'), findsNothing);
    await tapVisible(t, 'rr-go-exchange');
    expect(find.byType(ReturnRequestFormScreen), findsNothing);
    await tapVisible(t, 'rr-inquiry-exchange');
    expect(find.byType(InquiryFormScreen), findsOneWidget);
  });

  testWidgets('2개 중 1개를 이미 반품했으면 남은 1개와 그 금액만 보이고, 수량 조절도 없다', (t) async {
    await openEntry(t, earlierReturnFee: 4500);
    await tapVisible(t, 'rr-go-return');
    await tapVisible(t, 'rr-proceed');
    final left = key('rr-left-ol-3');
    expect(
      find.descendant(of: left, matching: find.text('1개')),
      findsOneWidget,
    );
    expect(find.descendant(of: left, matching: find.text('2개')), findsNothing);
    final line = (await t.runAsync(() => mock.eligibility('order-seed-2')))!
        .lines
        .firstWhere((l) => l.orderLineId == 'ol-3');
    expect(line.orderedQty, 2);
    expect(line.requestableAmount, line.unitPrice);
    expect(
      find.descendant(
        of: left,
        matching: find.text(formatKrw(line.unitPrice!)),
      ),
      findsOneWidget,
    );
    await tapVisible(t, 'rr-line-ol-3');
    expect(key('rr-qty-ol-3'), findsNothing);
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-reason-dislike');
    await tapVisible(t, 'rr-next-3');
    await tapVisible(t, 'rr-submit');
    expect(mock.submitted.single.lines.single.qty, 1);
  });

  test('1+1·2+1 줄: 묶음 수를 1개로 세고, 남은 금액은 낸 금액(줄 순액)을 나눈다', () {
    ReturnableLine line(int left) => ReturnableLine(
      orderLineId: 'l',
      title: '[2+1] 감자칩',
      orderedQty: 6,
      requestableQty: left,
      unitPrice: 1980,
      lineAmount: 7920, // 4개 값(무료 2개)
      bundleSize: 3,
    );
    expect(line(6).shownQty(6), 2);
    expect(line(6).requestableAmount, 7920);
    expect(line(3).shownQty(3), 1);
    expect(line(3).requestableAmount, 3960);
    // 묶음이 안 되는 수는 낱개 그대로.
    expect(line(4).shownQty(4), 4);
  });

  test('목 자격: 2+1 주문 줄은 묶음 3개 단위·낸 금액, 이름에 [2+1]', () async {
    final orders = MockOrdersRepository(latency: Duration.zero);
    final repo = MockReturnRequestRepository(
      orders: orders,
      claims: MockClaimsRepository(latency: Duration.zero),
      latency: Duration.zero,
    );
    final line = (await repo.eligibility('order-seed-5')).lines
        .firstWhere((l) => l.orderLineId == 'ol-21');
    expect(line.bundleSize, 3);
    expect(line.title, '[2+1] 감자칩 오리지널 110g');
    expect(line.requestableQty, 6);
    expect(line.requestableAmount, 7920);
  });

  testWidgets('사진 칸을 누르면 카메라·사진첩을 고르고, 권한이 거절되면 알린다', (t) async {
    await openEntry(t);
    await goExchange(t);
    await tapVisible(t, 'rr-line-ol-3');
    await tapVisible(t, 'rr-next-2');
    await tapVisible(t, 'rr-group-product');
    await tapVisible(t, 'rr-reason-spoiled');
    await tapVisible(t, 'rr-photo-add');
    expect(find.text('카메라로 찍기'), findsOneWidget);
    expect(find.text('사진첩에서 고르기'), findsOneWidget);
    await t.tap(key('review-photo-camera'));
    await t.pumpAndSettle();
    expect(photoSources, [ReviewPhotoSource.camera]);
    expect(key('rr-photo-0'), findsOneWidget);

    photoDenied = true;
    await tapVisible(t, 'rr-photo-add');
    await t.tap(key('review-photo-gallery'));
    await t.pumpAndSettle();
    expect(photoSources.last, ReviewPhotoSource.gallery);
    expect(key('rr-photo-failed'), findsOneWidget);
    expect(key('rr-photo-1'), findsNothing);
  });

  test('목 기한(서버 흉내, claim 0.21.0): 받은 서울 날짜 + 7일 23:59:59.999 — 사유와 관계없이, 냉장·냉동은 변심 불가', () async {
    // 2026-12-11 15:00 서울에 받음(06:00Z) → 12-18 23:59:59.999 서울 = 12-18T14:59:59.999Z.
    final orders = MockOrdersRepository(
      now: () => DateTime.utc(2026, 12, 11, 7),
      latency: Duration.zero,
    );
    final m = MockReturnRequestRepository(
      orders: orders,
      claims: MockClaimsRepository(),
      latency: Duration.zero,
    )..freshProducts.remove('P-0002');
    // 상온: 두 기한이 같다(받은 날 + 7일 그날 끝).
    final ambient = (await m.eligibility('order-seed-2')).lines.single;
    expect(ambient.receivedAt, DateTime.utc(2026, 12, 11, 6));
    expect(ambient.deadlinesSame, isTrue);
    expect(ambient.changeOfMindAllowed, isTrue);
    expect(
      ambient.faultDeadlineAt,
      DateTime.utc(2026, 12, 18, 14, 59, 59, 999),
    );
    // 냉장·냉동: 변심 기한 없음(변심 불가), 상품·배달 문제는 같은 7일.
    m.freshProducts.add('P-0002');
    final fresh = (await m.eligibility('order-seed-2')).lines.single;
    expect(fresh.changeOfMindAllowed, isFalse);
    expect(fresh.changeOfMindDeadlineAt, isNull);
    expect(fresh.faultDeadlineAt, DateTime.utc(2026, 12, 18, 14, 59, 59, 999));
  });

  test('목 접수: 냉장·냉동 변심은 422 FRESH_FAULT_ONLY(서버처럼)', () async {
    final orders = MockOrdersRepository(latency: Duration.zero);
    final m = MockReturnRequestRepository(
      orders: orders,
      claims: MockClaimsRepository(),
      latency: Duration.zero,
    )..freshProducts.add('P-0002');
    await expectLater(
      m.submit(
        const ReturnRequestDraft(
          orderId: 'order-seed-2',
          type: ReturnRequestType.returnItems,
          lines: [(orderLineId: 'ol-3', qty: 1)],
          reason: ReturnReason.dislike,
        ),
        key: IdempotencyKey('k-fresh'),
      ),
      throwsA(
        isA<ProblemFailure>().having(
          (f) => f.problem.code,
          'code',
          ClaimProblemCode.freshFaultOnly,
        ),
      ),
    );
  });

  testWidgets('받은 날 + 7일이 지나면(상온 — 사유와 관계없이) 교환 칸에 까닭(WINDOW_EXPIRED)', (
    t,
  ) async {
    await openEntry(t, receivedAgo: {'ol-3': const Duration(days: 8)});
    expect(key('rr-not-allowed-exchange'), findsOneWidget);
    expect(find.text('모든 상품의 교환 신청 기간이 지나 교환할 수 없어요.'), findsOneWidget);
  });

  testWidgets('진행 중인 교환이 있으면 진입 화면이 그 까닭을 보인다(EXCHANGE_IN_PROGRESS)', (
    t,
  ) async {
    await openEntry(t);
    await goExchange(t);
    await fillFault(t);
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
    await goExchange(t);
    await fillFault(t);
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
    await goExchange(t);
    await fillFault(t);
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
    await goExchange(t);
    await fillFault(t);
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
