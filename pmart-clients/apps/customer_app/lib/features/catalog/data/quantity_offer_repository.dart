import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pmart_api_promotion/pmart_api_promotion.dart' as api;
import 'package:pmart_core/pmart_core.dart';

import '../domain/catalog.dart' show QuantityOffer;

/// 지금 진행 중인 수량 행사(1+1·2+1) 목록(promotion `GET /promotions/quantity-offer-items`, ADR-0090).
/// 상품 카드·상세의 꼬리표와 홈 "+1 하나더" 모아 보기가 같이 쓴다. 표시용 — 무료 수량은 주문서 견적이 정한다.
@immutable
class QuantityOfferItems {
  const QuantityOfferItems({required this.bySku, required this.productIds});

  static const empty = QuantityOfferItems(bySku: {}, productIds: []);

  final Map<String, QuantityOffer> bySku;

  /// 상품 사본이 있는 행사 상품(서버 순서 — 끝이 빠른 순). 같은 상품은 한 번만.
  final List<String> productIds;

  QuantityOffer? forSku(String? sku) => sku == null ? null : bySku[sku];
}

/// 상품 ID → 행사(카드는 대표 SKU 가 없을 때 상품 ID 로 찾는다).
@immutable
class QuantityOfferIndex {
  const QuantityOfferIndex(this.items, this.byProduct);

  final QuantityOfferItems items;
  final Map<String, QuantityOffer> byProduct;

  /// 카드·상세 한 상품의 행사: 대표 SKU 가 맞으면 그것, 아니면 상품 ID.
  QuantityOffer? of({String? sku, String? productId}) =>
      items.forSku(sku) ?? (productId == null ? null : byProduct[productId]);
}

abstract interface class QuantityOfferRepository {
  /// 실패는 [PmartFailure] 로 던진다(호출하는 쪽이 "행사 모름"으로 — 행사 없음으로 확정하지 않는다).
  Future<QuantityOfferIndex> list();
}

final class ApiQuantityOfferRepository implements QuantityOfferRepository {
  ApiQuantityOfferRepository(Dio dio)
    : _api = api.PmartApiPromotion(dio: dio).getCouponsApi();

  final api.CouponsApi _api;

  @override
  Future<QuantityOfferIndex> list() async {
    final res = await pmartGuard(() => _api.listQuantityOfferItems(limit: 200));
    final body =
        res.data ?? (throw const ContractViolationFailure('수량 행사 목록 본문 없음'));
    return indexOf([
      for (final i in body.items)
        (
          sku: i.sku,
          productId: i.productId,
          offer: QuantityOffer(
            buyQuantity: i.buyQuantity,
            freeQuantity: i.freeQuantity,
            name: i.name,
            endsAt: i.endsAt,
          ),
        ),
    ]);
  }
}

/// 목 모드: 할인이 없는 두 상품(서버도 수량 행사 SKU 에는 기간 할인을 싣지 않는다 — pricing 0.4.1).
final class MockQuantityOfferRepository implements QuantityOfferRepository {
  @override
  Future<QuantityOfferIndex> list() async => indexOf([
    (
      sku: 'E-00000003',
      productId: 'P-0003',
      offer: QuantityOffer(
        buyQuantity: 1,
        freeQuantity: 1,
        name: '[목] 감귤 1+1',
        endsAt: DateTime.utc(2026, 12, 31, 14, 59, 59),
      ),
    ),
    (
      sku: 'E-00000005',
      productId: 'P-0005',
      offer: QuantityOffer(
        buyQuantity: 2,
        freeQuantity: 1,
        name: '[목] 과자 2+1',
        endsAt: DateTime.utc(2026, 12, 31, 14, 59, 59),
      ),
    ),
  ]);
}

QuantityOfferIndex indexOf(
  List<({String sku, String? productId, QuantityOffer offer})> rows,
) {
  final bySku = <String, QuantityOffer>{};
  final byProduct = <String, QuantityOffer>{};
  final productIds = <String>[];
  for (final r in rows) {
    bySku[r.sku] = r.offer;
    if (r.productId case final p?) {
      if (!byProduct.containsKey(p)) productIds.add(p);
      byProduct.putIfAbsent(p, () => r.offer);
    }
  }
  return QuantityOfferIndex(
    QuantityOfferItems(bySku: bySku, productIds: productIds),
    byProduct,
  );
}

/// 목 장바구니·주문이 같이 쓰는 행사([MockQuantityOfferRepository] 와 같은 SKU).
QuantityOffer? mockQuantityOffer(String sku) => switch (sku) {
  'E-00000003' => const QuantityOffer(buyQuantity: 1, freeQuantity: 1),
  'E-00000005' => const QuantityOffer(buyQuantity: 2, freeQuantity: 1),
  _ => null,
};
