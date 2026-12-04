import 'package:flutter/foundation.dart';

/// 고객센터 AI 상담 — 새 RAG(rag-query-service `POST /rag-searches`, 회원 고객 토큰. 0.10.0 부터 고른 주문 `orderId`).
/// 백엔드 요청 2026-11-30 customer-rag-migration(사용자 "고객앱도 새 RAG 로"). 옛 customer-assistant 는 2026-11-29 중지.
/// 질문 하나씩 답한다(대화 이력 없음 — 앞 질문을 기억하지 않는다). AI 상담은 취소·환불을 실행하지 않는다.
/// - 문서 질문: 답 문장 없이(고객은 answer=null) 근거 안내 문서(최대 3)를 보인다.
/// - 주문 질문: 서버가 정한 문장(모델 아님) + 주문 카드. 범위(자기 주문·숨긴 주문 제외)는 서버가 토큰으로 정한다.
/// 답·근거·주문 상태 문구는 서버 값 그대로 — 앱이 지어내지 않는다.

/// 계약 한도.
const chatQuestionMax = 500;

/// 계약 `exit`.
enum ChatAnswerState {
  /// ES·HYBRID — 안내 문서를 찾았다(고객은 답 문장 없이 근거만).
  evidence,

  /// NO_ANSWER — 관련 안내를 찾지 못했다.
  noAnswer,

  /// ORDER — 주문 질문(정해진 문장 + 주문).
  order;

  /// 모르는 값은 null(계약 위반으로 다룬다 — 답으로 그리지 않는다).
  static ChatAnswerState? fromWire(String? wire) => switch (wire) {
    'ES' || 'HYBRID' => evidence,
    'NO_ANSWER' => noAnswer,
    'ORDER' => order,
    _ => null,
  };
}

/// 근거 안내 문서 한 조각(계약 `Hit`). [content] 는 마크다운(표가 섞일 수 있다), 없을 수 있다.
@immutable
class ChatEvidence {
  const ChatEvidence({
    required this.title,
    this.content,
    this.heading,
    this.isFaq = false,
    this.faqId,
    this.appScreen,
  });

  /// 문서 위치(`sectionPath`, 예 "포인트 > 적립").
  final String title;
  final String? content;

  /// 조각 제목(`heading`) — FAQ 조각이면 질문 하나(rag-customer 색인, 조각 하나 = 질문 하나).
  final String? heading;

  /// FAQ 조각(`documentType == FAQ` 또는 `faqId` 있음) — 누르면 FAQ 화면으로 잇는다.
  final bool isFaq;

  /// (hybrid-query 0.18.0 BR-117) `GET /rag-faqs/{faqId}` 와 같은 ID — 있으면 그 FAQ 상세로 바로, 없으면 질문으로 찾기.
  final String? faqId;

  /// (0.19.0 BR-118) 이 안내와 같은 내용의 앱 화면 — 있으면 누르면 그 화면으로, 없으면 카드 안에서 펴기.
  final ChatAppScreen? appScreen;
}

/// 안내 카드가 잇는 앱 화면(계약 `Hit.appScreen`, 사용자 결정 2026-12-02 "(나) 기능 화면 연결"). 경로는 앱이 정한다.
enum ChatAppScreen {
  myInfo,
  withdrawal,
  wishlist,
  terms,
  support,
  addresses,
  orders,
  claims,
  notificationSettings,
  reviews;

  /// 모르는 값은 null(카드 안 펴기로 — 엉뚱한 화면으로 보내지 않는다).
  static ChatAppScreen? fromWire(String? wire) => switch (wire) {
    'MY_INFO' => myInfo,
    'WITHDRAWAL' => withdrawal,
    'WISHLIST' => wishlist,
    'TERMS' => terms,
    'SUPPORT' => support,
    'ADDRESSES' => addresses,
    'ORDERS' => orders,
    'CLAIMS' => claims,
    'NOTIFICATION_SETTINGS' => notificationSettings,
    'REVIEWS' => reviews,
    _ => null,
  };

