import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:pmart_core/pmart_core.dart' show PmartEnv;
import 'package:pmart_ui/pmart_ui.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/providers.dart';
import '../../checkout/presentation/checkout_controller.dart'
    show clockProvider;
import '../../address/presentation/address_screens.dart' show LoginRequired;
import '../../auth/domain/auth.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/mock_chat_repository.dart';
import '../domain/chat.dart';
import '../domain/inquiry.dart' show InquiryOrigin;
import 'chat_controller.dart';
import 'inquiry_screens.dart' show InquiryFormArgs;

/// 고객센터 AI 상담 — 새 RAG(rag-query 0.5.0, 2026-11-30). 화면 모양은 그대로(사용자 "새 화면 만들 필요 없다").
/// 문서 질문은 관련 안내(근거 문서 카드), 주문 질문은 서버 문장 + 주문 카드. 서버 값 그대로 보인다.
/// AI 상담은 취소·환불을 하지 않는다 — 안내를 찾지 못하면 "고객센터에 문의 남기기"로 잇는다.
/// 옛 상담 종류 고르기(일반 / 주문 건)·최근 주문 고르기는 대신할 API 가 없어 뺐다(주문은 질문으로 — "내 주문 언제 와요?").
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send() async {
    final q = _input.text.trim();
    if (q.isEmpty) return;
    _input.clear();
    await ref.read(chatProvider.notifier).ask(q);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final member = ref.watch(sessionProvider) is MemberSession;
    final turns = ref.watch(chatProvider);
    final busy = turns.any((t) => t.status == ChatTurnStatus.sending);
    final mock = ref.watch(envProvider) == PmartEnv.mock;
    final topic = ref.watch(chatTopicProvider);
    final log = ref.watch(chatTopicLogProvider);
    // 종류를 고르기 전에는 입력을 막는다(레퍼런스 2-1).
    final canType = topic != null;
    ref.listen(chatProvider, (_, _) => _toEnd());
    ref.listen(chatTopicProvider, (_, _) => _toEnd());
    return Scaffold(
      appBar: AppBar(title: Text(l10n.supportChat)),
      body: !member
          ? LoginRequired(message: l10n.chatLoginNeeded)
          : Column(
              children: [
                // 레퍼런스 2: 머리 아래 "상담센터 ··· ⟳ 상담종료" 줄
                Container(
                  key: const ValueKey('chat-header'),
                  padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: theme.colorScheme.primaryContainer,
                        child: PmartLineIcon(
                          PmartLineIcons.headset,
                          size: 16,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.chatCenterName,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        key: const ValueKey('chat-end'),
                        style: TextButton.styleFrom(
                          foregroundColor: theme.colorScheme.onSurface,
                          visualDensity: VisualDensity.compact,
                          // 레퍼런스 고객센터 2-1: "상담종료"는 보통 굵기(테마 labelLarge 는 w600).
                          textStyle: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        onPressed: busy
                            ? null
                            : () async {
                                final ok = await showPmartConfirm(
                                  context,
                                  title: l10n.chatEndTitle,
                                  confirmLabel: l10n.chatEnd,
                                  cancelLabel: l10n.cancelConfirmNo,
                                  confirmKey: const ValueKey('chat-end-ok'),
                                );
                                if (ok ?? false) {
                                  ref.invalidate(chatProvider);
                                  // 고른 상담 종류 기록("일반 문의" 등)도 비운다 — 안 비우면 종료 뒤에도 남는다(사용자 2026-11-20).
                                  ref.invalidate(chatTopicLogProvider);
                                  ref.read(chatTopicProvider.notifier).reset();
                                }
                              },
                        icon: const PmartLineIcon(
                          PmartLineIcons.refresh,
                          size: 16,
                        ),
                        label: Text(l10n.chatEnd),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.all(16),
                    children: [
                      // 레퍼런스 2: 가운데 날짜 줄 → "상담센터" 이름표 + 회색 인사 말풍선
                      Center(
                        child: Text(
                          DateFormat('y년 M월 d일', 'ko').format(
                            toSeoulWallClock(ref.watch(clockProvider)()),
                          ),
                          key: const ValueKey('chat-date'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 10.5,
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        l10n.chatCenterName,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 260),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            l10n.chatIntro,
                            key: const ValueKey('chat-intro'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 16,
                            ),
                          ),
                        ),
                      ),
                      if (mock)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            l10n.chatMockNote(
                              MockChatRepository.tags.keys.join(' '),
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      const SizedBox(height: 12),
                      // 한 줄 시간순(사용자 2026-11-16): 고른 종류는 고른 자리에 남고, 질문·답은 그 뒤에,
                      // 지금 고르는 선택지는 맨 끝에.
                      for (var i = 0; i <= turns.length; i++) ...[
                        for (final e in log)
                          if (e.at == i) _TopicSection(topic: e.topic),
                        if (i < turns.length) _Turn(turn: turns[i]),
                      ],
                      if (topic == null) const _TopicSection(topic: null),
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('chat-input'),
                            controller: _input,
                            enabled: !busy && canType,
                            maxLength: chatQuestionMax,
                            minLines: 1,
                            maxLines: 4,
                            // 레퍼런스 2: 둥근 회색 칸(글자 수 숨김) + 동그란 ↑ 보내기
                            decoration: InputDecoration(
                              hintStyle: Theme.of(context)
                                  .inputDecorationTheme
                                  .hintStyle
                                  ?.copyWith(fontSize: 15.5),
                              hintText: canType
                                  ? l10n.chatHint
                                  : l10n.chatChooseTopicHint,
                              counterText: '',
                              isDense: true,
                              filled: true,
                              fillColor: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainer,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 11,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(22),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          key: const ValueKey('chat-send'),
                          style: FilledButton.styleFrom(
                            shape: const CircleBorder(),
                            padding: EdgeInsets.zero,
                            minimumSize: const Size.square(40),
                            fixedSize: const Size.square(40),
                          ),
                          onPressed:
                              busy || !canType || _input.text.trim().isEmpty
                              ? null
                              : _send,
                          child: Semantics(
                            label: l10n.chatSend,
                            child: const RotatedBox(
                              quarterTurns: 1,
                              child: PmartLineIcon(
                                PmartLineIcons.back,
                                size: 20,
                                strokeWidth: 2.4,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _Turn extends ConsumerWidget {
  const _Turn({required this.turn});

  final ChatTurn turn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      key: ValueKey('chat-turn-${turn.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: _Bubble(
            color: scheme.primaryContainer,
            child: Text(turn.question),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: switch (turn.status) {
            ChatTurnStatus.sending => _Bubble(
              color: scheme.surfaceContainer,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(l10n.chatSending),
                ],
              ),
            ),
            ChatTurnStatus.unknown => _Bubble(
              key: const ValueKey('chat-unknown'),
              color: scheme.surfaceContainer,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.chatUnknown),
                  TextButton(
                    key: const ValueKey('chat-recheck'),
                    onPressed: () =>
                        ref.read(chatProvider.notifier).recheck(turn.id),
                    child: Text(l10n.chatRecheck),
                  ),
                ],
              ),
            ),
            ChatTurnStatus.rejected => _Bubble(
              key: const ValueKey('chat-rejected'),
              color: scheme.errorContainer,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_rejectText(l10n, turn)),
                  // 요청 제한에 걸려도 문의는 남길 수 있다.
                  if (turn.rejectCode == ChatProblemCode.rateLimited)
                    _HandoffButton(question: turn.question),
                ],
              ),
            ),
            ChatTurnStatus.answered => _Answer(
              turn: turn,
              answer: turn.answer!,
            ),
          },
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// 상담 종류 고르기(레퍼런스 2-1·2-4): 처음엔 오른쪽에 "일반 문의"·"주문 건에 대한 문의" 버튼,
/// 고르면 내 말풍선으로 남는다. 주문 건이면 상담센터가 "주문번호나 상품을 함께 적어 달라"고 답한다
/// (새 RAG 에 최근 주문 목록 API 가 없어 주문 버튼 대신 — BR-115 #7, 생기면 버튼을 다시 붙인다).
class _TopicSection extends ConsumerWidget {
  const _TopicSection({required this.topic});

  final ChatTopic? topic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(chatTopicProvider.notifier);
    Widget mine(String text, Key key) => Align(
      alignment: Alignment.centerRight,
      child: _Bubble(
        key: key,
        color: scheme.primaryContainer,
        child: Text(text),
      ),
    );
    return switch (topic) {
      null => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _ChoiceButton(
            key: const ValueKey('chat-topic-general'),
            label: l10n.chatTopicGeneral,
            onTap: notifier.chooseGeneral,
          ),
          _ChoiceButton(
            key: const ValueKey('chat-topic-order'),
            label: l10n.chatTopicOrder,
            onTap: notifier.chooseOrder,
          ),
          const SizedBox(height: 8),
        ],
      ),
      ChatTopicGeneral() => mine(
        l10n.chatTopicGeneral,
        const ValueKey('chat-topic-general-chosen'),
      ),
      ChatTopicOrder() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          mine(l10n.chatTopicOrder, const ValueKey('chat-topic-order-chosen')),
          Align(
            alignment: Alignment.centerLeft,
            child: _Bubble(
              key: const ValueKey('chat-topic-order-guide'),
              color: scheme.surfaceContainer,
              child: Text(l10n.chatOrderAskGuide),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    };
  }
}

/// 오른쪽 정렬 테두리 버튼(레퍼런스의 선택지 모양).
class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.75,
      ),
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.onSurface,
          side: BorderSide(color: Theme.of(context).colorScheme.onSurface),
          // 레퍼런스(2-1·2-4): 얇은 테두리, 모서리 4dp, 보통 굵기, 높이 약 38dp.
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: const Size(0, 38),
          alignment: Alignment.centerLeft,
          textStyle: Theme.of(context).textTheme.bodyLarge
              ?.copyWith(fontWeight: FontWeight.w400),
        ),
        child: Text(label, textAlign: TextAlign.start),
      ),
    ),
  );
}

