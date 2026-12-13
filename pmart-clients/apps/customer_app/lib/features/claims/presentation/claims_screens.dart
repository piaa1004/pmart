import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:pmart_core/pmart_core.dart' show PmartFailure, ProblemCode;
import 'package:pmart_ui/pmart_ui.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/order_status.dart';
import '../../../shared/ui_state_of.dart';
import '../../checkout/domain/checkout.dart';
import '../../checkout/presentation/checkout_controller.dart';
import '../../catalog/presentation/widgets/product_image_by_id.dart';
import '../../checkout/presentation/delivery_select_screen.dart'
    show seoulDate, slotDayLabel, windowText;
import '../../orders/domain/orders.dart';
import '../../orders/presentation/orders_providers.dart';
import '../domain/claims.dart';
import 'claims_controller.dart';
import 'return_fee_section.dart';
import '../../../shared/notice.dart';

/// [type] 이 반품이면 진행 중 문구를 반품용으로(회수·검수·환불 — 취소 문구를 쓰지 않는다).
/// 교환(claim 0.17.0, ADR-0087)은 교환 문구로 — [reshipment] 가 있으면(상세) 재발송 결과까지 가른다.
String claimStateText(
  AppLocalizations l10n,
  ClaimState s, {
  ClaimType? type,
  ReshipmentView? reshipment,
}) => switch (s) {
  _ when type == ClaimType.exchange => exchangeStateText(l10n, s, reshipment),
  ClaimState.inProgress when type == ClaimType.returnItems =>
    l10n.clReturnInProgress,
  ClaimState.opened => l10n.clOpened,
  // 출고 중지 확인(STOP_PENDING)은 내부 단계라 고객에게는 "확인 중"으로만 보인다(2026-11-02 결정).
  ClaimState.underReview || ClaimState.stopPending => l10n.clUnderReview,
  ClaimState.decided => l10n.clDecided,
  ClaimState.inProgress => l10n.clInProgress,
  ClaimState.closed => l10n.clClosed,
  ClaimState.withdrawn => l10n.clWithdrawn,
  ClaimState.rejected => l10n.clRejected,
  ClaimState.feePending => l10n.clFeePending,
  ClaimState.recoveryFailed => l10n.clRecoveryFailed,
  ClaimState.cancelled => l10n.clCancelled,
  ClaimState.unknown => l10n.osUnknown,
};

/// 교환 상태 문구. 서버 상태 그대로만 — 접수 ≠ 승인, 보냄은 재발송 출고 작업이 생긴 뒤(FULFILLMENT_CREATED)만.
/// claim 0.18.0: 교환은 재발송 결과와 기존 상품 회수(센터 도착)가 모두 끝나야 CLOSED — 끝났다는 말은 CLOSED 에서만.
String exchangeStateText(
  AppLocalizations l10n,
  ClaimState s,
  ReshipmentView? reshipment,
) => switch (s) {
  ClaimState.opened => l10n.clOpened,
  // 냉장·냉동(또는 온도대 모름) 품목 — 상담원이 사진·사유를 본 뒤 진행(결정 3).
  ClaimState.underReview || ClaimState.decided => l10n.clExchangeUnderReview,
  ClaimState.feePending => l10n.clExchangeFeePending,
  // 재고가 없어 교환이 취소돼도 기존 상품 회수는 그대로 한다(0.18.0) — 회수가 끝날 때까지 진행 중.
  ClaimState.inProgress when reshipment?.state == ReshipmentState.outOfStock =>
    l10n.clExchangeOutOfStock,
  ClaimState.inProgress when reshipment?.shipped ?? false =>
    l10n.clExchangeShipped,
  ClaimState.inProgress => l10n.clExchangeInProgress,
  ClaimState.closed => l10n.clExchangeClosed,
  ClaimState.cancelled when reshipment?.state == ReshipmentState.outOfStock =>
    l10n.clExchangeOutOfStock,
  ClaimState.cancelled => l10n.clExchangeCancelled,
  ClaimState.rejected => l10n.clExchangeRejected,
  ClaimState.withdrawn => l10n.clWithdrawn,
  ClaimState.stopPending => l10n.clUnderReview,
  ClaimState.recoveryFailed => l10n.clRecoveryFailed,
  ClaimState.unknown => l10n.osUnknown,
};

/// 교환 상세의 상태 아래 안내 한 줄(서버 상태 그대로). 없으면 null.
String? exchangeNoteText(AppLocalizations l10n, ClaimView c) {
  final r = c.reshipment;
  return switch (c.state) {
    ClaimState.underReview || ClaimState.decided => l10n.clExchangeReviewNote,
    ClaimState.inProgress when r?.state == ReshipmentState.outOfStock =>
      l10n.clExchangeOutOfStockPickupNote,
    ClaimState.inProgress => l10n.clExchangeInProgressNote,
    ClaimState.closed when r != null && r.cancelledLines.isNotEmpty =>
      l10n.clExchangePartlyCancelledNote,
    ClaimState.cancelled when r?.state == ReshipmentState.outOfStock =>
      l10n.clExchangeOutOfStockNote,
    _ => null,
  };
}

/// 기존 상품 회수 단계 문구(claim 0.18.0 교환 회수 배송 — 반품과 같은 PickupState).
String pickupStageText(AppLocalizations l10n, PickupStage s) => switch (s) {
  PickupStage.requested => l10n.clPickupRequested,
  PickupStage.onTheWay => l10n.clPickupOnTheWay,
  PickupStage.arrived => l10n.clPickupArrived,
  PickupStage.failed => l10n.clPickupFailed,
};

/// 주문 상세의 처리 내역 줄 제목. 모르는 종류는 일반 제목으로.
String claimTypeText(AppLocalizations l10n, ClaimType t) => switch (t) {
  ClaimType.cancel => l10n.claimTypeCancel,
  ClaimType.returnItems => l10n.claimTypeReturn,
  ClaimType.exchange => l10n.claimTypeExchange,
  ClaimType.unknown => l10n.claimTitle,
};

