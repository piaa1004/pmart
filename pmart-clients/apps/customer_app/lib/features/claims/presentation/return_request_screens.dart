import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_ui/pmart_ui.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/notice.dart';
import '../../../shared/ui_state_of.dart';
import '../../catalog/presentation/widgets/product_image_by_id.dart';
import '../../catalog/presentation/widgets/product_tile_card.dart'
    show ProductImage;
import '../../checkout/presentation/checkout_controller.dart'
    show clockProvider;
import '../../orders/presentation/orders_providers.dart';
import '../../reviews/domain/reviews.dart' show ReviewPhotoFile;
import '../../reviews/presentation/photo_source_sheet.dart';
import '../../reviews/presentation/reviews_controller.dart'
    show reviewPhotoPickerProvider;
import '../../support/domain/inquiry.dart' show InquiryCategory;
import '../../support/presentation/inquiry_screens.dart' show InquiryFormArgs;
import '../domain/claims.dart' show ClaimProblemCode, ClaimView;
import '../domain/return_request.dart';
import 'claims_controller.dart';
import 'return_request_controller.dart';

// 반품·교환 신청 — 4단계(레퍼런스 2026-12-11 "반품·교환 (1/4)·(2/4)", 3·4 단계는 같은 모양으로).
// 실서버는 claim 접수(교환 ADR-0087, 반품 0.21.0 — 기한은 0.20.0). 브랜드색은 연보라.
// 접수는 승인이 아니다 — 처리 내역이 진행을 보인다. 금액·기한은 서버 값만.

String rrTypeText(AppLocalizations l10n, ReturnRequestType t) => switch (t) {
  ReturnRequestType.returnItems => l10n.rrTypeReturn,
  ReturnRequestType.exchange => l10n.rrTypeExchange,
};

/// 라우트 조각 ↔ 종류.
String rrTypeSlug(ReturnRequestType t) => switch (t) {
  ReturnRequestType.returnItems => 'return',
  ReturnRequestType.exchange => 'exchange',
};

ReturnRequestType? rrTypeOfSlug(String? s) => switch (s) {
  'return' => ReturnRequestType.returnItems,
  'exchange' => ReturnRequestType.exchange,
  _ => null,
};

String rrReasonText(AppLocalizations l10n, ReturnReason r) => switch (r) {
  ReturnReason.dislike => l10n.rrReasonDislike,
  ReturnReason.wrongOrder => l10n.rrReasonWrongOrder,
  ReturnReason.wrongAddress => l10n.rrReasonWrongAddress,
  ReturnReason.notAsDescribed => l10n.rrReasonNotAsDescribed,
  ReturnReason.malfunction => l10n.rrReasonMalfunction,
  ReturnReason.spoiled => l10n.rrReasonSpoiled,
  ReturnReason.foreignObject => l10n.rrReasonForeignObject,
  ReturnReason.expired => l10n.rrReasonExpired,
  ReturnReason.damaged => l10n.rrReasonDamaged,
  ReturnReason.partlyWrong => l10n.rrReasonPartlyWrong,
  ReturnReason.allWrong => l10n.rrReasonAllWrong,
  ReturnReason.partlyMissing => l10n.rrReasonPartlyMissing,
  ReturnReason.notArrived => l10n.rrReasonNotArrived,
};

String rrGroupText(AppLocalizations l10n, ReturnReasonGroup g) => switch (g) {
  ReturnReasonGroup.changeOfMind => l10n.rrGroupChangeOfMind,
  ReturnReasonGroup.product => l10n.rrGroupProduct,
  ReturnReasonGroup.delivery => l10n.rrGroupDelivery,
};

/// 반품·교환 접수 거절 문구 — Problem code 로만 가른다(claim `POST /claims`·`POST /claims/evidence-photos`).
/// 기한 지남은 종류마다 다르다: 교환은 고객센터 접수도 같은 기한이라 고객센터로 보내지 않는다.
String rrRejectText(
  AppLocalizations l10n,
  String? code, {
  required ReturnRequestType type,
}) => switch (code) {
  ClaimProblemCode.duplicateClaim => l10n.rrRejectDuplicate,
  ClaimProblemCode.quantityExceedsAvailable ||
  ClaimProblemCode.returnBundleRequired ||
  ClaimProblemCode.notHandedOver ||
  ClaimProblemCode.notDeliveredYet => l10n.rrRejectQuantity,
  ClaimProblemCode.evidenceRequired ||
  ClaimProblemCode.photoNotFound => l10n.rrRejectEvidence,
  ClaimProblemCode.photoInvalid => l10n.rrRejectPhotoInvalid,
  ClaimProblemCode.claimWindowExpired => switch (type) {
    ReturnRequestType.returnItems => l10n.rrRejectWindow,
    ReturnRequestType.exchange => l10n.rrRejectWindowExchange,
  },
  ClaimProblemCode.freshFaultOnly => l10n.rrRejectFreshFaultOnly,
  _ => l10n.rrRejected,
};

/// 교환 불가 주문 안내 — 서버 까닭(claim `notAllowedReason`)별, 모르면 일반 문구.
String rrExchangeNotAllowedText(
  AppLocalizations l10n,
  ExchangeNotAllowedReason? reason,
) => switch (reason) {
  ExchangeNotAllowedReason.exchangeInProgress => l10n.rrNotAllowedInProgress,
  ExchangeNotAllowedReason.nothingLeft => l10n.rrNotAllowedNothingLeft,
  ExchangeNotAllowedReason.notHandedOver => l10n.rrNotAllowedNotHandedOver,
  ExchangeNotAllowedReason.windowExpired => l10n.rrNotAllowedWindowExpired,
  ExchangeNotAllowedReason.unknown ||
  null => l10n.rrNotAllowed(l10n.rrTypeExchange),
};

/// 반품 불가 주문 안내(claim 0.21.0 `returnNotAllowedReason`), 모르면 일반 문구.
String rrReturnNotAllowedText(
  AppLocalizations l10n,
  ExchangeNotAllowedReason? reason,
) => switch (reason) {
  ExchangeNotAllowedReason.nothingLeft => l10n.rrReturnNotAllowedNothingLeft,
  ExchangeNotAllowedReason.notHandedOver =>
    l10n.rrReturnNotAllowedNotHandedOver,
  ExchangeNotAllowedReason.windowExpired =>
    l10n.rrReturnNotAllowedWindowExpired,
  ExchangeNotAllowedReason.exchangeInProgress ||
  ExchangeNotAllowedReason.unknown ||
  null => l10n.rrNotAllowed(l10n.rrTypeReturn),
};

/// 신청 불가 품목 한 줄 까닭(claim `unavailable[].reason`). 모르면 null(펼침 위 일반 안내만).
String? rrUnavailableReasonText(
  AppLocalizations l10n,
  UnavailableReason? reason,
) => switch (reason) {
  UnavailableReason.notHandedOver => l10n.rrUnavailableNotHandedOver,
  UnavailableReason.alreadyClaimed => l10n.rrUnavailableAlreadyClaimed,
  UnavailableReason.windowExpired => l10n.rrUnavailableWindowExpired,
  UnavailableReason.unknown || null => null,
};

