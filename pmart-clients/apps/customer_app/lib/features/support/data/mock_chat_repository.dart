import 'package:pmart_core/pmart_core.dart';

import '../domain/chat.dart';
import 'chat_repository.dart';

/// 목이 질문마다 고르는 결과.
enum MockChatScenario {
  /// 안내 문서를 찾음(답 문장 없이 근거만 — 고객).
  evidence,

  /// NO_ANSWER.
  noAnswer,

  /// ORDER · READY.
  order,

  /// ORDER · NO_MATCH.
  orderNoMatch,

  /// ORDER · UNAVAILABLE.
  orderUnavailable,

  /// ORDER · READY 인데 서버 문장 없음(카드만).
  orderNoText,

  /// 취소·반품·교환 진행(0.17) · READY 1건.
  claim,

  /// 취소·반품·교환 진행 · READY 0건.
  claimNone,

  /// 취소·반품·교환 진행 · UNAVAILABLE.
  claimUnavailable,

  /// 서버는 답을 만들었는데 응답이 유실(첫 전송만).
  lostOnce,
  rateLimited,
}

/// ⚠ 화면 개발·시험용 목. 실제 상담이 아니다 — 문서·주문은 지어낸 예시다.
/// 계약(rag-query 0.10.0)의 뜻만 흉내 낸다: 같은 키 = 같은 답, 고객 문서 질문은 answer=null(근거만),
/// 주문 질문은 정해진 문장 + 주문, 고른 주문(orderId)으로 방법을 물으면 문서 답 + 그 주문 상태.
final class MockChatRepository implements ChatRepository {
  MockChatRepository({
    this.latency = const Duration(milliseconds: 500),
    MockChatScenario Function(String question)? script,
  }) : _script = script ?? tagScript;

  final Duration latency;
  final MockChatScenario Function(String question) _script;

  /// 목 모드에서 질문에 넣어 결과를 고르는 꼬리표.
  static const tags = <String, MockChatScenario>{
    '#근거없음': MockChatScenario.noAnswer,
    '#주문없음': MockChatScenario.orderNoMatch,
    '#주문장애': MockChatScenario.orderUnavailable,
    '#주문문장없음': MockChatScenario.orderNoText,
    '#주문': MockChatScenario.order,
    '#클레임없음': MockChatScenario.claimNone,
    '#클레임장애': MockChatScenario.claimUnavailable,
    '#클레임': MockChatScenario.claim,
    '#응답유실': MockChatScenario.lostOnce,
    '#제한': MockChatScenario.rateLimited,
  };

  static MockChatScenario tagScript(String question) {
    for (final e in tags.entries) {
      if (question.contains(e.key)) return e.value;
    }
    return MockChatScenario.evidence;
  }

  // 주문 시각은 지금 기준(채팅의 "최근 2일" 조건에 들도록 — 사용자 2026-11-23).
  static List<ChatRecentOrder> get recent => [
    ChatRecentOrder(
      orderId: 'order-seed-4',
      orderNumber: '11112222',
      statusLabel: '상품 준비 중',
      orderedAt: DateTime.now().toUtc().subtract(const Duration(hours: 2)),
      itemCount: 3,
      totalAmount: 18900,
      arrivalDate: '2026-11-15',
      arrivalStart: '14:00',
      arrivalEnd: '15:00',
    ),
    ChatRecentOrder(
      orderId: 'order-seed-1',
      orderNumber: '33334444',
      statusLabel: '배송 완료',
      orderedAt: DateTime.now().toUtc().subtract(const Duration(hours: 30)),
      itemCount: 2,
      totalAmount: 9800,
    ),
  ];

  final _byKey = <String, ChatAnswer>{};
  final _lostOnce = <String>{};

  /// 서버가 처리한 질문 수(같은 키 재전송은 세지 않는다)와 보낸 키·주문.
  int answered = 0;
  final sentKeys = <String>[];
  final sentOrderIds = <String?>[];

  /// 시험용: 다음 최근 주문 조회를 한 번 실패시킨다.
  bool failNextRecentOrders = false;

