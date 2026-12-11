import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' show DioExceptionType, FormData, RequestOptions;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pmart_api_claim/pmart_api_claim.dart' as api;
import 'package:pmart_core/pmart_core.dart';
import 'package:pmart_core/testing.dart';

import 'package:customer_app/features/claims/data/claims_repository.dart';
import 'package:customer_app/features/claims/data/return_request_repository.dart';
import 'package:customer_app/features/claims/domain/claims.dart';
import 'package:customer_app/features/claims/domain/return_request.dart';
import 'package:customer_app/features/claims/presentation/claims_screens.dart'
    show claimStateText, exchangeNoteText;
import 'package:customer_app/features/claims/presentation/return_request_screens.dart'
    show rrRejectText;
import 'package:customer_app/l10n/gen/app_localizations.dart';
import 'package:customer_app/shared/providers.dart';

/// 고객 앱 교환 접수 실서버 연결(claim 0.17.0, ADR-0087) — 계약 JSON → 앱 값, 사진 먼저 올리기·같은 키 재전송.
void main() {
  late FakeAdapter adapter;

  ApiReturnRequestRepository repo(
    FakeReply Function(RequestOptions o, int index) reply,
  ) {
    adapter = FakeAdapter((o, i) async => reply(o, i));
    return ApiReturnRequestRepository(
      createPmartDio(
        baseUrl: 'http://test.invalid/api/v1',
        sourceSystem: sourceSystem,
        tokens: TokenStore(MemoryKeyValueStore()),
        refresher: (_) async => null,
        adapter: adapter,
        delay: (_) async {},
      ),
    );
  }

  // 계약 ExchangeEligibility 예.
  const eligibilityJson = <String, Object?>{
    'orderId': 'o-1',
    'exchangeAllowed': true,
    'notAllowedReason': null,
    'returnAllowed': false,
    'changeOfMindFee': 9000,
    'lines': [
      {
        'orderLineId': 'ol-1',
        'sku': 'SKU-1',
        'productId': 'P-1',
        'productName': '생수',
        'optionLabel': '2L',
        'imageUrl': 'https://img.invalid/1.jpg',
        'unitPrice': 1000,
        'lineAmount': 3000,
        'handedOverQty': 3,
        'requestableQty': 3,
        'bundleSize': 1,
        'storageType': 'AMBIENT',
        'approvalRequired': false,
      },
      {
        'orderLineId': 'ol-2',
        'sku': 'SKU-2',
        'productName': '우유',
        'handedOverQty': 4,
        'requestableQty': 4,
        'bundleSize': 2,
        'storageType': 'CHILLED',
        'approvalRequired': true,
      },
    ],
    'unavailable': [
      {
        'orderLineId': 'ol-3',
        'sku': 'SKU-3',
        'productName': '감자',
        'qty': 1,
        'reason': 'ALREADY_CLAIMED',
      },
    ],
  };

  const claimJson = <String, Object?>{
    'claimId': 'clm-1',
    'version': 1,
    'orderId': 'o-1',
    'type': 'EXCHANGE',
    'state': 'UNDER_REVIEW',
    'reason': 'DEFECT',
    'channel': 'CUSTOMER_APP',
    'lines': [
      {'orderLineId': 'ol-2', 'requestedQty': 2, 'decision': 'PENDING'},
    ],
    'reshipment': {
      'state': 'NOT_APPLICABLE',
      'approvalRequired': true,
      'pickupNote': '문 앞에 둘게요',
      'redeliveryNote': '벨 눌러주세요',
    },
    'refunds': <Object?>[],
  };

  ReturnRequestDraft draft({
    ReturnRequestType type = ReturnRequestType.exchange,
    ReturnReason reason = ReturnReason.spoiled,
    int photos = 2,
  }) => ReturnRequestDraft(
    orderId: 'o-1',
    type: type,
    lines: const [(orderLineId: 'ol-2', qty: 2)],
    reason: reason,
    detail: '  상해 있었어요 ',
    photos: [
      for (var i = 0; i < photos; i++) Uint8List.fromList([0xFF, 0xD8, i]),
    ],
    pickupNote: '문 앞에 둘게요',
    redeliveryNote: '벨 눌러주세요',
  );

  bool isPhoto(RequestOptions o) => o.uri.path.endsWith('/evidence-photos');

  FakeReply photoReply(RequestOptions o) => FakeReply(
    201,
    body: {
      'photoId': 'ph-${o.headers['Idempotency-Key']}',
      'contentType': 'image/jpeg',
      'sizeBytes': 3,
      'uploadedAt': '2026-12-11T01:00:00Z',
    },
  );

  test(
    '자격: GET /claims/exchange-eligibility → 반품은 늘 false, 승인 필요·묶음·신청 불가·교환비',
    () async {
      final e = await repo(
        (_, _) => const FakeReply(200, body: eligibilityJson),
      ).eligibility('o-1');

      final req = adapter.requests.single;
      expect(req.method, 'GET');
      expect(req.uri.path, '/api/v1/claims/exchange-eligibility');
      expect(req.uri.queryParameters, {'orderId': 'o-1'});

      expect(e.orderId, 'o-1');
      expect(e.returnAllowed, isFalse);
      expect(e.exchangeAllowed, isTrue);
      expect(e.changeOfMindFee, 9000);
      expect(e.pickupAddress, isNull); // 주문 저장소 없음 — 주소를 지어내지 않는다

      final water = e.lines.first;
      expect(water.orderLineId, 'ol-1');
      expect(water.title, '생수 · 2L');
      expect(water.productId, 'P-1');
      expect(water.orderedQty, 3);
      expect(water.requestableQty, 3);
      expect(water.needsAgentApproval, isFalse);
      expect(water.changeOfMindAllowed, isTrue); // 변심 교환도 받는다(결정 4)
      expect(water.bundleSize, 1);

      final milk = e.lines.last;
      expect(milk.title, '우유');
      expect(milk.needsAgentApproval, isTrue);
      expect(milk.bundleSize, 2);
      expect(milk.unitPrice, isNull);

      expect(e.unavailable.single.orderLineId, 'ol-3');
      expect(e.unavailable.single.title, '감자');
      expect(e.unavailable.single.qty, 1);
    },
  );

  test('자격: 교환 불가 주문은 exchangeAllowed false 그대로', () async {
    final e = await repo(
      (_, _) => const FakeReply(
        200,
        body: {
          'orderId': 'o-1',
          'exchangeAllowed': false,
          'notAllowedReason': 'EXCHANGE_IN_PROGRESS',
          'returnAllowed': false,
          'lines': <Object?>[],
          'unavailable': <Object?>[],
        },
      ),
    ).eligibility('o-1');
    expect(e.exchangeAllowed, isFalse);
    expect(e.lines, isEmpty);
    expect(e.changeOfMindFee, isNull);
  });

  test('자격 조회 실패(503)는 빈 자격이 아니라 실패다', () async {
    await expectLater(
      repo(
        (_, _) => const FakeReply.problem(503, {
          'status': 503,
          'code': 'DEPENDENCY_UNAVAILABLE',
        }),
      ).eligibility('o-1'),
      throwsA(isA<PmartFailure>()),
    );
  });

  test(
    '접수: 사진을 한 장씩 먼저 올리고(각자 키) POST /claims EXCHANGE 에 photoId 를 싣는다',
    () async {
      final view = await repo(
        (o, _) =>
            isPhoto(o) ? photoReply(o) : const FakeReply(201, body: claimJson),
      ).submit(draft(), key: IdempotencyKey('k-1'));

      final photos = adapter.requests.where(isPhoto).toList();
      expect(photos, hasLength(2));
      expect(photos.map((p) => p.method), everyElement('POST'));
      expect(photos.map((p) => p.headers['Idempotency-Key']), [
        'k-1-photo-0',
        'k-1-photo-1',
      ]);
      expect(photos.first.data, isA<FormData>());
      // 사진이 모두 올라간 뒤에 접수한다.
      final create = adapter.requests.last;
      expect(create.uri.path, '/api/v1/claims');
      expect(create.method, 'POST');
      expect(create.headers['Idempotency-Key'], 'k-1');
      expect(create.headers['X-Source-System'], sourceSystem);

      final body = jsonDecode(create.data as String) as Map<String, dynamic>;
      expect(body['orderId'], 'o-1');
      expect(body['type'], 'EXCHANGE');
      expect(body['channel'], 'CUSTOMER_APP');
      expect(body['lines'], [
        {'orderLineId': 'ol-2', 'qty': 2},
      ]);
      expect(body['reason'], 'DEFECT');
      expect(body['reasonDetail'], '상해 있었어요');
      expect(body['evidenceRefs'], ['ph-k-1-photo-0', 'ph-k-1-photo-1']);
      expect(body['pickupNote'], '문 앞에 둘게요');
      expect(body['redeliveryNote'], '벨 눌러주세요');
      expect(body['faultCode'], isNull); // 반품 전용

      expect(view.claimId, 'clm-1');
      expect(view.type, ClaimType.exchange);
      expect(view.state, ClaimState.underReview);
      expect(view.reshipment?.approvalRequired, isTrue);
      expect(view.reshipment?.pickupNote, '문 앞에 둘게요');
    },
  );

  test('결과를 모른 접수를 같은 키로 다시 보내면 사진도 같은 키 — 같은 photoId', () async {
    var failClaim = true;
    final r = repo((o, _) {
      if (isPhoto(o)) return photoReply(o);
      if (failClaim) {
        failClaim = false;
        return const FakeReply.transport(DioExceptionType.receiveTimeout);
      }
      return const FakeReply(201, body: claimJson);
    });
    final key = IdempotencyKey('k-9');
    await expectLater(
      r.submit(draft(), key: key),
      throwsA(isA<PmartFailure>()),
    );
    final firstKeys = adapter.requests
        .where(isPhoto)
        .map((p) => p.headers['Idempotency-Key'])
        .toSet();
    await r.submit(draft(), key: key);
    final allKeys = adapter.requests
        .where(isPhoto)
        .map((p) => p.headers['Idempotency-Key'])
        .toSet();
    expect(firstKeys, {'k-9-photo-0', 'k-9-photo-1'});
    expect(allKeys, firstKeys);
    final creates = adapter.requests.where((o) => !isPhoto(o));
    expect(creates.map((o) => o.headers['Idempotency-Key']).toSet(), {'k-9'});
  });

  test('변심 교환은 사진 없이도 보낸다 — CHANGE_OF_MIND, evidenceRefs 없음', () async {
    await repo((o, _) => const FakeReply(201, body: claimJson)).submit(
      draft(reason: ReturnReason.wrongOrder, photos: 0),
      key: IdempotencyKey('k-2'),
    );
    final create = adapter.requests.single;
    final body = jsonDecode(create.data as String) as Map<String, dynamic>;
    expect(body['reason'], 'CHANGE_OF_MIND');
    expect(body['evidenceRefs'], isNull);
  });

  test('사진 형식 거절(422 PHOTO_INVALID)은 접수하지 않고 code 로 거절', () async {
    await expectLater(
      repo(
        (o, _) => FakeReply.problem(422, {
          'status': 422,
          'code': ClaimProblemCode.photoInvalid,
        }),
      ).submit(draft(), key: IdempotencyKey('k-3')),
      throwsA(
        isA<ProblemFailure>().having(
          (f) => f.problem.code,
          'code',
          ClaimProblemCode.photoInvalid,
        ),
      ),
    );
    expect(adapter.requests.where((o) => !isPhoto(o)), isEmpty);
  });

  test('반품(RETURN)·교환 사유가 아닌 이유는 보내지 않고 UNSUPPORTED_ACTION', () async {
    final r = repo((_, _) => const FakeReply(201, body: claimJson));
    for (final d in [
      draft(type: ReturnRequestType.returnItems),
      draft(reason: ReturnReason.notArrived),
    ]) {
      await expectLater(
        r.submit(d, key: IdempotencyKey('k-4')),
        throwsA(
          isA<ProblemFailure>().having(
            (f) => f.problem.code,
            'code',
            ClaimProblemCode.unsupportedAction,
          ),
        ),
      );
    }
    expect(adapter.requests, isEmpty);
  });

  test('이유 대응표(BR-95 R4 + claim 0.17.0)', () {
    expect(
      {for (final r in ReturnReason.values) r.name: claimReasonOf(r).value},
      {
        'dislike': 'CHANGE_OF_MIND',
        'wrongOrder': 'CHANGE_OF_MIND',
        'wrongAddress': 'ADDRESS_ERROR',
        'notAsDescribed': 'NOT_AS_ADVERTISED',
        'malfunction': 'DEFECT',
        'spoiled': 'DEFECT',
        'foreignObject': 'DEFECT',
        'expired': 'DEFECT',
        'damaged': 'DAMAGED_IN_DELIVERY',
        'partlyWrong': 'WRONG_ITEM',
        'allWrong': 'WRONG_ITEM',
        'partlyMissing': 'MISSING_ITEM',
        'notArrived': 'MISSING_ITEM',
      },
    );
    // MISSING_ITEM 은 교환 사유가 아니다(결정 7) — 화면에 보이지 않는다.
    expect(ReturnReason.values.where((r) => !r.exchangeable), [
      ReturnReason.partlyMissing,
      ReturnReason.notArrived,
    ]);
  });

  group('클레임 상세 — 교환 진행 표시', () {
    late AppLocalizations l10n;
    setUpAll(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('ko'));
    });

    ClaimView claim(Map<String, Object?> patch) =>
        claimFromContract(api.Claim.fromJson({...claimJson, ...patch}));

    String text(ClaimView c) =>
        claimStateText(l10n, c.state, type: c.type, reshipment: c.reshipment);

    test('재발송 칸 → 앱 값(취소 품목 포함)', () {
      final c = claim({
        'state': 'CLOSED',
        'reshipment': {
          'state': 'FULFILLMENT_CREATED',
          'shipmentId': 'SHP-1',
          'approvalRequired': false,
          'cancelledLines': [
            {'orderLineId': 'ol-2', 'sku': 'SKU-2', 'qty': 2},
          ],
        },
      });
      final r = c.reshipment!;
      expect(r.state, ReshipmentState.fulfillmentCreated);
      expect(r.shipped, isTrue);
      expect(r.shipmentId, 'SHP-1');
      expect(r.cancelledQtyOf('ol-2'), 2);
      expect(r.cancelledQtyOf('ol-9'), 0);
      expect(text(c), '교환 상품을 보냈어요');
      expect(exchangeNoteText(l10n, c), '재고가 없는 상품은 교환이 취소되고 그 금액을 환불해 드려요');
    });

    test('상담원 확인 중 · 교환비 대기 · 준비 중', () {
      final review = claim({});
      expect(text(review), '상담원이 확인하고 있어요');
      expect(
        exchangeNoteText(l10n, review),
        '냉장·냉동 상품이 있어 상담원이 사진과 이유를 확인한 뒤 교환을 진행해요',
      );
      expect(text(claim({'state': 'FEE_PENDING'})), '교환 배달팁 결제를 기다리고 있어요');
      expect(text(claim({'state': 'IN_PROGRESS'})), '교환 상품을 준비하고 있어요');
    });

    test('재고 없음 전체 취소 · 그 밖 취소 · 반품 문구와 섞이지 않는다', () {
      final oos = claim({
        'state': 'CANCELLED',
        'reshipment': {
          'state': 'OUT_OF_STOCK',
          'cancelledLines': [
            {'orderLineId': 'ol-2', 'qty': 2},
          ],
        },
        'refunds': [
          {'state': 'COMPLETED', 'pgResult': 'SUCCESS', 'amount': 3000},
          {'state': 'PG_PENDING', 'amount': 9000, 'kind': 'RETURN_FEE'},
        ],
      });
      expect(text(oos), '재고가 없어 교환이 취소됐어요');
      expect(exchangeNoteText(l10n, oos), '주문 때 고른 품절 처리대로 교환 상품 금액을 환불해 드려요');
      expect(oos.refunds, hasLength(2));
      expect(oos.refunds.first.done, isTrue);
      expect(oos.refunds.last.returnFee, isTrue);
      expect(
        text(claim({'state': 'CANCELLED', 'reshipment': null})),
        '교환이 취소됐어요',
      );
      // 목록(재발송 정보 없음)에서도 교환은 교환 문구.
      expect(
        claimStateText(l10n, ClaimState.cancelled, type: ClaimType.exchange),
        '교환이 취소됐어요',
      );
      expect(
        claimStateText(l10n, ClaimState.cancelled, type: ClaimType.returnItems),
        '반품이 취소됐어요',
      );
      // 재발송 출고 전 CLOSED 는 "보냈어요"라고 하지 않는다.
      expect(
        text(
          claim({
            'state': 'CLOSED',
            'reshipment': {'state': 'APPROVED'},
          }),
        ),
        '처리가 끝났어요',
      );
    });

    test('교환비 결제(feePayment)는 반품과 같은 흐름 — 결제 대기면 awaitingFee', () {
      final c = claim({
        'state': 'FEE_PENDING',
        'feePayment': {
          'amount': 9000,
          'state': 'WAITING',
          'paymentAttemptId': 'PAY-1',
          'deadlineAt': '2026-12-12T01:00:00Z',
        },
      });
      expect(c.awaitingFee, isTrue);
      expect(c.feePayment?.amount, 9000);
    });

    test('접수 거절 문구는 Problem code 로', () {
      expect(
        rrRejectText(l10n, ClaimProblemCode.duplicateClaim),
        '이미 진행 중인 교환이 있어요. 처리 내역을 확인해 주세요.',
      );
      expect(
        rrRejectText(l10n, ClaimProblemCode.quantityExceedsAvailable),
        '교환할 수 있는 수량이 바뀌었어요. 상품과 수량을 다시 골라 주세요.',
      );
      expect(
        rrRejectText(l10n, ClaimProblemCode.photoInvalid),
        'JPG·PNG·WEBP 사진(10MB 이하)만 붙일 수 있어요.',
      );
      expect(rrRejectText(l10n, 'SOMETHING_NEW'), l10n.rrRejected);
    });
  });
}
