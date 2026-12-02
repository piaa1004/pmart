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

/// 고객센터 AI 상담 — 새 RAG(rag-query, 2026-11-30). 화면 모양은 그대로(사용자 "새 화면 만들 필요 없다").
/// 문서 질문은 관련 안내(근거 문서 카드), 주문 질문은 서버 문장 + 주문 카드. 서버 값 그대로 보인다.
/// AI 상담은 취소·환불을 하지 않는다 — 안내를 찾지 못하면 "고객센터에 문의 남기기"로 잇는다.
/// 상담 종류(일반 / 주문 건) 고르기, 주문 건이면 최근 주문 고르기 → 질문마다 그 주문(0.10.0 `orderId`, 2026-12-01 되살림).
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
    // 주문 건 문의면 질문마다 고른 주문을 붙인다.
    final orderId = switch (ref.read(chatTopicProvider)) {
      ChatTopicOrder(:final order) => order.orderId,
      _ => null,
    };
    await ref.read(chatProvider.notifier).ask(q, orderId: orderId);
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
    // 종류를 고르기 전(또는 주문을 고르는 중)에는 입력을 막는다(레퍼런스 2-1).
    final canType =
        topic is ChatTopicGeneral ||
        topic is ChatTopicOrder ||
        topic is ChatTopicNoRecentOrder;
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
                      if (topic == null || topic is ChatTopicPickingOrder)
                        _TopicSection(topic: topic),
                    ],
                  ),
                ),
                if (topic case ChatTopicOrder(:final order))
                  Container(
                    key: const ValueKey('chat-topic-bar'),
                    width: double.infinity,
                    color: theme.colorScheme.surfaceContainer,
                    padding: const EdgeInsets.only(left: 16, right: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            // 시스템 주문 ID 는 보이지 않는다(주문 시각, 없으면 상태).
                            l10n.chatOrderTopicBar(_orderWhen(order)),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('chat-topic-change'),
                          onPressed: busy
                              ? null
                              : ref.read(chatTopicProvider.notifier).reset,
                          child: Text(l10n.chatTopicChange),
                        ),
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
/// 고르면 내 말풍선으로 남는다. 주문 건이면 최근 2일 주문을 버튼으로 골라(rag-query 0.10.0) 그 주문으로 묻는다.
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
      ChatTopicPickingOrder() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          mine(l10n.chatTopicOrder, const ValueKey('chat-topic-order-chosen')),
          const _RecentOrderPicker(),
        ],
      ),
      // 레퍼런스 2-4-1: 최근 2일 주문이 없으면 안내 한 줄 뒤 바로 입력(주문 없이 보낸다).
      ChatTopicNoRecentOrder() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          mine(l10n.chatTopicOrder, const ValueKey('chat-topic-order-chosen')),
          Align(
            alignment: Alignment.centerLeft,
            child: _Bubble(
              key: const ValueKey('chat-recent-empty'),
              color: scheme.surfaceContainer,
              child: Text(l10n.chatNoRecentOrdersAsk),
            ),
          ),
        ],
      ),
      ChatTopicOrder(:final order) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          mine(l10n.chatTopicOrder, const ValueKey('chat-topic-order-chosen')),
          mine(
            _orderPickLabel(l10n, order),
            const ValueKey('chat-topic-order-picked'),
          ),
          // 고른 뒤 바로 응답한다(사용자 2026-11-16 "주문 고른 뒤 연결이 안 된다") — 고른 주문(서버 값) +
          // 무엇을 물으면 되는지 + 주문 상세(취소·반품 신청은 거기서, 서버 판정). 질문을 대신 보내지는 않는다.
          Align(
            alignment: Alignment.centerLeft,
            child: _Bubble(
              key: const ValueKey('chat-topic-order-ack'),
              color: scheme.surfaceContainer,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _RecentOrderCard(order: order),
                  Text(l10n.chatOrderPickedPrompt),
                  TextButton(
                    key: const ValueKey('chat-topic-order-detail'),
                    onPressed: () => context.push(
                      '/orders/${Uri.encodeComponent(order.orderId)}',
                    ),
                    child: Text(l10n.chatOrderDetail),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    };
  }
}

/// 고른 주문의 때(주문 시각, 없으면 상태) — 시스템 주문 ID 는 보이지 않는다.
String _orderWhen(ChatRecentOrder o) => switch (o.orderedAt) {
  final at? => formatSeoulDateTime(at),
  null => o.statusLabel,
};

