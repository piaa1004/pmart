import 'package:dio/dio.dart';
import 'package:pmart_api_claim/pmart_api_claim.dart' as api;
import 'package:pmart_core/pmart_core.dart';

import '../../../shared/order_status.dart';
import '../../../shared/providers.dart' show sourceSystem;
import '../../orders/data/mock_orders_repository.dart';
import '../../orders/data/orders_repository.dart';
import '../../orders/domain/orders.dart' show OrderDetail, OrderLineView;
import '../domain/claims.dart';
import '../domain/return_request.dart';
import 'claims_repository.dart' show claimFromContract;
import 'mock_claims_repository.dart';

/// 고객 반품·교환 신청(레퍼런스 12). 고객 앱은 **교환만** 접수한다(claim 0.17.0, ADR-0087 — BR-95 해소).
/// 반품은 고객센터만 — 자격은 늘 false 이고 접수는 422 UNSUPPORTED_ACTION.
abstract interface class ReturnRequestRepository {
  /// 이 주문의 신청 자격·품목. 실패는 던진다(빈 목록으로 바꾸지 않는다).
  Future<ReturnEligibility> eligibility(String orderId);

  /// 신청 접수. 접수는 승인이 아니다 — 처리 내역(클레임 상세)이 진행을 보인다. 같은 키 재전송은 같은 클레임.
  Future<ClaimView> submit(
    ReturnRequestDraft draft, {
    required IdempotencyKey key,
  });
}

/// 서버에 신청 창구가 없을 때(목 저장소를 못 고른 경우): 앱에서 신청할 수 없다고 답한다
/// (화면은 흐린 칸 + 고객센터 문의로 잇는다).
final class UnavailableReturnRequestRepository
    implements ReturnRequestRepository {
  const UnavailableReturnRequestRepository();

  @override
  Future<ReturnEligibility> eligibility(String orderId) async =>
      ReturnEligibility(
        orderId: orderId,
        returnAllowed: false,
        exchangeAllowed: false,
        lines: const [],
        unavailable: const [],
      );

  @override
  Future<ClaimView> submit(
    ReturnRequestDraft draft, {
    required IdempotencyKey key,
  }) => throw const ProblemFailure(
    Problem(status: 422, code: ClaimProblemCode.unsupportedAction),
  );
}

/// 앱 이유 → 계약 ClaimReason(BR-95 요청서 R4 표 + claim 0.17.0).
/// - 변심·실수(교환비 9,000원 — 결정 4): 마음에 안 듦·잘못 주문 → CHANGE_OF_MIND, 주소 잘못 → ADDRESS_ERROR.
/// - 상품 문제(교환비 없음, 상세 이유·사진 필수): 설명과 다름 → NOT_AS_ADVERTISED, 기능·변질·이물질·기한 지남 → DEFECT.
/// - 배달 문제(교환비 없음, 상세 이유·사진 필수): 파손 → DAMAGED_IN_DELIVERY, 일부·모두 다른 상품 → WRONG_ITEM.
/// - 일부 안 옴·배달완료인데 안 옴 → MISSING_ITEM: 교환 사유가 아니다(서버 400 — 결정 7). 앱은 교환 이유로 보이지 않는다.
/// 앱 세부 이유(13개)는 서버에 따로 남지 않는다(계약에 칸이 없음) — 고객이 쓴 상세 이유만 reasonDetail 로 간다.
api.ClaimReason claimReasonOf(ReturnReason r) => switch (r) {
  ReturnReason.dislike ||
  ReturnReason.wrongOrder => api.ClaimReason.CHANGE_OF_MIND,
  ReturnReason.wrongAddress => api.ClaimReason.ADDRESS_ERROR,
  ReturnReason.notAsDescribed => api.ClaimReason.NOT_AS_ADVERTISED,
  ReturnReason.malfunction ||
  ReturnReason.spoiled ||
  ReturnReason.foreignObject ||
  ReturnReason.expired => api.ClaimReason.DEFECT,
  ReturnReason.damaged => api.ClaimReason.DAMAGED_IN_DELIVERY,
  ReturnReason.partlyWrong ||
  ReturnReason.allWrong => api.ClaimReason.WRONG_ITEM,
  ReturnReason.partlyMissing ||
  ReturnReason.notArrived => api.ClaimReason.MISSING_ITEM,
};

