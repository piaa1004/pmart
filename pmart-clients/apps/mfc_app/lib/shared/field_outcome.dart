import 'package:flutter/foundation.dart';
import 'package:pmart_core/pmart_core.dart';

/// 현장 명령(검사·적치·이동·반입·계수) 결과. 접수·불명을 성공으로 보이지 않는다.
@immutable
sealed class FieldOutcome<T> {
  const FieldOutcome();
}

/// 서버가 확정(APPLIED, 또는 접수 + 결과 ID). 화면은 이것만 완료로 보인다.
final class FieldDone<T> extends FieldOutcome<T> {
  const FieldDone(this.value);

  final T value;
}

/// 거절 확정. code 로 안내한다.
final class FieldRejected<T> extends FieldOutcome<T> {
  const FieldRejected(this.code, {this.resultId, this.detail});

  final String code;

  /// 기록은 됐지만 재고가 거절한 명령(202 REJECTED)의 결과 ID — 거절 사유는 그 기록을 조회해 읽는다
  /// (예 회수품 반입 `GET /return-receipts/{id}` 의 rejectReason).
  final String? resultId;

  /// 서버 Problem detail(안내 한 줄용 — 분기는 [code] 로만).
  final String? detail;
}

/// 결과를 모른다. 같은 Idempotency-Key 로 다시 보내 확정한다.
final class FieldUnknown<T> extends FieldOutcome<T> {
  const FieldUnknown();
}

/// 전송 실패를 결과로 바꾼다. 재시도 가능한 멱등 충돌·의존 서비스 불가·결과 불명은 같은 키로 다시 보낼 대상.
FieldOutcome<T> fieldFailure<T>(PmartFailure f) => switch (f) {
  UnknownResultFailure() => FieldUnknown<T>(),
  ProblemFailure(:final problem)
      when problem.retryable || problem.isUnknownResult =>
    FieldUnknown<T>(),
  ProblemFailure(:final problem) => FieldRejected<T>(
    problem.code,
    detail: problem.detail,
  ),
  _ => throw f,
};

/// 계약 CommandResponse.status 4값. 거절이면 결과 ID 를 같이 넘긴다(사유는 그 기록에 있다).
FieldOutcome<String?> fieldCommand(String status, String? resultId) =>
    switch (status) {
      'APPLIED' || 'ACCEPTED' => FieldDone<String?>(resultId),
      'REJECTED' => FieldRejected<String?>('REJECTED', resultId: resultId),
      _ => const FieldUnknown<String?>(),
    };

/// 재고 거절 사유(rejectReason)의 거절 코드. mfc-inbound 는 재고 거절을 `INVENTORY_REJECTED:<코드> (HTTP 409)`,
/// 그 밖의 거절을 `<코드>: 설명` 으로 남긴다. 코드 모양(대문자·숫자·밑줄)이 아니면 null.
String? rejectCodeOf(String? reason) {
  if (reason == null) return null;
  var s = reason.trim();
  const inventory = 'INVENTORY_REJECTED:';
  if (s.startsWith(inventory)) s = s.substring(inventory.length).trim();
  return RegExp(r'^[A-Z][A-Z0-9_]*').firstMatch(s)?.group(0);
}
