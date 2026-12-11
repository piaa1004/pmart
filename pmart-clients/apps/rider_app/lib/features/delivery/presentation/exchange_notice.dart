import 'package:flutter/material.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/rider_style.dart';
import '../domain/delivery.dart';

/// 교환 재발송(ADR-0087 결정 2·6): "교환 — 기존 상품 회수" 꼬리표. 배송 목록 카드·배송 화면 머리에 붙인다.
class ExchangeTag extends StatelessWidget {
  const ExchangeTag({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: RiderColors.danger.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      AppLocalizations.of(context).exchangeTag,
      style: const TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: RiderColors.danger,
      ),
    ),
  );
}

/// 교환 배송 안내: 새 상품을 건네며 기존 상품을 회수 — 회수할 상품 · 고객 회수/재배달 요청사항(각 50자).
/// 요청사항은 고객이 쓴 글이라 화면에만 보인다(복사·로그 없음).
class ExchangeNotice extends StatelessWidget {
  const ExchangeNotice({super.key, required this.exchange});

  final ExchangeView exchange;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    const label = TextStyle(fontSize: 14, color: RiderColors.sub);
    const body = TextStyle(fontSize: 15, color: RiderColors.ink);
    return Container(
      key: const ValueKey('exchange-notice'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: RiderColors.notice,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: RiderColors.danger.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ExchangeTag(),
          const SizedBox(height: 8),
          Text(
            l10n.exchangeTitle,
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          Text(l10n.exchangeRecoverItems, style: label),
          const SizedBox(height: 4),
          if (exchange.recoverItems.isEmpty)
            Text(l10n.exchangeRecoverItemsUnknown, style: label)
          else
            for (final (i, line) in exchange.recoverItems.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: Text(
                  l10n.recoveryItemLine(
                    line.name ?? l10n.recoveryItemUnnamed(i + 1),
                    line.qty,
                  ),
                  key: ValueKey('exchange-item-$i'),
                  style: body,
                ),
              ),
          if (exchange.pickupNote case final note?) ...[
            const SizedBox(height: 10),
            Text(l10n.exchangePickupNoteLabel, style: label),
            const SizedBox(height: 2),
            Text(
              note,
              key: const ValueKey('exchange-pickup-note'),
              style: body.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
          if (exchange.redeliveryNote case final note?) ...[
            const SizedBox(height: 10),
            Text(l10n.exchangeRedeliveryNoteLabel, style: label),
            const SizedBox(height: 2),
            Text(
              note,
              key: const ValueKey('exchange-redelivery-note'),
              style: body.copyWith(
                fontWeight: FontWeight.w700,
                color: RiderColors.drop,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