  /// 앱 경로. 주문(ORDERS)은 고른 주문([orderId])이 있으면 그 주문 상세.
  String location({String? orderId}) => switch (this) {
    myInfo => '/me/info',
    withdrawal => '/me/withdrawal',
    wishlist => '/me/wishlist',
    terms => '/me/terms',
    support => '/support',
    addresses => '/addresses',
    orders when orderId != null => '/orders/${Uri.encodeComponent(orderId)}',
    orders => '/orders',
    claims => '/claims',
    notificationSettings => '/notifications/settings',
    reviews => '/reviews',
  };
}

/// 주문 질문의 결과 상태(계약 `orders.status`).
enum ChatOrdersStatus {
  ready,

  /// 찾은 주문이 없다 — 서버 문장 그대로.
  noMatch,

  /// 주문을 지금 조회하지 못했다 — 0건으로 보이지 않는다(다시 묻기 안내).
  unavailable;

  static ChatOrdersStatus? fromWire(String? wire) => switch (wire) {
    'READY' => ready,
    'NO_MATCH' => noMatch,
    'UNAVAILABLE' => unavailable,
    _ => null,
  };
}

/// 주문 요약(서버가 응답 때마다 새로 읽은 값). 상태 이름은 서버 문구([statusLabel], 주문 목록과 같음) 그대로.
@immutable
class ChatOrder {
  const ChatOrder({
    required this.orderId,
    required this.statusLabel,
    this.orderNumber,
    this.productSummary,
    this.arrivalStart,
    this.arrivalEnd,
    this.totalAmount,
    this.confirmedAt,
  });

  final String orderId;

  /// 화면용 주문번호(8자리). 없으면 보이지 않는다(시스템 주문 ID 는 보이지 않는다).
  final String? orderNumber;
  final String statusLabel;

  /// 첫 상품 이름(+ 외 n건).
  final String? productSummary;
  final DateTime? arrivalStart;
  final DateTime? arrivalEnd;
  final int? totalAmount;
  final DateTime? confirmedAt;
}

/// 취소·반품·교환 진행 한 건(hybrid-query 0.17 `claims.items` — 회원 본인·숨기지 않은 것, 접수 최근 순 최대 5).
/// 상태·환불 문구는 서버 문구 그대로. 가능 여부를 앱이 단정하지 않는다.
@immutable
class ChatClaim {
  const ChatClaim({
    required this.claimId,
    required this.typeLabel,
    required this.stateLabel,
    this.orderNumber,
    this.openedAt,
    this.returnDeadlineAt,
    this.refundLabel,
    this.productSummary,
  });

  final String claimId;

  /// 취소·반품·교환.
  final String typeLabel;
  final String stateLabel;
  final String? orderNumber;
  final DateTime? openedAt;

  /// 반품 회수 기한(서버 값).
  final DateTime? returnDeadlineAt;
  final String? refundLabel;
  final String? productSummary;
}

@immutable
class ChatAnswer {
  const ChatAnswer({
    required this.state,
    this.answer,
    this.evidence = const [],
    this.ordersStatus,
    this.orders = const [],
    this.claimsStatus,
    this.claims = const [],
    this.policyNote,
    this.policyClaims = const [],
  });

  final ChatAnswerState state;

  /// 답 문장. 고객의 문서 질문은 null(근거만), 주문 질문은 서버가 정한 문장.
  final String? answer;
  final List<ChatEvidence> evidence;

  /// 주문 질문일 때만. 주문 질문인데 없으면 조회 불가로 다룬다(빈 결과로 보이지 않는다).
  final ChatOrdersStatus? ordersStatus;
  final List<ChatOrder> orders;

  /// 취소·반품·교환 진행 질문일 때만(0.17 — exit ORDER, orders 없음). 상태 값은 orders 와 같은 3가지.
  final ChatOrdersStatus? claimsStatus;
  final List<ChatClaim> claims;

  /// 고른 주문 + 정책·방법 질문("이 주문 취소할 수 있어요?")일 때 서버가 정한 안내(`orderPolicy.note`, 0.15) —
  /// 가능 여부를 단정하지 않는 문장. 그 밖 null.
  final String? policyNote;

  /// 그 주문에 이미 접수된 취소·반품·교환(`orderPolicy.claims`, 0.17). 못 읽었거나 없으면 빈 목록.
  final List<ChatClaim> policyClaims;
}

