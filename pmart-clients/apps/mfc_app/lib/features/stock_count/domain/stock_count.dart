import 'package:flutter/foundation.dart';

/// 순환 실사(mfc-inventory count-sessions, IV-11).
/// 계수 중에는 장부·차이를 보이지 않는다(계수표에 수량 없음).
enum CountState {
  counting,

  /// 첫 계수가 장부와 달라 **다른 작업자**가 다시 센다.
  recountRequired,
  pendingApproval,
  matched,
  adjusted,
  rejected,
  unknown,
}

/// 계수표 한 줄(수량 없음).
@immutable
class CountSheetLine {
  const CountSheetLine({
    required this.locationCode,
    required this.sku,
    required this.lotId,
    this.expiryDate,
    this.productName,
    this.barcodes = const [],
  });

  final String locationCode;
  final String sku;
  final String lotId;
  final String? expiryDate;

  /// (mfc-inventory 0.16.0, BR-52 R19-1) 표시용 상품명. 모르면 null.
  final String? productName;

  /// 활성 바코드 전부(선행 0 보존). 모르면 빈 배열 — 그 줄은 수량을 직접 넣는다.
  final List<String> barcodes;

  bool matchesBarcode(String code) => barcodes.contains(code.trim());

  String get key => '$locationCode|$sku|$lotId';
}

/// 계수가 끝난 뒤에만 오는 차이.
@immutable
class CountDifference {
  const CountDifference({
    required this.line,
    required this.bookQty,
    required this.countedQty,
    required this.deltaQty,
    this.heldQty = 0,
  });

  final CountSheetLine line;
  final int bookQty;
  final int heldQty;
  final int countedQty;
  final int deltaQty;
}

@immutable
class CountSessionView {
  const CountSessionView({
    required this.sessionId,
    required this.state,
    required this.locationCodes,
    required this.sheet,
    this.differences,
    this.firstCounter,
    this.recounter,
    this.version,
    this.unresolvedCount = 0,
  });

  /// (mfc-inventory 0.34.0 unresolvedLines) 계수표 밖에서 찾았지만 SKU·LOT 을 정하지 못한 줄 수 — 조정하지 않고
  /// 센터 관리자가 따로 확인한다. 차이처럼 계수가 끝난 뒤에만 온다(그 전·없으면 0).
  final int unresolvedCount;

  final String sessionId;
  final CountState state;
  final List<String> locationCodes;
  final List<CountSheetLine> sheet;

  /// 계수 중에는 null.
  final List<CountDifference>? differences;
  final String? firstCounter;
  final String? recounter;
  final int? version;

  /// 이 작업자가 지금 셀 수 있는지(안내용). 재계수는 첫 계수자와 다른 사람만 — 최종 판정은 서버(409 SAME_COUNTER).
  bool canCount(String workerId) => switch (state) {
    CountState.counting => true,
    CountState.recountRequired => firstCounter != workerId,
    _ => false,
  };
}

/// 칸에서 찾은 계수표 밖 상품(잘못 놓인 재고) — 계수 제출의 `unexpectedLines`(mfc-inventory 0.34.0 CountUnexpectedLine)로 보낸다.
/// LOT·소비기한을 모르면 서버가 LOT 을 정하지 못해 확인할 상품(unresolvedLines)으로 남긴다.
@immutable
class ExtraFind {
  const ExtraFind({
    required this.locationCode,
    required this.barcode,
    required this.qty,
    this.sku,
    this.productName,
    this.lotId,
    this.lotNo,
    this.expiryDate,
  });

  final String locationCode;

  /// 스캔한 상품 바코드 그대로.
  final String barcode;
  final String? sku;
  final String? productName;

  /// LOT 라벨을 찍었으면(예전 QR `LOT:{lotId}`).
  final String? lotId;

  /// GS1 LOT 라벨의 (10) LOT 번호 — 보이기만 한다. 계약 lotId 와 다른 값이라 보내지 않고, 소비기한((17))으로 LOT 을 정한다.
  final String? lotNo;

  /// 소비기한(yyyy-MM-dd).
  final String? expiryDate;
  final int qty;

  String get key => '$locationCode|$barcode';

  /// LOT·소비기한 중 하나라도 있어 서버가 LOT 을 정할 수 있다(소비기한만이면 그 SKU 에 그 소비기한 LOT 이 하나뿐일 때만).
  bool get hasLot => lotId != null || expiryDate != null;

  ExtraFind copyWith({
    int? qty,
    String? Function()? lotId,
    String? Function()? lotNo,
    String? Function()? expiryDate,
  }) => ExtraFind(
    locationCode: locationCode,
    barcode: barcode,
    sku: sku,
    productName: productName,
    lotId: lotId != null ? lotId() : this.lotId,
    lotNo: lotNo != null ? lotNo() : this.lotNo,
    expiryDate: expiryDate != null ? expiryDate() : this.expiryDate,
    qty: qty ?? this.qty,
  );
}

/// GS1 (17) YYMMDD → yyyy-MM-dd. 일이 00 이면 그 달 마지막 날(GS1 규칙). 형식이 틀리면 null.
String? expiryFromGs1(String? yymmdd) {
  if (yymmdd == null || !RegExp(r'^\d{6}$').hasMatch(yymmdd)) return null;
  final y = 2000 + int.parse(yymmdd.substring(0, 2));
  final m = int.parse(yymmdd.substring(2, 4));
  var d = int.parse(yymmdd.substring(4, 6));
  if (m < 1 || m > 12 || d > 31) return null;
  if (d == 0) d = DateTime.utc(y, m + 1, 0).day;
  final t = DateTime.utc(y, m, d);
  if (t.month != m) return null;
  String two(int v) => v.toString().padLeft(2, '0');
  return '$y-${two(m)}-${two(d)}';
}

/// 센 수량 한 줄. 계수표에 있는데 안 보내면 0 으로 센 것.
@immutable
class CountedLine {
  const CountedLine({required this.line, required this.countedQty});

  final CountSheetLine line;
  final int countedQty;
}

abstract final class CountProblemCode {
  static const sameCounter = 'SAME_COUNTER';
  static const locationNotLocked = 'LOCATION_NOT_LOCKED';
  static const countInProgress = 'COUNT_IN_PROGRESS';

  /// 실사를 시작·계수한 사람은 승인할 수 없다(422).
  static const selfApproval = 'SELF_APPROVAL';

  /// 승인에는 승인 번호(approvalRef)가 필요하다(422).
  static const approvalRequired = 'APPROVAL_REQUIRED';

  /// 반영 직전 장부가 기준 시각과 다르다 — 다시 실사(409).
  static const bookChanged = 'BOOK_CHANGED';
}