/// 증빙 사진 한 장의 멱등키 — 접수 키에서 만든다. 같은 접수를 같은 키로 다시 보내면 사진도 같은 키로 올라가
/// 서버가 같은 photoId 를 준다(사진이 두 번 쌓이지 않는다).
IdempotencyKey evidencePhotoKey(IdempotencyKey submitKey, int index) =>
    IdempotencyKey('${submitKey.value}-photo-$index');

/// 실서버(claim 0.17.0): 자격 `GET /claims/exchange-eligibility`, 사진 `POST /claims/evidence-photos`,
/// 접수 `POST /claims` type EXCHANGE channel CUSTOMER_APP.
final class ApiReturnRequestRepository implements ReturnRequestRepository {
  ApiReturnRequestRepository(Dio dio, {this.orders})
    : _claims = api.PmartApiClaim(dio: dio).getClaimsApi();

  final api.ClaimsApi _claims;

  /// 회수·재배달 주소(원주문 주소 고정)와 이름이 빠진 품목의 제목을 주문 상세에서 붙인다. 없거나 실패하면 붙이지 않는다
  /// (주소·제목은 표시용 — 자격 판정은 서버 값만).
  final OrdersRepository? orders;

  @override
  Future<ReturnEligibility> eligibility(String orderId) async {
    final orderFuture = _orderOrNull(orderId);
    final res = await pmartGuard(
      () => _claims.getExchangeEligibility(orderId: orderId),
    );
    final body =
        res.data ??
        (throw const ContractViolationFailure('ExchangeEligibility 본문 없음'));
    return exchangeEligibilityFromContract(body, order: await orderFuture);
  }

  Future<OrderDetail?> _orderOrNull(String orderId) async {
    final o = orders;
    if (o == null) return null;
    try {
      return await o.get(orderId);
    } on Object {
      return null;
    }
  }

  @override
  Future<ClaimView> submit(
    ReturnRequestDraft draft, {
    required IdempotencyKey key,
  }) async {
    // 반품은 고객센터만(ADR-0087 결정 1) — 서버도 고객 RETURN 을 422 로 막는다. 보내지 않는다.
    if (draft.type != ReturnRequestType.exchange ||
        !draft.reason.exchangeable) {
      throw const ProblemFailure(
        Problem(status: 422, code: ClaimProblemCode.unsupportedAction),
      );
    }
    // 사진을 먼저 한 장씩 올린다. 각 사진 키는 접수 키에서 만들어, 결과를 모를 때 같은 키로 다시 보내면 같은 photoId.
    final photoIds = <String>[];
    for (final (i, bytes) in draft.photos.indexed) {
      final photoKey = evidencePhotoKey(key, i);
      final res = await pmartGuard(
        () => _claims.uploadClaimEvidencePhoto(
          idempotencyKey: photoKey.value,
          xSourceSystem: sourceSystem,
          file: MultipartFile.fromBytes(bytes, filename: 'exchange-$i.jpg'),
          extra: commandOptions(photoKey).extra,
        ),
      );
      photoIds.add(
        (res.data ?? (throw UnknownResultFailure(requestId: photoKey.value)))
            .photoId,
      );
    }
    final res = await pmartGuard(
      () => _claims.createClaim(
        idempotencyKey: key.value,
        xSourceSystem: sourceSystem,
        createClaimRequest: exchangeClaimRequest(draft, photoIds),
        extra: commandOptions(key).extra,
      ),
    );
    return claimFromContract(
      res.data ?? (throw UnknownResultFailure(requestId: key.value)),
    );
  }
}

/// 교환 접수 본문. 상세 이유·요청사항은 앞뒤 공백을 빼고, 비면 보내지 않는다.
api.CreateClaimRequest exchangeClaimRequest(
  ReturnRequestDraft draft,
  List<String> photoIds,
) => api.CreateClaimRequest(
  orderId: draft.orderId,
  type: api.ClaimType.EXCHANGE,
  channel: api.CreateClaimRequestChannelEnum.CUSTOMER_APP,
  lines: [
    for (final l in draft.lines)
      api.ClaimLineRequest(orderLineId: l.orderLineId, qty: l.qty),
  ],
  reason: claimReasonOf(draft.reason),
  reasonDetail: _blankToNull(draft.detail),
  evidenceRefs: photoIds.isEmpty ? null : photoIds,
  pickupNote: _blankToNull(draft.pickupNote),
  redeliveryNote: _blankToNull(draft.redeliveryNote),
);

