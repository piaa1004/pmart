import 'package:flutter/material.dart';

import '../../domain/catalog.dart' show QuantityOffer;
import 'discount_price.dart' show discountRateColor;

/// 수량 행사 꼬리표 "1+1"·"2+1"(ADR-0090 — 서버가 준 행사만, 앱이 행사를 만들지 않는다).
/// 상품 카드·상세·장바구니·주문서·주문 내역이 같은 모양을 쓴다.
class QuantityOfferTag extends StatelessWidget {
  const QuantityOfferTag(this.offer, {super.key, this.compact = false});

  final QuantityOffer offer;

  /// 카드 위처럼 좁은 곳(글씨 11).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 6,
        vertical: compact ? 1 : 2,
      ),
      decoration: BoxDecoration(
        color: discountRateColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        offer.label,
        style: TextStyle(
          color: Colors.white,
          fontSize: compact ? 11 : 12,
          fontWeight: FontWeight.w800,
          height: 1.2,
        ),
      ),
    );
  }
}

/// 꼬리표 + 한 줄 설명(예: "1+1 · 무료 1개 함께 와요"). [text] 는 화면이 고른 문구.
class QuantityOfferLine extends StatelessWidget {
  const QuantityOfferLine({super.key, required this.offer, required this.text});

  final QuantityOffer offer;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        QuantityOfferTag(offer),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: discountRateColor,
            ),
          ),
        ),
      ],
    );
  }
}
