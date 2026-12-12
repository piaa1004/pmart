import 'package:flutter/material.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/rider_style.dart';
import '../domain/delivery.dart';

/// 교환 꼬리표 글(배차 0.20.0 `exchange.role`): 재발송 "교환 상품 배달", 교환 회수 배송 "교환 — 기존 상품 회수".
String exchangeTagText(AppLocalizations l10n, ExchangeView e) =>
    e.pickup ? l10n.exchangePickupTag : l10n.exchangeReshipmentTag;

/// 교환 꼬리표(ADR-0087). 배송 목록 카드·배송 화면 머리에 붙인다.
class ExchangeTag extends StatelessWidget {
  const ExchangeTag({super.key, required this.exchange});

  final ExchangeView exchange;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: RiderColors.danger.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      exchangeTagText(AppLocalizations.of(context), exchange),
      style: const TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: RiderColors.danger,
      ),
    ),
  );
}

/// 요청사항 안내 칸(교환 안내·반품 회수 요청사항이 같은 모양).
class _NoticeBox extends StatelessWidget {
  const _NoticeBox({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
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
      children: children,
    ),
  );
}

/// 반품 회수 요청사항(배차 0.21.0 `pickupNote`). 교환 회수 배송은 [ExchangeNotice] 가 보이므로 쓰지 않는다.
/// 고객이 쓴 글이라 화면에만 보인다(복사·로그 없음).
class PickupNoteNotice extends StatelessWidget {
  const PickupNoteNotice({super.key, required this.note});

  final String note;

  @override
  Widget build(BuildContext context) => _NoticeBox(
    key: const ValueKey('pickup-note-notice'),
    children: [
      Text(
        AppLocalizations.of(context).exchangePickupNoteLabel,
        style: const TextStyle(fontSize: 14, color: RiderColors.sub),
      ),
      const SizedBox(height: 2),
      Text(
        note,
        key: const ValueKey('pickup-note'),
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: RiderColors.ink,
        ),
      ),
    ],
  );
}

/// 교환 배송 안내(ADR-0087, 배차 0.20.0). 교환 하나에 배송이 둘이다(2026-12-11):
/// - 재발송: "교환 상품 배달" — 건넬 새 상품 · 재배달 요청사항(회수하지 않는다).
/// - 교환 회수 배송: "교환 — 기존 상품 회수" — 회수할 기존 상품 · 회수 요청사항.
/// 요청사항은 고객이 쓴 글이라 화면에만 보인다(복사·로그 없음). [showItems] 가 false 면 상품 줄을 빼고(배송 화면 회수 칸이
/// 이미 받을 품목을 보인다) 요청사항만.
class ExchangeNotice extends StatelessWidget {
  const ExchangeNotice({
    super.key,
    required this.exchange,
    this.showItems = true,
  });

  final ExchangeView exchange;
  final bool showItems;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    const label = TextStyle(fontSize: 14, color: RiderColors.sub);
    const body = TextStyle(fontSize: 15, color: RiderColors.ink);
    final pickup = exchange.pickup;
    final items = pickup ? exchange.recoverItems : exchange.deliverItems;
    final note = pickup ? exchange.pickupNote : exchange.redeliveryNote;
    return _NoticeBox(
      key: const ValueKey('exchange-notice'),
      children: [
        ExchangeTag(exchange: exchange),
        const SizedBox(height: 8),
        Text(
          pickup ? l10n.exchangePickupTitle : l10n.exchangeReshipmentTitle,
          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
        ),
        if (showItems) ...[
          const SizedBox(height: 12),
          Text(
            pickup ? l10n.exchangeRecoverItems : l10n.exchangeDeliverItems,
            style: label,
          ),
          const SizedBox(height: 4),
          if (items.isEmpty)
            Text(l10n.exchangeItemsUnknown, style: label)
          else
            for (final (i, line) in items.indexed)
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
        ],
        if (note != null) ...[
          const SizedBox(height: 10),
          Text(
            pickup
                ? l10n.exchangePickupNoteLabel
                : l10n.exchangeRedeliveryNoteLabel,
            style: label,
          ),
          const SizedBox(height: 2),
          Text(
            note,
            key: ValueKey(
              pickup ? 'exchange-pickup-note' : 'exchange-redelivery-note',
            ),
            style: body.copyWith(
              fontWeight: FontWeight.w700,
              color: pickup ? RiderColors.ink : RiderColors.drop,
            ),
          ),
        ],
      ],
    );
  }
}