/// 주문 고르기 단추·고른 말풍선: 주문 시각 · 상태.
String _orderPickLabel(AppLocalizations l10n, ChatRecentOrder o) =>
    switch (o.orderedAt) {
      final DateTime t => l10n.chatOrderPick(
        formatSeoulDateTime(t),
        o.statusLabel,
      ),
      null => o.statusLabel,
    };

/// 도착 예정 시간대(서울 날짜·시각 문자열) → 다른 화면과 같은 "11월 15일 (일) 오후 2:00~3:00". 읽지 못하면 null.
String? _arrivalText(ChatRecentOrder o) {
  final (d, s, e) = (o.arrivalDate, o.arrivalStart, o.arrivalEnd);
  if (d == null || s == null || e == null) return null;
  final start = DateTime.tryParse('${d}T$s:00+09:00');
  final end = DateTime.tryParse('${d}T$e:00+09:00');
  if (start == null || end == null) return null;
  return '${formatSeoulDate(start)} ${formatSeoulWindow(start, end)}';
}

class _RecentOrderPicker extends ConsumerWidget {
  const _RecentOrderPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final notifier = ref.read(chatTopicProvider.notifier);
    final orders = ref.watch(chatRecentOrdersProvider);
    final prompt = Align(
      alignment: Alignment.centerLeft,
      child: _Bubble(
        color: theme.colorScheme.surfaceContainer,
        child: Text(l10n.chatPickOrderPrompt),
      ),
    );
    return switch (orders) {
      // 2일 안의 주문이 없으면 안내로 넘어간다(그린 뒤 — 그리는 중엔 상태를 바꾸지 않는다).
      AsyncData(:final value) when value.isEmpty => () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          notifier.noRecentOrder();
        });
        return const SizedBox.shrink();
      }(),
      AsyncData(:final value) => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          prompt,
          for (final o in value)
            _ChoiceButton(
              key: ValueKey('chat-recent-${o.orderId}'),
              label: _orderPickLabel(l10n, o),
              onTap: () => notifier.pickOrder(o),
            ),
          const SizedBox(height: 8),
        ],
      ),
      // 조회 실패는 "주문 없음"으로 보이지 않는다.
      AsyncError() => Align(
        alignment: Alignment.centerLeft,
        child: _Bubble(
          key: const ValueKey('chat-recent-error'),
          color: theme.colorScheme.errorContainer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.chatRecentOrdersFailed),
              TextButton(
                key: const ValueKey('chat-recent-retry'),
                onPressed: () => ref.invalidate(chatRecentOrdersProvider),
                child: Text(l10n.chatRetry),
              ),
            ],
          ),
        ),
      ),
      _ => const Padding(
        padding: EdgeInsets.all(8),
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ),
    };
  }
}

/// 고른 최근 주문 카드(서버 값): 상태 · 주문번호 · 주문 시각·상품 수·금액 · 도착 예정.
class _RecentOrderCard extends StatelessWidget {
  const _RecentOrderCard({required this.order});

