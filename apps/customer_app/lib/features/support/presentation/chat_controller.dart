import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pmart_core/pmart_core.dart';

import '../../../shared/providers.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/chat_repository.dart';
import '../data/mock_chat_repository.dart';
import '../domain/chat.dart';

final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => switch (ref.watch(envProvider)) {
    PmartEnv.mock => MockChatRepository(),
    PmartEnv.local => ApiChatRepository(ref.watch(dioProvider)),
  },
);

/// AI 상담 대화(이 앱 실행 동안, 기기에 저장하지 않는다). 계정이 바뀌면 비운다.
/// 서버는 앞 질문을 기억하지 않는다(대화 이력 없음) — 질문 하나에 답 하나.
/// 새 질문 = 새 Idempotency-Key. 결과를 모르면 그 질문의 키로만 다시 보낸다(같은 답).
class ChatController extends Notifier<List<ChatTurn>> {
  @override
  List<ChatTurn> build() {
    ref.watch(sessionProvider); // 로그인·로그아웃·계정 변경 → 대화를 비운다
    return const [];
  }

  bool get busy => state.any((t) => t.status == ChatTurnStatus.sending);

  /// 질문을 보낸다. 보내는 중인 질문이 있으면 받지 않는다.
  Future<void> ask(String question) async {
    final q = question.trim();
    if (q.isEmpty || busy) return;
    final key = IdempotencyKey.generate();
    state = [
      ...state,
      ChatTurn(id: key.value, question: q, status: ChatTurnStatus.sending),
    ];
    await _send(key.value);
  }

  /// 결과를 모르는 질문을 같은 키로 다시 확인한다.
  Future<void> recheck(String turnId) async {
    final turn = _turn(turnId);
    if (turn == null || turn.status != ChatTurnStatus.unknown || busy) return;
    _replace(turn.copyWith(status: ChatTurnStatus.sending));
    await _send(turnId);
  }

  ChatTurn? _turn(String id) {
    for (final t in state) {
      if (t.id == id) return t;
    }
    return null;
  }

  void _replace(ChatTurn next) {
    state = [for (final t in state) t.id == next.id ? next : t];
  }

  Future<void> _send(String turnId) async {
    final turn = _turn(turnId);
    if (turn == null) return;
    final repo = ref.read(chatRepositoryProvider);
    ChatTurn result;
    try {
      final answer = await repo.ask(turn.question, key: IdempotencyKey(turnId));
      result = turn.copyWith(status: ChatTurnStatus.answered, answer: answer);
    } on ProblemFailure catch (f) {
      result = turn.copyWith(
        status: ChatTurnStatus.rejected,
        rejectCode: f.problem.code,
        rejectStatus: f.problem.status,
        serverDetail: f.problem.detail,
      );
    } on PmartFailure {
      result = turn.copyWith(status: ChatTurnStatus.unknown);
    }
    if (!ref.mounted) return;
    _replace(result);
  }
}

final chatProvider = NotifierProvider<ChatController, List<ChatTurn>>(
  ChatController.new,
);

/// 상담 종류. null = 아직 고르지 않음(입력 칸을 막고 두 버튼을 보인다). 계정이 바뀌면 처음으로.
class ChatTopicController extends Notifier<ChatTopic?> {
  @override
  ChatTopic? build() {
    ref.watch(sessionProvider);
    return null;
  }

  void chooseGeneral() => _settle(const ChatTopicGeneral());

  void chooseOrder() => _settle(const ChatTopicOrder());

  void reset() => state = null;

  /// 정해진 종류는 대화 기록에도 남긴다 — 그때까지의 질문 수 자리에(한 줄 시간순으로 그린다).
  void _settle(ChatTopic topic) {
    ref.read(chatTopicLogProvider.notifier).add((
      topic: topic,
      at: ref.read(chatProvider).length,
    ));
    state = topic;
  }
}

final chatTopicProvider = NotifierProvider<ChatTopicController, ChatTopic?>(
  ChatTopicController.new,
);

/// 대화 중 고른 상담 종류(시간순). [at] = 고를 때까지 있던 질문 수 — 그 질문들 뒤에 그린다. 계정이 바뀌면 비운다.
typedef ChatLoggedTopic = ({ChatTopic topic, int at});

class ChatTopicLog extends Notifier<List<ChatLoggedTopic>> {
  @override
  List<ChatLoggedTopic> build() {
    ref.watch(sessionProvider);
    return const [];
  }

  void add(ChatLoggedTopic entry) => state = [...state, entry];
}

final chatTopicLogProvider =
    NotifierProvider<ChatTopicLog, List<ChatLoggedTopic>>(ChatTopicLog.new);