  /// 시험용: 최근 주문이 없는 고객.
  bool noRecentOrders = false;

  /// 시험용: 주문은 있지만 모두 2일보다 오래된 고객.
  bool onlyOldOrders = false;

  Future<void> _wait() =>
      latency == Duration.zero ? Future.value() : Future.delayed(latency);

  @override
  Future<List<ChatRecentOrder>> recentOrders({int size = 5}) async {
    await _wait();
    if (failNextRecentOrders) {
      failNextRecentOrders = false;
      throw const ProblemFailure(
        Problem(status: 503, code: 'DEPENDENCY_UNAVAILABLE'),
      );
    }
    if (onlyOldOrders) {
      return [
        ChatRecentOrder(
          orderId: 'order-old',
          statusLabel: '배송 완료',
          orderedAt: DateTime.now().toUtc().subtract(const Duration(days: 3)),
        ),
      ];
    }
    return noRecentOrders ? const [] : recent.take(size).toList();
  }

  @override
  Future<ChatAnswer> ask(
    String question, {
    String? orderId,
    required IdempotencyKey key,
  }) async {
    await _wait();
    sentKeys.add(key.value);
    sentOrderIds.add(orderId);
    final saved = _byKey[key.value];
    if (saved != null) return saved; // 같은 키 = 같은 답(다시 세지 않는다)
    final scenario = _script(question);
    if (scenario == MockChatScenario.rateLimited) {
      throw const ProblemFailure(
        Problem(
          status: 429,
          code: ChatProblemCode.rateLimited,
          detail: '[목] 질문이 너무 빨라요. 잠시 뒤에 다시 물어봐 주세요.',
        ),
      );
    }
    answered += 1;
    final made = switch (scenario) {
      MockChatScenario.noAnswer => const ChatAnswer(
        state: ChatAnswerState.noAnswer,
      ),
      MockChatScenario.order => ChatAnswer(
        state: ChatAnswerState.order,
        answer:
            '[목] 주문번호 11112222(목 라면 외 1건): 배송 중. 도착 예정 11월 30일 13:00~14:00.',
        ordersStatus: ChatOrdersStatus.ready,
        orders: [
          ChatOrder(
            orderId: 'order-seed-4',
            orderNumber: '11112222',
            statusLabel: '배송 중',
            productSummary: '[목] 라면 외 1건',
            arrivalStart: DateTime.utc(2026, 11, 30, 4),
            arrivalEnd: DateTime.utc(2026, 11, 30, 5),
            totalAmount: 18900,
            confirmedAt: DateTime.utc(2026, 11, 30, 3, 10),
          ),
        ],
      ),
      MockChatScenario.orderNoMatch => const ChatAnswer(
        state: ChatAnswerState.order,
        answer: '[목] 찾은 주문이 없어요. 주문번호를 확인해 주세요.',
        ordersStatus: ChatOrdersStatus.noMatch,
      ),
      MockChatScenario.orderUnavailable => const ChatAnswer(
        state: ChatAnswerState.order,
        answer: '[목] 주문 정보를 지금 가져오지 못했어요.',
        ordersStatus: ChatOrdersStatus.unavailable,
      ),
      MockChatScenario.orderNoText => ChatAnswer(
        state: ChatAnswerState.order,
        ordersStatus: ChatOrdersStatus.ready,
        orders: [
          ChatOrder(
            orderId: orderId ?? 'order-seed-4',
            orderNumber: '11112222',
            statusLabel: '상품 준비 중',
            productSummary: '[목] 라면 외 2건',
          ),
        ],
      ),
      // 0.17 클레임 진행 답: exit ORDER, orders 없음, claims.
      MockChatScenario.claim => ChatAnswer(
        state: ChatAnswerState.order,
        answer: '[목] 반품 1건 — 회수 중, 환불 대기.',
        claimsStatus: ChatOrdersStatus.ready,
        claims: [
          ChatClaim(
            claimId: 'claim-seed-1',
            typeLabel: '반품',
            stateLabel: '회수 중',
            orderNumber: '33334444',
            productSummary: '[목] 우유 외 1건',
            openedAt: DateTime.utc(2026, 12, 1, 5, 10),
            returnDeadlineAt: DateTime.utc(2026, 12, 8, 5, 10),
            refundLabel: '환불 대기',
          ),
        ],
      ),
      MockChatScenario.claimNone => const ChatAnswer(
        state: ChatAnswerState.order,
        answer: '[목] 접수된 취소·반품·교환이 없어요.',
        claimsStatus: ChatOrdersStatus.ready,
      ),
      MockChatScenario.claimUnavailable => const ChatAnswer(
        state: ChatAnswerState.order,
        answer: '[목] 취소·반품·교환 진행을 지금 가져오지 못했어요.',
        claimsStatus: ChatOrdersStatus.unavailable,
      ),
      _ => ChatAnswer(
        state: ChatAnswerState.evidence,
        // 1순위 FAQ(긴 본문 — 미리보기 3줄), 그다음 안내 문서, 본문 없는 조각.
        evidence: const [
          // faqId 는 목 FAQ 저장소의 것(누르면 그 FAQ 상세 — BR-117).
          ChatEvidence(
            title: '[목] 자주 묻는 질문 > 취소',
            heading: '주문을 취소하고 싶어요',
            isFaq: true,
            faqId: 'faq-cancel-1',
            content:
                '**[목 안내]** 상품 준비 전에는 앱의 주문 상세에서 바로 취소할 수 있어요. '
                '상품 준비가 시작되면 앱에서 취소할 수 없고, 받은 뒤 반품으로 신청해 주세요. '
                '취소가 확정되면 결제 수단에 따라 환불까지 며칠 걸릴 수 있어요. '
                '예약배달은 배달 시간 전 정해진 때까지 취소할 수 있어요.\n\n'
                '| 상태 | 취소 |\n| --- | --- |\n| 주문 확인 | 가능 |\n| 상품 준비 중 | 불가 |',
          ),
          ChatEvidence(
            title: '[목] 포인트 > 적립',
            content: '[목 안내] 배송 완료 뒤 결제 금액의 일부가 포인트로 쌓여요.\n\n| 항목 | 내용 |\n| --- | --- |\n| 예시 | 지어낸 값 |',
          ),
          ChatEvidence(title: '[목] 포인트 > 사용'),
          // 앱 이용 안내 — 주문 화면이 이어짐(BR-118). 정책 페이지가 아니라 앱은 펴기·접기로(2026-12-02).
          ChatEvidence(
            title: '[목] 반품·교환 정책 > 신청하기',
            content: '[목 안내] 주문 상세에서 반품·교환을 신청할 수 있어요.',
            appScreen: ChatAppScreen.orders,
          ),
        ],
        // 0.15·0.17: 고른 주문 + 정책 질문이면 서버 안내 문장(orderPolicy.note)과 그 주문의 클레임.
        policyNote: orderId == null
            ? null
            : '[목] 취소할 수 있는지는 주문 상태에 따라 취소 신청에서 확정돼요.',
        policyClaims: [
          if (orderId != null)
            ChatClaim(
              claimId: 'claim-seed-2',
              typeLabel: '취소',
              stateLabel: '접수',
              orderNumber: '11112222',
              productSummary: '[목] 라면 외 2건',
              openedAt: DateTime.utc(2026, 12, 2, 0, 30),
            ),
        ],
        // 0.10.0: 주문을 골라 방법·정책을 물으면 문서 답 + 그 주문의 지금 상태.
        ordersStatus: orderId == null ? null : ChatOrdersStatus.ready,
        orders: [
          if (orderId != null)
            ChatOrder(
              orderId: orderId,
              orderNumber: '11112222',
              statusLabel: '상품 준비 중',
              productSummary: '[목] 라면 외 2건',
            ),
        ],
      ),
    };
    _byKey[key.value] = made;
    if (scenario == MockChatScenario.lostOnce && _lostOnce.add(key.value)) {
      throw UnknownResultFailure(requestId: key.value);
    }
    return made;
  }
}
