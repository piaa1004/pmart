import 'package:flutter/foundation.dart';

import '../../checkout/domain/checkout.dart' show ShippingAddress;

// 고객 앱 반품·교환 신청(레퍼런스 12).
// 교환(claim 0.17.0, ADR-0087)과 반품(claim 0.21.0)을 모두 앱에서 접수한다.

/// 반품(돌려받고 환불) / 교환(돌려받고 같은 상품 다시 배달).
enum ReturnRequestType { returnItems, exchange }

/// 이유 묶음 — 레퍼런스 탭 [변심·실수] [상품문제] [배달문제].
enum ReturnReasonGroup { changeOfMind, product, delivery }

/// 이유(레퍼런스 5-1·5-2·5-3 문구 순서).
enum ReturnReason {
  dislike(ReturnReasonGroup.changeOfMind),
  wrongOrder(ReturnReasonGroup.changeOfMind),
  wrongAddress(ReturnReasonGroup.changeOfMind),
  notAsDescribed(ReturnReasonGroup.product),
  malfunction(ReturnReasonGroup.product),
  spoiled(ReturnReasonGroup.product),
  foreignObject(ReturnReasonGroup.product),
  expired(ReturnReasonGroup.product),
  damaged(ReturnReasonGroup.delivery),
  partlyWrong(ReturnReasonGroup.delivery),
  allWrong(ReturnReasonGroup.delivery),
  partlyMissing(ReturnReasonGroup.delivery),
  notArrived(ReturnReasonGroup.delivery);

  const ReturnReason(this.group);

  final ReturnReasonGroup group;

  /// 교환 이유로 고를 수 있는지. "일부 안 왔어요"·"배달완료인데 안 왔어요"는 교환할 실물이 없어 빼고
  /// 오배송·누락 문의로 보낸다(BR-95 회신 2026-11-25 Q3).
  bool get exchangeable =>
      this != ReturnReason.partlyMissing && this != ReturnReason.notArrived;
}

/// 고를 수 있는 주문 품목 한 줄. 수량·변심 가능 여부는 서버 판정(claim `GET /claims/exchange-eligibility`) — 앱은 표시·막기에만 쓴다.
@immutable
class ReturnableLine {
  const ReturnableLine({
    required this.orderLineId,
    required this.title,
    required this.orderedQty,
    required this.requestableQty,
    this.productId,
    this.imageUrl,
    this.unitPrice,
    this.lineAmount,
    this.changeOfMindAllowed = true,
    this.freshGuarantee = false,
    this.needsAgentApproval = false,
    this.bundleSize = 1,
    this.receivedAt,
    this.changeOfMindDeadlineAt,
    this.faultDeadlineAt,
  });

  final String orderLineId;
  final String? productId;
  final String title;
  final String? imageUrl;
  final int? unitPrice;
  final int? lineAmount;

  /// 받은 수량(전달 완료).
  final int orderedQty;

  /// 지금 신청할 수 있는 수량(받은 수량 − 진행·완료 클레임).
  final int requestableQty;

  /// 단순 변심·실수로 신청할 수 있는지(냉장·냉동은 안 됨 — claim 0.21.0 서버 값 `changeOfMindAllowed`). false 면 "교환 제한" 표시.
  final bool changeOfMindAllowed;

  /// 신선보장 상품 — "신선하지 않으면 교환해드립니다".
  final bool freshGuarantee;

  /// 냉장·냉동 상품 — 상담원이 사진·사유를 본 뒤 진행(ADR-0087 결정 3, 온도대는 서버 판정).
  /// 상온만이면 접수 즉시 진행.
  final bool needsAgentApproval;

  /// 1+1·2+1 줄은 이 수의 배수로만 신청한다(서버 값 `bundleSize`, ADR-0090). 아니면 1.
  final int bundleSize;

  /// 그 품목을 실제로 받은 시각(claim 0.18.0 `receivedAt` — 서버 값). 모르면 null.
  final DateTime? receivedAt;

  /// 단순 변심·실수(고객 사유)·기타 기한(claim 0.21.0 — 받은 날 + 7일 그날 끝(서울), 냉장·냉동은 null — 변심 불가).
  /// 서버 값만 쓰고 앱이 계산하지 않는다.
  /// null 이면 서버가 주지 않았다(막지 않는다 — 최종 판정은 서버).
  final DateTime? changeOfMindDeadlineAt;

  /// 상품·배달 문제(회사 잘못) 교환 기한(claim 0.20.0 — 받은 날 + 7일 그날 끝, 신선도 같음). 서버 값만.
  final DateTime? faultDeadlineAt;

  /// 화면에 보일 수량 — 1+1·2+1 줄은 묶음 수(2+1 한 묶음 = 1개), 아니면 낱개 수 그대로.
  int shownQty(int units) =>
      bundleSize > 1 && units % bundleSize == 0 ? units ~/ bundleSize : units;

