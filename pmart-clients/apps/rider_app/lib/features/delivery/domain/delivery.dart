import 'package:flutter/foundation.dart';

/// 배송 수행 상태. GPS·버튼만으로 상태를 바꾸지 않는다(서버 확정).
enum ExecutionState {
  /// 배정이 풀렸다(배차취소·계정 제한 — 다른 라이더에게 재배차 대기).
  unassigned,
  assigned,
  arrivedAtStore,
  pickedUp,
  arrivedAtCustomer,

  /// 전달 실패를 알렸고 운영자 확정을 기다린다. 확정 전까지 배송은 진행 중이다.
  failureReported,
  completed,
  failed,
  suspended,
  returnInProgress,
  returnPickedUp,
  returnedToStore,
  cancelled,
  unknown;

  static ExecutionState fromWire(String? w) => switch (w) {
    'UNASSIGNED' => unassigned,
    'ASSIGNED' => assigned,
    'ARRIVED_AT_STORE' => arrivedAtStore,
    'PICKED_UP' => pickedUp,
    'ARRIVED_AT_CUSTOMER' => arrivedAtCustomer,
    'FAILURE_REPORTED' => failureReported,
    'COMPLETED' => completed,
    'FAILED' => failed,
    'SUSPENDED' => suspended,
    'RETURN_IN_PROGRESS' => returnInProgress,
    'RETURN_PICKED_UP' => returnPickedUp,
    'RETURNED_TO_STORE' => returnedToStore,
    'CANCELLED' => cancelled,
    _ => unknown,
  };
}

@immutable
class DeliveryView {
  const DeliveryView({
    required this.deliveryId,
    required this.version,
    required this.state,
    required this.packageIds,
    required this.handoverIds,
    this.orderId,
    this.mfcId,
    this.failureHelpRequestId,
    this.resumeRequestedAt,
    this.recovery,
    this.returnLines = const [],
    this.returnAmount,
    this.recoveryOrigin,
    this.mfcPhone,
    this.failureConfirmed = false,
    this.goodsWithRider,
    this.returnDeliveryId,
    this.returnByOtherRider = false,
    this.bundleId,
    this.stopSequence,
    this.reshipment = false,
  });

  /// 재발송 배송(type RESHIPMENT — 오배송 재발송·교환). 교환이면 배차 조회 `exchange` 로 "교환 상품 배달"을 붙인다.
  final bool reshipment;

  /// 알뜰 묶음(execution 0.40.0 — 배정 값 그대로). 묶음 아니면 null.
  final String? bundleId;

  /// 묶음 안 고객 전달 순서(1부터, execution 0.40.0). 묶음 아니면 null.
  final int? stopSequence;

  /// 지원센터가 전달 불가를 확정했다(`failure.decision` CONFIRM — 배송은 FAILED).
  final bool failureConfirmed;

  /// 확정 때 상품이 라이더에게 있다(custody RIDER) — 반납 배송이 같은 라이더에게 온다. STORE 면 false.
  final bool? goodsWithRider;

  /// 확정 뒤 같은 라이더에게 배정된 반납 배송(몇 초 뒤 생긴다).
  final String? returnDeliveryId;

  /// 반납을 다른 라이더가 맡았다(failure.returnBy OTHER_RIDER — execution 0.31.1). 그 반납 배송은 내게 404 라 넘어가지 않는다.
  final bool returnByOtherRider;

  /// 회수 배송(type RETURN)이면 목적 — 받는 곳(회수지) → 두는 곳(MFC). 일반 배송은 null.
  /// 반품 회수·오배송 회수는 문구만 다르고 단계는 같다(백엔드 요청 2026-11-17 회수 화면 한 벌).
  final RecoveryPurpose? recovery;

  /// 받을 품목(반품 회수 — claim 이 요청한 줄·수량). 이름은 주문 요약에서 붙인다.
  final List<ReturnItem> returnLines;

  /// 받을 상품의 금액 합(주문 요약의 줄 금액). 한 줄이라도 모르면 null — 일부만 더한 금액을 보이지 않는다.
  final int? returnAmount;

  /// 오배송 회수: 원래 놓은 곳(완료 때 기록).
  final RecoveryOrigin? recoveryOrigin;

  /// 지점 전화(서버 값, 등록 안 됐으면 null — 버튼을 숨긴다).
  final String? mfcPhone;

  bool get isRecovery => recovery != null;