/// "주문 건에 대한 문의"에서 고르는 최근 주문(rag-query 0.10.0 `GET /rag-recent-orders` OrderBrief).
/// 시스템 주문 ID 는 고객에게 보이지 않는다 — 화면용 [orderNumber](8자리, 없을 수 있다)·주문 시각·상태로 구분한다.
@immutable
class ChatRecentOrder {
  const ChatRecentOrder({
    required this.orderId,
    required this.statusLabel,
    this.orderNumber,
    this.orderedAt,
    this.itemCount,
    this.totalAmount,
    this.arrivalDate,
    this.arrivalStart,
    this.arrivalEnd,
  });

  final String orderId;
  final String? orderNumber;
  final String statusLabel;
  final DateTime? orderedAt;
  final int? itemCount;
  final int? totalAmount;

  /// 도착 예정 시간대(Asia/Seoul 벽시계 문자열 그대로 — 서버가 만든 값).
  final String? arrivalDate;
  final String? arrivalStart;
  final String? arrivalEnd;
}

/// 상담 종류(레퍼런스 "채팅 상담 선택 — 일반 문의 / 주문 건에 대한 문의").
/// 주문 건이면 질문마다 고른 주문의 `orderId` 를 붙인다(rag-query 0.10.0, 2026-12-01 — 옛 customer-assistant 와 같은 흐름).
sealed class ChatTopic {
  const ChatTopic();
}

/// 일반 문의(주문 없이 묻는다).
final class ChatTopicGeneral extends ChatTopic {
  const ChatTopicGeneral();
}

/// 주문 건에 대한 문의 — 아직 주문을 고르는 중.
final class ChatTopicPickingOrder extends ChatTopic {
  const ChatTopicPickingOrder();
}

/// 주문 건에 대한 문의를 골랐지만 최근 2일 안의 주문이 없다(레퍼런스 고객센터 2-4-1, 사용자 2026-11-23) —
/// "최근 2일 내 주문이 확인되지 않습니다. 어떤 문의 사항이 있으신가요?" 뒤 바로 입력, 질문은 주문 없이 보낸다.
final class ChatTopicNoRecentOrder extends ChatTopic {
  const ChatTopicNoRecentOrder();
}

/// 주문 건에 대한 문의 — 고른 주문으로 묻는다.
final class ChatTopicOrder extends ChatTopic {
  const ChatTopicOrder(this.order);

  final ChatRecentOrder order;
}

abstract final class ChatProblemCode {
  static const rateLimited = 'RATE_LIMITED';
}

/// 질문 한 번의 진행.
enum ChatTurnStatus {
  sending,
  answered,

  /// 서버가 거절했다(확정).
  rejected,

  /// 답을 받았는지 모른다(타임아웃·5xx) — 같은 키로만 다시 확인한다.
  unknown,
}

@immutable
class ChatTurn {
  const ChatTurn({
    required this.id,
    required this.question,
    required this.status,
    this.orderId,
    this.answer,
    this.rejectCode,
    this.rejectStatus,
    this.serverDetail,
  });

  /// 질문의 Idempotency-Key 값(화면 키로도 쓴다).
  final String id;
  final String question;

  /// 주문 건 문의로 고른 주문(같은 키로 다시 보낼 때도 같은 주문).
  final String? orderId;
  final ChatTurnStatus status;
  final ChatAnswer? answer;
  final String? rejectCode;
  final int? rejectStatus;

  /// 거절 때 서버가 준 안내 문장(요청 제한 — 그대로 보여도 된다).
  final String? serverDetail;

  ChatTurn copyWith({
    ChatTurnStatus? status,
    ChatAnswer? answer,
    String? rejectCode,
    int? rejectStatus,
    String? serverDetail,
  }) => ChatTurn(
    id: id,
    question: question,
    orderId: orderId,
    status: status ?? this.status,
    answer: answer ?? this.answer,
    rejectCode: rejectCode ?? this.rejectCode,
    rejectStatus: rejectStatus ?? this.rejectStatus,
    serverDetail: serverDetail ?? this.serverDetail,
  );
}