/// 환불 문의로 — 앱에서 신청할 수 없는 주문일 때.
void _toInquiry(BuildContext context, String orderId) => context.push(
  '/support/inquiries/new',
  extra: InquiryFormArgs(orderId: orderId, category: InquiryCategory.refund),
);

const _cardRadius = BorderRadius.all(Radius.circular(12));

/// 테두리 카드(레퍼런스: 옅은 테두리, 모서리 12). 안의 줄(라디오·InkWell)이 누름 효과를 그리도록 Material 로 둔다.
Widget _card(ThemeData theme, Widget child, {Key? key, Color? border}) =>
    Material(
      key: key,
      color: theme.colorScheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: _cardRadius,
        side: border == null
            ? BorderSide(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
              )
            : BorderSide(color: border, width: 1.5),
      ),
      child: child,
    );

/// "반품·교환 (n/4)" 머리줄 — ← 가운데 제목 ⌂(레퍼런스). [onHome] 이 없으면 바로 홈으로.
PreferredSizeWidget _stepAppBar(
  BuildContext context,
  int step, {
  VoidCallback? onHome,
}) {
  final l10n = AppLocalizations.of(context);
  return AppBar(
    centerTitle: true,
    // 레퍼런스 1/4 를 px 로 잰 값(2026-12-12): 머리줄 48dp, ← 가운데 25dp, ⌂ 25dp 오른쪽 끝 48dp 칸.
    toolbarHeight: 48,
    leadingWidth: 50,
    // 레퍼런스 2/4: 목록이 머리줄 밑으로 지나가도 선·그림자 없음
    scrolledUnderElevation: 0,
    titleTextStyle: Theme.of(context).appBarTheme.titleTextStyle
        ?.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
    title: Text(l10n.rrStepTitle(step), key: ValueKey('rr-step-$step')),
    actions: [
      IconButton(
        key: const ValueKey('rr-home'),
        tooltip: l10n.navHome,
        icon: const PmartLineIcon(PmartLineIcons.home, size: 25),
        onPressed: onHome ?? () => context.go('/'),
      ),
    ],
  );
}

/// 단계 머리: ① 작은 이름 · 큰 질문 · 회색 한 줄(레퍼런스 1/4).
class _StepHead extends StatelessWidget {
  const _StepHead({
    required this.step,
    required this.label,
    required this.title,
    this.lead,
  });

  final int step;
  final String label;
  final String title;
  final String? lead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14.5, 27, 14.5, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 21,
                height: 21,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.onSurface,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$step',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 12,
                    height: 1,
                    fontWeight: FontWeight.w700,
                    color: scheme.surface,
                  ),
                ),
              ),
              const SizedBox(width: 5.5),
              Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 15.5,
                  letterSpacing: -0.3,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9.5),
          Text(
            title,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 21.5,
              height: 1.3,
              letterSpacing: -0.6,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (lead case final lead?) ...[
            const SizedBox(height: 6),
            Text(
              lead,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                letterSpacing: -0.6,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 아래 꽉 찬 버튼 칸(레퍼런스: 높이 약 48, 모서리 4, 좌우 12).
class _BottomButton extends StatelessWidget {
  const _BottomButton({required this.child, this.message});

  final Widget child;
  final Widget? message;

  @override
  Widget build(BuildContext context) => PmartBottomBar(
    // 레퍼런스 2/4 를 px 로 잰 값: 둘레 10dp, 버튼 높이 50dp(1/4 는 빨간 표시가 버튼 가장자리를 덮는다).
    padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?message,
        FilledButtonTheme(
          data: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              // 레퍼런스: 못 누를 때 옅은 회색 바탕 + 흰 글자.
              disabledBackgroundColor: Theme.of(context)
                  .colorScheme
                  .outlineVariant,
              disabledForegroundColor: Theme.of(context).colorScheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
              textStyle: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          child: SizedBox(height: 50, child: child),
        ),
      ],
    ),
  );
}

/// 회색 안내 칸(레퍼런스 "반품·교환 안내" — 화면 폭 회색 바탕, 작은 제목 + 점 목록).
class _GuideSection extends StatelessWidget {
  const _GuideSection({required this.title, required this.bullets, this.more});

  final String title;
  final List<String> bullets;
  final Widget? more;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 레퍼런스: 안내 글은 회색이 아니라 거의 검정(제목 #353638·본문 #272729).
    final ink = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.5,
      // 레퍼런스 첫 줄이 "…배달팁" 에서 끊긴다 — 글자 사이를 좁혀 같은 곳에서 줄을 바꾼다.
      letterSpacing: -0.5,
      color: theme.colorScheme.onSurface.withValues(alpha: 0.95),
    );
    return ColoredBox(
      color: theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14.5, 14, 14.5, 15.3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: ink?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.9),
              ),
            ),
            const SizedBox(height: 1.7),
            for (final b in bullets)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 8, child: Text('•', style: ink)),
                    Expanded(child: Text(b, style: ink)),
                  ],
                ),
              ),
            if (more case final more?) ...[const SizedBox(height: 9.7), more],
          ],
        ),
      ),
    );
  }
}

/// ① 어떤 처리를 원하세요?(레퍼런스 1/4). 상품 반품·상품 교환 두 칸 중 하나를 고르고 아래 버튼으로 간다.
/// 반품(claim 0.21.0)·교환 모두 앱에서 신청한다. 안 되는 주문은 서버 까닭을 보이고 고객센터로 잇는다.
class ReturnExchangeEntryScreen extends ConsumerStatefulWidget {
  const ReturnExchangeEntryScreen({super.key, required this.orderId});

  final String orderId;

  @override
  ConsumerState<ReturnExchangeEntryScreen> createState() =>
      _ReturnExchangeEntryScreenState();
}