String cancelRejectText(AppLocalizations l10n, String code) => switch (code) {
  'ORDER_NOT_CANCELLABLE' || 'NOT_CANCELLABLE' => l10n.cancelNotCancellable,
  'QUANTITY_EXCEEDS_AVAILABLE' => l10n.cancelQtyExceeded,
  'DUPLICATE_CLAIM' => l10n.cancelDuplicate,
  ClaimProblemCode.partialCancelNotAllowed => l10n.cancelPartialNotAllowed,
  ClaimProblemCode.unsupportedAction ||
  ClaimProblemCode.notImplemented => l10n.cancelUnsupported,
  _ => l10n.checkoutRejected,
};

/// 이 거절은 주문 상태가 바뀌었다는 뜻이라 주문 상세를 다시 불러온다(handoff 2026-10-31 §3).
bool _refreshOrderOn(String code) =>
    code == 'ORDER_NOT_CANCELLABLE' ||
    code == 'QUANTITY_EXCEEDS_AVAILABLE' ||
    code == ClaimProblemCode.partialCancelNotAllowed;

/// SCR-CANCEL-001. 주문 전체 취소만(부분 취소 없음). 버튼은 접수일 뿐 취소 완료가 아니다.
class CancelScreen extends ConsumerStatefulWidget {
  const CancelScreen({super.key, required this.orderId});

  final String orderId;

  @override
  ConsumerState<CancelScreen> createState() => _CancelScreenState();
}

class _CancelScreenState extends ConsumerState<CancelScreen> {
  CancelReason _reason = CancelReason.changeOfMind;
  String? _message;
  bool _unknown = false;