String _rejectText(AppLocalizations l10n, ChatTurn t) => switch (t.rejectCode) {
  // 서버 안내 문장이 있으면 그대로.
  ChatProblemCode.rateLimited => switch (t.serverDetail?.trim()) {
    final String d when d.isNotEmpty => d,
    _ => l10n.chatRateLimited,
  },
  _ when t.rejectStatus == 403 => l10n.chatLoginNeeded,
  _ => l10n.chatRejected,
};

class _Bubble extends StatelessWidget {
  const _Bubble({super.key, required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    constraints: BoxConstraints(
      maxWidth: MediaQuery.sizeOf(context).width * 0.82,
    ),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(14),
    ),
    // 레퍼런스 고객센터 2: 말풍선 글자 약 16sp
    child: DefaultTextStyle.merge(
      style: const TextStyle(fontSize: 16),
      child: child,
    ),
  );
}

class _Answer extends StatelessWidget {
  const _Answer({required this.turn, required this.answer});

  final ChatTurn turn;
  final ChatAnswer answer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final text = answer.answer?.trim() ?? '';
    // 주문 질문인데 주문 결과가 없으면 조회 불가로 다룬다(빈 결과로 보이지 않는다).
    final unavailable =
        answer.state == ChatAnswerState.order &&
        (answer.ordersStatus ?? ChatOrdersStatus.unavailable) ==
            ChatOrdersStatus.unavailable;
    return _Bubble(
      key: ValueKey('chat-answer-${answer.state.name}'),
      color: theme.colorScheme.surfaceContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          switch (answer.state) {
            // 관련 안내를 찾지 못함 → 고객센터 문의로 잇는다.
            ChatAnswerState.noAnswer => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.chatNoAnswer, key: const ValueKey('chat-no-answer')),
                _HandoffButton(question: turn.question),
              ],
            ),
            // 문서 질문 — 고객은 답 문장 없이 관련 안내(근거 문서)만. 답 문장이 오면 그대로 앞에.
            ChatAnswerState.evidence => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text.isNotEmpty ? text : l10n.chatEvidenceIntro),
                for (final e in answer.evidence) ...[
                  const SizedBox(height: 8),
                  _EvidenceCard(evidence: e),
                ],
              ],
            ),
            // 주문 질문 — 서버가 정한 문장 그대로 + 주문 카드.
            ChatAnswerState.order => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (text.isNotEmpty) Text(text),
                if (unavailable)
                  Text(
                    l10n.chatOrdersUnavailable,
                    key: const ValueKey('chat-orders-unavailable'),
                    style: theme.textTheme.bodySmall,
                  ),
                if (answer.ordersStatus == ChatOrdersStatus.ready)
                  for (final o in answer.orders) ...[
                    const SizedBox(height: 8),
                    _OrderCard(order: o),
                  ],
              ],
            ),
          },
        ],
      ),
    );
  }
}