  /// 교환 배송일 수 있는가 — 재발송(새 상품 배달) 또는 반품 회수 배송(교환이면 기존 상품 회수, 배차 0.20.0).
  /// 이때만 배차 조회(`exchange`·반품 회수 요청사항 `pickupNote`)를 묻는다.
  bool get mayBeExchange =>
      reshipment || recovery == RecoveryPurpose.claimReturn;

  /// 받음 없이 바로 MFC 반납(상품이 이미 라이더 손에 있다).
  bool get directReturn => recovery == RecoveryPurpose.failedDeliveryReturn;

  final String deliveryId;
  final int version;
  final ExecutionState state;
  final String? orderId;
  final String? mfcId;

  /// 전달 불가 등록이 함께 연 지원센터 대화(도움요청 ID, execution 0.14.0). 그 전 서버·등록이면 null.
  final String? failureHelpRequestId;

  /// 전달 재개 요청을 보낸 시각(운영자 반려 대기). 없으면 null.
  final DateTime? resumeRequestedAt;

  /// 이 배송의 포장. 포장마다 스캔해야 한다.
  final List<String> packageIds;

  /// 서버가 확정한 인계(HandoverFact). 픽업 완료에 전부 필요하다.
  final List<String> handoverIds;
}

/// 회수 배송 목적(문구만 바꾼다).
enum RecoveryPurpose {
  claimReturn,
  misdeliveryRecovery,

  /// 전달 실패 반납(execution 0.15.0): 확정 뒤 같은 라이더에게 바로 배정 — 받음 없이 MFC 반납만.
  failedDeliveryReturn,
  other,
}

RecoveryPurpose? recoveryPurposeFrom({String? type, String? purpose}) {
  if (type != 'RETURN') return null;
  return switch (purpose) {
    'CLAIM_RETURN' => RecoveryPurpose.claimReturn,
    'MISDELIVERY_RECOVERY' => RecoveryPurpose.misdeliveryRecovery,
    'FAILED_DELIVERY_RETURN' => RecoveryPurpose.failedDeliveryReturn,
    _ => RecoveryPurpose.other,
  };
}

/// 교환 배송의 역할(배차 0.20.0 `exchange.role`). 교환 하나에 배송이 둘이다(2026-12-11).
enum ExchangeRole {
  /// 재발송 배송 — 새 상품만 건넨다(회수하지 않는다).
  reshipment,

  /// 교환 회수 배송(반품 회수와 같은 RETURN·CLAIM_RETURN) — 고객에게서 기존 상품을 받아 MFC 에 반납.
  pickup,
}

/// 교환 배송(ADR-0087, 배차 0.19.0·0.20.0 `exchange`). 재발송이면 건넬 새 상품·재배달 요청사항, 교환 회수 배송이면
/// 회수할 기존 상품·회수 요청사항. 요청사항은 고객이 쓴 글(각 50자) — 화면에만 보이고 로그에 남기지 않는다.
@immutable
class ExchangeView {
  const ExchangeView({
    required this.claimId,
    required this.role,
    this.recoverItems = const [],
    this.deliverItems = const [],
    this.pickupNote,
    this.redeliveryNote,
  });

  final String claimId;
  final ExchangeRole role;

  /// 교환 회수 배송인가(기존 상품을 받는다).
  bool get pickup => role == ExchangeRole.pickup;

  /// 회수할 기존 상품 — 교환 회수 배송에만(이름은 서버가 주문 요약에서 붙인다 — 없으면 null).
  final List<ReturnItem> recoverItems;

  /// 건넬 새 상품 — 재발송에만. 교환 사건이 아직 안 왔으면 빈 목록.
  final List<ReturnItem> deliverItems;

  /// 회수 요청사항(기존 상품 받을 때) — 교환 회수 배송에만.
  final String? pickupNote;

  /// 재배달 요청사항(새 상품 건넬 때) — 재발송에만.
  final String? redeliveryNote;
}

/// 배차 조회에서 읽는 안내. [pickupNote] 는 고객이 쓴 회수 요청사항(배차 0.21.0 — 반품·교환 회수 배송, 옛 서버면 null).
/// 교환이면 [exchange] 의 요청사항과 같은 글이라 화면은 교환이 아닐 때만 따로 보인다. 로그에 남기지 않는다.
typedef DispatchNotes = ({ExchangeView? exchange, String? pickupNote});

/// 회수할 품목 한 줄(이름은 주문 요약과 맞을 때만).
typedef ReturnItem = ({String? name, int qty});

