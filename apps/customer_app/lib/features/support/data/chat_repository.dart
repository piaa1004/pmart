import 'package:dio/dio.dart';
import 'package:pmart_api_rag_query/pmart_api_rag_query.dart' as api;
import 'package:pmart_core/pmart_core.dart';

import '../../../shared/providers.dart' show sourceSystem;
import '../domain/chat.dart';

/// 고객센터 AI 상담 — 새 RAG(게이트웨이 `POST /api/v1/rag-searches`, rag-query 0.5.0). 실패는 [PmartFailure] 로 던진다.
/// 질문·답변을 로그에 남기지 않는다.
abstract interface class ChatRepository {
  /// 회원 고객 토큰으로 묻는다(범위는 서버가 토큰으로 — 고객 안내 문서·자기 주문). 같은 키로 다시 보내면 같은 답.
  /// 400 `VALIDATION_FAILED`(질문 없음·500자 초과), 403(비회원).
  Future<ChatAnswer> ask(String question, {required IdempotencyKey key});
}

final class ApiChatRepository implements ChatRepository {
  ApiChatRepository(Dio dio)
    : _api = api.PmartApiRagQuery(dio: dio).getRagSearchesApi();

  final api.RagSearchesApi _api;

  @override
  Future<ChatAnswer> ask(String question, {required IdempotencyKey key}) async {
    final res = await pmartGuard(
      () => _api.ragSearchForUser(
        idempotencyKey: key.value,
        xSourceSystem: sourceSystem,
        ragSearchForUserRequest: api.RagSearchForUserRequest(
          question: question,
        ),
        extra: commandOptions(key).extra,
      ),
    );
    return chatAnswerFromContract(
      res.data ?? (throw UnknownResultFailure(requestId: key.value)),
    );
  }
}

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
        ChatEvidence(title: h.sectionPath, content: h.content),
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
  );
}
