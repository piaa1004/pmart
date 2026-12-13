import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pmart_core/pmart_core.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../shared/field_widgets.dart';
import '../../../shared/lot_code.dart';
import '../../../shared/pda_motion.dart';
import '../../../shared/pda_theme.dart';
import '../../auth/presentation/auth_controller.dart';
import 'cdc_home.dart';

/// DC 업무 공통 — MFC 업무 화면(순서 안내 → 단계별 스캔 → 완료 → 다음)과 같은 모양을 쓴다(사용자 2026-11-26
/// "mfc 쪽 업무화면 참고해봐"). 공통 부품은 shared/field_widgets·scanner 를 그대로 쓴다.

/// 로그인 세션의 DC — 하나일 때만(여럿·없음이면 빈 값)
String cdcCenterOf(WidgetRef ref) {
  final c = ref.read(employeeSessionProvider)?.cdcCenters ?? const [];
  return c.length == 1 ? c.single : '';
}

String cdcWorkerOf(WidgetRef ref) =>
    ref.read(employeeSessionProvider)?.operatorId ?? '';

/// 업무 순서 안내 — MFC `WorkGuideScreen` 과 같은 배치(업무 카드 → 번호 단계 → 안내 띠 → "작업 받기").
class CdcGuideScreen extends StatelessWidget {
  const CdcGuideScreen({super.key, required this.area});