/// 오배송 회수 — 원래 배송이 놓은 곳.
typedef RecoveryOrigin = ({String? placement, String? detail, int photoCount});

/// 회수지 연락처(`GET /deliveries/{id}/recovery-contact`). 전화는 늘 있고, 주소는 반품 회수만(오배송은 null).
/// 좌표는 배차 정보(`recovery.pickup`). 개인정보 — 디스크·로그에 남기지 않는다.
@immutable
class RecoveryContactView {
  const RecoveryContactView({
    required this.receiverPhone,
    this.receiverName,
    this.roadAddress,
    this.detailAddress,
    this.entranceMethod,
    this.entranceNote,
    this.lat,
    this.lng,
  });

  final String receiverPhone;
  final String? receiverName;
  final String? roadAddress;
  final String? detailAddress;
  final EntranceMethod? entranceMethod;
  final String? entranceNote;
  final double? lat;
  final double? lng;

  String? get addressLine => switch ((roadAddress, detailAddress)) {
    (final r?, final d?) when d.isNotEmpty => '$r $d',
    (final r?, _) => r,
    _ => null,
  };
}

/// 출입 방법(`DropInfo.entranceMethod`).
enum EntranceMethod { free, password, call, other }

/// 라이더용 전달지(`GET /deliveries/{id}/drop-info`, BR-24 회신). 픽업 뒤 ~ 전달 완료 전에만 열린다.
///
/// 개인정보다 — 디스크·로그에 남기지 않고, 화면을 나가면 메모리에서도 지운다(autoDispose provider).
/// 출입 메모는 공동현관 비밀번호일 수 있어 화면에만 보이고 복사·공유하지 않는다.
@immutable
class DropInfo {
  const DropInfo({
    required this.roadAddress,
    this.detailAddress = '',
    this.receiverName,
    this.receiverPhone,
    this.entranceMethod,
    this.entranceNote,
    this.deliveryNote,
    this.lat,
    this.lng,
  });

  final String roadAddress;

  /// 지도 핀(참고 좌표).
  final double? lat;
  final double? lng;
  final String detailAddress;
  final String? receiverName;

  /// 고객 전화번호 그대로(안심번호 없음 — 백엔드 2026-11-14).
  final String? receiverPhone;
  final EntranceMethod? entranceMethod;
  final String? entranceNote;

  /// 배송 요청사항.
  final String? deliveryNote;

  String get addressLine =>
      detailAddress.isEmpty ? roadAddress : '$roadAddress $detailAddress';
}

/// 전달지를 볼 수 없는 이유.
enum DropInfoUnavailable {
  /// 픽업 전·전달 완료 뒤(409 DROP_INFO_CLOSED).
  closed,

  /// 주문 사본이 없다(404 DROP_INFO_NOT_FOUND) — 지원센터 문의.
  notFound,
}

final class DropInfoUnavailableFailure implements Exception {
  const DropInfoUnavailableFailure(this.reason);

  final DropInfoUnavailable reason;
}

/// 고객 연락 기록(전달 실패 등록에 필요 — 고객 사유는 2회 이상). 서버는 통화 여부를 모른다(앱이 기록).
@immutable
class ContactAttempt {
  const ContactAttempt({required this.attemptedAt, required this.answered});

  final DateTime attemptedAt;
  final bool answered;
}

/// 포장 한 개의 인계 진행. 서버가 재고 차감까지 확정한 [handedOver] 만 인계 완료다.
enum HandoverPhase {
  waiting,
  authorizing,
  committing,
  handedOver,

  /// 결과를 모른다. 인계 판정 조회로만 해소한다(다시 스캔해 새 인계를 만들지 않는다).
  checking,
  rejected,

  /// 주문 취소 등으로 출고가 중지됐다.
  stopped,
}

@immutable
class PackageHandover {
  const PackageHandover({
    required this.packageId,
    required this.phase,
    this.handoverId,
    this.rejectCode,
  });

  final String packageId;
  final HandoverPhase phase;
  final String? handoverId;
  final String? rejectCode;
}

/// 스캔 결과(서버에 보내기 전 화면 대조 포함).
enum ScanVerdict { accepted, otherDelivery, duplicate, unreadable }

/// 인계 요청 결과.
@immutable
sealed class HandoverStep {
  const HandoverStep();
}

final class HandoverAuthorized extends HandoverStep {
  const HandoverAuthorized({
    required this.authorizationId,
    required this.fenceVersion,
  });

  final String authorizationId;
  final int fenceVersion;
}

