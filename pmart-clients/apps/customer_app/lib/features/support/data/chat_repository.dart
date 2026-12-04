import 'package:dio/dio.dart';
import 'package:pmart_api_hybrid_query/pmart_api_hybrid_query.dart' as api;
import 'package:pmart_core/pmart_core.dart';

import '../../../shared/providers.dart' show sourceSystem;
import '../domain/chat.dart';

/// 고객센터 AI 상담 — 새 RAG(게이트웨이 `POST /api/v1/rag-searches`, rag-query 0.10.0). 실패는 [PmartFailure] 로 던진다.
/// 질문·답변을 로그에 남기지 않는다. 대화 이력·이어 묻기(0.9.0)는 쓰지 않는다(사용자 2026-12-01 — 고객앱 구조 아님).
abstract interface class ChatRepository {
  /// 회원 고객 토큰으로 묻는다(범위는 서버가 토큰으로 — 고객 안내 문서·자기 주문). 같은 키로 다시 보내면 같은 답.
  /// [orderId] = "주문 건에 대한 문의"로 고른 주문 — 주문 질문이면 그 주문으로 답, 방법·정책 질문이면 문서 답 + 그 주문 상태.
  /// 남의·없는 주문은 오류 없이 orders NO_MATCH. 400 `VALIDATION_FAILED`(질문 없음·500자 초과), 403(비회원).
  Future<ChatAnswer> ask(
    String question, {
    String? orderId,
    required IdempotencyKey key,
  });

  /// `GET /rag-recent-orders` — "주문 건에 대한 문의"에서 고를 본인 최근 주문(최근 확정 순, 최대 10).
  /// 403(비회원), 503(주문 조회 장애 — 빈 목록과 구분).
  Future<List<ChatRecentOrder>> recentOrders({int size = 5});
}

final class ApiChatRepository implements ChatRepository {
  ApiChatRepository(Dio dio) : this._(api.PmartApiHybridQuery(dio: dio));

  ApiChatRepository._(api.PmartApiHybridQuery root)
    : _api = root.getRagSearchesApi(),
      _orders = root.getOrdersApi();

  final api.RagSearchesApi _api;
  final api.OrdersApi _orders;

  @override
  Future<ChatAnswer> ask(
    String question, {
    String? orderId,
    required IdempotencyKey key,
  }) async {
    final res = await pmartGuard(
      () => _api.ragSearchForUser(
        idempotencyKey: key.value,
        xSourceSystem: sourceSystem,
        ragSearchForUserRequest: api.RagSearchForUserRequest(
          question: question,
          orderId: orderId,
        ),
        extra: commandOptions(key).extra,
      ),
    );
    return chatAnswerFromContract(
      res.data ?? (throw UnknownResultFailure(requestId: key.value)),
    );
  }

  @override
  Future<List<ChatRecentOrder>> recentOrders({int size = 5}) async {
    final res = await pmartGuard(() => _orders.listRagRecentOrders(size: size));
    final data = res.data ?? (throw const ContractViolationFailure('본문 없음'));
    return [for (final o in data.items) chatRecentOrderFromContract(o)];
  }
}

ChatRecentOrder chatRecentOrderFromContract(api.OrderBrief o) =>
    ChatRecentOrder(
      orderId: o.orderId,
      orderNumber: o.orderNumber,
      statusLabel: o.statusLabel,
      orderedAt: o.orderedAt,
      itemCount: o.itemCount,
      totalAmount: o.totalAmount,
      arrivalDate: o.arrivalWindow?.date,
      arrivalStart: o.arrivalWindow?.start,
      arrivalEnd: o.arrivalWindow?.end,
    );

ChatAnswer chatAnswerFromContract(api.RagSearchResult r) {
  final state =
      ChatAnswerState.fromWire(r.exit.value) ??
      (throw ContractViolationFailure('exit 값 이상: ${r.exit.value}'));
  final orders = r.orders;
  return ChatAnswer(
    state: state,
    answer: r.answer,
    evidence: [
      for (final h in r.evidence)
        ChatEvidence(
          title: h.sectionPath,
          content: h.content,
          heading: h.heading,
          // 벡터 결과는 documentType 이 비어도 FAQ 문서면 faqId 가 온다(0.18.0)
          isFaq:
              h.documentType == api.HitDocumentTypeEnum.FAQ ||
              (h.faqId?.isNotEmpty ?? false),
          faqId: (h.faqId?.isNotEmpty ?? false) ? h.faqId : null,
          appScreen: ChatAppScreen.fromWire(h.appScreen?.value),
        ),
    ],
    ordersStatus: switch (orders) {
      final o? =>
        ChatOrdersStatus.fromWire(o.status.value) ??
            (throw ContractViolationFailure(
              'orders.status 값 이상: ${o.status.value}',
            )),
      null => null,
    },
    orders: [
      for (final o
          in orders?.items ?? const <api.RagSearchResultOrdersItemsInner>[])
        ChatOrder(
          orderId: o.orderId,
          orderNumber: o.orderNumber,
          statusLabel: o.statusLabel,
          productSummary: o.productSummary,
          arrivalStart: o.arrivalStart,
          arrivalEnd: o.arrivalEnd,
          totalAmount: o.totalAmount,
          confirmedAt: o.confirmedAt,
        ),
    ],
    // 0.17: "반품 어떻게 됐어?" — 취소·반품·교환 진행(본인 것만, 서버가 토큰으로 정함)
    claimsStatus: switch (r.claims) {
      final c? =>
        ChatOrdersStatus.fromWire(c.status.value) ??
            (throw ContractViolationFailure(
              'claims.status 값 이상: ${c.status.value}',
            )),
      null => null,
    },
    claims: [
      for (final c
          in r.claims?.items ?? const <api.RagSearchResultClaimsItemsInner>[])
        _claim(c),
    ],
    // 고른 주문 + 정책 질문(0.15·0.17): 서버 안내 문장과 그 주문의 클레임
    policyNote: switch (r.orderPolicy?.note.trim()) {
      final n? when n.isNotEmpty => n,
      _ => null,
    },
    policyClaims: [
      for (final c
          in r.orderPolicy?.claims ??
              const <api.RagSearchResultClaimsItemsInner>[])
        _claim(c),
    ],
  );
}

ChatClaim _claim(api.RagSearchResultClaimsItemsInner c) => ChatClaim(
  claimId: c.claimId,
  typeLabel: c.typeLabel,
  stateLabel: c.stateLabel,
  orderNumber: c.orderNumber,
  openedAt: c.openedAt,
  returnDeadlineAt: c.returnDeadlineAt,
  refundLabel: c.refundLabel,
  productSummary: c.productSummary,
);
