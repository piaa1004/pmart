import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../catalog_providers.dart' show productDetailProvider;
import 'product_tile_card.dart' show ProductImage;

/// 주문·반품 품목의 대표 사진. 서버가 준 사진([url])이 있으면 그것을, 없으면 상품 ID 로 상품 사진을 찾아 보인다.
/// 둘 다 없거나 못 받으면 빈 자리.
class ProductImageById extends ConsumerWidget {
  const ProductImageById({
    super.key,
    required this.productId,
    required this.url,
    required this.size,
    this.radius = 12,
  });

  final String? productId;
  final String? url;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ProductImage(
    url: switch ((url, productId)) {
      (final u?, _) => u,
      (null, final id?) =>
        ref.watch(productDetailProvider(id)).value?.mainImageUrl,
      _ => null,
    },
    size: size,
    radius: radius,
  );
}