/// 계약 교환 자격 → 앱 값. 반품은 늘 false(고객센터만), 변심 교환은 모든 품목에서 받는다(결정 4 — 교환비).
/// claim 0.18.0: 품목별 수령시각·변심 기한·상품·배달 문제 기한, 불가 까닭(WINDOW_EXPIRED 포함)을 그대로 싣는다.
/// 이름이 빠진 품목은 주문 상세 품목 제목(없으면 SKU — 주문 화면과 같은 규칙)으로.
ReturnEligibility exchangeEligibilityFromContract(
  api.ExchangeEligibility e, {
  OrderDetail? order,
}) {
  final orderLines = {
    for (final l in order?.lines ?? const <OrderLineView>[]) l.orderLineId: l,
  };
  String title(String id, String? sku, String? name, String? option) =>
      switch (_blankToNull(name)) {
        final n? => [n, ?_blankToNull(option)].join(' · '),
        null => orderLines[id]?.title ?? sku ?? '',
      };
  return ReturnEligibility(
    orderId: e.orderId,
    returnAllowed: false,
    exchangeAllowed: e.exchangeAllowed,
    notAllowedReason: switch (e.notAllowedReason) {
      null => null,
      api.ExchangeEligibilityNotAllowedReasonEnum.NOT_HANDED_OVER =>
        ExchangeNotAllowedReason.notHandedOver,
      api.ExchangeEligibilityNotAllowedReasonEnum.NOTHING_LEFT =>
        ExchangeNotAllowedReason.nothingLeft,
      api.ExchangeEligibilityNotAllowedReasonEnum.EXCHANGE_IN_PROGRESS =>
        ExchangeNotAllowedReason.exchangeInProgress,
      api.ExchangeEligibilityNotAllowedReasonEnum.WINDOW_EXPIRED =>
        ExchangeNotAllowedReason.windowExpired,
    },
    changeOfMindFee: e.changeOfMindFee,
    pickupAddress: order?.shippingAddress,
    lines: [
      for (final l in e.lines)
        ReturnableLine(
          orderLineId: l.orderLineId,
          productId: l.productId ?? orderLines[l.orderLineId]?.productId,
          title: title(l.orderLineId, l.sku, l.productName, l.optionLabel),
          imageUrl:
              _blankToNull(l.imageUrl) ?? orderLines[l.orderLineId]?.imageUrl,
          unitPrice: l.unitPrice,
          lineAmount: l.lineAmount,
          orderedQty: l.handedOverQty,
          requestableQty: l.requestableQty,
          needsAgentApproval: l.approvalRequired,
          bundleSize: switch (l.bundleSize) {
            final b? when b > 1 => b,
            _ => 1,
          },
          // claim 0.18.0 품목별 기한 — 서버 값 그대로(앱이 계산하지 않는다).
          receivedAt: l.receivedAt,
          changeOfMindDeadlineAt: l.changeOfMindDeadlineAt,
          faultDeadlineAt: l.faultDeadlineAt,
        ),
    ],
    unavailable: [
      for (final u in e.unavailable)
        UnavailableLine(
          orderLineId: u.orderLineId,
          title: title(u.orderLineId, u.sku, u.productName, u.optionLabel),
          imageUrl:
              _blankToNull(u.imageUrl) ?? orderLines[u.orderLineId]?.imageUrl,
          unitPrice: u.unitPrice,
          lineAmount: u.lineAmount,
          qty: u.qty,
          reason: switch (u.reason) {
            api.ExchangeEligibilityUnavailableInnerReasonEnum.NOT_HANDED_OVER =>
              UnavailableReason.notHandedOver,
            api.ExchangeEligibilityUnavailableInnerReasonEnum.ALREADY_CLAIMED =>
              UnavailableReason.alreadyClaimed,
            api.ExchangeEligibilityUnavailableInnerReasonEnum.WINDOW_EXPIRED =>
              UnavailableReason.windowExpired,
          },
        ),
    ],
  );
}