final class HandoverCommitted extends HandoverStep {
  const HandoverCommitted(this.handoverId);

  final String handoverId;
}

final class HandoverRejected extends HandoverStep {
  const HandoverRejected(this.code, {this.attemptsLeft});

  final String code;

  /// 라벨 숫자가 틀렸을 때 남은 횟수(409 HANDOVER_CODE_MISMATCH details `attemptsLeft`). 없으면 null.
  final int? attemptsLeft;
}

/// 라벨 숫자로 받은 인계 허가 — 서버가 숫자로 찾은 포장([packageId])과 그 허가. 확정은 QR 허가와 같다.
final class HandoverCodeAuthorized extends HandoverStep {
  const HandoverCodeAuthorized({
    required this.packageId,
    required this.authorization,
  });

  final String packageId;
  final HandoverAuthorized authorization;
}

final class HandoverUnknown extends HandoverStep {
  const HandoverUnknown();
}

/// 인계 판정 조회 결과.
/// 인계 판정(mfc-fulfillment `handover-resolution`). [ready] = 인계 전이고 살아 있는 허가가 없다(READY).
enum HandoverVerdict { ready, stopped, inProgress, handedOver, unknown }

@immutable
class HandoverResolutionView {
  const HandoverResolutionView({required this.verdict, this.handoverId});

  final HandoverVerdict verdict;
  final String? handoverId;
}

enum CompletionMethod { face, contactless }

enum Placement {
  handedToCustomer,
  frontDoor,
  securityOffice,
  deliveryBox,
  other,
}

enum FailureReason {
  customerAbsent,
  addressError,
  unreachable,
  refused,
  damaged,
  riderIncident,
  other,
}

abstract final class DeliveryCommandKind {
  static const storeArrival = 'store-arrival';
  static const pickup = 'pickup';
  static const customerArrival = 'customer-arrival';
  static const completion = 'completion';
  static const failure = 'failure';

  /// 회수: 회수지에서 받음(사진) → RETURN_PICKED_UP.
  static const returnPickup = 'return-pickup';

  /// 회수: MFC 반납 → RETURNED_TO_STORE.
  static const returnToStore = 'return-store-delivery';
}

/// MFC 반납 인증번호(execution 0.27.0 — 백엔드 회신 2026-11-18-reply-return-handover-code).
/// 그 센터 직원 화면(`GET /return-handovers`)에 뜨는 숫자 4자리를 라이더가 `returns/store-deliveries` 의 `handoverCode` 로 보낸다.
/// 라이더 응답에는 번호가 없다. 반납이 끝날 때까지 유효(시간 제한 없음), 5번 틀리면 잠김 — 직원이 새 번호를 내면 풀린다.
abstract final class ReturnHandoverCode {
  /// 인증번호 자릿수(계약 pattern `^[0-9]{4}$`).
  static const length = 4;

  /// 잠기기까지 틀릴 수 있는 횟수.
  static const maxAttempts = 5;

  /// 422 — 틀림(상태 그대로, details field `attemptsLeft` = 남은 횟수).
  static const mismatch = 'RETURN_HANDOVER_CODE_MISMATCH';

  /// 422 — 5번 틀려 잠김(맞는 번호도 거절, 직원이 새 번호를 내면 풀림).
  static const locked = 'RETURN_HANDOVER_LOCKED';

  /// 422 — 번호 없이 보냄(서버 설정이 켜진 뒤).
  static const required = 'RETURN_HANDOVER_CODE_REQUIRED';

  /// details 의 남은 횟수 필드 이름.
  static const attemptsLeftField = 'attemptsLeft';

  /// 목 모드 인증번호(직원 PDA 에 뜬다고 가정). 목 화면에 함께 보여 시험할 수 있게 한다.
  static const mockCode = '4827';
}

/// 반납 인증번호를 틀렸을 때 서버가 알려 준 남은 횟수(배송별). 현장 큐는 거절 코드만 남기므로
/// (`pmart_core` FieldQueue) 저장소가 Problem details 에서 읽어 여기에 둔다. 번호 자체는 두지 않는다.
final class ReturnAttempts {
  final _left = <String, int>{};

  int? left(String deliveryId) => _left[deliveryId];

  void record(String deliveryId, int? left) {
    if (left == null) {
      _left.remove(deliveryId);
    } else {
      _left[deliveryId] = left;
    }
  }
}

abstract final class HandoverProblemCode {
  static const alreadyHandedOver = 'ALREADY_HANDED_OVER';

