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

/// 사진 왼쪽 위 빨간 할인율 꼬리표(레퍼런스 장바구니 — 26×14.7dp, #FF403F, 굵은 흰 글씨).
class DiscountRateBadge extends StatelessWidget {
  const DiscountRateBadge(this.ratePercent, {super.key, this.scale = 1});

  final int ratePercent;

  /// 장바구니 사진(64dp) 기준 1. 상품 카드처럼 큰 사진은 키운다.
  final double scale;

  static const color = Color(0xFFFF403F);

  @override
  Widget build(BuildContext context) => Container(
    height: 14.7 * scale,
    constraints: BoxConstraints(minWidth: 26 * scale),
    padding: EdgeInsets.symmetric(horizontal: 2 * scale),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(3.3 * scale),
    ),
    child: Text(
      '$ratePercent%',
      textScaler: TextScaler.noScaling,
      style: TextStyle(
        color: Colors.white,
        fontSize: 9.6 * scale,
        fontWeight: FontWeight.w700,
        height: 1.1,
      ),
    ),
  );
}