class _ReturnExchangeEntryScreenState
    extends ConsumerState<ReturnExchangeEntryScreen> {
  /// 고른 칸(레퍼런스처럼 처음엔 교환).
  ReturnRequestType _type = ReturnRequestType.exchange;

  Future<void> _open() async {
    final claimId = await context.push<String>(
      '/orders/${widget.orderId}/return-exchange/${rrTypeSlug(_type)}',
    );
    if (claimId == null || !mounted) return;
    context.pushReplacement('/claims/$claimId');
  }

  @override
  Widget build(BuildContext context) {
    final provider = returnEligibilityProvider(widget.orderId);
    return Scaffold(
      appBar: _stepAppBar(context, 1),
      body: UiStateView<ReturnEligibility>(
        state: uiStateOf(ref.watch(provider)),
        onRetry: () => ref.invalidate(provider),
        ready: (context, e) => _body(context, e),
      ),
    );
  }

  Widget _body(BuildContext context, ReturnEligibility e) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final go = switch (_type) {
      ReturnRequestType.exchange => e.exchangeAllowed,
      ReturnRequestType.returnItems => e.returnAllowed,
    };

    Widget choice(
      ReturnRequestType t, {
      required PmartLineIcons icon,
      required String title,
      required List<String> right,
      required bool allowed,
    }) {
      final selected = _type == t;
      final strong = selected && allowed;
      // 레퍼런스: 고른 칸은 검정 굵게, 안 고른 칸은 회색(아이콘·이름·금액), 신청할 수 없는 칸은 더 흐리게.
      // 레퍼런스 색(px 측정): 안 고른 칸 이름 #373737·금액 #585858, 고른 칸 검정.
      final ink = !allowed
          ? scheme.outline
          : selected
          ? scheme.onSurface
          : scheme.onSurface.withValues(alpha: 0.88);
      final feeInk = !allowed
          ? scheme.outline
          : selected
          ? scheme.onSurface
          : scheme.onSurface.withValues(alpha: 0.74);
      return _card(
        theme,
        border: selected ? scheme.primary : null,
        InkWell(
          key: ValueKey('rr-go-${rrTypeSlug(t)}'),
          onTap: () => setState(() => _type = t),
          child: Padding(
            // 레퍼런스: 두 줄 칸 약 80dp, 한 줄 칸 약 64dp
            padding: EdgeInsets.fromLTRB(
              20,
              right.length > 1 ? 20 : 22,
              20,
              right.length > 1 ? 21 : 22,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 레퍼런스: ↺ 아이콘이 ⇄ 보다 크다(약 21dp·16dp 그림). 이름은 같은 x 에서 시작.
                SizedBox(
                  width: 26,
                  child: Center(
                    child: PmartLineIcon(
                      icon,
                      size: right.length > 1 ? 25 : 22,
                      color: ink,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 16,
                      height: 1.25,
                      letterSpacing: -0.6,
                      fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                      color: ink,
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final (i, r) in right.indexed)
                      Padding(
                        padding: EdgeInsets.zero,
                        child: Text(
                          r,
                          key: i == 0
                              ? ValueKey('rr-entry-right-${rrTypeSlug(t)}')
                              : null,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 14,
                            height: 1.45,
                            fontWeight: strong ? FontWeight.w600 : null,
                            color: feeInk,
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

    Widget note(String key, String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
      child: Text(
        text,
        key: ValueKey(key),
        style: theme.textTheme.bodySmall?.copyWith(
          fontSize: 13,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            key: const ValueKey('rr-entry'),
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              _StepHead(
                step: 1,
                label: l10n.rrStep1Label,
                title: l10n.rrEntryQuestion,
                lead: l10n.rrEntryLead,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14.5, 34, 14.5, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 반품 배달팁(서버 값) — 레퍼런스처럼 "일부 / 전체" 두 줄. 둘 다 0(주문당 한도를 채움)이면 "무료" 한 줄,
                    // 모르면 적지 않는다.
                    choice(
                      ReturnRequestType.returnItems,
                      icon: PmartLineIcons.returnBox,
                      title: l10n.rrItemReturn,
                      right: [
                        if (e.returnFeeNone)
                          l10n.rrFeeFree
                        else ...[
                          if (e.returnFeePartial case final f?)
                            l10n.rrReturnRight1(formatKrw(f)),
                          if (e.returnFeeFull case final f?)
                            l10n.rrReturnRight2(formatKrw(f)),
                        ],
                      ],
                      allowed: e.returnAllowed,
                    ),
                    if (!e.returnAllowed &&
                        _type == ReturnRequestType.returnItems)
                      note(
                        'rr-not-allowed-return',
                        rrReturnNotAllowedText(l10n, e.returnNotAllowedReason),
                      ),
                    const SizedBox(height: 15.7),
                    // 교환 배달팁은 서버 값(단순 변심·실수 — 상품·배달 문제는 0원). 모르면 금액을 적지 않는다.
                    choice(
                      ReturnRequestType.exchange,
                      icon: PmartLineIcons.swap,
                      title: l10n.rrItemExchange,
                      right: [
                        if (e.changeOfMindFee case final f?) formatKrw(f),
                      ],
                      allowed: e.exchangeAllowed,
                    ),
                    if (!e.exchangeAllowed &&
                        _type == ReturnRequestType.exchange)
                      // 교환은 서버 까닭(notAllowedReason)대로(진행 중 교환·남은 수량 없음·기한 지남 등).
                      note(
                        'rr-not-allowed-exchange',
                        rrExchangeNotAllowedText(l10n, e.notAllowedReason),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _GuideSection(
          title: l10n.rrGuideTitle,
          // 레퍼런스 두 줄: 편도 배달팁(반품 일부 값 — 서버), 신선·냉동은 상품·배달 문제만.
          bullets: [
            switch (e.returnFeePartial) {
              _ when e.returnFeeNone => l10n.rrGuideFeeReturnFree,
              final f? when f > 0 => l10n.rrGuideFee(formatKrw(f)),
              _ => l10n.rrGuideFeeNoAmount,
            },
            l10n.rrGuideFresh,
          ],
          more: InkWell(
            key: const ValueKey('rr-guide-more'),
            onTap: () => context.push('/support/faqs'),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.rrGuideMore,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                PmartLineIcon(
                  PmartLineIcons.chevronRight,
                  size: 14,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        _BottomButton(
          child: go
              ? FilledButton(
                  key: const ValueKey('rr-proceed'),
                  onPressed: _open,
                  child: Text(l10n.rrProceed(rrTypeText(l10n, _type))),
                )
              : FilledButton(
                  key: ValueKey('rr-inquiry-${rrTypeSlug(_type)}'),
                  onPressed: () => _toInquiry(context, widget.orderId),
                  child: Text(l10n.rrInquiry),
                ),
        ),
      ],
    );
  }
}

/// ②~④ 반품·교환 신청(레퍼런스 2/4 — 3/4·4/4 는 같은 모양으로): 상품 선택 → 이유 → 회수·재배달 확인·신청.
/// 한 화면 안에서 단계만 바꾼다(뒤로 가기는 앞 단계로). 접수되면 클레임 ID 를 돌려주며 닫힌다(진입 화면이 처리 내역으로 보낸다).
class ReturnRequestFormScreen extends ConsumerStatefulWidget {
  const ReturnRequestFormScreen({
    super.key,
    required this.orderId,
    required this.type,
  });

  final String orderId;
  final ReturnRequestType type;

  @override
  ConsumerState<ReturnRequestFormScreen> createState() =>
      _ReturnRequestFormScreenState();
}

class _ReturnRequestFormScreenState
    extends ConsumerState<ReturnRequestFormScreen> {
  /// 지금 단계(2 상품 · 3 이유 · 4 확인).
  int _step = 2;

  /// 고른 품목 → 수량.
  final _picked = <String, int>{};
  ReturnReasonGroup _group = ReturnReasonGroup.changeOfMind;
  ReturnReason? _reason;
  late final _detail = TextEditingController()..addListener(_changed);
  final _photos = <ReviewPhotoFile>[];
  bool _photoFailed = false;

  /// "상세 이유 • 사진" 칸을 펼쳤는지(레퍼런스: 처음부터 펼쳐져 있고 ⌃ 로 접는다).
  bool _detailOpen = true;
  String? _pickupNote;
  String? _redeliveryNote;

  late final _requester = ReturnRequester(
    ref.read(returnRequestRepositoryProvider),
  );

  /// 접수를 보내는 중(사진 올리기부터 응답까지) — 뒤로 가기·홈·입력·다시 누르기를 모두 막는다. 내용이 바뀐 채 같은 키로
  /// 나가거나 두 번 접수되지 않게.
  bool _sending = false;

  /// 접수 결과를 모른다 — 입력을 잠그고 같은 키로만 다시 확인한다.
  bool _unknown = false;
  bool _done = false;
  String? _message;

  void _changed() => setState(() {});

  @override
  void dispose() {
    _detail.dispose();
    super.dispose();
  }

  bool get _dirty =>
      _picked.isNotEmpty ||
      _reason != null ||
      _detail.text.isNotEmpty ||
      _photos.isNotEmpty;

  bool get _locked => _unknown || _sending;

  String get _typeText => rrTypeText(AppLocalizations.of(context), widget.type);

  Future<bool> _confirmLeave() async {
    final l10n = AppLocalizations.of(context);
    final ok = await showPmartConfirm(
      context,
      title: l10n.rrLeaveTitle(_typeText),
      body: l10n.rrLeaveBody,
      confirmLabel: l10n.rrLeaveYes,
      cancelLabel: l10n.rrLeaveNo,
      confirmKey: const ValueKey('rr-leave-yes'),
      cancelKey: const ValueKey('rr-leave-no'),
    );
    return ok ?? false;
  }

  /// ⌂ — 입력이 있으면 먼저 묻는다(뒤로 가기와 같은 확인).
  Future<void> _home() async {
    if (_sending) return;
    if (!_done && _dirty && !await _confirmLeave()) return;
    if (!mounted) return;
    setState(() => _done = true);
    context.go('/');
  }

  Future<void> _addPhotos() async {
    final room = returnPhotosMax - _photos.length;
    if (room <= 0 || _locked) return;
    final source = await showPhotoSourceSheet(context);
    if (source == null || !mounted || _locked) return;
    final List<ReviewPhotoFile> files;
    try {
      files = await ref.read(reviewPhotoPickerProvider)(source, room);
    } on Object {
      // 권한 거절 등. 파일 내용·경로는 남기지 않는다.
      if (mounted) setState(() => _photoFailed = true);
      return;
    }
    if (!mounted || files.isEmpty || _locked) return;
    setState(() {
      _photoFailed = false;
      _photos.addAll(files.take(room));
    });
  }

  Future<void> _pickNote({required bool pickup}) async {
    final l10n = AppLocalizations.of(context);
    final options = pickup
        ? [l10n.rrPickupFrontDoor, l10n.rrPickupHandOver, l10n.rrPickupCallMe]
        : [
            l10n.rrRedeliverBell,
            l10n.rrRedeliverKnock,
            l10n.rrRedeliverQuiet,
            l10n.rrRedeliverInPerson,
            l10n.rrRedeliverCallMe,
          ];
    final current = pickup ? _pickupNote : _redeliveryNote;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _RiderNoteSheet(
        title: l10n.rrNoteSheetTitle(
          pickup ? l10n.rrWhenPickup : l10n.rrWhenRedeliver,
        ),
        options: options,
        current: current ?? options.first,
      ),
    );
    if (picked == null || !mounted || _locked) return;
    setState(() {
      if (pickup) {
        _pickupNote = picked;
      } else {
        _redeliveryNote = picked;
      }
    });
  }

  Future<void> _submit(ReturnEligibility e, List<ReturnableLine> picked) async {
    if (_sending || _done) return;
    final l10n = AppLocalizations.of(context);
    final reason = _reason;
    if (reason == null) return;
    final exchange = widget.type == ReturnRequestType.exchange;
    // 상세 이유·사진은 상품·배달 문제에서 필수, 변심·실수에서는 선택(화면에 보이는 그대로 보낸다 — 서버도 받는다).
    final detail = _detail.text.trim();
    final draft = ReturnRequestDraft(
      orderId: widget.orderId,
      type: widget.type,
      lines: [
        for (final l in picked)
          (orderLineId: l.orderLineId, qty: _picked[l.orderLineId]!),
      ],
      reason: reason,
      detail: detail.isEmpty ? null : detail,
      photos: [for (final p in _photos) p.bytes],
      pickupNote: _pickupNote ?? l10n.rrPickupFrontDoor,
      redeliveryNote: exchange
          ? (_redeliveryNote ?? l10n.rrRedeliverBell)
          : null,
    );
    setState(() {
      _sending = true;
      _message = null;
    });
    try {
      // 결과를 모르는 신청이 있으면 [draft] 대신 처음 보낸 내용이 그대로 나간다.
      final outcome = await _requester.submit(draft);
      if (mounted) _applyOutcome(outcome);
    } finally {
      // 성공·거절·결과 불명·예외 어느 쪽이든 푼다.
      _sending = false;
      if (mounted) setState(() {});
    }
  }

  void _applyOutcome(CommandOutcome<ClaimView> outcome) {
    final l10n = AppLocalizations.of(context);
    switch (outcome) {
      case CommandDone(:final value):
        _done = true;
        ref
          ..invalidate(orderClaimsProvider(widget.orderId))
          ..invalidate(orderDetailProvider(widget.orderId))
          ..invalidate(returnEligibilityProvider(widget.orderId));
        ScaffoldMessenger.of(context).notice(l10n.rrSubmitted(_typeText));
        context.pop(value.claimId);
      case CommandRejected(:final code):
        // 수량·자격이 바뀌었을 수 있다 — 자격을 다시 읽는다(서버 값으로만 다시 그린다).
        // 기한 지남(422 CLAIM_WINDOW_EXPIRED, claim 0.18.0)도 서버 기한·불가 품목을 다시 받는다.
        if (code == ClaimProblemCode.quantityExceedsAvailable ||
            code == ClaimProblemCode.duplicateClaim ||
            code == ClaimProblemCode.claimWindowExpired) {
          ref.invalidate(returnEligibilityProvider(widget.orderId));
        }
        setState(() {
          _unknown = false;
          _message = rrRejectText(l10n, code, type: widget.type);
        });
      case CommandUnknown():
        setState(() {
          _unknown = true;
          _message = l10n.rrUnknown;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = returnEligibilityProvider(widget.orderId);
    // 뒤로: 3·4 단계는 앞 단계로(입력 그대로). 2 단계(또는 결과 확인 중)에서 입력이 있으면 "신청을 취소할까요?".
    // 보내는 중에는 화면·시스템 뒤로 가기 모두 아무 일도 하지 않는다.
    final back = _step > 2 && !_unknown;
    return PopScope<Object?>(
      canPop: !_sending && !back && (_done || !_dirty),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _sending) return;
        if (back) {
          setState(() {
            _step--;
            _message = null;
          });
          return;
        }
        if (await _confirmLeave() && context.mounted) {
          setState(() => _done = true);
          context.pop();
        }
      },
      child: Scaffold(
        appBar: _stepAppBar(context, _step, onHome: _home),
        body: UiStateView<ReturnEligibility>(
          state: uiStateOf(ref.watch(provider)),
          onRetry: () => ref.invalidate(provider),
          ready: (context, e) => _form(context, e),
        ),
      ),
    );
  }

  Widget _form(BuildContext context, ReturnEligibility e) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final type = _typeText;
    final allowed = switch (widget.type) {
      ReturnRequestType.returnItems => e.returnAllowed,
      ReturnRequestType.exchange => e.exchangeAllowed,
    };
    if (!allowed) {
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            widget.type == ReturnRequestType.exchange
                ? rrExchangeNotAllowedText(l10n, e.notAllowedReason)
                : rrReturnNotAllowedText(l10n, e.returnNotAllowedReason),
            key: const ValueKey('rr-form-not-allowed'),
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => _toInquiry(context, widget.orderId),
            child: Text(l10n.rrInquiry),
          ),
        ],
      );
    }
    final picked = [
      for (final l in e.lines)
        if (_picked.containsKey(l.orderLineId)) l,
    ];
    // 서버가 준 품목별 기한과 지금을 견주기만 한다(기한 계산 없음 — 최종 판정은 서버, claim 0.18.0·0.20.0).
    final now = ref.watch(clockProvider)();
    final problems = returnDraftProblems(
      picked: picked,
      reason: _reason,
      detail: _detail.text,
      photos: _photos.length,
      now: now,
    );
    return Column(
      children: [
        Expanded(
          child: AbsorbPointer(
            absorbing: _locked,
            // 단계마다 새 목록 — 앞 단계에서 내린 만큼 내려간 채로 열리지 않게.
            child: KeyedSubtree(
              key: ValueKey('rr-body-$_step'),
              child: switch (_step) {
                2 => _stepItems(context, e, now),
                3 => _stepReason(context, problems),
                _ => _stepConfirm(context, e, picked),
              },
            ),
          ),
        ),
        switch (_step) {
          2 => _BottomButton(
            child: FilledButton(
              key: const ValueKey('rr-next-2'),
              onPressed: picked.isEmpty
                  ? null
                  : () => setState(() => _step = 3),
              child: Text(l10n.rrPickDone),
            ),
          ),
          3 => _BottomButton(
            child: FilledButton(
              key: const ValueKey('rr-next-3'),
              onPressed: problems.isEmpty
                  ? () => setState(() => _step = 4)
                  : null,
              child: Text(l10n.rrNext),
            ),
          ),
          _ => _BottomButton(
            message: switch (_message) {
              final m? => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  m,
                  key: const ValueKey('rr-message'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
              null => null,
            },
            child: CommandButton(
              key: const ValueKey('rr-submit'),
              label: _unknown ? l10n.rrCheckAgain : l10n.rrSubmit(type),
              busy: _sending,
              onPressed: problems.isEmpty || _unknown
                  ? () => _submit(e, picked)
                  : null,
            ),
          ),
        },
      ],
    );
  }

  /// ② 상품 선택(레퍼런스 2/4): 테두리 카드 안 체크 · 사진 · 이름 · "1개 | 2,990원", 아래 "교환할 수 없는 상품 N개".
  Widget _stepItems(BuildContext context, ReturnEligibility e, DateTime now) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final type = _typeText;
    final selectable = e.lines;
    final allPicked =
        selectable.isNotEmpty &&
        selectable.every((l) => _picked.containsKey(l.orderLineId));
    return ListView(
      key: const ValueKey('rr-form'),
      padding: const EdgeInsets.only(bottom: 28),
      children: [
        _StepHead(
          step: 2,
          label: l10n.rrStep2Label(type),
          title: l10n.rrStep2Title(type),
        ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14.5),
          child: _card(
            theme,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  key: const ValueKey('rr-select-all'),
                  onTap: () => setState(() {
                    if (allPicked) {
                      _picked.clear();
                    } else {
                      for (final l in selectable) {
                        _picked.putIfAbsent(
                          l.orderLineId,
                          () => l.requestableQty,
                        );
                      }
                    }
                  }),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                    child: Row(
                      children: [
                        _Check(value: allPicked),
                        const SizedBox(width: 12),
                        Text(
                          l10n.rrSelectAll,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                for (final l in e.lines) ...[
                  // 레퍼런스: 품목 사이 선은 아주 옅다(#FAFAFA 쯤).
                  Divider(
                    height: 1,
                    color: scheme.outlineVariant.withValues(alpha: 0.3),
                  ),
                  _LineRow(
                    line: l,
                    type: type,
                    approval: widget.type == ReturnRequestType.exchange,
                    now: now,
                    qty: _picked[l.orderLineId],
                    onToggle: () => setState(() {
                      if (_picked.remove(l.orderLineId) == null) {
                        _picked[l.orderLineId] = l.requestableQty;
                      }
                    }),
                    onQty: (q) => setState(() => _picked[l.orderLineId] = q),
                  ),
                ],
              ],
            ),
          ),
        ),
        // 레퍼런스 "품절된 상품 N개 / 상품이 품절되어 …"(빨강): 받은 수량이 0 인 품목(NOT_HANDED_OVER — 배달이 끝난 주문에서는
        // 피킹 때 품절로 빠진 것). 이미 신청·기한 지남은 따로 "교환할 수 없는 상품"에 서버 까닭과 함께.
        for (final (k, title, note, rows, why) in [
          (
            'rr-sold-out',
            l10n.rrSoldOutTitle,
            l10n.rrSoldOutNote(type),
            [
              for (final u in e.unavailable)
                if (u.reason == UnavailableReason.notHandedOver) u,
            ],
            false,
          ),
          (
            'rr-unavailable',
            l10n.rrUnavailableTitle(type),
            l10n.rrUnavailableNote,
            [
              for (final u in e.unavailable)
                if (u.reason != UnavailableReason.notHandedOver) u,
            ],
            true,
          ),
        ])
          if (rows.isNotEmpty) ...[
            Padding(
              key: ValueKey(k),
              // 레퍼런스 px: 카드 아래 → 제목 33dp, 제목 → 빨간 글 26dp, 빨간 글 → 카드 17dp.
              padding: const EdgeInsets.fromLTRB(14.5, 27.7, 14.5, 0),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: title,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(text: l10n.rrUnavailableCount(rows.length)),
                  ],
                ),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 16,
                  letterSpacing: -0.4,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14.5, 4, 14.5, 15),
              child: Text(
                note,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  color: scheme.error,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14.5),
              child: _card(
                theme,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, u) in rows.indexed) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          color: scheme.outlineVariant.withValues(alpha: 0.3),
                        ),
                      _UnavailableRow(line: u, showReason: why),
                    ],
                  ],
                ),
              ),
            ),
          ],
      ],
    );
  }

  /// ③ 이유 선택(레퍼런스 "교환 이유 선택"): 한 카드 안에 [변심·실수][상품문제][배달문제] 라디오, 옅은 선, 상세 이유·사진.
  Widget _stepReason(BuildContext context, List<ReturnDraftProblem> problems) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final type = _typeText;
    final group = _reason?.group ?? _group;
    // 변심 불가·기한 지난 품목을 그 사유로 고르면 왜 막혔는지 알린다(나머지는 버튼이 흐린 것으로 충분).
    final problemText =
        problems.contains(ReturnDraftProblem.changeOfMindRestricted)
        ? l10n.rrProblemRestricted(type)
        : problems.contains(ReturnDraftProblem.changeOfMindExpired)
        ? l10n.rrChangeOfMindExpired
        : problems.contains(ReturnDraftProblem.faultExpired)
        ? l10n.rrFaultExpired
        : null;
    return ListView(
      key: const ValueKey('rr-form'),
      padding: const EdgeInsets.only(bottom: 28),
      children: [
        _StepHead(
          step: 3,
          label: l10n.rrStep3Label(type),
          title: l10n.rrStep3Title(type),
          lead: l10n.rrEntryLead,
        ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14.5),
          child: _card(
            theme,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 9),
                  child: _GroupTabs(
                    selected: _group,
                    onChanged: (g) => setState(() => _group = g),
                  ),
                ),
                for (final r in ReturnReason.values)
                  // 일부 안 옴·배달완료인데 안 옴은 반품·교환 사유가 아니다(오배송·누락 문의로).
                  if (r.group == _group && r.exchangeable)
                    _RadioRow(
                      key: ValueKey('rr-reason-${r.name}'),
                      label: rrReasonText(l10n, r),
                      selected: r == _reason,
                      onTap: () => setState(() => _reason = r),
                    ),
                if (problemText != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 2, 18, 4),
                    child: Text(
                      problemText,
                      key: const ValueKey('rr-problem'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 9),
                Divider(
                  height: 1,
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
                // 상품·배달 문제는 필수(claim EVIDENCE_REQUIRED), 변심·실수는 선택.
                _detailBlock(context, group),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// ④ 방법 선택(레퍼런스 "교환 방법 선택"): 방법·배달팁(서버 값), 회수지(원주문 주소), 라이더 요청사항, 결제 금액 정보.
  Widget _stepConfirm(
    BuildContext context,
    ReturnEligibility e,
    List<ReturnableLine> picked,
  ) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final exchange = widget.type == ReturnRequestType.exchange;
    final changeOfMind =
        (_reason?.group ?? _group) == ReturnReasonGroup.changeOfMind;
    // 반품은 일부·전체 배달팁 중 고른 상품에 맞는 서버 값(claim 0.21.0), 교환은 교환 배달팁.
    // 변심·실수라도 서버 값이 0 이면(반품 배달팁 주문당 한도를 채움 — claim 0.22.0) 결제를 예고하지 않는다.
    final fee = exchange ? e.changeOfMindFee : e.returnFeeFor(_picked);
    final payable = changeOfMind && fee != 0;
    final feeText = switch ((payable, fee)) {
      (true, final fee?) => formatKrw(fee),
      (true, null) => '',
      (false, _) => l10n.rrFeeFree,
    };
    final body = theme.textTheme.bodyMedium?.copyWith(fontSize: 14);
    final label = body?.copyWith(color: scheme.onSurfaceVariant);
    final sub = body?.copyWith(fontSize: 14.5, fontWeight: FontWeight.w700);
    return ListView(
      key: const ValueKey('rr-form'),
      children: [
        _StepHead(
          step: 4,
          label: exchange ? l10n.rrStep4Label : l10n.rrStep4LabelReturn,
          title: l10n.rrStep4Title(_typeText),
          lead: switch ((changeOfMind, payable)) {
            (true, true) => l10n.rrMethodNoteFee(_typeText),
            (true, false) => l10n.rrMethodNoteNoFee(_typeText),
            (false, _) => l10n.rrMethodNoteFree(_typeText),
          },
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14.5),
          child: _card(
            theme,
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const _RadioDot(selected: true),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          exchange
                              ? l10n.rrMethodPickupRedeliver
                              : l10n.rrMethodPickup,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 15,
                          ),
                        ),
                      ),
                      Text(
                        payable && feeText.isNotEmpty
                            ? l10n.rrFee(feeText)
                            : feeText,
                        key: const ValueKey('rr-method-fee'),
                        style: body?.copyWith(fontSize: 13),
                      ),
                    ],
                  ),
                  if (e.pickupAddress case final a?) ...[
                    const SizedBox(height: 18),
                    Text(l10n.rrPickupInfo, style: sub),
                    const SizedBox(height: 7),
                    Text(
                      '${a.roadAddress} ${a.detailAddress}'.trim(),
                      style: body,
                    ),
                    if ([a.receiverName, a.receiverPhone].nonNulls
                        case final who when who.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(who.join(' · '), style: body),
                    ],
                  ],
                  const SizedBox(height: 18),
                  Text(l10n.rrRiderNote, style: sub),
                  const SizedBox(height: 15),
                  _NoteField(
                    key: const ValueKey('rr-note-pickup'),
                    label: l10n.rrWhenPickup,
                    value: _pickupNote ?? l10n.rrPickupFrontDoor,
                    onTap: () => _pickNote(pickup: true),
                  ),
                  if (exchange) ...[
                    const SizedBox(height: 18),
                    _NoteField(
                      key: const ValueKey('rr-note-redeliver'),
                      label: l10n.rrWhenRedeliver,
                      value: _redeliveryNote ?? l10n.rrRedeliverBell,
                      onTap: () => _pickNote(pickup: false),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14.5, 36, 14.5, 0),
          child: Text(
            l10n.rrPayTitle,
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 18,
              letterSpacing: -0.4,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14.5, 6, 14.5, 0),
          child: Text(
            payable ? l10n.rrPayFeeLater : l10n.rrPayNothing,
            style: label?.copyWith(fontSize: 12),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14.5, 14, 14.5, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 무엇을 보내는지 마지막에 한 번 더 보인다.
              for (final l in picked)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    l10n.rrLineSubNoPrice(
                      l.title,
                      l.shownQty(_picked[l.orderLineId]!),
                    ),
                    style: label,
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(l10n.rrSummaryFee(_typeText), style: body),
                  ),
                  Text(
                    feeText,
                    key: const ValueKey('rr-fee'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        _GuideSection(
          title: l10n.rrFooterTitle,
          bullets: [
            if (exchange) l10n.rrGuide3,
            l10n.rrGuideWindow,
            l10n.rrGuideFresh,
          ],
        ),
      ],
    );
  }

  /// "상세 이유 • 사진" 칸(레퍼런스): 꼬리표 [선택]/[필수], ⌃ 로 접기, 글 칸 안 오른쪽 아래 "0 / 200", 채운 카메라 칸.
  Widget _detailBlock(BuildContext context, ReturnReasonGroup group) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final required = group != ReturnReasonGroup.changeOfMind;
    final note = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      letterSpacing: -0.3,
      color: scheme.onSurfaceVariant,
    );
    final inputStyle = theme.textTheme.bodyLarge?.copyWith(
      fontSize: 15,
      height: 1.38,
    );
    const inputRadius = BorderRadius.all(Radius.circular(4));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: const ValueKey('rr-detail-fold'),
          onTap: () => setState(() => _detailOpen = !_detailOpen),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
            child: Row(
              children: [
                Text(
                  l10n.rrDetailTitle,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 15.5,
                    letterSpacing: -0.3,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: required
                        ? scheme.primaryContainer
                        : scheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    required ? l10n.rrRequired : l10n.rrOptional,
                    key: const ValueKey('rr-detail-badge'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: required
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const Spacer(),
                RotatedBox(
                  quarterTurns: _detailOpen ? 2 : 0,
                  child: const PmartLineIcon(
                    PmartLineIcons.chevronDown,
                    size: 20,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (required)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
            child: Text(
              group == ReturnReasonGroup.product
                  ? l10n.rrDetailNeedProduct
                  : l10n.rrDetailNeedDelivery,
              style: note,
            ),
          ),
        if (!_detailOpen)
          const SizedBox(height: 18)
        else
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 레퍼런스: 글 칸 높이 187dp, 모서리 4dp, 글자 수는 칸 안에.
                Stack(
                  children: [
                    TextField(
                      key: const ValueKey('rr-detail'),
                      controller: _detail,
                      maxLength: returnDetailMax,
                      minLines: 7,
                      maxLines: 7,
                      style: inputStyle,
                      decoration: InputDecoration(
                        hintText: l10n.rrDetailHint,
                        hintMaxLines: 3,
                        hintStyle: inputStyle?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                        counterText: '',
                        isDense: true,
                        focusedBorder: OutlineInputBorder(
                          borderRadius: inputRadius,
                          borderSide: BorderSide(
                            color: scheme.onSurface,
                            width: 1.6,
                          ),
                        ),
                        contentPadding: const EdgeInsets.fromLTRB(
                          11,
                          11,
                          11,
                          30,
                        ),
                        border: const OutlineInputBorder(
                          borderRadius: inputRadius,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: inputRadius,
                          borderSide: BorderSide(color: scheme.outlineVariant),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 11,
                      bottom: 11,
                      child: Text(
                        l10n.rrDetailCount(
                          _detail.text.characters.length,
                          returnDetailMax,
                        ),
                        style: note?.copyWith(fontSize: 13),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_photos.length < returnPhotosMax)
                      InkWell(
                        key: const ValueKey('rr-photo-add'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: _addPhotos,
                        child: Container(
                          width: 75,
                          height: 75,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: scheme.outlineVariant),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const PmartLineIcon(
                                PmartLineIcons.cameraFilled,
                                size: 28,
                              ),
                              const SizedBox(height: 3),
                              Text(
                                l10n.rrPhotoAdd(
                                  _photos.length,
                                  returnPhotosMax,
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    for (final (i, p) in _photos.indexed)
                      Stack(
                        key: ValueKey('rr-photo-$i'),
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.memory(
                              p.bytes,
                              width: 75,
                              height: 75,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                width: 75,
                                height: 75,
                                color: scheme.surfaceContainer,
                              ),
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            child: IconButton(
                              tooltip: l10n.rrPhotoRemove,
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  setState(() => _photos.removeAt(i)),
                              icon: const PmartLineIcon(
                                PmartLineIcons.clearCircle,
                                size: 20,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                if (_photoFailed)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      l10n.reviewPhotoPickFailed,
                      key: const ValueKey('rr-photo-failed'),
                      style: note?.copyWith(color: scheme.error),
                    ),
                  ),
                const SizedBox(height: 9),
                Text(l10n.rrPhotoNote, style: note),
              ],
            ),
          ),
      ],
    );
  }
}

/// 동그라미(레퍼런스 — 22dp 옅은 테두리, 고르면 검은 바탕에 흰 점).
class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? scheme.onSurface : scheme.surface,
        border: selected
            ? null
            : Border.all(color: scheme.outlineVariant, width: 1.6),
      ),
      child: selected
          ? Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.surface,
              ),
            )
          : null,
    );
  }
}

/// 라디오 한 줄(레퍼런스 — 줄 간격 41dp, 글 15dp). 이유·라이더 요청사항이 같이 쓴다.
class _RadioRow extends StatelessWidget {
  const _RadioRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9.5),
        child: Row(
          children: [
            _RadioDot(selected: selected),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodyLarge
                    ?.copyWith(fontSize: 15, height: 1.4, letterSpacing: -0.3),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 네모 체크(레퍼런스 2/4 — 22dp, 옅은 테두리, 고르면 브랜드색 채움 + 흰 ✓).
class _Check extends StatelessWidget {
  const _Check({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 21,
      height: 21,
      decoration: BoxDecoration(
        color: value ? scheme.primary : scheme.surface,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: value ? scheme.primary : scheme.outlineVariant,
          width: 1.4,
        ),
      ),
      child: value
          ? PmartLineIcon(
              PmartLineIcons.check,
              size: 18,
              strokeWidth: 2.4,
              color: scheme.onPrimary,
            )
          : null,
    );
  }
}

/// "1개 | 2,990원"(레퍼런스 2/4 — 가운데 옅은 세로줄).
class _QtyPrice extends StatelessWidget {
  const _QtyPrice({super.key, required this.qty, this.amount, this.color});

  final int qty;
  final int? amount;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 14,
      color: color,
    );
    return Row(
      children: [
        Text(l10n.rrUnavailableQty(qty), style: style),
        if (amount case final a?) ...[
          Container(
            width: 1,
            height: 12,
            margin: const EdgeInsets.symmetric(horizontal: 5),
            color: theme.colorScheme.outlineVariant,
          ),
          Text(formatKrw(a), style: style),
        ],
      ],
    );
  }
}

/// 품목 한 줄(레퍼런스 2/4): 체크 · 사진 50 · 이름(굵게) · "1개 | 2,990원" · 꼬리표 · 수량 조절(2개 이상, 고른 뒤).
class _LineRow extends StatelessWidget {
  const _LineRow({
    required this.line,
    required this.type,
    this.approval = true,
    required this.now,
    required this.qty,
    required this.onToggle,
    required this.onQty,
  });

  final ReturnableLine line;
  final String type;

  /// 냉장·냉동 상담원 확인 표시 — 교환만(반품은 바로 회수, claim 0.21.0).
  final bool approval;

  /// 변심 기한 지남 표시용 지금(서버 기한은 그대로).
  final DateTime now;
  final int? qty;
  final VoidCallback onToggle;
  final ValueChanged<int> onQty;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final l = line;
    final checked = qty != null;
    final shownQty = qty ?? l.requestableQty;
    Widget tag(String text, Color bg, Color fg, String note) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              text,
              style: theme.textTheme.labelSmall?.copyWith(color: fg),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(note, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
    return InkWell(
      key: ValueKey('rr-line-${l.orderLineId}'),
      onTap: onToggle,
      child: Padding(
        // 레퍼런스 2/4 px: 위아래 20.5dp, 체크 21dp, 사진 50dp(x 69dp), 이름 x 134dp.
        padding: const EdgeInsets.fromLTRB(16, 20.5, 16, 20.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Check(value: checked),
            const SizedBox(width: 16),
            ProductImageById(productId: l.productId, url: l.imageUrl, size: 50),
            const SizedBox(width: 16.3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 14.2,
                      height: 1.3,
                      letterSpacing: -0.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 11.4),
                  _QtyPrice(
                    // 이미 신청한 수량을 뺀, 지금 신청할 수 있는 수량과 그 금액.
                    key: ValueKey('rr-left-${l.orderLineId}'),
                    qty: l.shownQty(l.requestableQty),
                    amount: l.requestableAmount,
                  ),
                  // 단순 변심 기한(서버 값)이 이미 지난 품목 — 상품·배달 문제로만 신청할 수 있다(이유 단계에서 막는다).
                  if (l.changeOfMindExpiredAt(now) && !l.faultExpiredAt(now))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        l10n.rrChangeOfMindExpired,
                        key: ValueKey('rr-com-expired-${l.orderLineId}'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  if (l.freshGuarantee)
                    tag(
                      l10n.rrFreshTag,
                      const Color(0xFF0B5B34),
                      Colors.white,
                      l10n.rrFreshText(type),
                    ),
                  if (approval && l.needsAgentApproval)
                    tag(
                      l10n.rrApprovalTag,
                      theme.colorScheme.secondaryContainer,
                      theme.colorScheme.onSecondaryContainer,
                      l10n.rrApprovalText(type),
                    ),
                  if (!l.changeOfMindAllowed)
                    tag(
                      l10n.rrRestrictTag(type),
                      theme.colorScheme.errorContainer,
                      theme.colorScheme.error,
                      l10n.rrRestrictText(type),
                    ),
                  // 수량 조절은 고른 뒤에만(2개 이상 — 레퍼런스엔 없는 칸이라 고르기 전엔 숨긴다).
                  if (checked && l.requestableQty > l.bundleSize)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: _Stepper(
                          key: ValueKey('rr-qty-${l.orderLineId}'),
                          value: shownQty,
                          max: l.requestableQty,
                          step: l.bundleSize,
                          enabled: checked,
                          onChanged: onQty,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 고를 수 없는 품목 한 줄(레퍼런스 2/4 "품절된 상품" — 흐린 사진·글, 체크 없음) + 서버 까닭.
class _UnavailableRow extends StatelessWidget {
  const _UnavailableRow({required this.line, this.showReason = true});

  final UnavailableLine line;

  /// 품절 묶음은 제목이 까닭을 말하므로 줄마다 까닭을 붙이지 않는다(레퍼런스).
  final bool showReason;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final faint = theme.colorScheme.outline;
    final u = line;
    return Padding(
      key: ValueKey('rr-unavailable-${u.orderLineId}'),
      padding: const EdgeInsets.fromLTRB(14, 22, 16, 22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Opacity(
            opacity: 0.55,
            child: ProductImage(url: u.imageUrl, size: 50),
          ),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  u.title,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontSize: 15,
                    height: 1.4,
                    color: faint,
                  ),
                ),
                const SizedBox(height: 8),
                // 품절(못 받음)은 레퍼런스처럼 받은 수량 "0개".
                _QtyPrice(
                  qty: showReason ? u.qty : 0,
                  amount: u.lineAmount ?? u.unitPrice,
                  color: faint,
                ),
                if (showReason)
                  if (rrUnavailableReasonText(l10n, u.reason) case final why?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        why,
                        key: ValueKey('rr-unavailable-reason-${u.orderLineId}'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: faint,
                        ),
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

class _Stepper extends StatelessWidget {
  const _Stepper({
    super.key,
    required this.value,
    required this.max,
    required this.enabled,
    required this.onChanged,
    this.step = 1,
  });

  final int value;
  final int max;

  /// 한 번에 늘리고 줄이는 수(1+1·2+1 줄은 묶음 수 — 서버 `bundleSize`). 화면에는 묶음을 1개로 센다.
  final int step;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final faint = theme.colorScheme.outline;
    return Container(
      height: 36,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: l10n.rrQtyMinus,
            visualDensity: VisualDensity.compact,
            onPressed: enabled && value - step >= step
                ? () => onChanged(value - step)
                : null,
            icon: PmartLineIcon(
              PmartLineIcons.minus,
              size: 18,
              color: enabled && value - step >= step ? null : faint,
            ),
          ),
          SizedBox(
            width: 24,
            child: Text(
              '${value ~/ step}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: enabled ? null : faint,
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.rrQtyPlus,
            visualDensity: VisualDensity.compact,
            onPressed: enabled && value + step <= max
                ? () => onChanged(value + step)
                : null,
            icon: PmartLineIcon(
              PmartLineIcons.plus,
              size: 18,
              color: enabled && value + step <= max ? null : faint,
            ),
          ),
        ],
      ),
    );
  }
}

/// [변심·실수] [상품문제] [배달문제] — 회색 바탕에 고른 칸만 흰 상자(레퍼런스 12-5).
class _GroupTabs extends StatelessWidget {
  const _GroupTabs({required this.selected, required this.onChanged});

  final ReturnReasonGroup selected;
  final ValueChanged<ReturnReasonGroup> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Container(
      height: 46,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          for (final g in ReturnReasonGroup.values)
            Expanded(
              child: GestureDetector(
                key: ValueKey('rr-group-${g.name}'),
                onTap: () => onChanged(g),
                child: Container(
                  alignment: Alignment.center,
                  decoration: g == selected
                      ? BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant,
                          ),
                        )
                      : null,
                  child: Text(
                    rrGroupText(l10n, g),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: g == selected ? FontWeight.w700 : null,
                      color: g == selected
                          ? null
                          : theme.colorScheme.onSurfaceVariant,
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

/// 라이더 요청사항 칸 — 테두리 위 작은 이름표 + 고른 문구 + ⌄. 누르면 시트.
class _NoteField extends StatelessWidget {
  const _NoteField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: const EdgeInsets.fromLTRB(11, 13, 0, 13),
          border: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(4)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: const BorderRadius.all(Radius.circular(4)),
            borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
          suffixIcon: const Center(
            widthFactor: 1,
            heightFactor: 1,
            child: PmartLineIcon(PmartLineIcons.chevronDown, size: 20),
          ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 44,
            minHeight: 24,
          ),
        ),
        child: Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15),
        ),
      ),
    );
  }
}

/// 라이더 요청사항 시트(레퍼런스 12-7): 라디오 줄 + 직접 입력 + [완료].
class _RiderNoteSheet extends StatefulWidget {
  const _RiderNoteSheet({
    required this.title,
    required this.options,
    required this.current,
  });

  final String title;
  final List<String> options;
  final String current;

  @override
  State<_RiderNoteSheet> createState() => _RiderNoteSheetState();
}

class _RiderNoteSheetState extends State<_RiderNoteSheet> {
  static const _custom = '\u0000custom';
  late String _value = widget.options.contains(widget.current)
      ? widget.current
      : _custom;
  late final _text = TextEditingController(
    text: widget.options.contains(widget.current) ? '' : widget.current,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final custom = _value == _custom;
    final result = custom ? _text.text.trim() : _value;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: MaterialLocalizations.of(context)
                          .closeButtonTooltip,
                      icon: const PmartLineIcon(PmartLineIcons.close, size: 24),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              for (final (k, o, text) in [
                for (final (i, o) in widget.options.indexed) ('$i', o, o),
                ('custom', _custom, l10n.rrNoteCustom),
              ])
                _RadioRow(
                  key: ValueKey('rr-note-option-$k'),
                  label: text,
                  selected: _value == o,
                  onTap: () => setState(() => _value = o),
                ),
              if (custom)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: TextField(
                    key: const ValueKey('rr-note-custom'),
                    controller: _text,
                    maxLength: 50,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: l10n.rrNoteCustomHint,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: SizedBox(
                  height: 52,
                  child: FilledButton(
                    key: const ValueKey('rr-note-done'),
                    // 레퍼런스: 검은 버튼, 모서리 4.
                    style: FilledButton.styleFrom(
                      backgroundColor: theme.colorScheme.onSurface,
                      foregroundColor: theme.colorScheme.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    onPressed: result.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(result),
                    child: Text(l10n.rrNoteDone),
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
