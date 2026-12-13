import 'package:flutter/foundation.dart';

/// 재고 이동 지시(mfc-inbound MoveOrder). MOVE = 센터 관리자 지시, REPLENISH = 자동 선반 보충.
/// 실행은 두 단계: 출발 칸 → 카트(집어 올리기) → 도착 칸(내려놓기).
enum MoveKind { move, replenish, unknown }

enum MoveState { active, cancelPending, completed, cancelled, unknown }

@immutable
class MoveOrderView {
  const MoveOrderView({
    required this.moveId,
    required this.kind,
    required this.state,
    required this.sku,
    required this.lotId,
    required this.fromLocation,
    required this.toLocation,
    required this.qty,
    required this.pickedQty,
    required this.droppedQty,
    required this.onCartQty,
    this.cartLocation,
    this.urgent = false,
    this.assigneeId,
    this.pickedBy,
    this.reason,
    this.productName,
    this.barcodes = const [],
  });

  final String moveId;
  final MoveKind kind;
  final MoveState state;
  final String sku;
  final String lotId;
  final String fromLocation;
  final String toLocation;
  final String? cartLocation;
  final int qty;
  final int pickedQty;
  final int droppedQty;

  /// 카트에 실린 채 아직 안 내려놓은 양.
  final int onCartQty;
  final bool urgent;

  /// 담당 — 있으면 담당만 집어 올린다.
  final String? assigneeId;

  /// 카트에 실은 사람 — 그 사람만 내려놓는다.
  final String? pickedBy;
  final String? reason;

  /// (mfc-inbound 0.9.0, BR-52 R19-1) 표시용 상품명. 모르면 null.
  final String? productName;

  /// 활성 바코드 전부(선행 0 보존). 모르면 빈 배열 — 그때는 상품 확인 스캔을 건너뛴다.
  final List<String> barcodes;

  /// 대표 바코드(재출력용) — 첫 번째.
  String? get barcode => barcodes.firstOrNull;

  bool matchesBarcode(String code) => barcodes.contains(code.trim());

  /// 더 집을 양.
  int get toPick => state == MoveState.active ? qty - pickedQty : 0;

  /// 취소 뒤(CANCEL_PENDING)에는 카트 물건을 출발 칸으로 되돌려 놓는다.
  String get dropTarget =>
      state == MoveState.cancelPending ? fromLocation : toLocation;
}

/// 회수품(반품) 반입 한 줄. 반품 위치에 격리로만 들어간다.
@immutable
class ReturnReceiptLine {
  const ReturnReceiptLine({
    required this.sku,
    required this.qty,
    this.orderLineId,
    this.sourceLotRef,
    this.expiryDate,
    this.conditionNote,
    this.toLocationCode,
  });

  final String sku;
  final int qty;
  final String? orderLineId;

  /// 이 줄을 둔 반품 칸(mfc-inbound 0.28.0) — 한 칸이면 비운다(반입의 칸을 쓴다).
  final String? toLocationCode;

  /// 상품 표기 LOT(없으면 서버가 RET-claimId).
  final String? sourceLotRef;
  final String? expiryDate;
  final String? conditionNote;
}

/// 반입된 회수품 한 줄(반영 뒤 inventory lotId).
@immutable
class ReturnedLine {
  const ReturnedLine({
    required this.sku,
    required this.qty,
    this.orderLineId,
    this.lotId,
    this.conditionNote,
    this.productName,
    this.zone,
    this.fresh,
    this.locationCode,
  });

  final String sku;
  final int qty;
  final String? orderLineId;
  final String? lotId;
  final String? conditionNote;

  /// 표시용 상품명 — 서버 값(mfc-inbound 0.15.0 반입 줄 `productName`). 모르면 null → SKU 로 보인다.
  final String? productName;

  /// 보관 온도대(AMBIENT·CHILLED·FROZEN, 0.15.0 `temperatureZone`)·신선 여부(0.17.0 `fresh`) — 서버 값.
  /// 작업자가 고르지 않는다. 모르면 null → 판정하지 않고 관리자 확인.
  final String? zone;
  final bool? fresh;

  /// 이 줄이 놓인 반품 칸(mfc-inbound 0.28.0) — 검수하러 갈 곳.
  final String? locationCode;
}

@immutable
class ReturnReceiptView {
  const ReturnReceiptView({
    required this.returnReceiptId,
    required this.applyStatus,
    required this.inspected,
    this.claimId,
    this.lines = const [],
    this.rejectReason,
    this.putawayTaskIds = const [],
  });

  final String returnReceiptId;
  final String? claimId;
  final List<ReturnedLine> lines;

  /// SUBMITTED / APPLIED / REJECTED / UNKNOWN_RESULT — APPLIED 만 반입 확정.
  final String applyStatus;
  final bool inspected;
  final String? rejectReason;

  /// 재판매 분 적치 작업.
  final List<String> putawayTaskIds;
}

abstract final class MoveProblemCode {
  static const notAssignee = 'NOT_ASSIGNEE';
  static const notPicker = 'NOT_PICKER';
}

/// 반납 도착 대기 건(mfc-inbound 0.13.0 `GET /return-arrivals` — 백엔드 요청 clients/mfc-app/2026-11-19-request-return-arrivals).
/// 라이더가 회수품을 센터에 반납하면 서버가 만든다. 점원은 여기서 골라 반입한다(claimId 를 손으로 넣지 않는다).
@immutable
class ReturnArrival {
  const ReturnArrival({
    required this.arrivalId,
    required this.purpose,
    required this.arrivedAt,
    required this.lines,
    this.hasClaim = false,
  });

  final String arrivalId;

  /// CLAIM_RETURN·MISDELIVERY_RECOVERY·FAILED_DELIVERY_RETURN(모르는 값은 그대로).
  final String purpose;
  final DateTime arrivedAt;
  final List<ReturnArrivalLine> lines;

  /// 고객 반품 클레임이 있는지 — 없으면(오배송 회수·전달 실패 반납) 검수가 환불로 이어지지 않는다.
  final bool hasClaim;

  int get totalQty => lines.fold(0, (a, l) => a + l.qty);
}

@immutable
class ReturnArrivalLine {
  const ReturnArrivalLine({
    required this.sku,
    required this.qty,
    this.productName,
    this.zone,
  });

  final String sku;
  final int qty;
  final String? productName;

  /// 보관 온도대(AMBIENT·CHILLED·FROZEN) — 그 온도대 반품 칸에 넣는다. 모르면 null.
  final String? zone;
}
