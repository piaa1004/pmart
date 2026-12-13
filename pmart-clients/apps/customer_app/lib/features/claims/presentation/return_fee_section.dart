import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:pmart_core/pmart_core.dart' show ProblemCode;
import 'package:pmart_ui/pmart_ui.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../checkout/presentation/checkout_controller.dart'
    show clockProvider;
import '../../payment/presentation/pg_widget_session.dart'
    show pgAmountMismatchCode;
import '../../payment/presentation/toss_payment_page.dart' show TossPgLauncher;
import '../domain/claims.dart';
import 'claims_screens.dart' show ClaimSection, ClaimSectionTitle;
import 'return_fee_controller.dart';

/// 반품 회수비·교환비 결제 구역(클레임 상세). 결제해야 하는 고객 사유 반품·교환에만 결제 버튼이 있다.
/// 교환비(claim 0.17.0, ADR-0087 결정 4)는 반품 회수비와 같은 `feePayment`·결제 흐름이고 문구만 교환용.
/// 결제했거나 기한이 지났으면 서버 상태(클레임 상태 문구)로만 보인다.
class ReturnFeeSection extends ConsumerWidget {
  const ReturnFeeSection({super.key, required this.claim});

  final ClaimView claim;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final fee = claim.feePayment;
    if (fee == null) return const SizedBox.shrink();
    final ex = claim.type == ClaimType.exchange;
    final s = ref.watch(returnFeeFlowProvider(claim.claimId));
    final ctl = ref.read(returnFeeFlowProvider(claim.claimId).notifier);
    final amount = fee.amount;
    final amountText = amount == null
        ? l10n.amountUnavailable
        : formatKrw(amount);

    // 결제 대기가 아니면 결과 한 줄만(결제함·기한 지남·돌려줌).
    if (!claim.awaitingFee) {
      final text = switch (fee.state) {
        ReturnFeeState.paid when fee.refunded =>
          ex ? l10n.exFeeRefunded(amountText) : l10n.retFeeRefunded(amountText),
        ReturnFeeState.paid =>
          ex ? l10n.exFeePaid(amountText) : l10n.retFeePaid(amountText),
        ReturnFeeState.unpaid => ex ? l10n.exFeeUnpaid : l10n.retFeeUnpaid,
        _ => null,
      };
      if (text == null) return const SizedBox.shrink();
      return ClaimSection(
        child: Text(
          text,
          key: const ValueKey('ret-fee-result'),
          style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14.5),
        ),
      );
    }

    final working = switch (s.phase) {
      ReturnFeePhase.preparing ||
      ReturnFeePhase.authenticating ||
      ReturnFeePhase.confirming => !s.stillChecking,
      _ => false,
    };
    final phaseText = switch (s.phase) {
      ReturnFeePhase.preparing => l10n.rdpPreparing,
      ReturnFeePhase.authenticating => l10n.payAuthenticating,
      ReturnFeePhase.confirming => l10n.payConfirming,
      _ => _failureText(l10n, s.failureCode, exchange: ex),
    };

    // 반품·교환 4/4 "결제 금액 정보"와 같은 모양(제목 · 작은 회색 설명 · 이름 ··· 금액). 결제 버튼은 아래
    // 고정([ReturnFeePayBar]).
    final scheme = theme.colorScheme;
    return ClaimSection(
      key: const ValueKey('ret-fee'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClaimSectionTitle(ex ? l10n.exFeeTitle : l10n.retFeeTitle),
          const SizedBox(height: 6),
          Text(
            ex ? l10n.exFeeBody : l10n.retFeeBody,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  ex ? l10n.exFeeLabel : l10n.retFeeLabel,
                  style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14.5),
                ),
              ),
              Text(
                amountText,
                key: const ValueKey('ret-fee-amount'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (fee.deadlineAt case final d?) ...[
            const SizedBox(height: 8),
            _Deadline(deadlineAt: d, exchange: ex),
          ],
          if (working) ...[
            const SizedBox(height: 16),
            const Center(child: CircularProgressIndicator()),
          ],
          if (phaseText != null) ...[
            const SizedBox(height: 12),
            Text(
              phaseText,
              key: const ValueKey('ret-fee-phase'),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (s.phase == ReturnFeePhase.confirming) ...[
            const SizedBox(height: 8),
            Text(l10n.payDoNotRetry),
          ],
          if (s.stillChecking) ...[
            const SizedBox(height: 8),
            Text(l10n.payStillChecking),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const ValueKey('ret-fee-check-again'),
              onPressed: ctl.checkAgain,
              child: Text(l10n.checkoutCheckAgain),
            ),
          ],
        ],
      ),
    );
  }
}

