import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_ui/pmart_ui.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/shopping_context.dart' show currentMfcIdProvider;
import '../../../shared/big_button_text.dart';
import '../../../shared/notice.dart';
import '../../../shared/ui_state_of.dart';
import '../../../shared/cart_recommendations.dart'
    show cartRecommendationsProvider;
import '../../catalog/domain/catalog.dart'
    show ProductDetail, ProductTile, SaleState;
import '../../catalog/presentation/widgets/discount_price.dart';
import '../../catalog/presentation/widgets/quantity_offer_tag.dart';
import '../../catalog/presentation/catalog_providers.dart'
    show productDetailProvider;
import '../../catalog/presentation/product_detail_screen.dart'
    show addableQuantity;
import '../../catalog/presentation/widgets/product_tile_card.dart'
    show ProductImage, ProductTileCard, TileLook;
import '../domain/cart.dart';
import '../../auth/domain/auth.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../checkout/domain/checkout.dart'
    show DeliveryMode, DeliveryOption, StockShortage, TipReason;
import '../../checkout/presentation/checkout_controller.dart';
import '../../checkout/presentation/delivery_select_screen.dart'
    show
        DeliveryOptionCard,
        checkoutPreparingProvider,
        modeLabel,
        proceedToCheckout,
        showSlotSheet;
import '../../catalog/presentation/home_screen.dart' show HomeCouponRow;
import '../../orders/presentation/orders_providers.dart' show orderListProvider;
import '../../orders/domain/orders.dart' show OrderListQuery;
import 'cart_controller.dart';
import 'guest_cart_carry.dart'
    show carryGuestCartOnLogin, checkoutLoginPendingProvider;
import 'cart_messages.dart';

/// SCR-CART-001. 화면은 서버가 확정한 장바구니만 그린다(낙관적 반영 없음).
class CartScreen extends ConsumerWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(cartControllerProvider);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surfaceContainer,
      // 레퍼런스 장바구니(2026-11-26, S23 1080px = 411dp — px ÷ 2.625): 제목 굵게, 제목 가운데가 상태 표시줄
      // 아래 23.8dp. 비었을 때 회색 띠는 제목 아래 끝에서 제목→탭 글자 사이만큼(67px) 띄워 시작(상태 표시줄 아래 55.1dp, 사용자 2026-11-26).
      appBar: AppBar(
        title: Text(
          l10n.cartTitle,
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontSize: 15.5, fontWeight: FontWeight.w700),
        ),
        toolbarHeight: 42.6,
        centerTitle: true,
        backgroundColor: scheme.surface,
        bottom: value.value?.cart.lines.isEmpty == true
            ? const PreferredSize(
                preferredSize: Size.fromHeight(12.3),
                child: SizedBox.shrink(),
              )
            : null,
      ),
      body: UiStateView<CartState>(
        loading: (_) => const PmartListSkeleton(thumb: true, rows: 4),
        state: uiStateOf(value),
        onRetry: () => ref.invalidate(cartControllerProvider),
        ready: (context, s) => _CartBody(state: s),
      ),
    );
  }
}

class _CartBody extends ConsumerWidget {
  const _CartBody({required this.state});

  final CartState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(cartControllerProvider.notifier);
    final cart = state.cart;
    final notice = state.notice;
    final shortages = ref.watch(stockShortageProvider);
    // 지금 주소로 배달하지 않는 품목은 숨긴다. 서버 장바구니에는 남아 있어 주소를 바꾸면 다시 보인다.
    final lines = [
      for (final l in cart.lines)
        if (!hiddenAtCurrentAddress(l, shortages)) l,
    ];
    return Column(
      children: [
        if (state.sync == CartSync.unknown)
          MaterialBanner(
            key: const ValueKey('cart-change-unknown'),
            leading: const PmartLineIcon(PmartLineIcons.refresh),
            content: Text(
              '${l10n.cartChangeUnknown}\n${l10n.cartChangeUnknownNote}',
            ),
            actions: [
              TextButton(
                key: const ValueKey('cart-check-again'),
                onPressed: controller.checkAgain,
                child: Text(l10n.cartCheckAgain),
              ),
            ],
          ),
        if (notice is NoticeSoldOutDeselected)
          _SoldOutNoticeCard(
            key: const ValueKey('cart-notice'),
            count: notice.count,
            onClose: controller.dismissNotice,
          )
        else if (notice != null)
          MaterialBanner(
            key: const ValueKey('cart-notice'),
            leading: const PmartLineIcon(PmartLineIcons.info),
            content: Text(cartNoticeText(l10n, notice)),
            actions: [
              TextButton(
                onPressed: controller.dismissNotice,
                child: Text(l10n.cartDismiss),
              ),
            ],
          ),
        Expanded(
          child: lines.isEmpty
              ? const _EmptyCartSwitch()
              : RefreshIndicator(
                  onRefresh: controller.refresh,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                    children: [
                      Material(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _CartHeader(state: state),
                            for (final line in lines) ...[
                              _lineDivider,
                              _CartLineTile(
                                line: line,
                                enabled: state.canChange,
                                unknown: state.sync == CartSync.unknown,
                                busy:
                                    state.busyItemId == line.cartItemId &&
                                    state.sync != CartSync.stable,
                                mfcKnown: cart.mfcId != null,
                                stockUnavailable: cart.inventoryUnavailable,
                              ),
                            ],
                            _lineDivider,
                            const _AddMoreButton(),
                          ],
                        ),
                      ),
                      // 사용자 결정(2026-11-20): 수령방법·결제금액을 장바구니 안에서(레퍼런스 장바구니 캡처)
                      if (ref.watch(sessionProvider) is MemberSession) ...[
                        const _ReceiveSection(),
                        _AmountSection(cart: cart),
                      ],
                    ],
                  ),
                ),
        ),
        // 알림(스낵바)이 주문 단추를 덮지 않게 이 막대 위로 띄운다.
        // 비었으면 아래 막대 없음(레퍼런스 빈 장바구니 2026-11-26).
        if (lines.isNotEmpty)
          NoticeClearance(
            child: _CartSummaryBar(cart: cart, state: state),
          ),
      ],
    );
  }
}

/// 빈 장바구니 고르기: 주문한 적이 없는 고객(비회원 포함)은 "첫 주문" 모양(사용자 레퍼런스 2026-11-26 —
/// 쿠폰 줄 + "이런 상품은 어때요?" + 큰 카드 넘기기), 주문이 있으면 [_EmptyCart].
/// 주문 여부는 주문 목록(최근 3개월 기본 조회)이 비었는지로 본다 — 조회 중·실패면 [_EmptyCart](지어내지 않는다).
class _EmptyCartSwitch extends ConsumerWidget {
  const _EmptyCartSwitch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(sessionProvider) is MemberSession;
    final first =
        !member ||
        switch (ref.watch(orderListProvider(const OrderListQuery()))) {
          AsyncData(:final value) => value != null && value.items.isEmpty,
          _ => false,
        };
    return first ? const _FirstOrderEmptyCart() : const _EmptyCart();
  }
}