  final ChatRecentOrder order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final parts = [
      if (order.orderedAt case final t?) formatSeoulDateTime(t),
      if (order.itemCount case final n?) l10n.chatOrderItems(n),
      if (order.totalAmount case final a?) formatKrw(a),
    ];
    final arrival = switch (_arrivalText(order)) {
      final w? => l10n.chatOrderArrival(w),
      null => null,
    };
    return Card(
      key: ValueKey('chat-recent-card-${order.orderId}'),
      margin: const EdgeInsets.only(bottom: 6),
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
            if (parts.isNotEmpty) Text(parts.join(' · '), style: small),
            if (arrival != null) Text(arrival, style: small),
          ],
        ),
      ),
    );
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
    // 취소·반품·교환 진행 답(0.17)은 orders 가 없다 — 그때는 claims 로 판단한다.
    final unavailable =
        answer.state == ChatAnswerState.order &&
        (answer.claimsStatus ??
                answer.ordersStatus ??
                ChatOrdersStatus.unavailable) ==
            ChatOrdersStatus.unavailable;
    // 고른 주문 + 정책 질문(orderPolicy, 2026-12-02 사용자 "고쳐줘"): 서버 안내 문장을 맨 위에, 그 주문의 클레임은 주문 카드 아래에.
    final policyNote = [
      if (answer.policyNote case final n?) ...[
        Text(
          n,
          key: const ValueKey('chat-policy-note'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
      ],
    ];
    final policyClaims = [
      for (final c in answer.policyClaims) ...[
        const SizedBox(height: 8),
        _ClaimCard(claim: c),
      ],
    ];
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
                ...policyNote,
                Text(l10n.chatNoAnswer, key: const ValueKey('chat-no-answer')),
                if (answer.ordersStatus == ChatOrdersStatus.ready)
                  for (final o in answer.orders) ...[
                    const SizedBox(height: 8),
                    _OrderCard(order: o),
                  ],
                ...policyClaims,
                _HandoffButton(question: turn.question),
              ],
            ),
            // 문서 질문 — 고객은 답 문장 없이 관련 안내(근거 문서)만. 답 문장이 오면 그대로 앞에.
            ChatAnswerState.evidence => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...policyNote,
                Text(text.isNotEmpty ? text : l10n.chatEvidenceIntro),
                // 안내 카드는 모두 접어 두고 "관련 안내 N개 보기"로 편다(사용자 2026-12-02 — 백오피스 근거 접기처럼).
                if (answer.evidence.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  _EvidenceList(
                    evidence: answer.evidence,
                    orderId: turn.orderId,
                  ),
                ],
                // 0.10.0: 고른 주문으로 방법·정책을 물으면 그 주문의 지금 상태도 온다(READY 일 때만).
                if (answer.ordersStatus == ChatOrdersStatus.ready)
                  for (final o in answer.orders) ...[
                    const SizedBox(height: 8),
                    _OrderCard(order: o),
                  ],
                ...policyClaims,
              ],
            ),
            // 주문 질문 — 서버가 정한 문장 그대로 + 주문 카드.
            ChatAnswerState.order => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (text.isNotEmpty)
                  Text(text)
                // 서버 문장 없이 주문 카드만 오면 안내 한 줄(사용자 2026-12-02 — 답을 지어내지 않고 카드 보는 법만).
                else if (answer.ordersStatus == ChatOrdersStatus.ready &&
                    answer.orders.isNotEmpty)
                  Text(
                    l10n.chatOrderCardGuide,
                    key: const ValueKey('chat-order-guide'),
                  ),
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
                if (answer.claimsStatus == ChatOrdersStatus.ready)
                  for (final c in answer.claims) ...[
                    const SizedBox(height: 8),
                    _ClaimCard(claim: c),
                  ],
              ],
            ),
          },
        ],
      ),
    );
  }
}

/// 안내 카드 묶음: 처음엔 모두 접힘, "관련 안내 N개 보기 / 접기"로 펴고 접는다(사용자 2026-12-02).
class _EvidenceList extends StatefulWidget {
  const _EvidenceList({required this.evidence, this.orderId});

  final List<ChatEvidence> evidence;

  /// 상담에서 고른 주문(주문 안내 카드 → 그 주문 상세).
  final String? orderId;

  @override
  State<_EvidenceList> createState() => _EvidenceListState();
}

class _EvidenceListState extends State<_EvidenceList> {
  var _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final toggle = TextButton(
      key: const ValueKey('chat-evidence-more'),
      onPressed: () => setState(() => _open = !_open),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        minimumSize: const Size(0, 36),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _open
                ? l10n.chatEvidenceLess
                : l10n.chatEvidenceMore(widget.evidence.length),
          ),
          const SizedBox(width: 2),
          PmartLineIcon(
            _open ? PmartLineIcons.chevronUp : PmartLineIcons.chevronDown,
            size: 16,
          ),
        ],
      ),
    );
    // 처음엔 모두 접어 두고 "관련 안내 N개 보기"로 편다(사용자 2026-12-02 "기본으로 이 근거들을 접으라고 전부").
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        toggle,
        if (_open)
          for (final e in widget.evidence) ...[
            const SizedBox(height: 8),
            _EvidenceCard(evidence: e, orderId: widget.orderId),
          ],
      ],
    );
  }
}

/// 안내 한 조각: 제목(FAQ 는 질문) + 본문 미리보기 3줄(넘치면 …).
/// FAQ 는 누르면 그 FAQ 상세(faqId, BR-117 — 없으면 그 질문으로 찾기), 앱 화면이 이어진 안내(appScreen, BR-118)는 그 화면으로,
/// 그 밖 안내는 눌러서 전문을 펴고 접는다.
class _EvidenceCard extends StatefulWidget {
  const _EvidenceCard({required this.evidence, this.orderId});

  final ChatEvidence evidence;

  /// 상담에서 고른 주문 — 주문 안내(ORDERS)면 그 주문 상세로.
  final String? orderId;

  @override
  State<_EvidenceCard> createState() => _EvidenceCardState();
}