/// 아래 고정: 안내 한 줄 + [9,000원 결제하기](결제 흐름은 [ReturnFeeFlowController] 그대로).
class ReturnFeePayBar extends ConsumerWidget {
  const ReturnFeePayBar({super.key, required this.claim});

  final ClaimView claim;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final fee = claim.feePayment;
    if (fee == null || !claim.awaitingFee) return const SizedBox.shrink();
    final s = ref.watch(returnFeeFlowProvider(claim.claimId));
    final ctl = ref.read(returnFeeFlowProvider(claim.claimId).notifier);
    final amount = fee.amount;
    final amountText = amount == null
        ? l10n.amountUnavailable
        : formatKrw(amount);
    // 반품·교환 신청 화면의 아래 버튼과 같은 칸(둘레 10, 높이 50, 모서리 4).
    return PmartBottomBar(
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            claim.type == ClaimType.exchange
                ? l10n.exFeeAfter
                : l10n.retFeeAfter,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          // 결과를 모르는 동안·진행 중에는 결제 버튼 자체를 두지 않는다(다시 결제 막기 — CLAUDE.md).
          if (s.canPay && amount != null) ...[
            const SizedBox(height: 10),
            FilledButton(
              key: const ValueKey('ret-fee-pay'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                textStyle: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: ctl.pay,
              child: Text(
                s.phase == ReturnFeePhase.failed
                    ? l10n.rdpPayAgain
                    : l10n.rdpPay(amountText),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Deadline extends ConsumerWidget {
  const _Deadline({required this.deadlineAt, this.exchange = false});

  final DateTime deadlineAt;
  final bool exchange;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final left = deadlineAt.difference(ref.watch(clockProvider)());
    final over = left <= Duration.zero;
    return Text(
      over
          ? (exchange ? l10n.exFeeDeadlineOver : l10n.retFeeDeadlineOver)
          : l10n.retFeeDeadline(
              // 초안 08-C: "11.23(일) 18:05까지 결제".
              DateFormat(
                'M.d(E) HH:mm',
                'ko',
              ).format(toSeoulWallClock(deadlineAt)),
              // 남은 시간은 올림(분 단위) — 0분으로 보이지 않게.
              (left.inSeconds + 59) ~/ 60 ~/ 60,
              (left.inSeconds + 59) ~/ 60 % 60,
            ),
      key: const ValueKey('ret-fee-deadline'),
      style: theme.textTheme.bodySmall?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: over ? theme.colorScheme.error : theme.colorScheme.primary,
      ),
    );
  }
}

String? _failureText(
  AppLocalizations l10n,
  String? code, {
  bool exchange = false,
}) => switch (code) {
  null => null,
  'USER_CANCELLED' => l10n.rdpCancelled,
  returnFeeDeadlinePassed =>
    exchange ? l10n.exFeeDeadlineOver : l10n.retFeeDeadlineOver,
  TossPgLauncher.configMissing => l10n.payConfigRequired,
  TossPgLauncher.resultMismatch => l10n.payResultMismatch,
  pgAmountMismatchCode => l10n.payAmountMismatch,
  // 409 — 기한이 지났거나 결제 대기가 아니다. 클레임을 다시 읽어 서버 상태를 보인다.
  ProblemCode.invalidState =>
    exchange ? l10n.exFeeNotWaiting : l10n.retFeeNotWaiting,
  _ => l10n.rdpFailed,
};