  /// 지금 신청할 수 있는 수량의 금액(표시만 — 환불액은 서버가 정한다). 일부를 이미 신청했으면 남은 수량만큼만.
  int? get requestableAmount => switch (unitPrice) {
    _ when requestableQty == orderedQty && lineAmount != null => lineAmount,
    // 1+1·2+1 은 무료분이 있어 단가 × 수량이 아니라 줄 순액을 나눈다.
    _ when bundleSize > 1 && lineAmount != null && orderedQty > 0 =>
      lineAmount! * requestableQty ~/ orderedQty,
    final u? => u * requestableQty,
    null => null,
  };

  /// 두 기한이 같은 시각인가(상온 품목은 0.20.0 부터 늘 같다) — 화면은 한 줄로만 보인다. 비교만 하고 계산하지 않는다.
  bool get deadlinesSame =>
      changeOfMindDeadlineAt != null &&
      changeOfMindDeadlineAt == faultDeadlineAt;

  /// [now] 가 서버가 준 변심 기한을 지났나(기한을 모르면 false — 서버가 판정한다).
  bool changeOfMindExpiredAt(DateTime now) => switch (changeOfMindDeadlineAt) {
    final d? => !now.isBefore(d),
    null => false,
  };

  /// [now] 가 서버가 준 상품·배달 문제 기한을 지났나(모르면 false). 지난 품목은 보통 서버가 신청 불가 칸으로 준다.
  bool faultExpiredAt(DateTime now) => switch (faultDeadlineAt) {
    final d? => !now.isBefore(d),
    null => false,
  };

  /// [reason] 으로 [now] 에 고를 수 있나 — 그 사유의 기한(서버 값)이 지났으면 false. 사유를 안 골랐으면 true.
  bool selectableFor(ReturnReason? reason, DateTime now) => switch (reason) {
    null => true,
    final r when r.group == ReturnReasonGroup.changeOfMind =>
      !changeOfMindExpiredAt(now),
    _ => !faultExpiredAt(now),
  };
}

/// 신청할 수 없는 까닭(claim `unavailable[].reason`).
enum UnavailableReason {
  /// 아직 받지 않았다(전달 완료 전).
  notHandedOver,

  /// 이미 반품·교환을 신청했다.
  alreadyClaimed,

  /// 교환 기한(상품·배달 문제 기한 — 0.20.0 받은 날 + 7일)이 모두 지났다(claim 0.18.0).
  windowExpired,
  unknown,
}

/// 주문 전체가 교환 불가인 까닭(claim `notAllowedReason`).
enum ExchangeNotAllowedReason {
  /// 받은 상품이 없다.
  notHandedOver,

  /// 교환할 수 있는 수량이 남지 않았다.
  nothingLeft,

  /// 이 주문에 진행 중인 교환이 있다.
  exchangeInProgress,

  /// 모든 품목의 교환 기한이 지났다(claim 0.18.0).
  windowExpired,
  unknown,
}

/// 신청할 수 없는 품목(품절 취소·이미 신청·판매 중지 등) — "교환 불가 상품" 펼치기에 흐리게.
@immutable
class UnavailableLine {
  const UnavailableLine({
    required this.orderLineId,
    required this.title,
    required this.qty,
    this.imageUrl,
    this.unitPrice,
    this.lineAmount,
    this.reason,
  });

  final String orderLineId;
  final String title;
  final String? imageUrl;
  final int? unitPrice;
  final int? lineAmount;
  final int qty;

  /// 서버가 준 까닭. null 이면 모름(목의 판매 중지 등 — 일반 안내만).
  final UnavailableReason? reason;
}

/// 한 주문의 반품·교환 신청 자격(서버 판정 — claim 0.17.0 교환 자격, 0.21.0 고객 앱 반품).
@immutable
class ReturnEligibility {
  const ReturnEligibility({
    required this.orderId,
    required this.returnAllowed,
    required this.exchangeAllowed,
    required this.lines,
    required this.unavailable,
    this.changeOfMindFee,
    this.returnFeePartial,
    this.returnFeeFull,
    this.pickupAddress,
    this.notAllowedReason,
    this.returnNotAllowedReason,
  });

  final String orderId;

  /// 교환 불가일 때 서버가 준 까닭(claim `notAllowedReason`). 없으면 null — 일반 안내.
  final ExchangeNotAllowedReason? notAllowedReason;

  /// 반품 불가일 때 서버가 준 까닭(claim 0.21.0 `returnNotAllowedReason` — 진행 중 교환은 반품을 막지 않는다).
  final ExchangeNotAllowedReason? returnNotAllowedReason;

  /// 앱에서 반품·교환을 신청할 수 있는 주문인지. false 면 그 칸을 흐리게 하고 고객센터 안내.
  final bool returnAllowed;
  final bool exchangeAllowed;

  final List<ReturnableLine> lines;
  final List<UnavailableLine> unavailable;

  /// 단순 변심·실수 교환 배달팁(서버 값 — 지금 정책 9,000원). null 이면 모름(금액을 지어내지 않는다).
  final int? changeOfMindFee;