String? _blankToNull(String? v) => switch (v?.trim()) {
  final t? when t.isNotEmpty => t,
  _ => null,
};

/// 목: 주문 목의 전달 완료 수량으로 자격을 만들고, 접수하면 클레임 목에 반품·교환 클레임을 넣는다.
/// 변심 사유면 회수비 결제 대기(FEE_PENDING) — 지금 처리 내역 화면의 회수비 결제가 그대로 이어진다.
final class MockReturnRequestRepository implements ReturnRequestRepository {
  MockReturnRequestRepository({
    required this.orders,
    required this.claims,
    this.latency = const Duration(milliseconds: 300),
  });

  final MockOrdersRepository orders;
  final MockClaimsRepository claims;
  final Duration latency;

  /// 목 신선식품(냉장 — 신선보장·상담원 승인 뒤 진행, ADR-0087 결정 3) — 감귤·방울토마토.
  /// 변심 교환도 받는다(결정 4 — 교환비).
  final freshProducts = <String>{'P-0003', 'P-0004'};

  /// 목 판매 중지 상품(신청 불가 칸).
  final discontinued = <String>{};

  /// 목 교환비(단순 변심) — 반품 회수비와 같은 금액(ADR-0087 결정 4, 서버 정책 값 흉내).
  int changeOfMindFee = 9000;

  /// 받은 신청(시험용).
  final submitted = <ReturnRequestDraft>[];

  final _byKey = <String, String>{};

  /// 목 품목 수령 시각 = 지금 − 이만큼(서버 `receivedAt` 흉내). 기본 1시간 전 — 신선 24시간 기한 안.
  Duration receivedAgo = const Duration(hours: 1);

  /// 줄마다 수령 시각을 바꾼다(기한 지남 시험·시연용). orderLineId → 지금 − 이만큼.
  final receivedAgoByLine = <String, Duration>{};

  DateTime get _now => orders.now().toUtc();

  /// 서버 기한 흉내(claim 0.18.0): 고객 사유 7일(냉장·냉동 24시간), 회사 잘못 3개월(달력 월, 없는 날은 말일).
  /// 목은 서버 대신이라 여기서만 기한을 만든다 — 화면·실서버 연결은 서버 값만 쓴다.
  ({DateTime receivedAt, DateTime changeOfMind, DateTime fault}) _window(
    String orderLineId, {
    required bool fresh,
  }) {
    final received = _now.subtract(
      receivedAgoByLine[orderLineId] ?? receivedAgo,
    );
    final monthIndex = received.month - 1 + 3;
    final year = received.year + monthIndex ~/ 12;
    final month = monthIndex % 12 + 1;
    final lastDay = DateTime.utc(year, month + 1, 0).day;
    final fault = DateTime.utc(
      year,
      month,
      received.day > lastDay ? lastDay : received.day,
      received.hour,
      received.minute,
      received.second,
    );
    return (
      receivedAt: received,
      changeOfMind: received.add(
        fresh ? const Duration(hours: 24) : const Duration(days: 7),
      ),
      fault: fault,
    );
  }