/// 근거 안내 문서 한 조각: 문서 위치(제목) + 본문(마크다운, 링크는 열지 않는다).
class _EvidenceCard extends StatelessWidget {
  const _EvidenceCard({required this.evidence});

  final ChatEvidence evidence;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final body = evidence.content?.trim() ?? '';
    return Card(
      key: const ValueKey('chat-evidence'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              evidence.title,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            if (body.isNotEmpty)
              MarkdownBody(
                data: body,
                styleSheet: MarkdownStyleSheet.fromTheme(theme),
              )
            else
              Text(l10n.chatNoBody, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _HandoffButton extends StatelessWidget {
  const _HandoffButton({required this.question});

  final String question;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    key: const ValueKey('chat-handoff'),
    // 질문은 서버에 남지 않는다 — 문의 본문 초안으로 넣어 준다(고객이 고칠 수 있다).
    onPressed: () => context.push(
      '/support/inquiries/new',
      extra: InquiryFormArgs(
        bodyDraft: question,
        origin: InquiryOrigin.assistantHandoff,
      ),
    ),
    child: Text(AppLocalizations.of(context).chatHandoff),
  );
}

/// 주문 카드(서버 값): 주문번호·상태·상품 요약·도착 예정·금액. 누르면 그 주문 상세.
class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order});

  final ChatOrder order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final (start, end) = (order.arrivalStart, order.arrivalEnd);
    final arrival = start != null && end != null
        ? l10n.chatOrderArrival(
            '${formatSeoulDate(start)} ${formatSeoulWindow(start, end)}',
          )
        : null;
    final small = theme.textTheme.bodySmall;
    return Card(
      key: ValueKey('chat-order-${order.orderId}'),
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () =>
            context.push('/orders/${Uri.encodeComponent(order.orderId)}'),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                order.statusLabel,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (order.orderNumber case final n?)
                Text(l10n.chatOrderNumber(n), style: small),
              if (order.productSummary case final p?) Text(p, style: small),
              if (arrival != null) Text(arrival, style: small),
              if (order.totalAmount case final a?)
                Text(formatKrw(a), style: small),
            ],
          ),
        ),
      ),
    );
  }
}