  /// 단순 변심·실수 반품 배달팁(서버 값 — claim 0.21.0). null 이면 모름.
  /// claim 0.22.0 부터 한 주문의 반품 배달팁 합이 한도(9,000원)를 넘지 않게 줄여서 온다 — 앞선 일부 반품 뒤에는
  /// 일부·전체가 같은 값일 수 있고, 한도를 채웠으면 둘 다 0(결제 없음).
  final int? returnFeePartial;
  final int? returnFeeFull;

  /// 변심·실수 반품도 배달팁이 없다(서버 값이 일부·전체 모두 0 — 주문당 한도를 채움). 모르면 false.
  bool get returnFeeNone => returnFeePartial == 0 && returnFeeFull == 0;

  /// 이 선택으로 반품하면 받은 상품이 하나도 남지 않나(전체 반품 배달팁) — 서버 판정 규칙(이번 반품 뒤 전달 완료 수량이
  /// 남지 않음)을 화면 표시용으로만 따른다. 기한이 지나 고를 수 없는 품목이 있으면 남는다. 1+1·2+1 을 일부만 받아 묶음이
  /// 안 되는 나머지가 있으면 신청할 수 있는 수량을 다 골라도 그 나머지가 남는다. 최종 금액은 접수 뒤 서버 값.
  bool fullReturn(Map<String, int> picked) =>
      lines.isNotEmpty &&
      lines.every(
        (l) =>
            picked[l.orderLineId] == l.requestableQty &&
            l.orderedQty % l.bundleSize == 0,
      ) &&
      unavailable.every((u) => u.reason != UnavailableReason.windowExpired);

  /// 단순 변심·실수 반품 배달팁(서버 값 중 고르기만). 모르면 null.
  int? returnFeeFor(Map<String, int> picked) =>
      fullReturn(picked) ? returnFeeFull : returnFeePartial;

  /// 회수·재배달 주소(원주문 주소 고정 — 정책).
  final ShippingAddress? pickupAddress;
}

/// 신청 본문.
@immutable
class ReturnRequestDraft {
  const ReturnRequestDraft({
    required this.orderId,
    required this.type,
    required this.lines,
    required this.reason,
    this.detail,
    this.photos = const [],
    this.pickupNote,
    this.redeliveryNote,
  });

  final String orderId;
  final ReturnRequestType type;
  final List<({String orderLineId, int qty})> lines;
  final ReturnReason reason;
  final String? detail;

  /// 첨부 사진. 실서버는 접수 전에 한 장씩 `POST /claims/evidence-photos` 로 올려 photoId 를 싣는다(목은 개수만).
  final List<Uint8List> photos;

  /// 라이더 요청사항(회수할 때·재배달할 때).
  final String? pickupNote;
  final String? redeliveryNote;
}

/// 상세 이유 글자 상한(레퍼런스 0/200).
const returnDetailMax = 200;

/// 사진 장수 상한(레퍼런스 0/3).
const returnPhotosMax = 3;

/// 신청 화면 입력이 서버로 보낼 만한지 — 앱 쪽 미리 막기만(최종 판정은 서버).
/// 문제(상품·배달) 사유는 상세 이유·사진이 필수, 변심 사유는 변심 불가 품목을 고를 수 없다.
/// 기한은 서버가 준 품목별 기한(claim 0.18.0)과 [now] 를 견주기만 한다 — 기한 자체를 계산하지 않고, 최종 판정은 서버
/// (지나면 422 CLAIM_WINDOW_EXPIRED).
enum ReturnDraftProblem {
  noLines,
  noReason,
  changeOfMindRestricted,

  /// 변심 사유인데 변심 교환 기한이 지난 품목을 골랐다.
  changeOfMindExpired,

  /// 상품·배달 문제 사유인데 그 기한(서버 값)이 지난 품목을 골랐다.
  faultExpired,
  needDetail,
  needPhoto,
}

List<ReturnDraftProblem> returnDraftProblems({
  required List<ReturnableLine> picked,
  required ReturnReason? reason,
  required String detail,
  required int photos,
  DateTime? now,
}) => [
  if (picked.isEmpty) ReturnDraftProblem.noLines,
  if (reason == null) ReturnDraftProblem.noReason,
  if (reason?.group == ReturnReasonGroup.changeOfMind &&
      picked.any((l) => !l.changeOfMindAllowed))
    ReturnDraftProblem.changeOfMindRestricted,
  if (now != null &&
      reason?.group == ReturnReasonGroup.changeOfMind &&
      picked.any((l) => l.changeOfMindExpiredAt(now)))
    ReturnDraftProblem.changeOfMindExpired,
  if (now != null &&
      reason != null &&
      reason.group != ReturnReasonGroup.changeOfMind &&
      picked.any((l) => l.faultExpiredAt(now)))
    ReturnDraftProblem.faultExpired,
  if (reason != null &&
      reason.group != ReturnReasonGroup.changeOfMind &&
      detail.trim().isEmpty)
    ReturnDraftProblem.needDetail,
  if (reason != null &&
      reason.group != ReturnReasonGroup.changeOfMind &&
      photos == 0)
    ReturnDraftProblem.needPhoto,
];