/// 첫 주문 빈 장바구니(사용자 레퍼런스 2026-11-26 "장바구니 첫 주문 UI"): 회색 바탕 → 쿠폰 받기 줄(서버 쿠폰 행사 —
/// 홈과 같은 [HomeCouponRow]) → 굵은 "담은 상품이 없어요. 이런 상품은 어때요?" → 흰 큰 카드 가로 넘기기(옆 카드가 비침):
/// 사진(+ 담기) · 바로픽 표 · 이름 · 가격 · [더 많은 상품 보러가기 >](홈). 추천 출처는 [_EmptyCart] 와 같다.
/// 위 배달·픽업/장보기·쇼핑/전국특가 탭은 우리 서비스에 없어 뺐다.
class _FirstOrderEmptyCart extends ConsumerStatefulWidget {
  const _FirstOrderEmptyCart();

  @override
  ConsumerState<_FirstOrderEmptyCart> createState() =>
      _FirstOrderEmptyCartState();
}

class _FirstOrderEmptyCartState extends ConsumerState<_FirstOrderEmptyCart> {
  final _pages = PageController(viewportFraction: 0.64, initialPage: 1);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final items =
        ref.watch(cartRecommendationsProvider).value ?? const <ProductTile>[];
    return ColoredBox(
      color: scheme.surfaceContainer,
      child: ListView(
        key: const ValueKey('cart-empty-first'),
        padding: const EdgeInsets.only(top: 16, bottom: 24),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: HomeCouponRow(),
          ),
          const SizedBox(height: 40),
          Text(
            l10n.cartFirstOrderTitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 15.5,
              height: 1.45,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 28),
          if (items.isNotEmpty)
            SizedBox(
              // 카드 폭(화면 × 0.64 − 양옆 7) = 사진 + 안쪽 여백, 그 아래 글·단추 약 214.
              height:
                  MediaQuery.sizeOf(context).width * 0.64 -
                  14 -
                  32 +
                  214 +
                  MediaQuery.textScalerOf(context).scale(16) -
                  16,
              child: PageView.builder(
                controller: _pages,
                itemCount: items.length,
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: _FirstOrderCard(tile: items[i]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FirstOrderCard extends StatelessWidget {
  const _FirstOrderCard({required this.tile});

  final ProductTile tile;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    void open() => context.push('/products/${tile.productId}', extra: tile);
    final priceStyle = theme.textTheme.titleMedium?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.w800,
    );
    return Material(
      key: ValueKey('cart-first-card-${tile.productId}'),
      color: scheme.surface,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 사진(+ 담기)만 카드 모양 그대로 — 이름·가격은 아래에 이 카드 글자로.
              ProductTileCard(
                rail: true,
                look: TileLook.firstOrderImage,
                tile: tile,
                onTap: open,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: Image.asset(
                      'assets/images/app_icon.png',
                      width: 24,
                      height: 24,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    l10n.brandName,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 14.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                tile.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15),
              ),
              const SizedBox(height: 4),
              if (tile.discount case final d?)
                DiscountPriceText(
                  price: d.salePrice,
                  ratePercent: d.ratePercent,
                  base: tile.basePrice,
                  style: priceStyle,
                )
              else
                Text(switch (tile.basePrice) {
                  final int p => formatKrw(p),
                  null => l10n.priceUnavailable,
                }, style: priceStyle),
              const Spacer(),
              SizedBox(
                height: 48,
                child: OutlinedButton(
                  key: ValueKey('cart-first-more-${tile.productId}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: scheme.onSurface,
                    side: BorderSide(color: scheme.outlineVariant, width: 1.2),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                    textStyle: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: () => context.go('/'),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(l10n.cartFirstOrderMore),
                      const SizedBox(width: 4),
                      const PmartLineIcon(
                        PmartLineIcons.chevronRight,
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 빈 장바구니(레퍼런스 2026-11-26, 1080px = 411dp(S23) 실측 — 위 탭 3개는 빼기로 함):
/// 회색 띠(높이 172.8) 안에 굵은 안내 세 줄 + [바로픽 둘러보기], 그 아래 흰 바탕에 추천 상품 3칸 × 2줄.
/// 추천은 장바구니 시트와 같은 출처(홈 편성 첫 상품 영역 — 개인 추천 API 없음, BR-98). 조회 중·실패면 추천만 비운다
/// (빈 장바구니 안내는 장바구니 조회 결과라 그대로).
class _EmptyCart extends ConsumerWidget {
  const _EmptyCart();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final recs = ref.watch(cartRecommendationsProvider);
    final items = recs.value ?? const <ProductTile>[];
    final line = theme.textTheme.titleMedium?.copyWith(
      fontSize: 14.6,
      height: 1.52,
      fontWeight: FontWeight.w800,
      color: scheme.onSurface,
    );
    // 띠 아래는 흰 바탕(화면 바탕은 회색).
    return ColoredBox(
      color: scheme.surface,
      child: CustomScrollView(
        key: const ValueKey('cart-empty'),
        slivers: [
          SliverToBoxAdapter(
            child: Container(
              height: 185.1,
              color: scheme.surfaceContainer,
              padding: const EdgeInsets.only(top: 28.8),
              child: Column(
                children: [
                  Text.rich(
                    TextSpan(
                      style: line,
                      children: [
                        TextSpan(text: l10n.cartEmptyTitle),
                        const TextSpan(text: '\n'),
                        TextSpan(
                          text: l10n.cartEmptyPick,
                          style: TextStyle(color: scheme.primary),
                        ),
                        TextSpan(text: l10n.cartEmptyPickTail),
                      ],
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 21.6),
                  SizedBox(
                    height: 37.3,
                    child: OutlinedButton(
                      key: const ValueKey('cart-empty-browse'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: scheme.onSurface,
                        side: const BorderSide(
                          color: Color(0xFFD6D7DA),
                          width: 1.2,
                        ),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 13.7),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => context.go('/'),
                      child: Text.rich(
                        TextSpan(
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w400,
                          ),
                          children: [
                            TextSpan(
                              text: l10n.brandName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            TextSpan(text: ' ${l10n.cartEmptyBrowse}'),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (items.isNotEmpty)
            SliverPadding(
              // 실측(÷2.8125): 띠 아래 → 사진 위 18.8, 좌우 14.9, 칸 사이 7.8, 줄 간격 = 사진(칸 폭) + 72.2.
              padding: const EdgeInsets.fromLTRB(16, 20.1, 16, 25.7),
              sliver: SliverLayoutBuilder(
                builder: (context, c) => SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 8.4,
                    mainAxisExtent: (c.crossAxisExtent - 16.7) / 3 + 77.4,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    childCount: items.length,
                    (context, i) => ProductTileCard(
                      key: ValueKey('cart-empty-reco-${items[i].productId}'),
                      tile: items[i],
                      rail: true,
                      look: TileLook.emptyCart,
                      onTap: () =>
                          context.push('/products/${items[i].productId}'),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 품절·구매 불가 품목을 선택에서 뺐다는 안내 — 화면 폭 띠 대신 아래 목록과 같은 둥근 흰 카드(사용자 2026-11-29).
class _SoldOutNoticeCard extends StatelessWidget {
  const _SoldOutNoticeCard({
    super.key,
    required this.count,
    required this.onClose,
  });

  final int count;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Material(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: scheme.error.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: PmartLineIcon(
                  PmartLineIcons.alert,
                  size: 18,
                  color: scheme.error,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.cartNoticeSoldOutDeselected(count),
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.cartNoticeSoldOutKept,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('cart-notice-close'),
                tooltip: l10n.cartDismiss,
                onPressed: onClose,
                icon: PmartLineIcon(
                  PmartLineIcons.close,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 목록 머리: 보관 기한(서버 `expiresAt` 날짜만 보인다) · 선택 삭제.
class _CartHeader extends ConsumerWidget {
  const _CartHeader({required this.state});

  final CartState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final shortages = ref.watch(stockShortageProvider);
    final selected = state.cart.lines
        .where((l) => l.selected && !hiddenAtCurrentAddress(l, shortages))
        .length;
    final visible = state.cart.lines
        .where((l) => !hiddenAtCurrentAddress(l, shortages))
        .toList();
    final selectable = visible.where((l) => l.purchasable || l.selected);
    final allSelected =
        selectable.isNotEmpty && selectable.every((l) => l.selected);
    // 고를 수 있는 줄이 하나도 없고 모두 품절·판매 불가면 전체 선택 칸도 회색.
    final allUnavailable =
        selectable.isEmpty &&
        visible.isNotEmpty &&
        visible.every((l) => l.definitelyUnavailable);
    final controller = ref.read(cartControllerProvider.notifier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
      child: Row(
        children: [
          // 레퍼런스 5: "☐ 전체 선택" — 품목별 선택을 하나씩 서버에 보낸다(일괄 경로 없음)
          _CartCheckbox(
            checkboxKey: const ValueKey('cart-select-all'),
            value: allSelected,
            greyed: allUnavailable,
            // 다른 변경이 처리 중이어도 누를 수 있다 — 끝나면 이어서 보낸다(결과 불명일 때만 막음).
            onChanged: (state.sync != CartSync.unknown && selectable.isNotEmpty)
                ? (_) => controller.setAllSelectedWhenReady(!allSelected)
                : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.cartSelectAll,
              style: theme.textTheme.bodyLarge?.copyWith(fontSize: 14),
            ),
          ),
          TextButton(
            key: const ValueKey('cart-remove-selected'),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.onSurface,
              side: BorderSide(color: theme.colorScheme.outlineVariant),
              minimumSize: const Size(60, 24),
              fixedSize: const Size.fromHeight(24),
              padding: const EdgeInsets.symmetric(horizontal: 9),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
              textStyle: theme.textTheme.bodyMedium?.copyWith(fontSize: 12),
            ),
            onPressed: (state.canChange && selected > 0)
                ? () => _confirmRemoveSelected(context, ref, selected)
                : null,
            child: Text(l10n.cartRemoveSelected),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRemoveSelected(
    BuildContext context,
    WidgetRef ref,
    int count,
  ) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.cartRemoveSelectedConfirmTitle(count)),
        content: Text(l10n.cartRemoveSelectedConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cartRemoveConfirmCancel),
          ),
          FilledButton(
            key: const ValueKey('cart-remove-selected-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.cartRemoveConfirmOk),
          ),
        ],
      ),
    );
    // 결과 안내(거절·충돌·불명)는 컨트롤러가 장바구니 안내 띠로 올린다.
    if (ok ?? false) {
      await ref.read(cartControllerProvider.notifier).removeSelected();
    }
  }
}

/// 고를 수 없는(품절·판매 불가) 체크칸은 안쪽까지 회색으로 칠해 눌리지 않는 칸임을 보인다(사용자 2026-11-29).
/// 아니면 null — 테마 기본 모양.
WidgetStateProperty<Color?>? _unavailableFill(BuildContext context, bool on) =>
    on
    ? WidgetStatePropertyAll(Theme.of(context).colorScheme.outlineVariant)
    : null;

BorderSide? _unavailableSide(BuildContext context, bool on) => on
    ? BorderSide(color: Theme.of(context).colorScheme.outlineVariant, width: 2)
    : null;

/// "+ 더 담으러 가기"(레퍼런스 — 가운데 브랜드색) — 쇼핑(홈)으로 돌아간다. 장바구니는 그대로.
class _AddMoreButton extends StatelessWidget {
  const _AddMoreButton();

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const ValueKey('cart-add-more'),
    style: TextButton.styleFrom(
      minimumSize: const Size.fromHeight(52),
      foregroundColor: Theme.of(context).colorScheme.primary,
      textStyle: Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 15),
      shape: const RoundedRectangleBorder(),
    ),
    icon: const PmartLineIcon(PmartLineIcons.plus, size: 20),
    label: Text(AppLocalizations.of(context).cartAddMore),
    onPressed: () => context.go('/'),
  );
}

/// 장바구니 체크칸(레퍼런스 20×20dp, 둥근 모서리 3.3). 보이는 칸만 자리를 차지하고 누르는 범위는 40dp.
class _CartCheckbox extends StatelessWidget {
  const _CartCheckbox({
    super.key,
    required this.checkboxKey,
    required this.value,
    required this.greyed,
    required this.onChanged,
  });

  final Key checkboxKey;
  final bool value;
  final bool greyed;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 20,
    child: OverflowBox(
      maxWidth: 40,
      maxHeight: 40,
      child: Transform.scale(
        scale: 20 / 18,
        child: Checkbox(
          key: checkboxKey,
          value: value,
          fillColor: _unavailableFill(context, greyed),
          side: _unavailableSide(context, greyed),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
          visualDensity: const VisualDensity(horizontal: -2, vertical: -2),
          onChanged: switch (onChanged) {
            final f? => (v) => f(v ?? false),
            null => null,
          },
        ),
      ),
    ),
  );
}

/// 장바구니 줄 사이 옅은 선(레퍼런스 #F4F5F7).
const _lineDivider = Divider(height: 1, thickness: 1, color: Color(0xFFF4F5F7));

class _CartLineTile extends ConsumerStatefulWidget {
  const _CartLineTile({
    required this.line,
    required this.enabled,
    required this.unknown,
    required this.busy,
    required this.mfcKnown,
    required this.stockUnavailable,
  });

  final CartLine line;

  /// 지금 바로 변경을 보낼 수 있는지(선택·삭제용). 수량 ± 는 모아 보내므로 진행 중에도 누를 수 있다.
  final bool enabled;

  /// 직전 변경이 결과 불명 — 확인될 때까지 모든 변경을 막는다.
  final bool unknown;
  final bool busy;

  /// 장바구니에 담당 MFC 가 있는지(없으면 재고를 조회하지 않아 가용이 불명이다).
  final bool mfcKnown;

  /// 재고 원천을 못 받았다(응답 `sources`).
  final bool stockUnavailable;

  @override
  ConsumerState<_CartLineTile> createState() => _CartLineTileState();
}

class _CartLineTileState extends ConsumerState<_CartLineTile> {
  CartLine get line => widget.line;
  bool get enabled => widget.enabled;
  bool get busy => widget.busy;

  /// 아직 보내지 않은 목표 수량(연속 탭을 모은다). null 이면 서버 확정 수량 그대로.
  int? _pending;
  Timer? _timer;

  /// 누른 선택 값(서버 반영 전). 다른 변경(수량 등)이 처리 중이어도 체크를 받아 두고, 끝나면 이어서 보낸다
  /// (사용자 2026-11-23 "수량 바꿀 때 선택 잠금 — UX 안 좋아"). null 이면 서버 값 그대로.
  bool? _selectTarget;
  bool _selecting = false;

  Future<void> _toggleSelect(bool want) async {
    setState(() => _selectTarget = want);
    if (_selecting) return; // 보내는 중이면 끝난 뒤 마지막 값으로 한 번 더 보낸다.
    _selecting = true;
    final controller = ref.read(cartControllerProvider.notifier);
    try {
      while (mounted) {
        final target = _selectTarget;
        // 비교는 장바구니의 지금 값(서버 반영본)과 한다. 위젯의 [line] 은 다시 그려지기 전까지 옛 값이라,
        // 응답이 바로 오면 같은 변경을 끝없이 다시 보냈다(시험에서 메모리 20GB — 2026-11-23).
        final current =
            ref
                .read(cartControllerProvider)
                .value
                ?.cart
                .lines
                .where((l) => l.cartItemId == line.cartItemId)
                .firstOrNull
                ?.selected ??
            line.selected;
        if (target == null || target == current) break;
        final outcome = await controller.submitWhenReady(
          SetSelected(cartItemId: line.cartItemId, selected: target),
        );
        // 반영이 아니면(거절·불명·바쁨) 멈추고 서버 값으로 돌아간다 — 이유는 장바구니 알림이 보인다.
        if (outcome is! CartChangeApplied) break;
      }
    } finally {
      _selecting = false;
      if (mounted) setState(() => _selectTarget = null);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// 이 줄로 담을 수 있는 최대 수량(1회 최대 — 상품 정보 `purchaseLimitUnits`·`unitsPerSku`, 같은 상품 다른 옵션 줄 포함).
  /// 남은 수량을 아는 옵션(서버가 10개 이하일 때만 준다)은 그 수까지. 1+1·2+1 은 무료분까지 세고, 값은 유상 수량으로 준다.
  /// 상품 정보를 아직 모르면 null(앱이 막지 않음 — 서버가 판정). 사용자 2026-12-02: + 가 막히지 않고 올라갔다가
  /// 서버 거절(QUANTITY_LIMIT_EXCEEDED)로 되돌아갔다(들기름 곤드레나물밥 4개입·낱개 10).
  int? _maxQuantity() {
    final productId = line.productId;
    if (productId == null) return null;
    final detail = ref.watch(productDetailProvider(productId)).value;
    if (detail == null) return null;
    final offer = line.quantityOffer;
    final set = offer?.setQuantity ?? 1;
    final buy = offer?.buyQuantity ?? 1;
    final stock = switch (_lowStockQty(detail)) {
      final n? => n ~/ set * buy,
      null => null,
    };
    final limit = detail.purchaseLimitUnits;
    if (limit == null) return stock;
    int per(String sku) =>
        detail.options.where((o) => o.sku == sku).firstOrNull?.unitsPerSku ?? 1;
    final others =
        ref
            .watch(cartControllerProvider)
            .value
            ?.cart
            .lines
            .where((l) => l.productId == productId && l.sku != line.sku)
            .fold<int>(0, (a, l) => a + _totalUnits(l) * per(l.sku)) ??
        0;
    final byLimit =
        addableQuantity(
          wanted: 1 << 30,
          limitUnits: limit,
          cartUnits: others,
          unitsPerSku: per(line.sku) * set,
        ) *
        buy;
    return stock == null || byLimit < stock ? byLimit : stock;
  }

  /// 서버가 준 남은 수량(낱개, 10개 이하일 때만). 모르면 null.
  int? _lowStockQty(ProductDetail? detail) =>
      detail?.options.where((o) => o.sku == line.sku).firstOrNull?.lowStockQty;

  /// 유상 + 무료.
  static int _totalUnits(CartLine l) =>
      l.quantity + (l.quantityOffer?.freeFor(l.quantity) ?? 0);

  /// ± 한 번. 잠깐 기다렸다가 최종 수량 한 번만 보낸다(탭마다 왕복 2번 하지 않게). 1 아래로는 삭제 확인.
  /// 1+1·2+1 은 한 세트씩 옮긴다(서버에는 유상 수량).
  void _bump(int delta) {
    final now = _pending ?? line.quantity;
    final next = line.quantityOffer?.shiftSets(now, delta) ?? now + delta;
    if (next < 1) {
      _timer?.cancel();
      setState(() => _pending = null);
      unawaited(_confirmRemove(context, ref));
      return;
    }
    setState(() => _pending = next);
    _arm(ref.read(cartStepperDelayProvider));
  }

  void _arm(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(_flush()));
  }

  Future<void> _flush() async {
    if (!mounted) return;
    final qty = _pending;
    if (qty == null) return;
    final state = ref.read(cartControllerProvider).value;
    if (state == null) return;
    // 다른 변경이 진행 중이면 끝난 뒤 다시 시도한다(결과 불명이면 버튼이 막혀 있어 여기 오지 않는다).
    if (!state.canChange) return _arm(const Duration(milliseconds: 100));
    if (qty == line.quantity) {
      setState(() => _pending = null);
      return;
    }
    final outcome = await ref
        .read(cartControllerProvider.notifier)
        .submit(SetQuantity(cartItemId: line.cartItemId, quantity: qty));
    if (!mounted) return;
    if (outcome == null) return _arm(const Duration(milliseconds: 100));
    // 보내는 동안 또 눌렀으면(_pending 이 바뀜) 타이머가 다시 보낸다. 아니면 서버 확정본으로 돌아간다.
    if (_pending == qty) setState(() => _pending = null);
  }

  Future<void> _confirmRemove(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.cartRemoveConfirmTitle),
        content: Text(l10n.cartRemoveConfirmBody(line.name ?? line.sku)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cartRemoveConfirmCancel),
          ),
          FilledButton(
            key: const ValueKey('cart-remove-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.cartRemoveConfirmOk),
          ),
        ],
      ),
    );
    if (ok ?? false) {
      await ref
          .read(cartControllerProvider.notifier)
          .submit(RemoveItem(cartItemId: line.cartItemId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // 주문하기가 422 INSUFFICIENT_STOCK 으로 막혔을 때 서버가 짚은 상품(order 0.8.0). 수량을 맞추면 사라진다.
    final shortage = switch (ref.watch(stockShortageProvider)[line.sku]) {
      final s? when s.stillShortAt(_totalUnits(line)) => s,
      _ => null,
    };
    final offer = line.quantityOffer;
    // 남은 낱개 수 → 안내 문구. 1+1·2+1 은 만들 수 있는 세트 수로, 한 세트도 안 되면 수 없이.
    String availableText(int units) => switch (offer) {
      null => l10n.cartLineAvailableQty(units),
      final o when units >= o.setQuantity => l10n.cartLineAvailableQty(
        units ~/ o.setQuantity,
      ),
      _ => l10n.cartLineLowStock,
    };
    final reason = switch ((line.saleState, line.availability)) {
      (SaleState.saleStopped, _) => l10n.cartLineSaleStopped,
      (SaleState.temporarilySoldOut, _) ||
      (_, LineAvailability.soldOut) => l10n.cartLineSoldOut,
      // 취급 안 함(NOT_HANDLED)은 목록에서 숨기므로 여기 오지 않는다.
      _ when shortage != null => switch (shortage) {
        StockShortage(availableQty: 0) => l10n.cartLineSoldOut,
        StockShortage(availableQty: final int a) => availableText(a),
        _ => l10n.cartLineLowStock,
      },
      (_, LineAvailability.notCarried) => l10n.cartLineNotCarried,
      (SaleState.unknown, _) => l10n.cartLineUnknown,
      // 가용 불명은 "확인 중"이 아니라 왜 모르는지로 나눈다: 배송지 미정(재고 조회 안 함) / 재고 원천 장애.
      (_, LineAvailability.unknown) when !widget.mfcKnown => l10n.cartLineNoMfc,
      (_, LineAvailability.unknown) when widget.stockUnavailable =>
        l10n.cartLineStockUnavailable,
      (_, LineAvailability.unknown) => l10n.cartLineUnknown,
      (_, LineAvailability.low) => switch (line.availableQty) {
        final int n => availableText(n),
        null => l10n.cartLineLowStock,
      },
      _ => null,
    };
    final id = line.cartItemId;
    final paid = _pending ?? line.quantity;
    // 1+1·2+1 은 한 세트를 1개로 센다(레퍼런스). 세트로 나누어지지 않는 예전 수량(2+1 을 1개만 담아 둔 것)은
    // 행사 이름 없이 낱개 그대로 보이고, 무엇을 더 담으면 되는지 적는다.
    final sets = offer?.setsOf(paid);
    final asSet = sets != null ? offer : null;
    final shown = sets ?? paid;
    // 1회 최대·남은 수량에 닿으면 + 를 막는다(올렸다가 서버 거절로 되돌아가지 않게).
    final max = _maxQuantity();
    final next = offer?.shiftSets(paid, 1) ?? paid + 1;
    final canIncrease =
        !widget.unknown && line.purchasable && (max == null || next <= max);
    final canDecrease = !widget.unknown && shown > 1;
    // 품절·판매 불가가 확정된 줄만 회색. 결과 확인 중이라 잠깐 잠긴 것은 칠하지 않는다.
    final greyed =
        line.definitelyUnavailable && !(_selectTarget ?? line.selected);
    final VoidCallback? openProduct = switch (line.productId) {
      final p? => () => context.push('/products/${Uri.encodeComponent(p)}'),
      null => null,
    };
    // 담은 수량만큼의 금액(유상 수량 × 단가 — 서버 합계와 같은 식, 표시용). 주문 금액은 견적·주문서의 서버 값으로만 확정한다.
    // 금액은 서버가 확정한 수량([line.quantity])으로만 계산한다(누르는 중인 수량은 입력값일 뿐).
    final unit = line.discount?.salePrice ?? line.unitPrice;
    final total = unit == null ? null : unit * line.quantity;
    // 아래 줄은 1개(행사면 한 세트) 값: 할인율 · 값 · 취소선 정가.
    final each = unit == null ? null : unit * (asSet?.buyQuantity ?? 1);
    final eachBase = switch ((line.unitPrice, asSet, line.discount)) {
      (final p?, final o?, _) => p * o.setQuantity,
      (final p?, null, _?) => p,
      _ => null,
    };
    final rate = asSet?.ratePercent ?? line.discount?.ratePercent;
    // 남은 수량 안내(서버가 10개 이하일 때만 준다). 막힌 까닭([reason])이 있으면 그쪽만 보인다.
    final left = line.productId == null
        ? null
        : _lowStockQty(ref.watch(productDetailProvider(line.productId!)).value);
    final hurry = switch (left) {
      null || 0 => null,
      final n => switch (offer == null ? n : n ~/ offer.setQuantity) {
        <= 2 => l10n.cartLineHurry,
        final k => l10n.cartLineHurryLeft(k),
      },
    };
    // 레퍼런스(장바구니 캡처 1080px ÷ 3): 굵은 이름 ··· 굵은 합계 / [체크 20] [사진 64, 왼쪽 위 빨간 할인율]
    // [옵션 줄 ··· ✕ / 할인율 · 값 · 취소선 정가 / 주황 상자 + 남은 수량] / 오른쪽 아래 [− 1 +] 90×32.7.
    const ink = Color(0xFF18191B);
    const titleStyle = TextStyle(
      fontSize: 15.5,
      height: 1.3,
      fontWeight: FontWeight.w700,
      color: ink,
    );
    Widget step(
      String key,
      PmartLineIcons icon,
      String tooltip,
      VoidCallback? onPressed,
    ) => IconButton(
      key: ValueKey('$key-$id'),
      style: IconButton.styleFrom(
        fixedSize: const Size(30, 30.7),
        minimumSize: Size.zero,
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      tooltip: tooltip,
      icon: PmartLineIcon(
        icon,
        size: 19,
        strokeWidth: 1.8,
        color: onPressed == null ? const Color(0xFFD5D6D8) : ink,
      ),
      onPressed: onPressed,
    );
    return Padding(
      key: ValueKey('cart-line-$id'),
      padding: const EdgeInsets.fromLTRB(16, 19.5, 14, 19),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 이름·사진을 누르면 그 상품 상세. 상품 ID 가 없으면 누를 수 없다.
          GestureDetector(
            key: ValueKey('cart-open-product-$id'),
            behavior: HitTestBehavior.opaque,
            onTap: openProduct,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    asSet?.named(line.name ?? line.sku) ??
                        line.name ??
                        line.sku,
                    key: ValueKey('cart-name-$id'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  switch (total) {
                    final int v => l10n.cartLineAmount(formatKrw(v)),
                    null => l10n.priceUnavailable,
                  },
                  key: ValueKey('cart-amount-$id'),
                  maxLines: 1,
                  style: titleStyle,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CartCheckbox(
                key: ValueKey('cart-select-box-$id'),
                checkboxKey: ValueKey('cart-select-$id'),
                value: _selectTarget ?? line.selected,
                greyed: greyed,
                // 구매 불가 품목은 새로 고르는 것만 막는다. 이미 선택된 채 품절·미취급이 됐으면
                // 해제는 할 수 있어야 한다(선택 합계에서 빼려면). 삭제는 언제나 가능.
                // 다른 변경이 처리 중이어도 누를 수 있다(차례로 보냄). 결과 불명일 때만 막는다.
                onChanged:
                    (!widget.unknown && (line.purchasable || line.selected))
                    ? (v) => unawaited(_toggleSelect(v))
                    : null,
              ),
              const SizedBox(width: 10.7),
              GestureDetector(
                key: ValueKey('cart-open-product-image-$id'),
                onTap: openProduct,
                child: Stack(
                  children: [
                    DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFF2F2F2)),
                      ),
                      child: ProductImage(
                        url: line.imageUrl,
                        size: 64,
                        radius: 8,
                      ),
                    ),
                    if (rate case final r? when r > 0)
                      Positioned(
                        left: 4.3,
                        top: 4.3,
                        child: DiscountRateBadge(
                          r,
                          key: ValueKey('cart-rate-$id'),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            asSet?.label ??
                                line.optionLabel ??
                                line.name ??
                                line.sku,
                            key: ValueKey('cart-option-$id'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.3,
                              height: 1.35,
                              color: ink,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 22,
                          height: 18,
                          child: OverflowBox(
                            maxWidth: 40,
                            maxHeight: 40,
                            child: IconButton(
                              key: ValueKey('cart-remove-$id'),
                              constraints: const BoxConstraints.tightFor(
                                width: 40,
                                height: 40,
                              ),
                              padding: EdgeInsets.zero,
                              tooltip: l10n.cartRemove,
                              icon: const PmartLineIcon(
                                PmartLineIcons.close,
                                size: 23,
                                strokeWidth: 1.9,
                                color: ink,
                              ),
                              onPressed: widget.unknown
                                  ? null
                                  : () =>
                                        unawaited(_confirmRemove(context, ref)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (each case final v?)
                      DiscountPriceText(
                        key: ValueKey('cart-price-$id'),
                        price: v,
                        ratePercent: rate,
                        base: eachBase,
                        rateColor: DiscountRateBadge.color,
                        rateWeight: FontWeight.w700,
                        baseScale: 1,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.3,
                          color: ink,
                        ),
                      ),
                    // 세트가 안 맞는 예전 수량 — 무엇을 더 담으면 되는지.
                    if (offer != null && asSet == null)
                      Text(
                        '${offer.label} · ${l10n.quantityOfferRule(offer.buyQuantity, offer.freeQuantity)}',
                        key: ValueKey('cart-offer-$id'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: DiscountRateBadge.color,
                        ),
                      ),
                    if (reason ?? hurry case final text?)
                      Padding(
                        padding: const EdgeInsets.only(top: 2.5),
                        child: Row(
                          children: [
                            PmartLineIcon(
                              reason == null
                                  ? PmartLineIcons.box
                                  : PmartLineIcons.alert,
                              size: 12.5,
                              strokeWidth: 2.2,
                              color: reason == null
                                  ? _hurryColor
                                  : theme.colorScheme.error,
                            ),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                text,
                                key: ValueKey(
                                  reason == null
                                      ? 'cart-hurry-$id'
                                      : 'cart-reason-$id',
                                ),
                                maxLines: 2,
                                style: TextStyle(
                                  fontSize: 11.3,
                                  height: 1.35,
                                  color: reason == null
                                      ? _hurryColor
                                      : theme.colorScheme.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14.7),
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              width: 90,
              height: 32.7,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3.3),
                border: Border.all(color: const Color(0xFFE5E7E6)),
              ),
              child: Row(
                children: [
                  // 1개에서는 − 가 흐리고(레퍼런스), 지우기는 위 ✕.
                  step(
                    'cart-dec',
                    PmartLineIcons.minus,
                    l10n.cartDecrease,
                    canDecrease ? () => _bump(-1) : null,
                  ),
                  // 누른 수량은 바로 보통 글씨로 보인다(흐린 글씨는 로딩처럼 보인다). 수량은 고객이 고른 입력값이고,
                  // 금액·합계는 서버가 확정한 값만 바뀐다.
                  Expanded(
                    child: Center(
                      child: Text(
                        l10n.cartStepperQuantity(shown),
                        key: ValueKey('cart-qty-$id'),
                        style: const TextStyle(fontSize: 13.3),
                      ),
                    ),
                  ),
                  step(
                    'cart-inc',
                    PmartLineIcons.plus,
                    l10n.cartIncrease,
                    canIncrease ? () => _bump(1) : null,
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

/// 남은 수량 안내 주황(레퍼런스 실측).
const _hurryColor = Color(0xFFFE8503);

class _CartSummaryBar extends ConsumerWidget {
  const _CartSummaryBar({required this.cart, required this.state});

  final Cart cart;
  final CartState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final shortages = ref.watch(stockShortageProvider);
    final member = ref.watch(sessionProvider) is MemberSession;
    final setup = ref.watch(checkoutSetupProvider);
    final preparing = ref.watch(checkoutPreparingProvider);
    final purchasable = cart.lines
        .where(
          (l) =>
              l.selected &&
              l.purchasable &&
              !hiddenAtCurrentAddress(l, shortages),
        )
        .length;
    // 서버가 부족액(>0)을 주면 주문 버튼을 막는다(레퍼런스 5-1 "최소주문금액을 채워주세요", 사용자 2026-11-21).
    // 부족액을 모르면(null) 막지 않는다 — 최종 판정은 주문서 견적.
    final minOrderShort =
        cart.hasSelectedPurchasable && (cart.minOrderShortfall ?? 0) > 0;
    return Material(
      color: theme.colorScheme.surface,
      elevation: 12,
      shadowColor: Colors.black26,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 최소 주문 금액 안내(cart 0.2.0, 레퍼런스 5-1). 서버 부족액이 있을 때만 — 없으면(null) 바를 숨긴다.
              // 안내용이라 주문 버튼을 막지 않는다(최종 판정은 주문서 견적).
              if (cart.hasSelectedPurchasable)
                if ((cart.minOrderAmount, cart.minOrderShortfall)
                    case (final int min, final int short) when short > 0)
                  _MinOrderBar(min: min, shortfall: short),
              if (cart.hasSelectedPurchasable) const _FirstPurchaseHint(),
              // 결제금액·배달팁/봉투값 안내 문구는 두지 않는다(사용자 2026-11-21). 변경 반영 중 안내만 남긴다.
              if (!member && state.sync == CartSync.pending)
                Text(
                  l10n.cartChangePending,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              // 레퍼런스 5: 큰 단추 = [개수 동그라미] 문구 [금액]. 금액은 서버 합계 그대로(앱에서 더하지 않는다).
              FilledButton(
                key: const ValueKey('cart-order'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  // 레퍼런스 5-1 아래 버튼 글자 18(2026-11-21 측정).
                  textStyle: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                // "주문하기"는 PG 진입이 아니다. 배송 방식 선택 → 주문서로 간다.
                onPressed:
                    (state.canChange &&
                        cart.hasSelectedPurchasable &&
                        !preparing &&
                        !minOrderShort &&
                        (!member || setup.complete))
                    ? () => _order(context, ref)
                    : null,
                child: Row(
                  children: [
                    // 막혔을 때는 문구만 가운데(양옆 자리 없이 — 글자가 줄어들지 않게).
                    if (!minOrderShort)
                      SizedBox(
                        width: 72,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          // 막혔을 때는 레퍼런스 5-1 처럼 문구만(개수·금액 없음).
                          child: purchasable > 0 && !minOrderShort
                              ? Container(
                                  key: const ValueKey('cart-order-count'),
                                  width: 26,
                                  height: 26,
                                  alignment: Alignment.center,
                                  decoration: const BoxDecoration(
                                    color: Colors.black,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Text(
                                    '$purchasable',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                )
                              : null,
                        ),
                      ),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          // 회원: 수령방법을 고르기 전엔 "수령방법을 선택해주세요", 고르면 "예약배달 주문하기"처럼
                          switch ((member, setup.mode)) {
                            _ when minOrderShort => l10n.cartMinOrderFill,
                            (true, null) => l10n.deliveryPickTitle,
                            (true, final m?) => l10n.cartOrderWithMode(
                              modeLabel(l10n, m),
                            ),
                            _ => l10n.cartOrder,
                          },
                          key: const ValueKey('cart-order-label'),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                        ),
                      ),
                    ),
                    // 막혔을 때는 문구만 가운데(양옆 자리 없이 — 글자가 줄어들지 않게).
                    if (!minOrderShort)
                      SizedBox(
                        width: 72,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            // 변경 확정 뒤 다시 읽는 동안은 "확인 중", 없으면 0원이 아니라 "확인할 수 없어요".
                            switch (cart.selectedItemAmount) {
                              _ when minOrderShort => '',
                              final int a => formatKrw(a),
                              null when state.amountStale =>
                                l10n.cartAmountChecking,
                              null => l10n.cartAmountUnavailable,
                            },
                            key: const ValueKey('cart-total'),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "15,000원부터 배달 가능해요 / N원 더 담으면 주문할 수 있어요" + 진행 바(레퍼런스 5-1). 금액은 서버 값 그대로.
class _MinOrderBar extends StatelessWidget {
  const _MinOrderBar({required this.min, required this.shortfall});

  final int min;
  final int shortfall;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('cart-min-order'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.cartMinOrderTitle(formatKrw(min)),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.error,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            l10n.cartMinOrderShortfall(formatKrw(shortfall)),
            key: const ValueKey('cart-min-order-shortfall'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              key: const ValueKey('cart-min-order-bar'),
              value: ((min - shortfall) / min).clamp(0.0, 1.0),
              minHeight: 5,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 첫 구매 무료배달 "적용 예상" 한 줄. 서버 `GET /delivery-options?itemAmount=` 의 `deliveryTip.reason=FIRST_PURCHASE`
/// (회원만)가 있을 때만 보인다. 확정은 주문서·결제 때 서버가 한다. 조회 실패·미정이면 줄을 두지 않는다(무료 아님으로 단정하지 않음).
class _FirstPurchaseHint extends ConsumerWidget {
  const _FirstPurchaseHint();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(sessionProvider) is! MemberSession) {
      return const SizedBox.shrink();
    }
    final options = ref.watch(deliveryOptionsProvider).value;
    final expected = (options ?? const <DeliveryOption>[]).any(
      (o) => o.available && o.tip?.reason == TipReason.firstPurchase,
    );
    if (!expected) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Text(
      AppLocalizations.of(context).firstPurchaseExpected,
      key: const ValueKey('cart-first-purchase'),
      textAlign: TextAlign.center,
      style: theme.textTheme.titleSmall?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: theme.colorScheme.primary,
      ),
    );
  }
}

/// 배달팁·봉투값 안내(정적 문구. 업무 문서 Commerce §8.3 기준. 금액은 서버 견적으로만 보인다).
/// 레퍼런스 5-3: 가운데 창 — 굵은 제목 + 글머리 줄 + 오른쪽 아래 [확인].
Future<void> _showFeeInfo(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showDialog<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      Widget bullet(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('• '),
            Expanded(child: Text(text)),
          ],
        ),
      );
      return Dialog(
        key: const ValueKey('cart-fee-sheet'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 16),
          child: DefaultTextStyle.merge(
            style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.cartFeeTipTitle,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                bullet(l10n.cartFeeTipBody),
                bullet(l10n.cartFeeMinOrderNote),
                const SizedBox(height: 6),
                Text(
                  l10n.cartFeeBagTitle,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                bullet(l10n.cartFeeBagBody),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    key: const ValueKey('cart-fee-ok'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 40),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.actionConfirm),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// 상품 상세 하단의 담기 막대. 수량은 절대값이다(이미 담겼으면 그 수량에서 시작).
/// 상세 [담기] 성공 뒤 버튼이 "담았어요"로 있는 시간.
const addedButtonDuration = Duration(milliseconds: 1500);

class AddToCartBar extends ConsumerStatefulWidget {
  const AddToCartBar({
    super.key,
    required this.sku,
    required this.enabled,
    this.leading,
  });

  /// 수량 칸 앞에 두는 것(상품 상세의 찜 하트 — 레퍼런스 4-1 아래 막대 왼쪽).
  final Widget? leading;

  final String? sku;

  /// 옵션이 담기를 권해도 되는지(판매 상태·가용 사본).
  final bool enabled;

  @override
  ConsumerState<AddToCartBar> createState() => _AddToCartBarState();
}

class _AddToCartBarState extends ConsumerState<AddToCartBar> {
  int? _quantity;
  String? _skuForQuantity;

  /// 방금 담았다 — 버튼 글자를 잠깐 "담았어요"로(알림 대신, 사용자 2026-11-22).
  bool _justAdded = false;
  Timer? _addedTimer;

  @override
  void dispose() {
    _addedTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(cartControllerProvider);
    final cartState = value.value;
    final sku = widget.sku;
    final inCart = (sku == null) ? null : cartState?.cart.lineForSku(sku);
    if (_skuForQuantity != sku) {
      _skuForQuantity = sku;
      _quantity = null;
    }
    final quantity = _quantity ?? inCart?.quantity ?? 1;
    final canSubmit =
        sku != null &&
        widget.enabled &&
        cartState != null &&
        cartState.canChange;
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      shape: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (value.hasError && cartState == null)
                Text(l10n.cartUnavailableForAdd),
              if (inCart != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    l10n.cartInCart(inCart.quantity),
                    key: const ValueKey('in-cart'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
              Row(
                children: [
                  ?widget.leading,
                  IconButton(
                    key: const ValueKey('add-dec'),
                    tooltip: l10n.cartDecrease,
                    onPressed: quantity > 1
                        ? () => setState(() => _quantity = quantity - 1)
                        : null,
                    icon: const PmartLineIcon(PmartLineIcons.minus),
                  ),
                  Text(
                    l10n.cartLineQuantity(quantity),
                    key: const ValueKey('add-qty'),
                  ),
                  IconButton(
                    key: const ValueKey('add-inc'),
                    tooltip: l10n.cartIncrease,
                    onPressed: () => setState(() => _quantity = quantity + 1),
                    icon: const PmartLineIcon(PmartLineIcons.plus),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: BigButtonText(
                      child: CommandButton(
                        key: const ValueKey('add-to-cart'),
                        label: _justAdded
                            ? l10n.cartAddedButton
                            : inCart == null
                            ? l10n.cartAdd
                            : l10n.cartUpdateQuantity,
                        onPressed: canSubmit
                            ? () => _submit(sku, quantity, inCart)
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _submit(String sku, int quantity, CartLine? inCart) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final controller = ref.read(cartControllerProvider.notifier);
    final outcome = await controller.submit(
      inCart == null
          ? AddItem(sku: sku, quantity: quantity)
          : SetQuantity(cartItemId: inCart.cartItemId, quantity: quantity),
    );
    if (!mounted) return;
    final text = switch (outcome) {
      CartChangeApplied() => l10n.cartAdded,
      CartChangeRejected() => cartRejectionText(l10n, outcome),
      CartVersionConflict() => l10n.cartNoticeConflict,
      CartChangeUnknown() => l10n.cartChangeUnknown,
      CartChangeNotApplied() => l10n.cartNoticeNotApplied,
      null => null,
    };
    if (outcome is CartChangeApplied) {
      // 성공은 버튼이 잠깐 "담았어요"로 바뀌어 알린다(화면을 가리는 알림 대신 — 사용자 2026-11-22).
      // 담긴 수량은 위 "장바구니에 N개 담겨 있어요" 줄이 서버 값으로 바뀐다.
      _addedTimer?.cancel();
      setState(() {
        _quantity = null;
        _justAdded = true;
      });
      _addedTimer = Timer(addedButtonDuration, () {
        if (mounted) setState(() => _justAdded = false);
      });
      return;
    }
    if (text == null) return;
    messenger.notice(text);
  }
}

/// 비회원은 주문 목적으로 로그인한 뒤 이어간다. 서버는 병합 신호를 주지 않으므로(BR-50 회신) 로그인 전
/// 비회원 장바구니를 기억해 두었다가 병합 확인 화면이 읽는다 — 품목이 없으면 바로 주문서로, 있으면 고객이 고른 것만.
Future<void> _order(BuildContext context, WidgetRef ref) async {
  if (ref.read(sessionProvider) is! MemberSession) {
    final guestCartId = ref.read(cartControllerProvider).value?.cart.cartId;
    // 로그인하면 회원 장바구니를 다시 읽느라 이 버튼(context)이 새로 그려진다 — 라우터·컨테이너를 붙잡아 이어 간다.
    final router = GoRouter.of(context);
    final container = ProviderScope.containerOf(context);
    // 이 로그인에서는 아래 병합 확인 화면이 옮긴다 — 자동으로 옮기지 않게 표시(두 번 옮기지 않게).
    final pending = container.read(checkoutLoginPendingProvider.notifier)
      ..set(true);
    final bool? ok;
    try {
      ok = await router.push<bool>('/login?purpose=checkout');
    } finally {
      pending.set(false);
    }
    if (ok != true) {
      // 가입 흐름 등으로 이 화면에 돌아오지 않았지만 회원이 됐다 — 담아 둔 것을 그대로 옮긴다.
      if (container.read(sessionProvider) is MemberSession) {
        await carryGuestCartOnLogin(container);
      }
      return;
    }
    if (guestCartId != null) {
      final go = await router.push<bool>('/cart/merge', extra: guestCartId);
      if (go != true) return;
    }
    // 로그인 뒤에는 장바구니로 돌아와 수령방법을 고른다(사용자 결정 2026-11-20).
    container.read(checkoutSetupProvider.notifier).begin();
    return;
  }
  ref.read(checkoutSetupProvider.notifier).begin();
  await proceedToCheckout(context, ref);
}

/// 장바구니 안 "수령방법"(사용자 캡처 2026-11-20): 방식 카드(서버 판정 그대로), 예약은 도착 시간 시트.
/// 수량을 바꾸면 상품액이 바뀌어 배달팁을 서버에 다시 묻는다 — 그동안 이전 카드를 그대로 두고 위에 얇은 진행 줄만
/// (전에는 칸 전체가 자리 표시로 바뀌어 깜빡였다, 사용자 2026-11-21). 그동안은 누를 수 없다.
/// 배송지(센터)가 바뀐 재조회는 다른 센터 값을 남기지 않게 자리 표시를 보인다.
class _ReceiveSection extends ConsumerStatefulWidget {
  const _ReceiveSection();

  @override
  ConsumerState<_ReceiveSection> createState() => _ReceiveSectionState();
}

class _ReceiveSectionState extends ConsumerState<_ReceiveSection> {
  /// 마지막으로 그린 수령방법이 어느 센터 것인지.
  String? _shownMfc;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final setup = ref.watch(checkoutSetupProvider);
    final options = ref.watch(deliveryOptionsProvider);
    final mfc = ref.watch(currentMfcIdProvider);
    final previous = options.value;
    final reloadingSameCenter =
        options.isLoading && previous != null && _shownMfc == mfc;
    if (options case AsyncData()) _shownMfc = mfc;
    Widget cards(List<DeliveryOption> list) => Column(
      children: [
        for (final o in list)
          DeliveryOptionCard(
            option: o,
            selected: o.mode == setup.mode,
            window: o.mode == DeliveryMode.scheduled ? setup.window : null,
            onTap: () async {
              ref.read(checkoutSetupProvider.notifier).setMode(o.mode);
              if (o.mode == DeliveryMode.scheduled) {
                await showSlotSheet(context);
              }
            },
          ),
      ],
    );
    return Padding(
      key: const ValueKey('cart-receive'),
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10),
            child: Text(
              l10n.cartReceiveTitle,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (reloadingSameCenter)
            Stack(
              key: const ValueKey('cart-receive-reloading'),
              children: [
                IgnorePointer(child: cards(previous)),
                const Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              ],
            )
          else
            UiStateView<List<DeliveryOption>>(
              state: uiStateOf(options, isEmpty: (o) => o.isEmpty),
              onRetry: () => ref.invalidate(deliveryOptionsProvider),
              ready: (context, list) => cards(list),
            ),
        ],
      ),
    );
  }
}

/// 봉투값 확정 정책(주문 1건 100원 — 봉투를 안 받아도 청구, order 계약 `bagOptOut`). 장바구니 계약에는 값이 없어 표시만 이 값으로 한다.
/// 실제 청구액은 주문서 견적 `bagFee`(서버)다.
const cartBagFeePolicy = 100;

/// 장바구니 안 "결제금액": 서버 값만(상품금액 = 선택 합계, 배달팁 = 고른 방식의 서버 팁).
/// 봉투값·결제예정금액은 주문서 견적에서 확정된다 — 앱이 더해 만들지 않는다.
class _AmountSection extends ConsumerWidget {
  const _AmountSection({required this.cart});

  final Cart cart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final setup = ref.watch(checkoutSetupProvider);
    final option = ref
        .watch(deliveryOptionsProvider)
        .value
        ?.where((o) => o.mode == setup.mode)
        .firstOrNull;
    final tip = option?.tip?.applied ?? option?.tip?.base;
    Widget row(String label, String value, {Key? key, Widget? extra}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
              ),
              ?extra,
              const Spacer(),
              Text(
                value,
                key: key,
                style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
              ),
            ],
          ),
        );
    Widget detail() => Padding(
      padding: const EdgeInsets.only(left: 6),
      child: ActionChip(
        key: const ValueKey('cart-fee-detail'),
        label: Text(l10n.cartFeeDetail),
        labelStyle: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
        backgroundColor: scheme.surfaceContainer,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onPressed: () => _showFeeInfo(context),
      ),
    );
    return Padding(
      key: const ValueKey('cart-amounts'),
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10),
            child: Text(
              l10n.cartAmountsTitle,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                row(l10n.amountItems, switch (cart.selectedItemAmount) {
                  final int a => formatKrw(a),
                  null => l10n.cartAmountUnavailable,
                }),
                // 기간 할인(cart 0.4.0 — 상품금액은 이미 할인 뒤). 서버 할인 합계가 있을 때만.
                if (cart.selectedDiscountAmount case final d? when d > 0)
                  row(
                    l10n.cartPromotionIncluded,
                    formatKrw(d, negative: true),
                    key: const ValueKey('cart-amount-promotion'),
                  ),
                row(
                  l10n.amountTip,
                  switch (tip) {
                    final int v => formatKrw(v),
                    null => l10n.cartAmountAfterPick,
                  },
                  key: const ValueKey('cart-amount-tip'),
                  extra: detail(),
                ),
                // 봉투값은 확정 정책 고정값(100원)을 보인다(사용자 2026-11-21 — 장바구니 계약에 값이 없다). 청구액은 주문서 견적.
                row(
                  l10n.amountBag,
                  formatKrw(cartBagFeePolicy),
                  key: const ValueKey('cart-amount-bag'),
                  extra: detail(),
                ),
                const SizedBox(height: 8),
                Divider(height: 2, thickness: 1.6, color: scheme.onSurface),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      l10n.cartAmountExpected,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      l10n.cartAmountInSheet,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