  final CdcWorkArea area;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final steps = switch (area) {
      CdcWorkArea.pick => [
        (Icons.assignment_turned_in_rounded, l10n.cdcGuidePick1),
        (Icons.place_rounded, l10n.cdcGuidePick2),
        (Icons.qr_code_scanner_rounded, l10n.cdcGuidePick3),
        (Icons.report_problem_rounded, l10n.cdcGuidePick4),
      ],
      CdcWorkArea.inspect => [
        (Icons.list_alt_rounded, l10n.cdcGuideInspect1),
        (Icons.qr_code_scanner_rounded, l10n.cdcGuideInspect2),
        (Icons.fact_check_rounded, l10n.cdcGuideInspect3),
        (Icons.report_problem_rounded, l10n.cdcGuideInspect4),
      ],
      CdcWorkArea.load => [
        (Icons.qr_code_scanner_rounded, l10n.cdcGuideLoad1),
        (Icons.local_shipping_rounded, l10n.cdcGuideLoad2),
        (Icons.qr_code_scanner_rounded, l10n.cdcGuideLoad3),
        (Icons.info_rounded, l10n.cdcGuideLoad4),
      ],
      CdcWorkArea.distribute => [
        (Icons.list_alt_rounded, l10n.cdcGuideDistribute1),
        (Icons.qr_code_scanner_rounded, l10n.cdcGuideDistribute2),
        (Icons.grid_view_rounded, l10n.cdcGuideDistribute3),
        (Icons.inventory_2_rounded, l10n.cdcGuideDistribute4),
      ],
    };
    // 2026-12-10 기준 화면: 흰 화면 — 업무 머리(그림 네모·이름·꼬리표·설명) → 선 → "이 순서로 작업해요" → 번호 원이 선으로
    // 이어진 단계(굵은 낱말 강조) → 옅은 보라 안내 상자 → 아래 큰 단추
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: Colors.white,
      appBar: AppBar(
        toolbarHeight: 60,
        title: Text(
          l10n.guideTitle(cdcAreaText(l10n, area)),
          style: const TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            color: PdaColors.ink,
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          key: const ValueKey('cdc-guide'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
              child: CdcAreaHero(area: area),
            ),
            const Divider(height: 1, color: PdaColors.line),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 12),
                children: [
                  Text(
                    l10n.guideLead,
                    style: const TextStyle(
                      color: PdaColors.muted,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 21),
                  for (final (i, (_, text)) in steps.indexed)
                    EnterFade(
                      index: i,
                      child: _GuideStep(
                        n: i + 1,
                        text: text,
                        last: i == steps.length - 1,
                      ),
                    ),
                  const SizedBox(height: 40),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
                    decoration: BoxDecoration(
                      color: PdaColors.softer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.lightbulb_outline_rounded,
                          color: PdaColors.primary,
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            area == CdcWorkArea.pick
                                ? l10n.cdcGuideTipPick
                                : l10n.cdcGuideTip,
                            style: const TextStyle(
                              color: PdaColors.body,
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: FilledButton(
                key: const ValueKey('cdc-guide-ok'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(60),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  textStyle: const TextStyle(
                    fontFamily: PdaTheme.fontFamily,
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: () =>
                    context.pushReplacement('/cdc/work/${area.name}'),
                child: Text(
                  area == CdcWorkArea.pick ? l10n.guideOk : l10n.cdcGuideStart,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 업무 머리 — 옅은 보라 둥근 네모 그림 + 큰 이름(피킹은 "FC·DPS" 꼬리표) + 회색 설명
class CdcAreaHero extends StatelessWidget {
  const CdcAreaHero({super.key, required this.area});

  final CdcWorkArea area;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            color: PdaColors.lilac,
            borderRadius: BorderRadius.circular(17),
          ),
          child: Icon(cdcAreaIcon(area), size: 30, color: PdaColors.primary),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      cdcAreaText(l10n, area),
                      style: const TextStyle(
                        color: PdaColors.ink,
                        fontSize: 27,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                      ),
                    ),
                  ),
                  if (area == CdcWorkArea.pick) ...[
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: PdaColors.lilac,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        l10n.cdcAreaPickTag,
                        style: const TextStyle(
                          color: PdaColors.tagInk,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                cdcAreaDesc(l10n, area),
                style: const TextStyle(
                  color: PdaColors.muted,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 단계 한 줄 — 보라 번호 원(아래로 옅은 보라 선이 이어짐) + 글("**낱말**"은 굵게)
class _GuideStep extends StatelessWidget {
  const _GuideStep({required this.n, required this.text, required this.last});

  final int n;
  final String text;
  final bool last;

  static List<TextSpan> _spans(String t) {
    final out = <TextSpan>[];
    final parts = t.split('**');
    for (final (i, p) in parts.indexed) {
      if (p.isEmpty) continue;
      out.add(
        TextSpan(
          text: p,
          style: i.isOdd
              ? const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: PdaColors.ink,
                )
              : null,
        ),
      );
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      key: ValueKey('cdc-guide-step-$n'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 30,
            child: Column(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: PdaColors.primary,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$n',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (!last)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: PdaColors.lilac,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              // 기준 화면 실측: 단계 사이 67dp(2026-12-11)
              padding: EdgeInsets.only(top: 3, bottom: last ? 0 : 42),
              child: Text.rich(
                TextSpan(children: _spans(text)),
                style: const TextStyle(
                  color: PdaColors.body,
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                  height: 1.35,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 사유 고르기 — 장갑 낀 손으로도 누르게 큰 칸(MFC 결품 사유 창과 같은 모양)
Future<String?> showCdcReasonDialog(
  BuildContext context, {
  required String title,
  required List<(String, IconData, String)> options,
  String keyPrefix = 'cdc-reason',
}) => showDialog<String>(
  context: context,
  builder: (context) => SimpleDialog(
    title: Text(title),
    contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
    children: [
      for (final (value, icon, label) in options)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: OutlinedButton(
            key: ValueKey('$keyPrefix-$value'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(60),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.of(context).pop(value),
            child: Row(
              children: [
                Icon(icon, size: 26),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  ),
);

/// 상품 카드 — 이름, 회색 SKU·LOT, 오른쪽 큰 수량(MFC 피킹 카드와 같은 무게)
class CdcItemCard extends StatelessWidget {
  const CdcItemCard({
    super.key,
    required this.name,
    required this.sku,
    required this.lot,
    required this.qty,
    this.qtyLabel,
    this.footer,
    this.emphasize = false,
    this.doneLabel,
    this.unitInline = false,
  });

  /// 단위를 숫자 옆에("24개", 피킹 위치 기준 화면). 아니면 숫자 아래("24 / 개", 분배·검품 기준 화면)
  final bool unitInline;

  /// 다 끝난 줄(예: 이 BOX 에 다 담음)이면 흐리게 + 오른쪽에 ✓ 와 이 글자(2026-12-10 사용자 "다 한 건지 표가 안 난다")
  final String? doneLabel;

  final String name;
  final String sku;
  final String? lot;
  final int qty;
  final String? qtyLabel;
  final String? footer;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final done = doneLabel;
    // 2026-12-10 기준 화면: 흰 카드(옅은 선), 지금 스캔하는 상품은 보라 테두리 + 아주 옅은 보라 바탕,
    // 다 끝난 줄은 옅은 보라 카드 + 오른쪽 보라 ✓ 원과 이름(흐리게 하지 않는다)
    return AnimatedContainer(
      duration: PdaMotion.of(context, PdaMotion.slow),
      curve: PdaMotion.standard,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(17, 14, 16, 14),
      decoration: BoxDecoration(
        color: done != null
            ? const Color(0xFFF3F0FF)
            : emphasize
            ? const Color(0xFFFBFAFF)
            : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: emphasize
              ? PdaColors.primary
              : done != null
              ? PdaColors.lilac
              : PdaColors.line,
          width: emphasize ? 1.8 : 1,
        ),
        // 지금 다루는 상품은 살짝 뜬 그림자(기준 화면 분배)
        boxShadow: emphasize
            ? [
                BoxShadow(
                  color: PdaColors.primary.withValues(alpha: 0.12),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    color: PdaColors.ink,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  // 상품명이 없으면(BOX 내용) 이름 자리에 SKU — 아래 줄은 LOT 만. LOT 은 짧게(shortLot)
                  name == sku
                      ? (lot == null ? '' : 'LOT ${shortLot(lot!)}')
                      : (lot == null
                            ? sku
                            : '$sku · LOT ${shortLot(lot!, sku: sku)}'),
                  style: const TextStyle(
                    color: PdaColors.muted,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (footer case final f?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SwapValue(
                      value: f,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: PdaColors.lilac,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          f,
                          style: const TextStyle(
                            color: PdaColors.tagInk,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (done != null)
            Column(
              key: const ValueKey('item-done'),
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: const BoxDecoration(
                    color: PdaColors.primary,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  done,
                  style: const TextStyle(
                    color: PdaColors.muted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            )
          else if (unitInline && qtyLabel != null)
            // "24개" — 단위가 한 글자면 숫자 옆에(피킹 기준 화면)
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                CdcCount(
                  value: qty,
                  child: Text(
                    '$qty',
                    style: const TextStyle(
                      color: PdaColors.ink,
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.8,
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                Text(
                  qtyLabel!,
                  style: const TextStyle(
                    color: PdaColors.muted,
                    fontSize: 17,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            )
          else
            // "24 / 남음" — 이름표가 낱말이면 숫자 아래(분배·패킹 기준 화면)
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                CdcCount(
                  value: qty,
                  child: Text(
                    '$qty',
                    style: const TextStyle(
                      color: PdaColors.ink,
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.8,
                      height: 1.05,
                    ),
                  ),
                ),
                if (qtyLabel case final q?)
                  Text(
                    q,
                    style: const TextStyle(
                      color: PdaColors.muted,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// 오류 한 줄(빨강, 굵게) — MFC 스캔 오류와 같은 모양
class CdcErrorLine extends StatelessWidget {
  const CdcErrorLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => EnterFade(
    key: ValueKey(text),
    offset: 0,
    child: Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        text,
        style: TextStyle(
          color: Theme.of(context).colorScheme.error,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

/// 가운데 안내(아이콘·문구·버튼) — 작업 없음·불러오기 실패
class CdcCenterNotice extends StatelessWidget {
  const CdcCenterNotice({
    super.key,
    required this.icon,
    required this.text,
    this.textKey,
    this.action,
  });

  final IconData icon;
  final String text;
  final Key? textKey;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(icon, size: 56, color: PdaColors.muted),
          const SizedBox(height: 12),
          Text(
            text,
            key: textKey,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    ),
  );
}

/// 보내기 공통 — 같은 행위 재전송은 같은 키, 결과 불명이면 "같은 내용으로 다시 보내기", 거절이면 다시 읽고 이유.
mixin CdcCommand<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;

  /// 보낸 뒤 다시 읽는 중 — 화면은 그대로 두고 위에 얇은 진행 줄만(깜빡이지 않게)
  bool reloading = false;
  String? failText;
  IdempotencyKey? _key;
  Future<void> Function()? resend;

  /// [onDone] = 성공 뒤처리(담은 수량 비우기·다음 TRF 보내기 등). "다시 보내기"로 성공해도 같은 뒤처리를 탄다 —
  /// 호출한 쪽에서 반환값으로만 하면 다시 보내기 성공 때 빠진다(담은 수량이 남아 또 닫으면 LPN_ALREADY_SEALED).
  Future<bool> send(
    Future<void> Function(IdempotencyKey key) call, {
    required Future<void> Function() reload,
    Future<void> Function()? onDone,
  }) async {
    final key = _key ??= IdempotencyKey.generate();
    setState(() {
      busy = true;
      failText = null;
    });
    try {
      await call(key);
      _key = null;
      resend = null;
      await reload();
      if (mounted && onDone != null) await onDone();
      return true;
    } on PmartFailure catch (f) {
      if (!mounted) return false;
      final l10n = AppLocalizations.of(context);
      final unknown = f is UnknownResultFailure || f is NetworkFailure;
      resend = unknown
          ? () => send(call, reload: reload, onDone: onDone)
          : null;
      if (!unknown) {
        _key = null;
        try {
          await reload();
        } on PmartFailure {
          // 다시 읽지 못하면 지금 화면을 둔다
        }
      }
      failText = switch (f) {
        _ when unknown => l10n.cdcPickUnknown,
        ProblemFailure(:final problem) => cdcProblemText(l10n, problem.code),
        _ => l10n.cdcPickFailed,
      };
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 결과 불명이면 아래 칸에 넣을 "같은 내용으로 다시 보내기"
  Widget? resendButton(BuildContext context) => resend == null
      ? null
      : FilledButton(
          key: const ValueKey('cdc-retry'),
          onPressed: busy ? null : resend,
          child: Text(AppLocalizations.of(context).cdcPickResend),
        );
}

String cdcProblemText(AppLocalizations l10n, String code) => switch (code) {
  'LPN_ALREADY_SEALED' => l10n.cdcErrLpnSealed,
  'NOTHING_LOADED' => l10n.cdcErrNothingLoaded,
  'SORT_EXCEEDS_PICKED' => l10n.cdcErrSortExceeds,
  'LPN_NOT_PASSED' || 'LOAD_EXCEEDS_INSPECTED' => l10n.cdcErrNotPassed,
  'TRIP_MISMATCH' => l10n.cdcErrTripMismatch,
  'EXECUTION_EXCEEDS_REMAINING' ||
  'PICK_EXCEEDS_ALLOCATION' => l10n.cdcPickExceeds,
  'VERSION_CONFLICT' ||
  'INVALID_STATE' ||
  'NOT_ASSIGNEE' => l10n.cdcPickChanged,
  'NOT_FOUND' => l10n.cdcErrNotFound,
  _ => l10n.cdcPickFailed,
};

/// 스캔한 코드가 그 상품인지 — DC 작업 줄에는 바코드가 없어(계약) SKU 또는 LOT 코드로 맞춘다.
bool cdcCodeIsItem(String code, String sku, String lot) {
  final c = code.trim().toUpperCase();
  return c == sku.toUpperCase() || c == lot.toUpperCase();
}

/// 수량 숫자 — 늘면 아래에서, 줄면 위에서 새 숫자가 들어온다(MFC `_Counter` 와 같다)
class CdcCount extends StatefulWidget {
  const CdcCount({super.key, required this.value, required this.child});

  final int value;
  final Widget child;

  @override
  State<CdcCount> createState() => _CdcCountState();
}

class _CdcCountState extends State<CdcCount> {
  bool _up = true;

  @override
  void didUpdateWidget(CdcCount old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _up = widget.value > old.value;
  }

  @override
  Widget build(BuildContext context) =>
      SwapValue(value: widget.value, up: _up, child: widget.child);
}

/// 단계 화면 몸통 — 위의 단계 알약·진행 막대·안내 띠는 그대로 두고, 그 아래 단계 내용만 [step] 이 바뀔 때
/// 교차 전환한다(나가는 것은 옅어지고 들어오는 것은 살짝 올라오며, 높이도 부드럽게). 아래 고정 칸은 [actions].
Widget cdcStepBody({
  required String step,
  required List<Widget> body,
  required List<Widget> actions,
}) {
  // 흰 머리 띠(2026-12-10 기준 화면): 단계 → (바로 뒤에 오면) 진행 막대 → 이전·다음 두 줄. 그 아래 회색 본문이 바뀐다.
  final rest = [...body];
  final head = <Widget>[];
  if (rest.isNotEmpty && rest.first is StepHeader) {
    final h = rest.removeAt(0) as StepHeader;
    head.add(
      StepHeader(key: h.key, names: h.names, current: h.current, trail: false),
    );
    if (rest.isNotEmpty && rest.first is ProgressLine) {
      final p = rest.removeAt(0) as ProgressLine;
      head.add(
        ProgressLine(
          key: p.key,
          text: p.text,
          done: p.done,
          total: p.total,
          textKey: p.textKey,
          card: false,
        ),
      );
    }
    head.add(StepTrail(names: h.names, current: h.current));
  } else if (rest.isNotEmpty && rest.first is ProgressLine) {
    final p = rest.removeAt(0) as ProgressLine;
    head.add(
      ProgressLine(
        key: p.key,
        text: p.text,
        done: p.done,
        total: p.total,
        textKey: p.textKey,
        card: false,
      ),
    );
  }
  final fixed = rest.takeWhile((w) => w is NoticeBox).length;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (head.isNotEmpty)
        Container(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: PdaColors.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: head,
          ),
        ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
          children: [
            ...rest.take(fixed),
            CdcStepSwitch(
              step: step,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rest.skip(fixed).toList(),
              ),
            ),
          ],
        ),
      ),
      ActionBar(children: actions),
    ],
  );
}

class CdcStepSwitch extends StatelessWidget {
  const CdcStepSwitch({super.key, required this.step, required this.child});

  final String step;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = PdaMotion.of(context, cdcStepDuration);
    return AnimatedSize(
      duration: d,
      curve: PdaMotion.standard,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: d,
        switchInCurve: PdaMotion.enter,
        switchOutCurve: PdaMotion.exit,
        // 나가는 내용은 바로 뺀다 — 둘 다 흐려지면 그 사이 화면이 비어 보였다(중간 프레임 확인). 들어오는 것만 빠르게.
        layoutBuilder: (current, previous) =>
            current ?? const SizedBox.shrink(),
        transitionBuilder: (child, a) => FadeTransition(
          opacity: CurvedAnimation(
            parent: a,
            curve: const Interval(0, 0.6, curve: Curves.easeOut),
          ),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.03),
              end: Offset.zero,
            ).animate(a),
            child: child,
          ),
        ),
        child: KeyedSubtree(key: ValueKey(step), child: child),
      ),
    );
  }
}

/// [trigger] 가 바뀌면(예: 방금 스캔한 상품) 화면 안으로 부드럽게 스크롤한다 — 아래에 있던 카드의 숫자가 바뀌어도 보이게.
class CdcReveal extends StatefulWidget {
  const CdcReveal({super.key, required this.trigger, required this.child});

  final Object? trigger;
  final Widget child;

  @override
  State<CdcReveal> createState() => _CdcRevealState();
}

class _CdcRevealState extends State<CdcReveal> {
  @override
  void didUpdateWidget(CdcReveal old) {
    super.didUpdateWidget(old);
    if (widget.trigger != null && widget.trigger != old.trigger) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          context,
          duration: PdaMotion.of(context, cdcStepDuration),
          curve: PdaMotion.standard,
          alignment: 0.4,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 작업 화면 앱바의 업무 그림 — 안내 화면의 업무 카드가 여기로 줄어들며 이어진다(Hero).
class CdcBarIcon extends StatelessWidget {
  const CdcBarIcon({super.key, required this.area});

  final CdcWorkArea area;

  @override
  // 옅은 보라 둥근 네모 + 보라 그림(2026-12-10 기준 화면)
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    margin: const EdgeInsets.only(right: 12),
    decoration: BoxDecoration(
      color: PdaColors.lilac,
      borderRadius: BorderRadius.circular(11),
    ),
    child: Icon(cdcAreaIcon(area), size: 22, color: PdaColors.primary),
  );
}

/// 업무 카드 ↔ 앱바 그림 사이의 모습 — 카드 바탕은 흐려지고 그림 원만 남아 줄어든다.
HeroFlightShuttleBuilder cdcIconShuttle(CdcWorkArea area) =>
    (_, animation, direction, _, _) => AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        // 0 = 카드, 1 = 앱바 그림(들어갈 때). 나올 때(pop)는 거꾸로 흐른다.
        final t = Curves.easeInOutCubic.transform(animation.value);
        return LayoutBuilder(
          builder: (context, c) {
            final d = math.min(c.maxWidth, c.maxHeight);
            return Stack(
              alignment: Alignment.centerRight,
              children: [
                if (t < 1)
                  Positioned.fill(
                    child: Opacity(
                      opacity: (1 - t * 1.6).clamp(0.0, 1.0),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(17),
                          border: Border.all(
                            color: PdaColors.lilac,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                Container(
                  width: d,
                  height: d,
                  decoration: const BoxDecoration(
                    color:
                        Colors.transparent, // 2026-12-10 연보라 동그라미 바탕 뺌(PPT 느낌)
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    cdcAreaIcon(area),
                    size: d * 0.55,
                    color: PdaColors.primary,
                  ),
                ),
              ],
            );
          },
        );
      },
    );

/// DC 작업 화면의 단계 전환·스크롤 시간 — 공통 기준(220ms)보다 느리게(사용자 2026-11-26 "애니메이션 너무 빨라서 정신없어").
const cdcStepDuration = Duration(milliseconds: 380);