  @override
  Future<ReturnEligibility> eligibility(String orderId) async {
    await Future<void>.delayed(latency);
    final order = await orders.get(orderId);
    final completed = order.status == OrderStatus.completed;
    final taken = claims.takenQtyByLine(orderId);
    final now = _now;
    final lines = <ReturnableLine>[];
    final unavailable = <UnavailableLine>[];
    for (final l in order.lines) {
      final id = l.orderLineId;
      final delivered = l.deliveredQty ?? 0;
      final left = delivered - (taken[id] ?? 0);
      final fresh = freshProducts.contains(l.productId);
      final w = _window(id, fresh: fresh);
      final expired = !now.isBefore(w.fault);
      if (left <= 0 || discontinued.contains(l.productId) || expired) {
        unavailable.add(
          UnavailableLine(
            orderLineId: id,
            title: l.title,
            imageUrl: l.imageUrl,
            unitPrice: l.unitPrice,
            lineAmount: l.lineAmount,
            qty: l.originalQty ?? delivered,
            reason: switch ((delivered, left, expired)) {
              (<= 0, _, _) => UnavailableReason.notHandedOver,
              (_, <= 0, _) => UnavailableReason.alreadyClaimed,
              (_, _, true) => UnavailableReason.windowExpired,
              _ => null, // 판매 중지(목) — 계약에 없는 까닭
            },
          ),
        );
        continue;
      }
      lines.add(
        ReturnableLine(
          orderLineId: id,
          productId: l.productId,
          title: l.title,
          imageUrl: l.imageUrl,
          unitPrice: l.unitPrice,
          lineAmount: l.lineAmount,
          orderedQty: delivered,
          requestableQty: left,
          freshGuarantee: fresh,
          needsAgentApproval: fresh,
          receivedAt: w.receivedAt,
          changeOfMindDeadlineAt: w.changeOfMind,
          faultDeadlineAt: w.fault,
        ),
      );
    }
    final any = completed && lines.isNotEmpty;
    final inProgress = claims.hasOpenExchange(orderId);
    return ReturnEligibility(
      orderId: orderId,
      // 반품은 고객센터로만(BR-95 회신 2026-11-25). 목도 앱 반품 접수를 열지 않는다.
      returnAllowed: false,
      exchangeAllowed: any && !inProgress,
      notAllowedReason: switch ((any, inProgress)) {
        (true, false) => null,
        (_, true) => ExchangeNotAllowedReason.exchangeInProgress,
        _
            when !completed ||
                order.lines.every((l) => (l.deliveredQty ?? 0) <= 0) =>
          ExchangeNotAllowedReason.notHandedOver,
        _
            when unavailable.isNotEmpty &&
                unavailable.every(
                  (u) => u.reason == UnavailableReason.windowExpired,
                ) =>
          ExchangeNotAllowedReason.windowExpired,
        _ => ExchangeNotAllowedReason.nothingLeft,
      },
      lines: lines,
      unavailable: unavailable,
      changeOfMindFee: changeOfMindFee,
      pickupAddress: order.shippingAddress,
    );
  }

  @override
  Future<ClaimView> submit(
    ReturnRequestDraft draft, {
    required IdempotencyKey key,
  }) async {
    await Future<void>.delayed(latency);
    if (!_byKey.containsKey(key.value)) {
      // 서버처럼 사유별 기한이 지난 품목이 있으면 422 CLAIM_WINDOW_EXPIRED(claim 0.18.0).
      final fresh = freshLineIds(draft.orderId);
      final now = _now;
      final changeOfMind = draft.reason.group == ReturnReasonGroup.changeOfMind;
      for (final l in draft.lines) {
        final w = _window(l.orderLineId, fresh: fresh.contains(l.orderLineId));
        if (!now.isBefore(changeOfMind ? w.changeOfMind : w.fault)) {
          throw const ProblemFailure(
            Problem(status: 422, code: ClaimProblemCode.claimWindowExpired),
          );
        }
      }
    }
    final id =
        _byKey[key.value] ??
        claims.fileCustomerReturn(
          orderId: draft.orderId,
          needsApproval: draft.lines.any(
            (p) => freshLineIds(draft.orderId).contains(p.orderLineId),
          ),
          exchange: draft.type == ReturnRequestType.exchange,
          lines: draft.lines,
          reason: wireReason(draft.reason),
          fee: draft.reason.group == ReturnReasonGroup.changeOfMind
              ? changeOfMindFee
              : null,
          pickupNote: draft.pickupNote,
          redeliveryNote: draft.redeliveryNote,
        );
    if (!_byKey.containsKey(key.value)) submitted.add(draft);
    _byKey[key.value] = id;
    return claims.get(id);
  }

  /// 목 주문에서 냉장(신선) 품목 줄 ID.
  Set<String> freshLineIds(String orderId) => {
    for (final l
        in (orders.orderJson(orderId)?['lines'] as List? ?? const [])
            .cast<Map<String, Object?>>())
      if (freshProducts.contains(l['productId'])) l['orderLineId'] as String,
  };

  /// 앱 이유 → 계약 ClaimReason 문자열(실서버와 같은 대응 — [claimReasonOf]).
  static String wireReason(ReturnReason r) => claimReasonOf(r).value;
}