  /// 확정 결과 대기 — 거절이 아니라 판정 조회로 풀 대상.
  static const resultPending = 'HANDOVER_RESULT_PENDING';
  static const packageInvalidated = 'PACKAGE_INVALIDATED';
  static const deliveryMismatch = 'DELIVERY_MISMATCH';
  static const fenceActive = 'FENCE_ACTIVE';
  static const handoverNotConfirmed = 'HANDOVER_NOT_CONFIRMED';
  static const evidenceRequired = 'EVIDENCE_REQUIRED';
  static const contactAttemptsRequired = 'CONTACT_ATTEMPTS_REQUIRED';
  static const handoverRiderMismatch = 'HANDOVER_RIDER_MISMATCH';
  static const photoInvalid = 'PHOTO_INVALID';

  /// 409 — 이 배송의 포장 라벨 숫자가 아님(details `attemptsLeft`).
  static const handoverCodeMismatch = 'HANDOVER_CODE_MISMATCH';

  /// 409 — 같은 숫자의 포장이 여럿(옛 6자리 포장에서만) → QR 로.
  static const handoverCodeAmbiguous = 'HANDOVER_CODE_AMBIGUOUS';

  /// 409 — 같은 배송에서 5번 틀려 숫자 입력이 막힘(맞는 번호도 거절) → QR·직원 확인.
  static const handoverCodeLocked = 'HANDOVER_CODE_LOCKED';
}

/// 포장 라벨 숫자(mfc-fulfillment `handoverCode`). 새 포장은 4자리(0.23.0), 그 전 포장은 6자리.
abstract final class PackageLabelNumber {
  static final pattern = RegExp(r'^([0-9]{4}|[0-9]{6})$');

  /// 입력칸 최대 길이(옛 6자리 포장).
  static const maxLength = 6;

  static const attemptsLeftField = 'attemptsLeft';
}

/// 도움요청 유형(지원센터 사건으로 이어진다).
enum HelpCategory {
  customerUnreachable,
  addressIssue,
  goodsIssue,
  photoUploadFailed,
  accident,
  appError,

  /// 점포 대기(포장이 늦음)
  storeWaiting,

  /// 상태 정정(잘못 누름 등)
  statusCorrection,
  other,

  /// 전달 불가 신고가 연 대화(execution 0.14.0 DELIVERY_FAILURE). 라이더가 고르는 유형이 아니다.
  deliveryFailure,
}

/// 도움요청 처리 상태. 접수 ≠ 해결.
enum HelpState { open, inProgress, resolved, unknown }

/// 도움요청 조회 결과(`GET /deliveries/{id}/help-requests/{requestId}`).
/// [caseId] 는 지원센터(사건함) 접수번호 — 사건이 열린 뒤에만 있다.
/// 상담원 처리 메모는 계약상 직원에게만 보여 라이더 앱은 받지 않는다.
typedef HelpStatusView = ({HelpState state, String? caseId});

/// 내가 보낸 도움요청 한 건(목록 조회).
typedef HelpRecord = ({
  String requestId,
  HelpCategory category,
  String? detail,
  DateTime sentAt,
  HelpState state,
  String? caseId,
});

/// 지원센터 대화에서 말한 쪽.
enum SupportSender { rider, agent }

/// 지원센터 대화 한 마디(도움요청 한 건에 딸림). 계약에 아직 없다 — 목에서만(백엔드 요청 §11).
@immutable
class SupportMessage {
  const SupportMessage({
    required this.id,
    required this.sender,
    required this.text,
    required this.at,
    this.masked = false,
  });

  final String id;
  final SupportSender sender;
  final String text;
  final DateTime at;

  /// 지원센터가 가린 메시지(개인정보 등 — 본문 없음).
  final bool masked;
}

/// 상담 대화를 쓸 수 없다(대화 API 를 부를 수 없는 환경).
final class SupportThreadUnavailable implements Exception {
  const SupportThreadUnavailable();
}

/// 배차취소 요청 결과. 접수(202)는 확정이 아니다 — 재배차는 서버가 진행한다.
enum CancelOutcome {
  /// 접수됨(픽업 전): 상품은 점포에 남고 다른 라이더에게 재배차된다.
  accepted,

  /// 픽업 뒤라 배차취소를 할 수 없다(422 PICKED_UP_CASE_REQUIRED) — 지원센터로 안내한다.
  pickedUpCaseRequired,

  /// 서버가 거절했다.
  rejected,

  /// 결과를 모른다. 같은 키로 다시 보낸다.
  unknown,
}
