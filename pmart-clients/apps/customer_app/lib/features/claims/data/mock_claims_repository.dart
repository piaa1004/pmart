import 'package:dio/dio.dart' show DioExceptionType;
import 'package:pmart_api_claim/pmart_api_claim.dart' as api;
import 'package:pmart_core/pmart_core.dart';

import '../../checkout/data/mock_checkout_repository.dart'
    show MockExternalPayments;
import '../../orders/data/mock_orders_repository.dart';
import '../../payment/domain/payment.dart';
import '../domain/claims.dart';
import 'claims_repository.dart';

/// 목 구현. 취소는 조회할 때마다 접수 → 출고 중지 확인(고객에게는 "확인 중") → 환불 진행 → 종결로 나아간다.
/// 배송이 시작된 주문은 취소를 받지 않는다(ORDER_NOT_CANCELLABLE).
base class MockClaimsRepository
    implements ClaimsRepository, MockExternalPayments {
  MockClaimsRepository({
    this.orders,
    this.latency = const Duration(milliseconds: 300),
    this.now,
    this.advanceExchanges = false,
  });

  final MockOrdersRepository? orders;
  final Duration latency;

  /// 목 시계(없으면 주문 목의 시계, 그것도 없으면 실제 시각).
  final DateTime Function()? now;

  DateTime get _clock => (now ?? orders?.now ?? DateTime.now)().toUtc();

  /// 목 결제 서비스가 배달팁 결제를 승인할 때의 결과: true 승인, false 실패(이번 시도만), null 결과 없음(확인 중).
  bool? feeApproval = true;

  /// 상세를 이만큼 더 읽어야 배달팁 결제 시도(paymentAttemptId)가 생긴다(준비 중 시연).
  int feeAttemptReadyAfter = 0;

  /// 받은 배달팁 명령(시험용): (claimId, key).
  final feeRetries = <(String, String)>[];
  final _feeKeys = <String, Map<String, Object?>>{};
  final _failedFeeAttempts = <String>{};

  final claims = <String, Map<String, Object?>>{};
  final _byKey = <String, String>{};
  final _withdrawals = <String, int>{};
  int _seq = 0;

  /// 다음 접수 응답을 1회 잃는다(같은 키 재전송 확인).
  bool loseNextCreateResponse = false;

  /// 접수 뒤 자동 진행을 멈춘다(철회 시연).
  bool holdAtOpened = false;

  /// 클레임 상세 조회 횟수(시험용: 끝 상태 뒤 조회가 멈추는지).
  int getCalls = 0;

  Future<void> _wait() => Future<void>.delayed(latency);

  ClaimView _out(Map<String, Object?> json) =>
      claimFromContract(api.Claim.fromJson(json));

  @override
  Future<ClaimView> requestCancel(
    String orderId,
    List<CancelLine> lines,
    CancelReason reason, {
    String? detail,
    required IdempotencyKey key,
  }) async {
    await _wait();
    final existing = _byKey[key.value];
    if (existing != null) return _out(claims[existing]!);
    // 서버처럼 진행 중인 취소(자동 취소 포함)가 있으면 새로 받지 않는다.
    if (claims.values.any(
      (c) =>
          c['orderId'] == orderId &&
          c['type'] == 'CANCEL' &&
          !const {'WITHDRAWN', 'REJECTED', 'CLOSED'}.contains(c['state']),
    )) {
      throw const ProblemFailure(
        Problem(status: 422, code: ClaimProblemCode.duplicateClaim),
      );
    }
    final order = orders?.orderJson(orderId);
    final status = order?['status'];
    // 서버처럼 고객 취소는 상품 준비 전(CONFIRMED)만(claim 계약, ADR-0060). 주문을 모르면(목 밖) 막지 않는다.
    if (status != null && status != 'CONFIRMED') {
      throw const ProblemFailure(
        Problem(status: 422, code: ClaimProblemCode.orderNotCancellable),
      );
    }
    // 서버처럼 주문 전체(모든 행 × 미이행 수량)만 받는다.
    final unfulfilled = {
      for (final l
          in (order?['lines'] as List? ?? const [])
              .cast<Map<String, Object?>>())
        if ((l['unfulfilledQty'] as int? ?? 0) > 0)
          l['orderLineId']: l['unfulfilledQty'] as int,
    };
    final requested = {for (final l in lines) l.orderLineId: l.qty};
    if (order != null &&
        (requested.length != unfulfilled.length ||
            unfulfilled.entries.any((e) => requested[e.key] != e.value))) {
      throw const ProblemFailure(
        Problem(status: 422, code: ClaimProblemCode.partialCancelNotAllowed),
      );
    }
    final id = 'claim-${++_seq}';
    final priceByLine = {
      for (final l
          in (order?['lines'] as List? ?? const [])
              .cast<Map<String, Object?>>())
        l['orderLineId']: l['unitPrice'] as int? ?? 0,
    };
    final orderLines = {
      for (final l
          in (order?['lines'] as List? ?? const [])
              .cast<Map<String, Object?>>())
        l['orderLineId']: l,
    };
    final json = <String, Object?>{
      'claimId': id,
      'version': 1,
      'orderId': orderId,
      'type': 'CANCEL',
      'state': 'OPENED',
      'openedAt': orders?.now().toUtc().toIso8601String(),
      'reason': 'CHANGE_OF_MIND',
      'lines': [
        for (final l in lines)
          {
            'claimLineId': '$id-${l.orderLineId}',
            'orderLineId': l.orderLineId,
            ..._lineCopy(orderLines[l.orderLineId]),
            'requestedQty': l.qty,
            'decision': 'PENDING',
            'refundAmount':
                (priceByLine[l.orderLineId] ?? 0) *
                paidUnitsOf(orderLines[l.orderLineId], l.qty),
          },
      ],
      'refunds': <Object?>[],
    };
    claims[id] = json;
    _byKey[key.value] = id;
    // 서버처럼 주문 상세의 `claims` 는 비워 둔다. 처리 내역은 [listForOrder] 로 보인다.
    if (loseNextCreateResponse) {
      loseNextCreateResponse = false;
      throw UnknownResultFailure(requestId: key.value, httpStatus: 504);
    }
    return _out(json);
  }

  /// 시스템 자동 전체 취소(MFC 작업 거절 뒤)를 만든다. 서버처럼 출고 중지 확인부터 시작한다(백엔드 공지 2026-11-07).
  String seedSystemCancel(String orderId) {
    final order = orders?.orderJson(orderId);
    final id = 'claim-${++_seq}';
    claims[id] = <String, Object?>{
      'claimId': id,
      'version': 1,
      'orderId': orderId,
      'type': 'CANCEL',
      'state': 'STOP_PENDING',
      'openedAt': orders?.now().toUtc().toIso8601String(),
      'reason': 'FULFILLMENT_REJECTED',
      'lines': [
        for (final l
            in (order?['lines'] as List? ?? const [])
                .cast<Map<String, Object?>>())
          if ((l['unfulfilledQty'] as int? ?? 0) > 0)
            {
              'claimLineId': '$id-${l['orderLineId']}',
              'orderLineId': l['orderLineId'],
              ..._lineCopy(l),
              'requestedQty': l['unfulfilledQty'],
              'decision': 'PENDING',
              'refundAmount':
                  (l['unitPrice'] as int? ?? 0) *
                  (l['unfulfilledQty'] as int? ?? 0),
            },
      ],
      'refunds': <Object?>[],
    };
    return id;
  }

  /// 고객 사유 반품(배달팁 결제 대기)을 만든다 — 고객센터가 접수한 것(앱 접수는 [fileCustomerReturn]).
  String seedReturnFee(
    String orderId, {
    Duration left = const Duration(hours: 24),
    String state = 'FEE_PENDING',
    String feeState = 'WAITING',
  }) {
    final id = 'claim-${++_seq}';
    final order = orders?.orderJson(orderId);
    final line = (order?['lines'] as List? ?? const [])
        .cast<Map<String, Object?>>()
        .firstOrNull;
    claims[id] = <String, Object?>{
      'claimId': id,
      'version': 1,
      'orderId': orderId,
      'type': 'RETURN',
      'state': state,
      'channel': 'CS',
      'reason': 'CHANGE_OF_MIND',
      'openedAt': _clock.toIso8601String(),
      'returnDeadlineAt': _clock.add(const Duration(days: 7)).toIso8601String(),
      'fees': {'returnPickupFee': 9000},
      'feePayment': {
        'amount': 9000,
        'orderName': '반품 배달팁',
        'paymentAttemptId': 'PAY-RET-$id-1',
        'state': feeState,
        'deadlineAt': _clock.add(left).toIso8601String(),
      },
      'lines': [
        if (line != null)
          {
            'claimLineId': '$id-${line['orderLineId']}',
            'orderLineId': line['orderLineId'],
            ..._lineCopy(line),
            'requestedQty': 1,
            'decision': 'APPROVED',
            'approvedQty': 1,
          },
      ],
      'refunds': <Object?>[],
    };
    return id;
  }

  /// 이 주문에서 반품·교환이 이미 차지한 수량(철회·거절·취소된 것은 뺀다) — 목 신청 자격(BR-95).
  Map<String, int> takenQtyByLine(String orderId) {
    final out = <String, int>{};
    for (final c in claims.values) {
      if (c['orderId'] != orderId) continue;
      if (c['type'] != 'RETURN' && c['type'] != 'EXCHANGE') continue;
      if (const {'WITHDRAWN', 'REJECTED', 'CANCELLED'}.contains(c['state'])) {
        continue;
      }
      for (final l in (c['lines'] as List).cast<Map<String, Object?>>()) {
        final id = l['orderLineId']! as String;
        out[id] = (out[id] ?? 0) + (l['requestedQty'] as int? ?? 0);
      }
    }
    return out;
  }

  /// 이 주문의 반품들이 받은 배달팁 합(취소·거절·철회된 반품은 뺀다) — 주문당 한도 흉내(claim 0.22.0).
  int returnFeeCharged(String orderId) => claims.values
      .where(
        (c) =>
            c['orderId'] == orderId &&
            c['type'] == 'RETURN' &&
            !const {'WITHDRAWN', 'REJECTED', 'CANCELLED'}.contains(c['state']),
      )
      .fold(
        0,
        (sum, c) =>
            sum + ((c['fees'] as Map?)?['returnPickupFee'] as int? ?? 0),
      );

  /// 이 주문에 끝나지 않은 교환이 있나(서버 자격 EXCHANGE_IN_PROGRESS·접수 DUPLICATE_CLAIM 흉내).
  bool hasOpenExchange(String orderId) => claims.values.any(
    (c) =>
        c['orderId'] == orderId &&
        c['type'] == 'EXCHANGE' &&
        !const {
          'WITHDRAWN',
          'REJECTED',
          'CANCELLED',
          'CLOSED',
        }.contains(c['state']),
  );

  /// 고객 앱 반품·교환 신청(목 — BR-95). [fee] 가 0 보다 크면(단순 변심) 배달팁 결제 대기,
  /// 없거나 0 이면(상품·배달 문제, 주문당 한도를 채운 반품) 결제 없이 진행.
  String fileCustomerReturn({
    required String orderId,
    required bool exchange,
    required List<({String orderLineId, int qty})> lines,
    required String reason,
    int? fee,
    bool needsApproval = false,
    String? pickupNote,
    String? redeliveryNote,
  }) {
    final id = 'claim-${++_seq}';
    // 교환(ADR-0087): 교환비가 있으면 결제 대기, 냉장·냉동이 있으면 상담원 검토, 상온만이면 바로 진행.
    // 반품(claim 0.21.0): 배달팁이 있으면 결제 대기, 상품·배달 문제면 바로 회수(IN_PROGRESS).
    final due = fee != null && fee > 0;
    final state = due
        ? 'FEE_PENDING'
        : !exchange
        ? 'IN_PROGRESS'
        : needsApproval
        ? 'UNDER_REVIEW'
        : 'IN_PROGRESS';
    final orderLines = {
      for (final l
          in (orders?.orderJson(orderId)?['lines'] as List? ?? const [])
              .cast<Map<String, Object?>>())
        l['orderLineId']: l,
    };
    claims[id] = <String, Object?>{
      'claimId': id,
      'version': 1,
      'orderId': orderId,
      'type': exchange ? 'EXCHANGE' : 'RETURN',
      'state': state,
      'channel': 'CUSTOMER_APP',
      'reason': reason,
      'openedAt': _clock.toIso8601String(),
      'returnDeadlineAt': _clock.add(const Duration(days: 7)).toIso8601String(),
      if (due || !exchange) 'fees': {'returnPickupFee': fee ?? 0},
      if (due)
        'feePayment': {
          'amount': fee,
          'orderName': exchange ? '교환 배달팁' : '반품 배달팁',
          'paymentAttemptId': 'PAY-RET-$id-1',
          'state': 'WAITING',
          'deadlineAt': _clock.add(const Duration(hours: 24)).toIso8601String(),
        },
      // 교환 재발송(claim 0.17.0 `Claim.reshipment`) — 바로 진행이면 승인(APPROVED), 그 밖은 아직 없음.
      if (exchange)
        'reshipment': {
          'state': state == 'IN_PROGRESS' ? 'APPROVED' : 'NOT_APPLICABLE',
          'approvalRequired': needsApproval,
          'pickupNote': ?pickupNote,
          'redeliveryNote': ?redeliveryNote,
        },
      // claim 0.18.0: 교환이 진행되면 기존 상품 회수 배송을 따로 요청한다(반품 회수와 같은 길).
      if (state == 'IN_PROGRESS')
        'pickup': {'state': 'REQUESTED', 'attempts': 1, 'failedAttempts': 0},
      'lines': [
        for (final l in lines)
          {
            'claimLineId': '$id-${l.orderLineId}',
            'orderLineId': l.orderLineId,
            ..._lineCopy(orderLines[l.orderLineId]),
            'requestedQty': l.qty,
            // 반품은 접수 때 신청 수량 그대로 승인(서버와 같다 — 배달팁 결제 대기여도). 교환은 바로 진행일 때만(상온·회사 잘못).
            if (!exchange || state == 'IN_PROGRESS') ...{
              'decision': 'APPROVED',
              'approvedQty': l.qty,
            } else
              'decision': 'PENDING',
            if (!exchange)
              // 1+1·2+1 줄은 무료분 값이 없다(낸 금액만 돌려준다).
              'refundAmount':
                  ((orderLines[l.orderLineId]?['unitPrice'] as int?) ?? 0) *
                  paidUnitsOf(orderLines[l.orderLineId], l.qty),
          },
      ],
      'refunds': <Object?>[],
    };
    return id;
  }

  /// 시험용: 교환 재발송 결과(claim 내부 `exchange-results` 흉내). [cancelled] 는 재고가 없어 교환을 취소한 줄.
  /// SHIPPED·PARTIALLY_CANCELLED → FULFILLMENT_CREATED, CANCELLED → OUT_OF_STOCK.
  /// claim 0.18.0: 기존 상품 회수가 센터에 들어오기 전이면 클레임은 IN_PROGRESS 로 남고, 들어온 뒤면 CLOSED(전체 취소는 CANCELLED).
  void setExchangeResult(
    String id, {
    required String outcome,
    List<({String orderLineId, int qty})> cancelled = const [],
  }) {
    final c = claims[id]!;
    final all = outcome == 'CANCELLED';
    final prev = ((c['reshipment'] as Map?) ?? const {})
        .cast<String, Object?>();
    c['reshipment'] = <String, Object?>{
      ...prev,
      'state': all ? 'OUT_OF_STOCK' : 'FULFILLMENT_CREATED',
      if (!all) 'shipmentId': 'SHP-$id',
      'cancelledLines': [
        // 누적(피킹 중 품절로 한 번 더 올 수 있다 — 0.18.0 stage PICKING_SHORTAGE).
        ...(prev['cancelledLines'] as List? ?? const []),
        for (final l in cancelled) {'orderLineId': l.orderLineId, 'qty': l.qty},
      ],
    };
    _closeExchangeIfDone(c);
    c['version'] = (c['version']! as int) + 1;
  }

  /// 시험용: 교환·반품 회수 배송 상태(계약 PickupState 문자열)를 바꾼다. 회수가 센터에 들어오고 재발송 결과가 끝났으면
  /// 교환을 끝낸다(claim 0.18.0).
  void setPickupState(String id, String pickupState) {
    final c = claims[id]!;
    final prev = ((c['pickup'] as Map?) ?? const {}).cast<String, Object?>();
    c['pickup'] = <String, Object?>{
      ...prev,
      'state': pickupState,
      if (pickupState == 'FAILED')
        'failedAttempts': ((prev['failedAttempts'] as int?) ?? 0) + 1,
    };
    _closeExchangeIfDone(c);
    c['version'] = (c['version']! as int) + 1;
  }

  /// 시험용: 상담원 결정(claim 0.18.0 부분 승인 흉내). [approved] 는 줄 → 승인 수량, [rejected] 는 줄 → 거절 사유.
  /// 승인 수량이 하나라도 있으면 IN_PROGRESS + 재발송 승인 + 회수 요청(승인 수량), 전부 거절이면 REJECTED.
  void decideExchange(
    String id, {
    Map<String, int> approved = const {},
    Map<String, String> rejected = const {},
  }) {
    final c = claims[id]!;
    for (final l in (c['lines']! as List).cast<Map<String, Object?>>()) {
      final lineId = l['orderLineId'];
      if (approved[lineId] case final q?) {
        l
          ..['decision'] = 'APPROVED'
          ..['approvedQty'] = q;
      } else if (rejected[lineId] case final why?) {
        l
          ..['decision'] = 'REJECTED'
          ..['approvedQty'] = 0
          ..['rejectReason'] = why;
      }
    }
    final any = approved.values.any((q) => q > 0);
    c['state'] = any ? 'IN_PROGRESS' : 'REJECTED';
    if (any) {
      c['reshipment'] = <String, Object?>{
        ...((c['reshipment'] as Map?) ?? const {}).cast<String, Object?>(),
        'state': 'APPROVED',
      };
      c['pickup'] = {'state': 'REQUESTED', 'attempts': 1, 'failedAttempts': 0};
    }
    c['decidedAt'] = _clock.toIso8601String();
    c['version'] = (c['version']! as int) + 1;
  }

  static const _pickupArrived = {'DELIVERED_TO_STORE', 'RECEIVED', 'INSPECTED'};
  static const _reshipmentDone = {
    'FULFILLMENT_CREATED',
    'IN_PROGRESS',
    'DELIVERED',
    'OUT_OF_STOCK',
  };

  /// 교환 종결(claim 0.18.0): 재발송 결과가 끝났고 회수가 센터에 들어왔으면 CLOSED(재고 없음 전체 취소면 CANCELLED).
  void _closeExchangeIfDone(Map<String, Object?> c) {
    if (c['type'] != 'EXCHANGE' || c['state'] != 'IN_PROGRESS') return;
    final reshipment = (c['reshipment'] as Map?)?['state'];
    final pickup = (c['pickup'] as Map?)?['state'];
    if (!_reshipmentDone.contains(reshipment) ||
        !_pickupArrived.contains(pickup)) {
      return;
    }
    c['state'] = reshipment == 'OUT_OF_STOCK' ? 'CANCELLED' : 'CLOSED';
    c['closedAt'] = _clock.toIso8601String();
  }

  /// 목 앱 시연: 진행 중 교환을 조회할 때마다 한 걸음씩(재발송 출고 → 회수 출발 → 회수 → 센터 도착 → 종결).
  /// 시험은 끄고([setExchangeResult]·[setPickupState] 로 직접) 쓴다.
  final bool advanceExchanges;

  void _advanceExchange(Map<String, Object?> c) {
    if (c['state'] != 'IN_PROGRESS') return;
    final reshipment = (c['reshipment'] as Map?)?['state'];
    final pickup = (c['pickup'] as Map?)?['state'];
    if (!_reshipmentDone.contains(reshipment)) {
      setExchangeResult(c['claimId']! as String, outcome: 'SHIPPED');
      return;
    }
    final next = switch (pickup) {
      'REQUESTED' => 'DISPATCHED',
      'DISPATCHED' => 'PICKED_UP',
      'PICKED_UP' => 'DELIVERED_TO_STORE',
      _ => null,
    };
    if (next != null) setPickupState(c['claimId']! as String, next);
  }

  /// 시험용: 서버 상태를 바로 바꾼다(기한 지남 등).
  void setReturnState(String id, String state, {String? feeState}) {
    final c = claims[id]!;
    c['state'] = state;
    if (feeState != null) {
      c['feePayment'] = <String, Object?>{
        ...(c['feePayment']! as Map).cast<String, Object?>(),
        'state': feeState,
      };
    }
  }

  @override
  Future<ClaimView> retryFeePayment(
    String claimId, {
    required IdempotencyKey key,
  }) async {
    await _wait();
    feeRetries.add((claimId, key.value));
    final prev = _feeKeys[key.value];
    if (prev != null) return _out(prev);
    final c = claims[claimId];
    if (c == null) {
      throw const ProblemFailure(
        Problem(status: 404, code: ProblemCode.notFound),
      );
    }
    final fee = (c['feePayment'] as Map?)?.cast<String, Object?>();
    if (c['state'] != 'FEE_PENDING' || fee?['state'] != 'WAITING') {
      throw const ProblemFailure(
        Problem(status: 409, code: ProblemCode.invalidState),
      );
    }
    final attempt = fee!['paymentAttemptId'] as String?;
    if (attempt != null && _failedFeeAttempts.contains(attempt)) {
      final n = int.parse(attempt.split('-').last) + 1;
      c['feePayment'] = {...fee, 'paymentAttemptId': 'PAY-RET-$claimId-$n'};
      c['version'] = (c['version']! as int) + 1;
    }
    return _out(_feeKeys[key.value] = Map.of(c));
  }

  Map<String, Object?>? _byFeeAttempt(String attemptId) => claims.values
      .where((c) => (c['feePayment'] as Map?)?['paymentAttemptId'] == attemptId)
      .firstOrNull;

  @override
  AuthSubmitResult? submitAuth(PgAuthenticated auth) {
    final c = _byFeeAttempt(auth.pgOrderId);
    if (c == null) return null;
    final fee = (c['feePayment']! as Map).cast<String, Object?>();
    // 서버 검증 흉내: 금액이 다르거나 결제 대기가 아니면 승인하지 않는다.
    if (fee['amount'] != auth.amount ||
        fee['state'] != 'WAITING' ||
        c['state'] != 'FEE_PENDING') {
      return AuthSubmitResult.rejected;
    }
    switch (feeApproval) {
      case true:
        final reshipment = (c['reshipment'] as Map?)?.cast<String, Object?>();
        // 교환(ADR-0087 결정 3): 냉장·냉동이 있으면 결제 뒤 상담원 확인, 상온만이면 진행 + 재발송 승인 + 회수 요청(0.18.0).
        final review =
            c['type'] == 'EXCHANGE' && reshipment?['approvalRequired'] == true;
        c
          ..['feePayment'] = {
            ...fee,
            'state': 'PAID',
            'paidAt': _clock.toIso8601String(),
          }
          ..['state'] = review ? 'UNDER_REVIEW' : 'IN_PROGRESS'
          ..['version'] = (c['version']! as int) + 1;
        if (!review) {
          c['pickup'] = {'state': 'REQUESTED', 'attempts': 1};
          if (reshipment != null) {
            c['reshipment'] = {...reshipment, 'state': 'APPROVED'};
            for (final l
                in (c['lines']! as List).cast<Map<String, Object?>>()) {
              l
                ..['decision'] = 'APPROVED'
                ..['approvedQty'] = l['requestedQty'];
            }
          }
        }
        return AuthSubmitResult.accepted;
      case false:
        _failedFeeAttempts.add(auth.pgOrderId);
        feeApproval = true;
        return AuthSubmitResult.rejected;
      case null:
        return AuthSubmitResult.accepted;
    }
  }

  @override
  bool reportAuthFailure(String pgOrderId, String errorCode) {
    if (_byFeeAttempt(pgOrderId) == null) return false;
    _failedFeeAttempts.add(pgOrderId);
    return true;
  }

  void _advance(Map<String, Object?> c) {
    // 반품은 서버(회수·검수)가 나아가게 한다 — 목은 결제 승인으로만 바뀐다.
    if (c['type'] != 'CANCEL') return;
    final lines = (c['lines']! as List).cast<Map<String, Object?>>();
    final amount = lines.fold<int>(
      0,
      (s, l) => s + (l['refundAmount'] as int? ?? 0),
    );
    switch (c['state']) {
      case 'OPENED' when !holdAtOpened:
        c['state'] = 'STOP_PENDING';
      case 'STOP_PENDING':
        c['state'] = 'IN_PROGRESS';
        for (final l in lines) {
          l
            ..['decision'] = 'APPROVED'
            ..['approvedQty'] = l['requestedQty'];
        }
        c['refunds'] = [
          {
            'refundIntentId': 'rf-${c['claimId']}',
            'state': 'PG_PENDING',
            'amount': amount,
            'pgResult': 'UNKNOWN',
          },
        ];
      case 'IN_PROGRESS':
        c['state'] = 'CLOSED';
        final orderId = c['orderId']! as String;
        final order = orders?.orderJson(orderId);
        if (order != null) {
          orders!.overrides[orderId] = {
            ...order,
            'status': 'CANCELLED',
            'lines': [
              for (final l
                  in (order['lines'] as List? ?? const [])
                      .cast<Map<String, Object?>>())
                {
                  ...l,
                  'unfulfilledQty': 0,
                  'cancelledBeforeShipQty': l['originalQty'],
                },
            ],
            'payment': {'state': 'REFUNDED', 'refundedAmount': amount},
          };
        }
        c['refunds'] = [
          {
            'refundIntentId': 'rf-${c['claimId']}',
            'state': 'COMPLETED',
            'amount': amount,
            'pgResult': 'SUCCESS',
            'completedAt': '2026-10-24T04:00:00Z',
          },
        ];
    }
    c['version'] = (c['version']! as int) + 1;
  }

  @override
  Future<ClaimView> get(String claimId) async {
    await _wait();
    getCalls++;
    final c = claims[claimId];
    if (c == null) {
      throw const ProblemFailure(
        Problem(status: 404, code: ProblemCode.notFound),
      );
    }
    if (feeAttemptReadyAfter > 0 && c['type'] == 'RETURN') {
      feeAttemptReadyAfter--;
      final fee = (c['feePayment'] as Map?)?.cast<String, Object?>();
      return _out({
        ...c,
        if (fee != null) 'feePayment': {...fee, 'paymentAttemptId': null},
      });
    }
    final view = _out(c);
    _advance(c);
    if (advanceExchanges && c['type'] == 'EXCHANGE') _advanceExchange(c);
    return view;
  }

  @override
  Future<List<ClaimSummaryView>> listForOrder(String orderId) async {
    await _wait();
    final mine = [
      for (final c in claims.values)
        if (c['orderId'] == orderId) _out(c),
    ];
    // 서버는 최근 순으로 준다.
    return [
      for (final v in mine.reversed)
        ClaimSummaryView(
          claimId: v.claimId,
          orderId: v.orderId,
          type: v.type,
          state: v.state,
          openedAt: switch (claims[v.claimId]!['openedAt']) {
            final String s => DateTime.parse(s),
            _ => null,
          },
        ),
    ];
  }

  /// 내 목록 한 쪽 크기(시험에서 줄여 커서를 본다).
  int myPageSize = 20;

  /// 다음 [listMine] 을 한 번 실패시킨다.
  bool failNextMine = false;

  /// 서버처럼 상품 환불 의도들의 합으로 요약한다(배달팁 돌려주기는 뺀다).
  static Map<String, Object?> _refundSummary(Map<String, Object?> c) {
    final refunds = (c['refunds'] as List? ?? const [])
        .cast<Map<String, Object?>>()
        .where((r) => r['kind'] != 'RETURN_FEE')
        .toList();
    if (refunds.isEmpty) {
      return {'state': 'NONE', 'requestedAmount': 0, 'refundedAmount': 0};
    }
    final ok = refunds.where((r) => r['pgResult'] == 'SUCCESS').toList();
    final state = refunds.any((r) => r['state'] == 'FAILED')
        ? 'FAILED'
        : ok.length == refunds.length
        ? 'COMPLETED'
        : 'IN_PROGRESS';
    return {
      'state': state,
      'requestedAmount': refunds.fold<int>(
        0,
        (s, r) => s + (r['amount'] as int? ?? 0),
      ),
      'refundedAmount': ok.fold<int>(
        0,
        (s, r) => s + (r['amount'] as int? ?? 0),
      ),
      if (state == 'COMPLETED') 'completedAt': ok.last['completedAt'],
    };
  }

  @override
  Future<MyClaimsPage> listMine({String? cursor}) async {
    await _wait();
    if (failNextMine) {
      failNextMine = false;
      throw const NetworkFailure(DioExceptionType.connectionError);
    }
    final all = claims.values.toList().reversed.toList(); // 최근 순
    final start = int.tryParse(cursor ?? '') ?? 0;
    final end = (start + myPageSize).clamp(0, all.length);
    return MyClaimsPage(
      items: [
        for (final c in all.sublist(start, end))
          ?claimSummaryFromContract(
            api.ClaimSummary.fromJson({
              'claimId': c['claimId'],
              'orderId': c['orderId'],
              'type': c['type'],
              'state': c['state'],
              'openedAt': c['openedAt'],
              'refund': _refundSummary(c),
            }),
          ),
      ],
      nextCursor: end < all.length ? '$end' : null,
    );
  }

  @override
  Future<ClaimView?> findActiveCancel(String orderId) async {
    await _wait();
    final c = claims.values.lastWhere(
      (c) =>
          c['orderId'] == orderId &&
          c['type'] == 'CANCEL' &&
          c['state'] != 'WITHDRAWN' &&
          c['state'] != 'REJECTED',
      orElse: () => const {},
    );
    return c.isEmpty ? null : _out(c);
  }

  @override
  Future<void> withdraw(
    String claimId, {
    required int expectedVersion,
    required IdempotencyKey key,
  }) async {
    await _wait();
    final c = claims[claimId]!;
    if (c['state'] != 'OPENED') {
      throw const ProblemFailure(
        Problem(status: 409, code: ClaimProblemCode.invalidState),
      );
    }
    _withdrawals[key.value] = 0;
  }

  @override
  Future<RequestState> withdrawal(String claimId, IdempotencyKey key) async {
    await _wait();
    final n = _withdrawals[key.value];
    if (n == null) return RequestState.unknown;
    _withdrawals[key.value] = n + 1;
    if (n == 0) return RequestState.pending;
    claims[claimId]!['state'] = 'WITHDRAWN';
    return RequestState.confirmed;
  }
}

/// 서버처럼 접수 때 주문 줄의 sku·상품명·옵션·사진을 클레임 품목에 복사한다(claim 0.14.0, BR-92).
Map<String, Object?> _lineCopy(Map<String, Object?>? orderLine) => {
  'sku': ?orderLine?['sku'],
  'productName': ?orderLine?['productName'],
  'optionLabel': ?orderLine?['optionLabel'],
  'imageUrl': ?orderLine?['imageUrl'],
};

/// 낱개 [units] 중 돈을 낸 수(목 — 주문 줄의 유상·무료 비율대로).
int paidUnitsOf(Map<String, Object?>? line, int units) {
  final total = line?['originalQty'] as int? ?? 0;
  final paid = line?['paidQuantity'] as int?;
  return total == 0 || paid == null ? units : units * paid ~/ total;
}