class _EvidenceCardState extends State<_EvidenceCard> {
  var _full = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final e = widget.evidence;
    final body = e.content?.trim() ?? '';
    final heading = e.heading?.trim() ?? '';
    final title = e.isFaq && heading.isNotEmpty ? heading : e.title;
    final small = theme.textTheme.bodySmall;
    // FAQ 가 아닌 안내에 앱 화면이 이어져 있으면(BR-118) 그 화면으로 간다
    final screen = e.isFaq ? null : e.appScreen;
    final orderDetail =
        screen == ChatAppScreen.orders && widget.orderId != null;
    return Card(
      key: const ValueKey('chat-evidence'),
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: e.isFaq
            ? () => context.push(switch (e.faqId) {
                // BR-117(0.18.0): 그 FAQ 상세로 바로
                final id? => '/support/faqs/${Uri.encodeComponent(id)}',
                // faqId 가 없으면(옛 응답) 그 질문으로 찾기
                null =>
                  '/support/faqs?q=${Uri.encodeQueryComponent(heading.isNotEmpty ? heading : e.title)}',
              })
            : screen != null
            ? () {
                final to = screen.location(orderId: widget.orderId);
                // 주문내역 목록은 하단 탭 — 위에 쌓지 못해 탭으로 옮긴다(대화 기록은 앱에 남아 상담으로 돌아오면 그대로).
                to == '/orders' ? context.go(to) : context.push(to);
              }
            : body.isEmpty
            ? null
            : () => setState(() => _full = !_full),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              if (body.isEmpty)
                Text(l10n.chatNoBody, style: small)
              else if (_full)
                MarkdownBody(
                  data: body,
                  styleSheet: MarkdownStyleSheet.fromTheme(theme),
                )
              else
                Text(
                  markdownPreview(body),
                  key: const ValueKey('chat-evidence-preview'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              if (body.isNotEmpty || e.isFaq || screen != null) ...[
                const SizedBox(height: 6),
                Text(
                  e.isFaq
                      ? l10n.chatEvidenceOpenFaq
                      : screen != null
                      ? l10n.chatEvidenceGoTo(
                          orderDetail ? 'orderDetail' : screen.name,
                        )
                      : _full
                      ? l10n.chatEvidenceLess
                      : l10n.chatEvidenceReadAll,
                  key: screen != null
                      ? ValueKey('chat-evidence-go-${screen.name}')
                      : null,
                  style: small?.copyWith(color: theme.colorScheme.primary),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 마크다운 본문을 미리보기용 한 덩어리 글로(표·제목·목록·강조·링크 기호를 뺀다). 전문은 FAQ 화면·펼치기에서.
@visibleForTesting
String markdownPreview(String md) => md
    .split('\n')
    .where((l) => !RegExp(r'^\s*\|?\s*:?-{3,}').hasMatch(l)) // 표 구분줄
    .map(
      (l) => l
          .replaceAll(RegExp(r'^\s*(#{1,6}|>|[-*+]|\d+\.)\s+'), '')
          .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
          .replaceAll(RegExp(r'[*_`]'), '')
          .replaceAll('|', ' '),
    )
    .join(' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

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

/// 취소·반품·교환 진행 카드(서버 값, 0.17): 종류·상태·주문번호·상품·접수·회수 기한·환불. 누르면 그 접수 상세(`/claims/:id`).
/// 주문 카드와 같은 모양. 가능 여부는 단정하지 않는다(서버 문구 그대로).
class _ClaimCard extends StatelessWidget {
  const _ClaimCard({required this.claim});

  final ChatClaim claim;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    String at(DateTime t) => '${formatSeoulDate(t)} ${formatSeoulTime(t)}';
    return Card(
      key: ValueKey('chat-claim-${claim.claimId}'),
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () =>
            context.push('/claims/${Uri.encodeComponent(claim.claimId)}'),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.chatClaimTitle(claim.typeLabel, claim.stateLabel),
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (claim.orderNumber case final n?)
                Text(l10n.chatOrderNumber(n), style: small),
              if (claim.productSummary case final p?) Text(p, style: small),
              if (claim.openedAt case final t?)
                Text(l10n.chatClaimOpenedAt(at(t)), style: small),
              if (claim.returnDeadlineAt case final t?)
                Text(l10n.chatClaimReturnDeadline(at(t)), style: small),
              if (claim.refundLabel case final r?) Text(r, style: small),
            ],
          ),
        ),
      ),
    );
  }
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