  Future<void> _submit(OrderDetail order, List<CancelLine> lines) async {
    final l10n = AppLocalizations.of(context);
    final outcome = await ref
        .read(cancelRequesterProvider(widget.orderId))
        .submit(order.orderId, lines, _reason);
    if (!mounted) return;
    switch (outcome) {
      case CommandDone(:final value):
        ref.invalidate(orderDetailProvider(widget.orderId));
        context.pushReplacement('/claims/${value.claimId}');
      case CommandRejected(:final code)
          when code == ClaimProblemCode.duplicateClaim:
        // 이미 취소가 진행 중이다(자동 취소 포함) — 안내하고 그 처리 내역으로 보낸다(백엔드 공지 2026-11-07 C4)
        final messenger = ScaffoldMessenger.of(context);
        ClaimView? found;
        try {
          found = await ref
              .read(claimsRepositoryProvider)
              .findActiveCancel(widget.orderId);
        } on PmartFailure {
          found = null; // 찾지 못하면 이 화면에 안내만 남긴다
        }
        if (!mounted) return;
        ref.invalidate(orderDetailProvider(widget.orderId));
        if (found != null) {
          messenger.notice(l10n.cancelDuplicate);
          context.pushReplacement('/claims/${found.claimId}');
          return;
        }
        setState(() {
          _unknown = false;
          _message = l10n.cancelDuplicate;
        });
      case CommandRejected(:final code):
        setState(() {
          _unknown = false;
          _message = cancelRejectText(l10n, code);
        });
        if (_refreshOrderOn(code)) {
          ref.invalidate(orderDetailProvider(widget.orderId));
        }
      case CommandUnknown():
        setState(() {
          _unknown = true;
          _message = l10n.cancelUnknown;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final provider = orderDetailProvider(widget.orderId);
    // 레퍼런스 9-1 4: 가운데 작은 창 — 제목 "주문을 취소할까요?", 사유(계약 필수), 오른쪽 아래 [아니요][주문취소]
    // 사용자 레퍼런스 2026-11-26(예약 주문 취소): 둥근 흰 창, 굵은 큰 제목, [아니요] 글자 + [주문취소] 검정 채움 단추.
    // 사유는 계약 필수(CreateClaimRequest.reason)라 남긴다.
    return Dialog(
      key: const ValueKey('cancel-dialog'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: UiStateView<OrderDetail>(
          state: uiStateOf(ref.watch(provider)),
          onRetry: () => ref.invalidate(provider),
          ready: (context, order) {
            final lines = cancelLinesOf(order);
            final qtyByLine = {
              for (final c in lines ?? const <CancelLine>[])
                c.orderLineId: c.qty,
            };
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 24, 18, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.cancelConfirmTitle,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    switch (lines) {
                      null => l10n.cancelQtyUnavailable,
                      [] => l10n.cancelNothingLeft,
                      _ => l10n.cancelWholeOrderNote,
                    },
                    key: const ValueKey('cancel-scope'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  for (final l in order.lines)
                    if (qtyByLine[l.orderLineId] case final q?)
                      Padding(
                        key: ValueKey('cancel-line-${l.orderLineId}'),
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                l.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium,
                              ),
                            ),
                            Text(
                              l10n.cancelLineQty(l.shownQty(q)),
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                  const SizedBox(height: 12),
                  Text(
                    l10n.cancelReason,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  RadioGroup<CancelReason>(
                    groupValue: _reason,
                    onChanged: (r) => setState(() => _reason = r ?? _reason),
                    child: Column(
                      children: [
                        for (final r in CancelReason.values)
                          RadioListTile<CancelReason>(
                            value: r,
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            contentPadding: EdgeInsets.zero,
                            title: Text(switch (r) {
                              CancelReason.changeOfMind =>
                                l10n.reasonChangeOfMind,
                              CancelReason.addressError =>
                                l10n.reasonAddressError,
                              CancelReason.lateDelivery =>
                                l10n.reasonLateDelivery,
                              CancelReason.other => l10n.reasonOther,
                            }, style: theme.textTheme.bodyMedium),
                          ),
                      ],
                    ),
                  ),
                  Text(l10n.cancelNote, style: theme.textTheme.bodySmall),
                  if (_message case final m?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        m,
                        key: const ValueKey('cancel-message'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        key: const ValueKey('cancel-dismiss'),
                        style: TextButton.styleFrom(
                          // 테마 글꼴을 잃지 않게 테마 글자 모양에서(그냥 TextStyle 이면 글꼴이 빠져 □ 로 그려졌다).
                          textStyle: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w400,
                          ),
                          foregroundColor: theme.colorScheme.onSurface,
                          minimumSize: const Size(72, 44),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(l10n.cancelConfirmNo),
                      ),
                      const SizedBox(width: 8),
                      FilledButtonTheme(
                        data: FilledButtonThemeData(
                          style: FilledButton.styleFrom(
                            backgroundColor: theme.colorScheme.onSurface,
                            foregroundColor: theme.colorScheme.surface,
                            minimumSize: const Size(104, 52),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4),
                            ),
                            textStyle: theme.textTheme.titleMedium?.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        child: CommandButton(
                          key: const ValueKey('cancel-submit'),
                          // 결과를 모르면 같은 키로 다시 확인한다(새 취소 요청이 아니다).
                          label: _unknown
                              ? l10n.checkoutCheckAgain
                              : l10n.cancelSubmit,
                          onPressed: switch (lines) {
                            final l? when l.isNotEmpty => () => _submit(
                              order,
                              l,
                            ),
                            _ => null,
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 종류 이름(취소·반품·교환).
String claimTypeName(AppLocalizations l10n, ClaimType type) => switch (type) {
  ClaimType.cancel => l10n.claimChipCancel,
  ClaimType.returnItems => l10n.claimChipReturn,
  ClaimType.exchange => l10n.claimChipExchange,
  ClaimType.unknown => l10n.claimTitle,
};

/// 종류 칩(초안 08): 취소 회색 / 반품 연보라 / 그 밖 회색.
class ClaimTypeChip extends StatelessWidget {
  const ClaimTypeChip({super.key, required this.type});

  final ClaimType type;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ret = type == ClaimType.returnItems;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: ret ? scheme.primaryContainer : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        claimTypeName(l10n, type),
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: ret ? scheme.primary : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 단계 막대(초안 08 상세 B) — 상태값으로만 칠한다(서버에 단계별 시각이 없어 시각은 넣지 않는다).
/// 철회·거절·반품 취소·회수 실패·모르는 상태·교환은 막대 없음(null).
({List<String> steps, int current})? claimSteps(
  AppLocalizations l10n,
  ClaimView c,
) {
  final s = c.state;
  switch (c.type) {
    case ClaimType.cancel:
      final i = switch (s) {
        ClaimState.opened => 0,
        ClaimState.underReview ||
        ClaimState.stopPending ||
        ClaimState.decided => 1,
        ClaimState.inProgress => 2,
        ClaimState.closed => 3,
        _ => null,
      };
      if (i == null) return null;
      return (
        steps: [
          l10n.claimStepOpened,
          l10n.claimStepReview,
          l10n.claimStepRefunding,
          l10n.claimStepDone,
        ],
        current: i,
      );
    case ClaimType.returnItems:
      // 고객 사유(회수비 있음): 접수 → 회수비 결제 → 회수·검수 → 환불 / 회사 잘못: 접수 → 확인 → 회수·검수 → 환불.
      final customer = c.feePayment != null;
      final i = switch (s) {
        ClaimState.opened => 0,
        ClaimState.feePending when customer => 1,
        ClaimState.underReview when !customer => 1,
        ClaimState.inProgress || ClaimState.decided => 2,
        ClaimState.closed => 3,
        _ => null,
      };
      if (i == null) return null;
      return (
        steps: [
          l10n.claimStepOpened,
          customer ? l10n.claimStepFee : l10n.claimStepReview,
          l10n.claimStepRecovery,
          l10n.claimStepRefund,
        ],
        current: i,
      );
    case ClaimType.exchange || ClaimType.unknown:
      return null;
  }
}

class _StepBar extends StatelessWidget {
  const _StepBar({
    required this.steps,
    required this.current,
    this.keyPrefix = 'claim-step',
  });

  final List<String> steps;
  final int current;

  /// 막대·점 키 앞부분(한 화면에 막대가 둘일 때 겹치지 않게).
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = scheme.primary;
    final off = scheme.outlineVariant;
    return Column(
      key: ValueKey('${keyPrefix}s'),
      children: [
        SizedBox(
          height: 18,
          child: Row(
            children: [
              for (var i = 0; i < steps.length; i++) ...[
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 2,
                          color: i == 0
                              ? Colors.transparent
                              : (i <= current ? on : off),
                        ),
                      ),
                      Container(
                        key: ValueKey('$keyPrefix-$i'),
                        width: i == current ? 14 : 9,
                        height: i == current ? 14 : 9,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i <= current ? on : off,
                        ),
                      ),
                      Expanded(
                        child: Container(
                          height: 2,
                          color: i == steps.length - 1
                              ? Colors.transparent
                              : (i < current ? on : off),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (var i = 0; i < steps.length; i++)
              Expanded(
                child: Text(
                  steps[i],
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    fontWeight: i == current
                        ? FontWeight.w700
                        : FontWeight.w400,
                    color: i == current
                        ? scheme.onSurface
                        : (i < current
                              ? scheme.onSurfaceVariant
                              : scheme.outline),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 상세의 한 구획 — 주문내역(주문 상세)과 같게 테두리·바탕색 없이 흰 바탕, 구획 사이는 회색 띠.
class ClaimSection extends StatelessWidget {
  const ClaimSection({super.key, required this.child, this.band = true});

  final Widget child;

  /// 위에 회색 띠를 둔다.
  final bool band;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (band) const PmartSectionGap(),
      Padding(
        padding: const EdgeInsets.fromLTRB(14.5, 24, 14.5, 24),
        child: child,
      ),
    ],
  );
}

/// 구획 제목(반품·교환 4/4 "결제 금액 정보"와 같은 크기). [count] 는 제목 옆 보통 굵기.
class ClaimSectionTitle extends StatelessWidget {
  const ClaimSectionTitle(this.text, {super.key, this.count});

  final String text;
  final String? count;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: text),
        if (count case final n?)
          TextSpan(
            text: ' $n',
            style: const TextStyle(fontWeight: FontWeight.w400),
          ),
      ],
    ),
    style: Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: 18,
      letterSpacing: -0.4,
      fontWeight: FontWeight.w700,
    ),
  );
}

/// 알아야 할 일(회수 실패·거절 사유) 회색 안내 상자.
class _NoteBox extends StatelessWidget {
  const _NoteBox(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5),
      ),
    );
  }
}

/// 작은 칩(승인·확인 중·거절·요청 수, 환불 상태).
Widget _chip(
  BuildContext context,
  String text, {
  required Color bg,
  required Color fg,
  bool bold = true,
  Key? key,
}) => Container(
  key: key,
  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
  child: Text(
    text,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      fontSize: 12,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      color: fg,
    ),
  ),
);

/// SCR-CLAIM-DETAIL-001 — 주문내역(주문 상세)과 같은 짜임: 흰 바탕, 왼쪽 굵은 제목, 회색 띠로 나눈 구획
/// (요약 · 회수비 결제 · 회수 진행 · 상품 · 환불), 결제는 아래 고정. 품목별 승인·거절, 환불은 PG 성공 전 "완료" 없음.
class ClaimScreen extends ConsumerStatefulWidget {
  const ClaimScreen({super.key, required this.claimId});

  final String claimId;

  @override
  ConsumerState<ClaimScreen> createState() => _ClaimScreenState();
}

class _ClaimScreenState extends ConsumerState<ClaimScreen> {
  RequestState? _withdrawal;
  bool _withdrawing = false;
  Timer? _refresh;

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  /// 끝 상태가 될 때까지 잠깐씩 다시 조회한다. 조회 실패면 멈추고 화면의 다시 시도에 맡긴다.
  void _scheduleRefresh(ClaimView? claim) {
    _refresh?.cancel();
    _refresh = null;
    if (claim == null || isClaimSettled(claim.state)) return;
    _refresh = Timer(ref.read(claimRefreshIntervalProvider), () {
      if (mounted) ref.invalidate(claimProvider(widget.claimId));
    });
  }

  Future<void> _withdraw(ClaimView c) async {
    setState(() => _withdrawing = true);
    final s = await ref.read(withdrawClaimProvider)(c);
    if (!mounted) return;
    setState(() {
      _withdrawing = false;
      _withdrawal = s;
    });
    if (s == RequestState.confirmed) {
      ref.invalidate(claimProvider(widget.claimId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final provider = claimProvider(widget.claimId);
    ref.listen(provider, (prev, next) {
      if (next.isLoading) return;
      final claim = next.hasError ? null : next.value;
      _scheduleRefresh(claim);
      // 클레임이 나아가면 주문 상태도 바뀐다(출고 중지·취소·환불). 아래에 열려 있는 주문 상세·목록이
      // 돌아갔을 때 옛 상태를 보이지 않도록 다시 읽게 한다.
      if (claim != null && claim.state != prev?.value?.state) {
        ref.invalidate(orderDetailProvider(claim.orderId));
        ref.invalidate(orderClaimsProvider(claim.orderId));
        ref.invalidate(orderListProvider);
      }
    });
    final value = ref.watch(provider);
    final claim = value.value;
    // 아래 고정: 회수비 결제(초안 C) 또는 [요청 철회](접수 상태).
    final Widget? bottom = switch (claim) {
      final c? when c.awaitingFee => ReturnFeePayBar(claim: c),
      final c? when c.canWithdraw && _withdrawal == null => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: OutlinedButton(
            key: const ValueKey('withdraw'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              foregroundColor: scheme.primary,
              side: BorderSide(color: scheme.outlineVariant),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            onPressed: _withdrawing ? null : () => _withdraw(c),
            child: Text(l10n.withdraw),
          ),
        ),
      ),
      _ => null,
    };
    return Scaffold(
      // 주문내역과 같은 머리줄: 왼쪽 굵은 제목, 오른쪽 ⌂ ⟳.
      appBar: AppBar(
        titleTextStyle: theme.appBarTheme.titleTextStyle?.copyWith(
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
        centerTitle: false,
        titleSpacing: pmartLeftTitleSpacing,
        title: Text(l10n.claimTitle),
        actions: [
          IconButton(
            key: const ValueKey('claim-home'),
            visualDensity: VisualDensity.compact,
            tooltip: l10n.navHome,
            icon: const PmartLineIcon(PmartLineIcons.home, size: 23),
            onPressed: () => context.go('/'),
          ),
          IconButton(
            key: const ValueKey('claim-refresh'),
            visualDensity: VisualDensity.compact,
            tooltip: MaterialLocalizations.of(context)
                .refreshIndicatorSemanticLabel,
            icon: const PmartLineIcon(PmartLineIcons.refresh, size: 23),
            onPressed: () => ref.invalidate(provider),
          ),
          const SizedBox(width: 6),
        ],
      ),
      bottomNavigationBar: bottom,
      body: UiStateView<ClaimView>(
        state: uiStateOf(value),
        onRetry: () => ref.invalidate(provider),
        ready: (context, c) {
          final orderValue = ref.watch(orderDetailProvider(c.orderId));
          final order = orderValue.value;
          // 품목 이름·사진은 주문 상세에서 붙인다(ClaimLine 에 이름이 없다 — BR 요청). 읽는 중·실패를 구분한다.
          final orderLoading = order == null && orderValue.isLoading;
          final orderFailed = order == null && orderValue.hasError;
          final steps = claimSteps(l10n, c);
          final ended =
              c.state == ClaimState.withdrawn ||
              c.state == ClaimState.rejected ||
              c.state == ClaimState.cancelled;
          String? note;
          if (c.autoCancelled) {
            // 주문 취소가 확정되기 전에는 "취소되었어요"라고 하지 않는다
            note =
                c.state == ClaimState.closed ||
                    order?.status == OrderStatus.cancelled
                ? l10n.claimAutoCancelled
                : l10n.claimAutoCancelling;
          } else if (c.type == ClaimType.exchange) {
            // 교환(ADR-0087): 접수는 승인이 아니다 — 서버 상태대로 안내만.
            note = c.state == ClaimState.opened
                ? l10n.clExchangeAcceptedNote
                : exchangeNoteText(l10n, c);
          } else if (c.state == ClaimState.opened) {
            note = l10n.claimAcceptedNote;
          }
          final productRefunds = [
            for (final r in c.refunds)
              if (!r.returnFee) r,
          ];
          final feeRefunds = [
            for (final r in c.refunds)
              if (r.returnFee) r,
          ];
          return RefreshIndicator(
            onRefresh: () => ref.refresh(provider.future),
            child: ListView(
              children: [
                // ① 요약
                ClaimSection(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        claimTypeName(l10n, c.type),
                        key: const ValueKey('claim-type'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 15.4,
                          fontWeight: FontWeight.w700,
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        claimStateText(
                          l10n,
                          c.state,
                          type: c.type,
                          reshipment: c.reshipment,
                        ),
                        key: const ValueKey('claim-state'),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                          color: ended
                              ? scheme.onSurfaceVariant
                              : scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 10),
                      DefaultTextStyle.merge(
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 14,
                          height: 1.5,
                          color: scheme.onSurfaceVariant,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (c.openedAt case final t?)
                              Text(
                                l10n.claimOpenedLine(
                                  DateFormat(
                                    'y년 M월 d일 a h:mm',
                                    'ko',
                                  ).format(toSeoulWallClock(t)),
                                ),
                              ),
                            if (order?.orderNumber case final no?)
                              InkWell(
                                key: const ValueKey('claim-order-link'),
                                onTap: () => context.push(
                                  '/orders/${Uri.encodeComponent(c.orderId)}',
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(l10n.claimOrderLine(no)),
                                    const SizedBox(width: 2),
                                    PmartLineIcon(
                                      PmartLineIcons.chevronRight,
                                      size: 14,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (note != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            note,
                            key: c.autoCancelled
                                ? const ValueKey('claim-auto-cancelled')
                                : null,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                      if (c.state == ClaimState.recoveryFailed)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: _NoteBox(l10n.clRecoveryFailed),
                        ),
                      if (steps != null) ...[
                        const SizedBox(height: 24),
                        _StepBar(steps: steps.steps, current: steps.current),
                      ],
                      const SizedBox(height: 22),
                      // 주문내역의 [채팅상담] [고객센터]와 같은 테두리 단추.
                      OutlinedButton(
                        key: const ValueKey('claim-help'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(51.7),
                          foregroundColor: scheme.onSurface,
                          side: BorderSide(color: scheme.outlineVariant),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                          ),
                          textStyle: theme.textTheme.titleSmall?.copyWith(
                            fontSize: 15.4,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onPressed: () => context.push(
                          '/orders/${Uri.encodeComponent(c.orderId)}/help',
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PmartLineIcon(
                              PmartLineIcons.headset,
                              size: 18,
                              color: scheme.onSurface,
                            ),
                            const SizedBox(width: 6),
                            Text(l10n.claimHelp),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                // 반품 회수비(고객 사유 반품). 대기면 결제 구획, 아니면 결과 한 줄.
                ReturnFeeSection(claim: c),
                // 교환의 기존 상품 회수(claim 0.18.0 — 재배달과 따로인 회수 배송).
                if (c.type == ClaimType.exchange)
                  if (c.pickup?.stage case final stage?)
                    ClaimSection(child: _PickupProgress(stage: stage)),
                // ② 상품
                if (c.lines.isNotEmpty)
                  ClaimSection(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ClaimSectionTitle(switch (c.type) {
                          ClaimType.returnItems => l10n.claimSectionReturnLines,
                          ClaimType.exchange => l10n.claimSectionExchangeLines,
                          _ => l10n.claimSectionCancelLines,
                        }, count: l10n.claimLineCount(c.lines.length)),
                        const SizedBox(height: 6),
                        for (final (i, l) in c.lines.indexed) ...[
                          if (i > 0)
                            Divider(height: 1, color: scheme.outlineVariant),
                          _ClaimLineRow(
                            line: l,
                            last: i == c.lines.length - 1,
                            exchange: c.type == ClaimType.exchange,
                            exchangeCancelledQty:
                                c.reshipment?.cancelledQtyOf(l.orderLineId) ??
                                0,
                            orderLine: order?.lines
                                .where((o) => o.orderLineId == l.orderLineId)
                                .firstOrNull,
                            orderLoading: orderLoading,
                            onRetryOrder: orderFailed
                                ? () => ref.invalidate(
                                    orderDetailProvider(c.orderId),
                                  )
                                : null,
                          ),
                        ],
                      ],
                    ),
                  ),
                // ③ 환불
                if (c.refunds.isNotEmpty)
                  ClaimSection(
                    child: Column(
                      key: const ValueKey('refund'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ClaimSectionTitle(l10n.claimSectionRefund),
                        for (final r in productRefunds) _RefundBlock(refund: r),
                        for (final r in feeRefunds)
                          _RefundBlock(
                            refund: r,
                            exchange: c.type == ClaimType.exchange,
                          ),
                      ],
                    ),
                  ),
                if (_withdrawal == RequestState.pending ||
                    _withdrawal == RequestState.unknown)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      l10n.withdrawChecking,
                      key: const ValueKey('withdraw-checking'),
                    ),
                  ),
                if (_withdrawal == RequestState.rejected)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(l10n.withdrawRejected),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 상품 한 줄: 사진 52 · 이름 · 판정 칩(승인 N개 연보라 / 확인 중 회색 / 거절 회색) + "요청 N개" · 품목 환불액,
/// 거절이면 서버 거절 사유를 회색 안내 상자로. 이름·사진은 클레임 품목 사본(claim 0.14.0, BR-92)을 먼저, 없으면(옛 클레임)
/// 주문 상세 품목(orderLineId)에서. 고객에게 SKU 를 보이지 않는다(사용자 2026-11-24): 주문을 읽는 중이면 회색 막대,
/// 이름을 못 찾으면 안내 문구(주문 조회 실패면 옆에 "다시 시도").
class _ClaimLineRow extends StatelessWidget {
  const _ClaimLineRow({
    required this.line,
    this.exchange = false,
    this.exchangeCancelledQty = 0,
    this.orderLine,
    this.orderLoading = false,
    this.onRetryOrder,
    this.last = false,
  });

  /// 카드의 마지막 줄 — 아래 빈칸을 카드 여백에 맡긴다.
  final bool last;

  final ClaimLineView line;
  final OrderLineView? orderLine;

  /// 교환 클레임 줄 — 거절은 "교환 안 됨"(claim 0.18.0 부분 승인: 줄마다 결정·승인 수량이 다를 수 있다).
  final bool exchange;

  /// 재고가 없어 교환을 취소한 수량(claim 0.17.0 `reshipment.cancelledLines`). 0 이면 표시 없음.
  final int exchangeCancelledQty;

  /// 이름을 붙일 주문 상세를 아직 읽는 중.
  final bool orderLoading;

  /// 주문 상세를 못 읽었을 때 다시 읽기. null 이면 버튼 없음.
  final VoidCallback? onRetryOrder;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = line;
    // 1+1·2+1 은 주문 화면과 같이 한 묶음을 1개로 센다.
    int shown(int units) => orderLine?.shownQty(units) ?? units;
    final fullyApproved =
        l.decision == LineDecision.approved &&
        l.requestedQty != null &&
        (l.approvedQty ?? l.requestedQty) == l.requestedQty;
    return Padding(
      key: ValueKey('claim-line-${l.orderLineId}'),
      padding: EdgeInsets.only(top: 12, bottom: last ? 0 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 사진·이름을 누르면 상품 상세(사용자 2026-11-24, 주문 상세 품목과 같게). 상품 ID 는 주문 상세 품목에서 —
          // 주문을 아직 못 읽었거나 상품 ID 가 없는 옛 주문 줄이면 누를 수 없다.
          InkWell(
            key: ValueKey('claim-line-open-${l.orderLineId}'),
            borderRadius: BorderRadius.circular(8),
            onTap: switch (orderLine?.productId) {
              final id? => () => context.push(
                '/products/${Uri.encodeComponent(id)}',
              ),
              null => null,
            },
            child: Row(
              children: [
                ProductImageById(
                  productId: orderLine?.productId,
                  url: l.imageUrl ?? orderLine?.imageUrl,
                  size: 50,
                  radius: 12,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      switch ((l.productName, orderLine)) {
                        (final name?, _) => Text(
                          switch ([name, ?l.optionLabel].join(' · ')) {
                            final t => orderLine?.offer?.named(t) ?? t,
                          },
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        (_, final o?) when o.productName != null => Text(
                          o.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        _ when orderLoading => const Padding(
                          padding: EdgeInsets.symmetric(vertical: 2),
                          child: PmartBone(
                            key: ValueKey('claim-line-name-loading'),
                            width: 140,
                            height: 15,
                          ),
                        ),
                        _ => Row(
                          children: [
                            Flexible(
                              child: Text(
                                l10n.claimLineNameUnavailable,
                                key: const ValueKey(
                                  'claim-line-name-unavailable',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontSize: 14,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            if (onRetryOrder case final retry?)
                              TextButton(
                                key: const ValueKey('claim-line-name-retry'),
                                onPressed: retry,
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                ),
                                child: Text(l10n.claimLineNameRetry),
                              ),
                          ],
                        ),
                      },
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        children: [
                          switch (l.decision) {
                            // 신청한 만큼 모두 받아들여졌으면 "승인 1개 · 요청 1개" 대신 수량만.
                            LineDecision.approved when fullyApproved => Text(
                              l10n.rrUnavailableQty(shown(l.requestedQty!)),
                              key: ValueKey('claim-line-qty-${l.orderLineId}'),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontSize: 14,
                              ),
                            ),
                            LineDecision.approved => _chip(
                              context,
                              key: ValueKey(
                                'claim-line-approved-${l.orderLineId}',
                              ),
                              l10n.claimLineApproved(
                                shown(l.approvedQty ?? l.requestedQty ?? 0),
                              ),
                              bg: scheme.primaryContainer,
                              fg: scheme.primary,
                            ),
                            LineDecision.pending => _chip(
                              context,
                              l10n.decisionPending,
                              bg: scheme.surfaceContainerHigh,
                              fg: scheme.onSurfaceVariant,
                            ),
                            LineDecision.rejected => _chip(
                              context,
                              key: ValueKey(
                                'claim-line-rejected-${l.orderLineId}',
                              ),
                              exchange
                                  ? l10n.clLineExchangeRejected
                                  : l10n.decisionRejected,
                              bg: scheme.surfaceContainerHigh,
                              fg: scheme.onSurfaceVariant,
                            ),
                          },
                          if (exchangeCancelledQty > 0)
                            _chip(
                              context,
                              l10n.claimLineExchangeCancelled(
                                exchangeCancelledQty,
                              ),
                              bg: scheme.errorContainer,
                              fg: scheme.error,
                            ),
                          if (l.requestedQty case final q? when !fullyApproved)
                            Text(
                              l10n.claimRequested(shown(q)),
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 12.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (l.refundAmount case final a?)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      formatKrw(a),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (l.decision == LineDecision.rejected && l.rejectReason != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _NoteBox(l.rejectReason!),
            ),
        ],
      ),
    );
  }
}

/// 기존 상품 회수 진행(claim 0.18.0 교환 — 서버 PickupState 로만): 회수 요청됨 → 회수 중 → 센터 도착 막대,
/// 실패면 막대 대신 회색 안내 상자. 교환은 이 회수가 센터에 도착하고 재발송 결과가 끝나야 서버가 끝낸다(CLOSED).
class _PickupProgress extends StatelessWidget {
  const _PickupProgress({required this.stage});

  final PickupStage stage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      key: const ValueKey('claim-pickup'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ClaimSectionTitle(l10n.clPickupTitle),
            const Spacer(),
            Text(
              pickupStageText(l10n, stage),
              key: const ValueKey('claim-pickup-state'),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: stage == PickupStage.failed
                    ? scheme.error
                    : scheme.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (stage == PickupStage.failed)
          _NoteBox(l10n.clPickupFailedNote)
        else
          _StepBar(
            keyPrefix: 'claim-pickup-step',
            steps: [
              l10n.clPickupRequested,
              l10n.clPickupOnTheWay,
              l10n.clPickupArrived,
            ],
            current: switch (stage) {
              PickupStage.requested => 0,
              PickupStage.onTheWay => 1,
              PickupStage.arrived || PickupStage.failed => 2,
            },
          ),
      ],
    );
  }
}

/// 환불 한 건: 상태 칩(진행 중 연보라 / 완료 회색 / 실패 분홍 / 확인 중 회색) + 큰 금액(서버 값), 완료면 완료 시각.
/// 회수비를 돌려받는 환불은 "반품 회수비 환불" 줄로 따로.
class _RefundBlock extends StatelessWidget {
  const _RefundBlock({required this.refund, this.exchange = false});

  final RefundView refund;

  /// 교환의 교환비 돌려주기(RETURN_FEE — 교환 취소 때, 결정 5)면 교환비 문구.
  final bool exchange;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final r = refund;
    final amount = switch (r.amount) {
      final int a => formatKrw(a),
      null => l10n.amountUnavailable,
    };
    if (r.returnFee) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          children: [
            Text(switch ((exchange, r.done)) {
              (true, true) => l10n.refundExchangeFeeDone,
              (true, false) => l10n.refundExchangeFeeInProgress,
              (false, true) => l10n.refundFeeDone,
              (false, false) => l10n.refundFeeInProgress,
            }, style: theme.textTheme.bodyMedium),
            const Spacer(),
            Text(amount, style: theme.textTheme.bodyMedium),
          ],
        ),
      );
    }
    final (String chip, Color bg, Color fg) = switch (r) {
      _ when r.done => (
        l10n.claimRefundChipDone,
        scheme.surfaceContainerHigh,
        scheme.onSurfaceVariant,
      ),
      RefundView(state: RefundState.failed) => (
        l10n.claimRefundChipFailed,
        scheme.errorContainer,
        scheme.error,
      ),
      RefundView(state: RefundState.unknown) => (
        l10n.claimRefundChipChecking,
        scheme.surfaceContainerHigh,
        scheme.onSurfaceVariant,
      ),
      _ => (
        l10n.claimRefundChipInProgress,
        scheme.primaryContainer,
        scheme.primary,
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _chip(context, chip, bg: bg, fg: fg),
              const Spacer(),
              Text(
                amount,
                key: const ValueKey('refund-amount'),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: r.done ? scheme.onSurface : scheme.primary,
                ),
              ),
            ],
          ),
          // 초안 08-B(사용자 2026-11-23 "응 넣어줘"): 원결제를 PG 에서 취소해 돌려준다(cs-scripts/03, Commerce 환불).
          // "반영까지 며칠" 같은 기간 안내는 정해지지 않아 넣지 않는다.
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              l10n.claimRefundToOriginal,
              key: const ValueKey('refund-to-original'),
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          if (r.done && r.completedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  Text(
                    l10n.claimRefundCompletedAt,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    DateFormat(
                      'M.d(E) HH:mm',
                      'ko',
                    ).format(toSeoulWallClock(r.completedAt!)),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// SCR-RESCHEDULE-001. 상품 준비 전만. 확인 중에는 지금 시간과 요청한 시간을 구분해 보인다.
class RescheduleScreen extends ConsumerStatefulWidget {
  const RescheduleScreen({super.key, required this.orderId});

  final String orderId;

  @override
  ConsumerState<RescheduleScreen> createState() => _RescheduleScreenState();
}

/// 시간 변경에서 고를 슬롯 — 주문의 담당 센터(`Order.mfcId`) 기준(지금 쇼핑 주소의 센터가 아니다).
final orderSlotsProvider = FutureProvider.autoDispose
    .family<List<Slot>, ({String mfcId, String date})>(
      (ref, a) => ref.watch(checkoutRepositoryProvider).slots(a.mfcId, a.date),
    );

/// 시간 변경 거절 사유(요청 단계 코드 또는 결과의 reason). 모르는 코드는 "다른 시간을 골라 주세요".
String rescheduleReasonText(AppLocalizations l10n, String? code) =>
    switch (code) {
      ProblemCode.invalidState ||
      TimeChangeCode.preparationStarted => l10n.rescheduleTooLate,
      TimeChangeCode.notScheduled => l10n.rescheduleNotScheduled,
      TimeChangeCode.sameSlot => l10n.rescheduleSameSlot,
      TimeChangeCode.inProgress => l10n.rescheduleInProgress,
      ProblemCode.versionConflict => l10n.rescheduleVersionConflict,
      TimeChangeCode.capacityExceeded ||
      TimeChangeCode.slotNotSelectable => l10n.rescheduleSlotClosed,
      TimeChangeCode.operationRestricted => l10n.rescheduleCenterLimited,
      TimeChangeCode.lotExpiryNotMet => l10n.rescheduleLotExpiry,
      _ => l10n.rescheduleNotAvailable,
    };

class _RescheduleScreenState extends ConsumerState<RescheduleScreen> {
  ArrivalWindow? _picked;
  ArrivalWindow? _requested;
  RequestState? _state;
  String? _rejectCode;
  bool _tomorrow = false;

  Future<void> _submit(OrderDetail order) async {
    final w = _picked;
    if (w == null) return;
    setState(() {
      _requested = w;
      _state = RequestState.pending;
      _rejectCode = null;
    });
    final outcome = await ref.read(requestTimeChangeProvider)(order, w);
    if (!mounted) return;
    setState(() {
      switch (outcome) {
        case CommandDone(:final value):
          _state = value.state;
          _rejectCode = value.reason;
        case CommandRejected(:final code):
          _state = RequestState.rejected;
          _rejectCode = code;
        case CommandUnknown():
          _state = RequestState.unknown;
      }
    });
    // 바뀌었으면 새 시간, 주문이 그사이 바뀌었으면(VERSION_CONFLICT) 최신 주문을 다시 읽는다.
    if (_state == RequestState.confirmed ||
        _rejectCode == ProblemCode.versionConflict) {
      ref.invalidate(orderDetailProvider(widget.orderId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final provider = orderDetailProvider(widget.orderId);
    final now = ref.watch(clockProvider)();
    return SafeArea(
      child: UiStateView<OrderDetail>(
        state: uiStateOf(ref.watch(provider)),
        onRetry: () => ref.invalidate(provider),
        ready: (context, order) {
          // 오늘·내일(서울) 중 고른 날의 슬롯. 주문의 센터를 모르면(예전 주문) 지금 주소의 센터로.
          final date = seoulDate(
            _tomorrow ? now.add(const Duration(days: 1)) : now,
          );
          final slotsArg = switch (order.mfcId) {
            final m? => (mfcId: m, date: date),
            null => null,
          };
          final slots = slotsArg == null
              ? ref.watch(slotsProvider(date))
              : ref.watch(orderSlotsProvider(slotsArg));
          void retrySlots() => slotsArg == null
              ? ref.invalidate(slotsProvider(date))
              : ref.invalidate(orderSlotsProvider(slotsArg));
          final busy = _state == RequestState.pending;
          final theme = Theme.of(context);
          final scheme = theme.colorScheme;
          Widget dayPill(bool t) {
            final on = _tomorrow == t;
            final d = seoulDate(t ? now.add(const Duration(days: 1)) : now);
            return Expanded(
              child: OutlinedButton(
                key: ValueKey(t ? 'rs-day-tomorrow' : 'rs-day-today'),
                onPressed: busy
                    ? null
                    : () => setState(() {
                        _tomorrow = t;
                        _picked = null;
                      }),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(42),
                  shape: const StadiumBorder(),
                  backgroundColor: on ? scheme.onSurface : scheme.surface,
                  foregroundColor: on ? scheme.surface : scheme.outline,
                  side: BorderSide(
                    color: on ? scheme.onSurface : scheme.outlineVariant,
                  ),
                  textStyle: theme.textTheme.titleSmall?.copyWith(
                    fontSize: 16,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
                child: Text(slotDayLabel(l10n, d, now: now)),
              ),
            );
          }

          // 레퍼런스 9-1 4: 아래 시트 — 제목 + ✕, 날짜 알약, 시간 목록, 글머리, [시간 변경]
          return Column(
            key: const ValueKey('reschedule-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.slotSheetTitle,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('reschedule-close'),
                      tooltip: l10n.actionClose,
                      icon: const PmartLineIcon(PmartLineIcons.close, size: 22),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
                child: DefaultTextStyle.merge(
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.rescheduleCurrent(
                          order.window == null
                              ? '-'
                              : windowText(order.window!),
                        ),
                        key: const ValueKey('reschedule-current'),
                      ),
                      if (_requested != null &&
                          _state != RequestState.confirmed)
                        Text(
                          switch (_state) {
                            // 거절이면 기존 시간 그대로다(서버가 약속을 바꾸지 않았다).
                            RequestState.rejected =>
                              '${l10n.rescheduleRejected(rescheduleReasonText(l10n, _rejectCode))}\n${l10n.rescheduleKept}',
                            _ => l10n.rescheduleChecking(
                              windowText(_requested!),
                            ),
                          },
                          key: const ValueKey('reschedule-status'),
                          style: _state == RequestState.rejected
                              ? TextStyle(color: scheme.error)
                              : null,
                        ),
                      if (_state == RequestState.confirmed)
                        Text(
                          l10n.rescheduleDone,
                          key: const ValueKey('reschedule-done'),
                          style: TextStyle(color: scheme.primary),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                child: Row(
                  children: [
                    dayPill(false),
                    const SizedBox(width: 8),
                    dayPill(true),
                  ],
                ),
              ),
              // 레퍼런스: 시트는 화면 아래쪽 절반쯤 — 시간 목록은 높이를 묶고 안에서 스크롤
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.3,
                ),
                child: UiStateView<List<Slot>>(
                  state: uiStateOf(slots),
                  onRetry: retrySlots,
                  ready: (context, list) => ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final s in list)
                        Builder(
                          builder: (context) {
                            final on =
                                s.selectable &&
                                !busy &&
                                s.window != order.window;
                            final picked = _picked == s.window;
                            return Material(
                              color: picked
                                  ? scheme.surfaceContainer
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                key: ValueKey('rs-slot-${s.window.start}'),
                                borderRadius: BorderRadius.circular(12),
                                onTap: on
                                    ? () => setState(() => _picked = s.window)
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 13,
                                  ),
                                  child: Text(
                                    windowText(s.window),
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          fontSize: picked ? 19 : 17,
                                          fontWeight: picked
                                              ? FontWeight.w700
                                              : FontWeight.w400,
                                          color: on
                                              ? null
                                              : scheme.outlineVariant,
                                        ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Text(
                  '• ${l10n.slotNote}\n• ${l10n.slotChangeNote}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                child: CommandButton(
                  key: const ValueKey('reschedule-submit'),
                  label: l10n.rescheduleSubmit,
                  onPressed: (_picked != null && !busy)
                      ? () => _submit(order)
                      : null,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
